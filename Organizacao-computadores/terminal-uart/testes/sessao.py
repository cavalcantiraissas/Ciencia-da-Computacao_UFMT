"""
sessao.py — roda term.elf no QEMU e "digita" comandos pela serial (estilo expect).

A serial do QEMU vai para um socket TCP; este script conecta, espera cada
prompt ("> " ou "Mensagem: ") e envia as teclas uma a uma, como um teclado:
Enter = '\r' (o que o terminal do QEMU manda) e Backspace = 127 (DEL).

Uso: python sessao.py <qemu-system-riscv32> <term.elf> <roteiro.txt>
Roteiro: uma linha por entrada digitada; "<BS>" vira Backspace e
"<Nx>" (ex.: <150a>) repete o caractere x N vezes.
"""
import re, socket, subprocess, sys, time

qemu, elf, roteiro = sys.argv[1:4]
PORTA = 4567
linhas = open(roteiro, encoding="utf-8").read().split("\n")
if linhas and linhas[-1] == "":
    linhas.pop()

def expandir(s):
    s = re.sub(r"<(\d+)(.)>", lambda m: m.group(2) * int(m.group(1)), s)
    return s.replace("<BS>", "\x7f")

proc = subprocess.Popen([qemu, "-machine", "virt", "-display", "none",
                         "-monitor", "none", "-bios", "none", "-kernel", elf,
                         "-serial", f"tcp:127.0.0.1:{PORTA},server=on,wait=on"])
for _ in range(100):
    try:
        sock = socket.create_connection(("127.0.0.1", PORTA)); break
    except OSError:
        time.sleep(0.1)
sock.settimeout(0.2)
saida = bytearray()

def ler_ate(fim, limite=10.0):
    t = time.time()
    while time.time() - t < limite:
        if saida.endswith(fim):
            return True
        try:
            d = sock.recv(4096)
            if not d:
                return False
            saida.extend(d)
        except socket.timeout:
            pass
        except ConnectionResetError:    # QEMU desligou (Windows: "reset")
            return False
    return False

for linha in linhas:
    ler_ate((b"> ", b"Mensagem: "))
    if linha.startswith("<RAJADA>"):    # envia tudo de uma vez (<CR> = Enter)
        texto = expandir(linha[len("<RAJADA>"):]).replace("<CR>", "\r") + "\r"
        sock.sendall(texto.encode("latin-1"))
        continue
    for c in expandir(linha) + "\r":
        sock.sendall(c.encode("latin-1"))
        time.sleep(0.002)
ler_ate(b"\x00", limite=3.0)           # lê o resto até o QEMU fechar
sock.close()
try:
    codigo = proc.wait(timeout=5)
except subprocess.TimeoutExpired:
    proc.kill(); codigo = "QEMU NAO TERMINOU (morto pelo script)"

def renderizar(b):                      # o que um terminal mostraria
    telas, lin, cur = [], [], 0
    for ch in b.decode("latin-1"):
        if ch == "\r": cur = 0
        elif ch == "\n": telas.append("".join(lin).rstrip()); lin, cur = [], 0
        elif ch == "\b": cur = max(0, cur - 1)
        elif ch >= " ":
            if cur < len(lin): lin[cur] = ch
            else: lin.append(ch)
            cur += 1
    telas.append("".join(lin).rstrip())
    return "\n".join(telas)

print(renderizar(bytes(saida)))
print(f"[QEMU terminou com codigo: {codigo}]")
if "--bruto" in sys.argv:
    print("--- bytes brutos recebidos (repr) ---")
    print(repr(bytes(saida)))
