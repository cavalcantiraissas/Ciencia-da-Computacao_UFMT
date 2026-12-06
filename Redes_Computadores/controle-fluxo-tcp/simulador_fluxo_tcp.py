"""Simulação do laboratório de controle de fluxo TCP, sem Wireshark nem rede.

Modela, por eventos discretos, uma conexão TCP entre o transmissor e o
receptor do laboratório (mesmos parâmetros de receptor.py e transmissor.py):

- receptor com buffer de recepção pequeno, lendo 512 bytes a cada 1 s na fase
  lenta e lendo tudo sem pausa depois dela;
- transmissor enviando sem parar, em segmentos de 1 MSS;
- janela de recepção (rwnd) anunciada em cada ACK, com Window Scale, prevenção
  de Silly Window Syndrome nos dois lados, persist timer com recuo exponencial,
  sondas de janela zero de 1 byte e Window Update quando o receptor lê.

Grava os pacotes num arquivo .pcapng de verdade (abre no Wireshark), relê
esse arquivo, marca os pacotes com as mesmas regras do Wireshark
(tcp.analysis.zero_window, zero_window_probe, window_update, window_full) e
gera o gráfico da janela, o CSV dos pacotes e um resumo para as questões.

Uso: python simulador_fluxo_tcp.py [pasta_de_saida]
"""
import csv
import heapq
import itertools
import os
import struct
import sys
from datetime import datetime, timezone

# ---------------------------------------------------------------- parâmetros
MSS = 1460
ATRASO = 0.001            # atraso de propagação em cada sentido (RTT = 2 ms)
TAXA_ENLACE = 100e6       # bits/s, dá o tempo de serialização de cada quadro
RTO_MIN = 0.2             # primeiro intervalo do persist timer
RTO_MAX = 60.0
BUF_RX = 8192             # buffer de recepção efetivo (SO_RCVBUF=4096, dobrado pelo Linux)
WS_TX = 7                 # Window Scale anunciado pelo transmissor (fator 128)
WS_RX = 0                 # Window Scale anunciado pelo receptor (fator 1): buffer pequeno
JANELA_SYN_TX = 64240     # janela do SYN do transmissor
JANELA_TX = 502           # campo Window do transmissor depois do handshake (502*128)
TOTAL = 100_000           # bytes que o transmissor envia
LEITURA = 512             # recv() da fase lenta
PAUSA = 1.0               # time.sleep() da fase lenta
FASE_LENTA = 15.0         # duração da fase lenta, em segundos

IP_TX, IP_RX = "192.168.0.10", "192.168.0.20"
PORTA_TX, PORTA_RX = 54012, 5000
MAC_TX, MAC_RX = bytes.fromhex("02000000000a"), bytes.fromhex("020000000014")
ISN_TX, ISN_RX = 1_000_000_000, 2_000_000_000
INICIO = datetime(2026, 12, 5, 14, 0, 0, tzinfo=timezone.utc).timestamp()

FIN, SYN, RST, PSH, ACK = 0x01, 0x02, 0x04, 0x08, 0x10


def byte_dado(i):
    return i % 256


def opcoes_syn(ws):
    # MSS, NOP, Window Scale, NOP, NOP, SACK permitted
    return struct.pack("!BBH", 2, 4, MSS) + bytes([1, 3, 3, ws, 1, 1, 4, 2])


# ---------------------------------------------------------------- simulação
class Simulador:
    def __init__(self):
        self.t = 0.0
        self.fila = []
        self.contador = itertools.count()
        self.pacotes = []          # (t, origem, seq, ack, flags, janela, opções, carga)
        self.enlace_livre = {"tx": 0.0, "rx": 0.0}
        self.hosts = {}

    def agendar(self, dt, funcao, *args):
        heapq.heappush(self.fila, (self.t + dt, next(self.contador), funcao, args))

    def enviar(self, origem, seq, ack, flags, janela, opcoes=b"", carga=b""):
        tamanho = 14 + 20 + 20 + len(opcoes) + len(carga)
        inicio = max(self.t, self.enlace_livre[origem])
        self.enlace_livre[origem] = inicio + tamanho * 8 / TAXA_ENLACE
        self.pacotes.append((inicio, origem, seq, ack, flags, janela, opcoes, carga))
        destino = self.hosts["rx" if origem == "tx" else "tx"]
        pacote = {"seq": seq, "ack": ack, "flags": flags, "janela": janela,
                  "opcoes": opcoes, "carga": carga}
        chegada = self.enlace_livre[origem] + ATRASO - self.t
        self.agendar(chegada, destino.receber, pacote)

    def rodar(self):
        while self.fila:
            t, _, funcao, args = heapq.heappop(self.fila)
            self.t = t
            funcao(*args)


class Transmissor:
    def __init__(self, sim):
        self.sim = sim
        self.una = 0               # deslocamentos relativos ao primeiro byte de dados
        self.nxt = 0
        self.janela = 0            # janela do receptor, em bytes
        self.janela_max = 0
        self.ws_par = 0
        self.rcv_nxt = 0
        self.persist = None        # identificador do persist timer armado
        self.recuo = 0
        self.fin_enviado = False

    def seq(self, rel):
        return (ISN_TX + 1 + rel) & 0xFFFFFFFF

    def conectar(self):
        self.sim.enviar("tx", ISN_TX, 0, SYN, JANELA_SYN_TX, opcoes_syn(WS_TX))

    def receber(self, p):
        if p["flags"] & SYN:
            self.rcv_nxt = p["seq"] + 1
            self.ws_par = p["opcoes"][7] if len(p["opcoes"]) > 7 else 0
            self.janela = p["janela"]          # janela do SYN-ACK nunca é escalada
            self.janela_max = self.janela
            self.sim.enviar("tx", self.seq(0), self.rcv_nxt, ACK, JANELA_TX)
            self.enviar_dados()
            return
        if p["flags"] & FIN:
            self.rcv_nxt = p["seq"] + 1
            self.sim.enviar("tx", self.seq(TOTAL + 1), self.rcv_nxt, ACK, JANELA_TX)
            return
        ack = p["ack"] - (ISN_TX + 1)
        if ack > self.una:
            self.una = ack
            self.nxt = max(self.nxt, self.una)
        self.janela = p["janela"] << self.ws_par
        self.janela_max = max(self.janela_max, self.janela)
        self.enviar_dados()

    def enviar_dados(self):
        while self.nxt < TOTAL:
            usavel = self.una + self.janela - self.nxt
            resto = TOTAL - self.nxt
            tamanho = min(MSS, resto, usavel)
            if tamanho <= 0:
                break
            # SWS no transmissor: segmento curto só se for o fim ou >= metade da maior janela
            if tamanho < MSS and tamanho < resto and tamanho < self.janela_max / 2:
                break
            self.enviar_segmento(self.nxt, tamanho)
            self.nxt += tamanho

        if self.una == TOTAL and not self.fin_enviado:
            self.fin_enviado = True
            self.sim.enviar("tx", self.seq(TOTAL), self.rcv_nxt, FIN | ACK, JANELA_TX)

        # Nada em voo e dados à espera: só o persist timer destrava a conexão.
        travado = self.nxt < TOTAL and self.una == self.nxt
        if travado and self.persist is None:
            self.armar_persist()
        elif not travado and self.persist is not None:
            self.persist = None
            self.recuo = 0

    def enviar_segmento(self, inicio, tamanho):
        carga = bytes(byte_dado(i) for i in range(inicio, inicio + tamanho))
        self.sim.enviar("tx", self.seq(inicio), self.rcv_nxt, PSH | ACK, JANELA_TX, carga=carga)

    def armar_persist(self):
        intervalo = min(RTO_MIN * (2 ** self.recuo), RTO_MAX)
        self.persist = object()
        self.sim.agendar(intervalo, self.disparar_persist, self.persist)

    def disparar_persist(self, marca):
        if marca is not self.persist:
            return
        usavel = self.una + self.janela - self.nxt
        if usavel > 0:
            # Janela aberta mas pequena demais para o SWS: envia o que couber.
            tamanho = min(usavel, MSS, TOTAL - self.nxt)
            self.enviar_segmento(self.nxt, tamanho)
            self.nxt += tamanho
            self.persist = None
            self.recuo = 0
            return
        # Sonda de janela zero: 1 byte novo, sem avançar nxt (RFC 9293, 3.8.6.1).
        self.enviar_segmento(self.nxt, 1)
        self.recuo += 1
        self.armar_persist()


class Receptor:
    def __init__(self, sim):
        self.sim = sim
        self.rcv_nxt = 0
        self.borda_direita = 0     # rcv_nxt + janela anunciada por último
        self.buffer = 0
        self.lidos = 0
        self.esperando = False     # aplicação bloqueada em recv()
        self.inicio_app = None
        self.rapida = False
        self.fin_recebido = False
        self.fechado = False

    def seq(self):
        return (ISN_RX + 1) & 0xFFFFFFFF

    def calcular_janela(self):
        livre = BUF_RX - self.buffer
        # SWS no receptor, como o Linux: não abre menos de 1 MSS; arredonda para múltiplo do MSS.
        nova = (livre // MSS) * MSS if livre >= min(MSS, BUF_RX // 2) else 0
        atual = max(0, self.borda_direita - self.rcv_nxt)
        return max(nova, atual)    # a borda direita nunca recua

    def enviar_ack(self, flags=ACK, seq_extra=0):
        janela = self.calcular_janela()
        self.borda_direita = self.rcv_nxt + janela
        self.sim.enviar("rx", self.seq() + seq_extra, self.rcv_nxt, flags, janela >> WS_RX)

    def receber(self, p):
        if p["flags"] & SYN:
            self.rcv_nxt = p["seq"] + 1
            self.borda_direita = self.rcv_nxt + BUF_RX
            self.sim.enviar("rx", ISN_RX, self.rcv_nxt, SYN | ACK, BUF_RX, opcoes_syn(WS_RX))
            return
        carga = len(p["carga"])
        if p["flags"] & FIN and p["seq"] == self.rcv_nxt:
            self.rcv_nxt += 1
            self.fin_recebido = True
            self.enviar_ack()
            if self.buffer == 0:
                self.sim.agendar(0.0001, self.fechar)
            return
        if carga == 0:
            return
        janela = self.borda_direita - self.rcv_nxt
        if p["seq"] == self.rcv_nxt and carga <= janela and carga <= BUF_RX - self.buffer:
            self.rcv_nxt += carga
            self.buffer += carga
            if self.esperando:
                self.esperando = False
                self.sim.agendar(0.00002, self.ler)
        # Fora da janela (ex.: sonda com janela zero): descarta e repete o ACK.
        self.enviar_ack()

    def ler(self):
        if self.inicio_app is None:
            self.inicio_app = self.sim.t
        if not self.rapida and self.sim.t - self.inicio_app >= FASE_LENTA:
            self.rapida = True
        n = self.buffer if self.rapida else min(LEITURA, self.buffer)
        if n == 0:
            self.esperando = True
            if self.fin_recebido:
                self.fechar()
            return
        self.buffer -= n
        self.lidos += n
        # tcp_cleanup_rbuf do Linux: avisa o transmissor se a janela pelo menos dobrou.
        atual = max(0, self.borda_direita - self.rcv_nxt)
        if 2 * atual <= BUF_RX:
            nova = self.calcular_janela()
            if nova and nova >= 2 * atual:
                self.enviar_ack()
        if self.rapida:
            if self.buffer:
                self.sim.agendar(0.00002, self.ler)
            else:
                self.esperando = True
                if self.fin_recebido:
                    self.fechar()
        else:
            self.sim.agendar(PAUSA, self.ler)

    def fechar(self):
        if not self.fechado:
            self.fechado = True
            self.sim.enviar("rx", self.seq(), self.rcv_nxt, FIN | ACK, BUF_RX >> WS_RX)


def simular():
    sim = Simulador()
    tx, rx = Transmissor(sim), Receptor(sim)
    sim.hosts = {"tx": tx, "rx": rx}
    rx.esperando = True            # receptor já está em accept()/recv()
    sim.agendar(0.010, tx.conectar)
    sim.rodar()
    assert rx.lidos == TOTAL, (rx.lidos, TOTAL)
    return sim.pacotes


# ---------------------------------------------------------------- pcapng
def checksum(dados):
    if len(dados) % 2:
        dados += b"\0"
    soma = sum(struct.unpack(f"!{len(dados) // 2}H", dados))
    while soma >> 16:
        soma = (soma & 0xFFFF) + (soma >> 16)
    return ~soma & 0xFFFF


def ip_bytes(ip):
    return bytes(int(x) for x in ip.split("."))


def quadro(origem, seq, ack, flags, janela, opcoes, carga, ident):
    if origem == "tx":
        mac_o, mac_d, ip_o, ip_d, p_o, p_d = MAC_TX, MAC_RX, IP_TX, IP_RX, PORTA_TX, PORTA_RX
    else:
        mac_o, mac_d, ip_o, ip_d, p_o, p_d = MAC_RX, MAC_TX, IP_RX, IP_TX, PORTA_RX, PORTA_TX
    opcoes += b"\x01" * (-len(opcoes) % 4)
    deslocamento = (20 + len(opcoes)) // 4
    tcp = struct.pack("!HHIIBBHHH", p_o, p_d, seq, ack, deslocamento << 4, flags,
                      janela, 0, 0) + opcoes + carga
    pseudo = ip_bytes(ip_o) + ip_bytes(ip_d) + struct.pack("!BBH", 0, 6, len(tcp))
    tcp = tcp[:16] + struct.pack("!H", checksum(pseudo + tcp)) + tcp[18:]
    ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(tcp), ident & 0xFFFF, 0x4000, 64, 6,
                     0, ip_bytes(ip_o), ip_bytes(ip_d))
    ip = ip[:10] + struct.pack("!H", checksum(ip)) + ip[12:]
    return mac_d + mac_o + b"\x08\x00" + ip + tcp


def bloco(tipo, corpo):
    corpo += b"\0" * (-len(corpo) % 4)
    total = 12 + len(corpo)
    return struct.pack("<II", tipo, total) + corpo + struct.pack("<I", total)


def opcao_pcapng(codigo, valor):
    return struct.pack("<HH", codigo, len(valor)) + valor + b"\0" * (-len(valor) % 4)


def gravar_pcapng(caminho, pacotes):
    comentario = ("Captura SIMULADA por simulador_fluxo_tcp.py (laboratório de controle de "
                  "fluxo TCP). Não é tráfego real.").encode()
    shb = struct.pack("<IHHq", 0x1A2B3C4D, 1, 0, -1) + opcao_pcapng(1, comentario) + b"\0" * 4
    idb = struct.pack("<HHI", 1, 0, 65535) + opcao_pcapng(2, b"sim0") + b"\0" * 4
    with open(caminho, "wb") as f:
        f.write(bloco(0x0A0D0D0A, shb))
        f.write(bloco(1, idb))
        for ident, (t, origem, seq, ack, flags, janela, opcoes, carga) in enumerate(pacotes):
            dados = quadro(origem, seq, ack, flags, janela, opcoes, carga, ident + 1)
            us = round((INICIO + t) * 1e6)
            corpo = struct.pack("<IIIII", 0, us >> 32, us & 0xFFFFFFFF, len(dados), len(dados)) + dados
            f.write(bloco(6, corpo))


def ler_pcapng(caminho):
    """Lê o arquivo de volta e decodifica Ethernet/IPv4/TCP, sem usar o estado da simulação."""
    quadros = []
    with open(caminho, "rb") as f:
        dados = f.read()
    pos = 0
    while pos < len(dados):
        tipo, total = struct.unpack_from("<II", dados, pos)
        if tipo == 6:
            _, alto, baixo, cap, _ = struct.unpack_from("<IIIII", dados, pos + 8)
            q = dados[pos + 28: pos + 28 + cap]
            ihl = (q[14] & 0x0F) * 4
            tcp = q[14 + ihl:]
            p_o, p_d, seq, ack, desl, flags, janela = struct.unpack_from("!HHIIBBH", tcp)
            cab = (desl >> 4) * 4
            quadros.append({
                "t": (((alto << 32) | baixo) / 1e6) - INICIO,
                "origem": ".".join(map(str, q[26:30])), "p_o": p_o, "p_d": p_d,
                "seq": seq, "ack": ack, "flags": flags, "janela": janela,
                "opcoes": tcp[20:cab], "carga": len(tcp) - cab,
            })
        pos += total
    return quadros


# ---------------------------------------------------------------- análise (regras do Wireshark)
def ws_da_opcao(opcoes):
    i = 0
    while i < len(opcoes):
        tipo = opcoes[i]
        if tipo == 0:
            break
        if tipo == 1:
            i += 1
            continue
        if tipo == 3:
            return opcoes[i + 2]
        i += opcoes[i + 1]
    return None


def analisar(quadros):
    estado = {}   # por sentido: isn, ws, nextseq, lastack, janela (calculada)
    for n, q in enumerate(quadros, 1):
        q["n"] = n
        d = "tx" if q["origem"] == IP_TX else "rx"
        r = "rx" if d == "tx" else "tx"
        q["sentido"] = d
        f = q["flags"]
        if f & SYN:
            estado[d] = {"isn": q["seq"], "ws": ws_da_opcao(q["opcoes"]),
                         "nextseq": 1, "lastack": None, "janela": q["janela"], "zwp": None}
            q["seq_rel"], q["ack_rel"] = 0, (q["ack"] - estado[r]["isn"]) if f & ACK and r in estado else 0
            q["janela_calc"] = q["janela"]      # janela de SYN não é escalada
            q["marcas"] = []
            if f & ACK:
                estado[d]["lastack"] = q["ack_rel"]
            continue
        fw, rv = estado[d], estado[r]
        ambos_ws = fw["ws"] is not None and rv["ws"] is not None
        fator = (1 << fw["ws"]) if ambos_ws else 1
        q["seq_rel"] = (q["seq"] - fw["isn"]) & 0xFFFFFFFF
        q["ack_rel"] = (q["ack"] - rv["isn"]) & 0xFFFFFFFF
        q["janela_calc"] = q["janela"] * fator
        marcas = []
        n_seg = q["carga"]
        especial = f & (SYN | FIN | RST)

        if n_seg == 1 and q["seq_rel"] == fw["nextseq"] and rv["janela"] == 0:
            marcas.append("ZeroWindowProbe")
        if q["janela_calc"] == 0 and not especial:
            marcas.append("ZeroWindow")
        if (n_seg == 0 and q["janela_calc"] == 0 and rv["zwp"] is not None
                and q["ack_rel"] == rv["zwp"]):
            marcas.append("ZeroWindowProbeAck")
        elif (n_seg == 0 and not especial and q["janela_calc"] != fw["janela"]
              and q["seq_rel"] == fw["nextseq"] and q["ack_rel"] == fw["lastack"]):
            marcas.append("Window Update")
        if (n_seg > 0 and "ZeroWindowProbe" not in marcas and rv["lastack"] is not None
                and q["seq_rel"] + n_seg == rv["lastack"] + rv["janela"]):
            marcas.append("Window Full")
        q["marcas"] = marcas

        if "ZeroWindowProbe" in marcas:
            fw["zwp"] = q["seq_rel"]
        else:
            fw["nextseq"] = max(fw["nextseq"], q["seq_rel"] + n_seg + (1 if f & FIN else 0))
            if n_seg:
                fw["zwp"] = None
        if f & ACK:
            fw["lastack"] = q["ack_rel"]
        fw["janela"] = q["janela_calc"]
        if d == "tx" and n_seg and "ZeroWindowProbe" not in marcas and rv["lastack"] is not None:
            q["em_voo"] = q["seq_rel"] + n_seg - rv["lastack"]
    return quadros


def nome_flags(f):
    return ", ".join(n for b, n in [(SYN, "SYN"), (FIN, "FIN"), (RST, "RST"), (PSH, "PSH"), (ACK, "ACK")] if f & b)


def linha_wireshark(q):
    o, de = (f"{IP_TX}:{PORTA_TX}", f"{IP_RX}:{PORTA_RX}") if q["sentido"] == "tx" else (f"{IP_RX}:{PORTA_RX}", f"{IP_TX}:{PORTA_TX}")
    marca = "".join(f"[TCP {m}] " for m in q["marcas"])
    return (f"{q['n']:5d} {q['t']:10.6f}  {o:>20} -> {de:<20} {marca}[{nome_flags(q['flags'])}] "
            f"Seq={q['seq_rel']} Ack={q['ack_rel']} Win={q['janela']} (calc {q['janela_calc']}) Len={q['carga']}")


# ---------------------------------------------------------------- gráfico
def grafico(quadros, caminho):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    import matplotlib.ticker

    azul, laranja, aqua, magenta = "#257de0", "#f47230", "#00b894", "#ee7fac"
    tinta, tinta2, grade = "#191919", "#666666", "#e6e6e6"

    acks = [q for q in quadros if q["sentido"] == "rx"]   # inclui o SYN-ACK (8192)
    dados = [q for q in quadros if "em_voo" in q]
    sondas = [q for q in quadros if "ZeroWindowProbe" in q["marcas"]]
    updates = [q for q in quadros if "Window Update" in q["marcas"]]

    fig, (a1, a2) = plt.subplots(2, 1, figsize=(11, 7.5), gridspec_kw={"height_ratios": [1.2, 1]})
    fig.patch.set_facecolor("white")

    def estilo(ax, titulo):
        ax.set_title(titulo, loc="left", color=tinta, fontsize=11)
        for lado in ("top", "right"):
            ax.spines[lado].set_visible(False)
        for lado in ("left", "bottom"):
            ax.spines[lado].set_color(tinta2)
        ax.tick_params(colors=tinta2, labelsize=9)
        ax.grid(axis="y", color=grade, linewidth=0.8)
        ax.set_axisbelow(True)
        ax.set_ylabel("bytes", color=tinta2)

    def desenhar(ax, sel_acks, sel_dados, sel_sondas, sel_updates, escala):
        ax.step([q["t"] * escala for q in sel_acks], [q["janela_calc"] for q in sel_acks],
                where="post", color=azul, linewidth=2, label="rwnd anunciada pelo receptor (Calculated window size)")
        ax.scatter([q["t"] * escala for q in sel_dados], [q["em_voo"] for q in sel_dados],
                   s=22, color=laranja, edgecolor="white", linewidth=0.8, zorder=3,
                   label="bytes em voo (enviados e ainda não confirmados)")
        ax.scatter([q["t"] * escala for q in sel_sondas], [0] * len(sel_sondas), marker="v", s=70,
                   color=magenta, edgecolor="white", linewidth=0.8, zorder=4, label="TCP ZeroWindowProbe")
        ax.scatter([q["t"] * escala for q in sel_updates], [q["janela_calc"] for q in sel_updates],
                   marker="D", s=40, color=aqua, edgecolor="white", linewidth=0.8, zorder=4,
                   label="TCP Window Update")

    desenhar(a1, acks, dados, sondas, updates, 1)
    estilo(a1, "Janela de recepção ao longo da conexão (captura simulada)")
    a1.set_xlabel("tempo desde o início da captura (s)", color=tinta2)
    a1.axvline(acks[0]["t"] + FASE_LENTA, color=tinta2, linewidth=1, linestyle=":")
    a1.text(acks[0]["t"] + FASE_LENTA - 0.15, BUF_RX * 0.93, "receptor passa a ler rápido",
            color=tinta2, fontsize=9, ha="right")
    a1.set_ylim(-400, BUF_RX + 600)
    a1.legend(loc="upper center", bbox_to_anchor=(0.5, -0.18), ncol=2, frameon=False,
              fontsize=9, labelcolor=tinta)

    zw = next(q for q in quadros if "ZeroWindow" in q["marcas"])
    z = lambda lst: [q for q in lst if q["t"] <= zw["t"] + 0.005]
    desenhar(a2, z(acks), z(dados), z(sondas), z(updates), 1000)
    a2.set_xscale("symlog", linthresh=20)
    a2.set_xticks([10, 12, 14, 20, 50, 100, 215])
    a2.get_xaxis().set_major_formatter(matplotlib.ticker.ScalarFormatter())
    estilo(a2, "Zoom do início até o primeiro ZeroWindow: o buffer enche e a janela cai a cada ACK")
    a2.set_xlabel("tempo (ms, escala linear até 20 ms e logarítmica depois)", color=tinta2)
    a2.set_ylim(-400, BUF_RX + 600)

    fig.text(0.01, 0.005, "Dados simulados por simulador_fluxo_tcp.py, não capturados de uma rede real.",
             color=tinta2, fontsize=8)
    fig.tight_layout(rect=(0, 0.02, 1, 1))
    fig.savefig(caminho, dpi=150)


# ---------------------------------------------------------------- resumo
def resumo(quadros):
    linhas = []
    p = linhas.append
    syn = next(q for q in quadros if q["flags"] == SYN)
    synack = next(q for q in quadros if q["flags"] == SYN | ACK)
    p("== Q1: handshake ==")
    for nome, q in (("SYN (transmissor)", syn), ("SYN-ACK (receptor)", synack)):
        ws = ws_da_opcao(q["opcoes"])
        p(f"{nome}: Window={q['janela']}  WS shift={ws} (fator {1 << ws})")
    p(f"Depois do handshake: transmissor Window=502 -> calc {502 << WS_TX}; "
      f"receptor Window=N -> calc N*{1 << WS_RX}")
    p("")

    p("== Q2/Q3: evolução da janela no início ==")
    for q in quadros[:22]:
        p(linha_wireshark(q))
    p("")

    zw = [q for q in quadros if "ZeroWindow" in q["marcas"]]
    zwp = [q for q in quadros if "ZeroWindowProbe" in q["marcas"]]
    wu = [q for q in quadros if "Window Update" in q["marcas"]]
    wf = [q for q in quadros if "Window Full" in q["marcas"]]
    p(f"Primeiro ZeroWindow: quadro {zw[0]['n']} em t={zw[0]['t']:.6f}s")
    p(f"Totais: {len(quadros)} quadros, {len(zw)} ZeroWindow, {len(zwp)} ZeroWindowProbe, "
      f"{len(wu)} Window Update, {len(wf)} Window Full")

    # Dados de aplicação enviados enquanto a última janela anunciada era zero (fora as sondas)
    janela_rx, violacoes = None, 0
    for q in quadros:
        if q["sentido"] == "rx":
            janela_rx = q["janela_calc"]
        elif q["carga"] > 1 and janela_rx == 0:
            violacoes += 1
    p(f"Segmentos de dados (>1 byte) enviados com janela anunciada = 0: {violacoes}")
    p("")

    p("== Q4: sondas e intervalos (reinicia a cada Window Update) ==")
    anterior = None
    for q in quadros:
        if "ZeroWindowProbe" in q["marcas"]:
            dt = f"  +{q['t'] - anterior:.3f}s desde a anterior" if anterior is not None else ""
            p(f"  quadro {q['n']:5d} t={q['t']:9.3f}s Seq={q['seq_rel']}{dt}")
            anterior = q["t"]
        elif "Window Update" in q["marcas"]:
            p(f"  quadro {q['n']:5d} t={q['t']:9.3f}s Window Update -> {q['janela_calc']}")
            anterior = None
    p("")

    p("== Q5: Window Update quando o receptor passa a ler rápido ==")
    rapido = [q for q in wu if q["janela_calc"] >= BUF_RX - MSS]
    if rapido:
        i = rapido[0]["n"] - 1
        for q in quadros[i - 3: i + 10]:
            p(linha_wireshark(q))
    p("")

    p("== Q7: ACKs do receptor durante a janela zero (exemplo de um ciclo) ==")
    i = zwp[0]["n"] - 1
    for q in quadros[i - 3: i + 9]:
        p(linha_wireshark(q))
    p("")
    p("== Encerramento ==")
    for q in quadros[-4:]:
        p(linha_wireshark(q))
    return "\n".join(linhas)


def main():
    pasta = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "resultados")
    os.makedirs(pasta, exist_ok=True)
    arq = os.path.join(pasta, "captura_controle_fluxo_simulada.pcapng")

    gravar_pcapng(arq, simular())
    quadros = analisar(ler_pcapng(arq))

    with open(os.path.join(pasta, "pacotes.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["quadro", "tempo_s", "sentido", "flags", "seq", "ack", "len", "window", "calculated_window", "analise"])
        for q in quadros:
            w.writerow([q["n"], f"{q['t']:.6f}", "transmissor->receptor" if q["sentido"] == "tx" else "receptor->transmissor",
                        nome_flags(q["flags"]), q["seq_rel"], q["ack_rel"], q["carga"], q["janela"],
                        q["janela_calc"], "; ".join(q["marcas"])])
    texto = resumo(quadros)
    with open(os.path.join(pasta, "resumo.txt"), "w", encoding="utf-8") as f:
        f.write(texto + "\n")
    grafico(quadros, os.path.join(pasta, "grafico_janela.png"))
    print(texto)


if __name__ == "__main__":
    main()
