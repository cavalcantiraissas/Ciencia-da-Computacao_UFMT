# Laboratório: Controle de Fluxo TCP

> **Sobre os dados.** A captura deste relatório foi **simulada**, não capturada de uma rede real. O computador usado não tinha Wireshark. O arquivo [simulador_fluxo_tcp.py](simulador_fluxo_tcp.py) modela a conexão entre [transmissor.py](transmissor.py) e [receptor.py](receptor.py), com os mesmos parâmetros. Ele grava um `.pcapng` válido ([resultados/captura_controle_fluxo_simulada.pcapng](resultados/captura_controle_fluxo_simulada.pcapng)), que abre no Wireshark, relê esse arquivo e marca os pacotes com as regras do Wireshark (`tcp.analysis.zero_window`, `zero_window_probe`, `window_update`, `window_full`). As tabelas abaixo saem dessa análise ([resultados/resumo.txt](resultados/resumo.txt), [resultados/pacotes.csv](resultados/pacotes.csv)). Para os *screenshots* pedidos, abra o `.pcapng` no Wireshark de qualquer máquina e aplique os filtros indicados em cada questão.

## Montagem

| | Transmissor | Receptor |
|---|---|---|
| Endereço | 192.168.0.10:54012 | 192.168.0.20:5000 |
| Comportamento | `send()` em laço, blocos de 64 KiB, 100 000 bytes no total | `SO_RCVBUF`=4096 (o Linux dobra: buffer efetivo de 8192 bytes); `recv(512)` + `sleep(1)` por 15 s, depois `recv(65536)` sem pausa |
| Rede simulada | MSS 1460, 100 Mbit/s, RTT 2 ms, RTO mínimo 200 ms | |

Filtro base: `tcp.port == 5000`.

**Teste real dos programas (sem captura).** Rodei os dois programas no loopback do Windows com fase lenta de 5 s. O transmissor ficou bloqueado em `send()` por 5 s com só 131 072 bytes enviados. Assim que o receptor passou a ler rápido, enviou os 2 000 000 bytes restantes em 0,03 s. O controle de fluxo freia a aplicação transmissora, não só os segmentos.

## Questões

### 1. Handshake: Window, Window Scale e janela calculada

| Quadro | Segmento | Campo Window | Opção Window Scale | Janela efetiva |
|---|---|---|---|---|
| 1 | SYN (transmissor) | 64240 | sim, shift 7 → fator **128** | 64240 |
| 2 | SYN-ACK (receptor) | 8192 | sim, shift 0 → fator **1** | 8192 |

Os dois lados enviam a opção, então o escalonamento fica ativo na conexão. A janela de um segmento SYN **nunca é escalada** (RFC 7323), por isso o Wireshark mostra *Calculated window size* igual ao campo Window nos quadros 1 e 2. O fator só vale a partir do terceiro segmento:

- o transmissor anuncia Window = 502, que dá *Calculated window size* = 502 × 128 = **64 256** bytes;
- o receptor anuncia o próprio valor em bytes (fator 1), porque o buffer de 8 KiB cabe nos 16 bits do campo e não precisa de escala. Com `SO_RCVBUF` pequeno definido antes do `listen`, o Linux escolhe shift 0.

Filtro: `tcp.flags.syn == 1`. No *screenshot*, expanda *Options → Window scale* e *Calculated window size*.

### 2. Evolução da janela nos ACKs do receptor

![Gráfico da janela de recepção](resultados/grafico_janela.png)

| Quadro | Tempo (s) | ACK | Window (calculada) |
|---|---|---|---|
| 2 | 0,011 | (SYN-ACK) | 8192 |
| 9 | 0,0131 | 1461 | 6732 |
| 10 | 0,0133 | 2921 | 5272 |
| 11 | 0,0134 | 4381 | 3812 |
| 12 | 0,0135 | 5841 | 2352 |
| 13 | 0,0136 | 7301 | 892 |
| 15 | 0,2157 | 8193 | **0** |

**Comentário da curva.** Cada segmento de 1460 bytes que chega fica no buffer, porque a aplicação leu só 512 bytes. O ACK seguinte anuncia 1460 bytes a menos (6732 → 5272 → 3812 → 2352 → 892), o que forma uma escada descendente. No gráfico de tempo, essa escada aparece quase vertical: em pouco mais de 1 ms a janela vai de 8192 a 892 (ver o zoom). Depois disso a curva fica colada no zero durante toda a fase lenta. A cada ~3 s ela dá um "pico" de 1460 bytes: é quando o receptor acumulou 3 × 512 = 1536 bytes livres, o suficiente para abrir 1 MSS. O transmissor preenche esse pico imediatamente e a janela volta a zero. Em t ≈ 15 s o receptor passa a ler rápido e a janela salta para 7300, ficando alta até o fim. Os pontos laranja (bytes em voo) nunca passam da linha azul: o transmissor nunca tem mais bytes não confirmados do que a rwnd permite.

No Wireshark: *Statistics → TCP Stream Graphs → Window Scaling*, com um pacote do transmissor selecionado (o gráfico mostra a rwnd do sentido oposto).

### 3. Quando a janela chega a zero e o que o transmissor faz

A janela chega a zero no **quadro 15 (t = 0,2157 s)**, cerca de 200 ms após os primeiros dados. O Wireshark marca esse quadro como **`[TCP ZeroWindow]`** (filtro `tcp.analysis.zero_window`).

Ela não zera já no quadro 13 por causa da prevenção de *Silly Window Syndrome* no transmissor. Com 892 bytes de janela, menos de 1 MSS e menos da metade da maior janela vista, ele não envia um segmento pequeno e espera. Depois de 200 ms o temporizador vence, ele envia os 892 bytes que cabem (quadro 14, marcado **`[TCP Window Full]`**) e o ACK desse segmento traz Window = 0.

A partir daí o transmissor **não envia mais dados de aplicação**. A análise confirma: **0** segmentos com mais de 1 byte foram enviados enquanto a última janela anunciada era zero. A aplicação continua chamando `send()`, mas os dados se acumulam no buffer de envio e `send()` bloqueia, como no teste real. O TCP do transmissor liga o **persist timer** e passa a enviar apenas **sondas de janela zero** até a janela reabrir.

### 4. TCP ZeroWindowProbe e o persist timer

Uma sonda de janela zero é um segmento com **1 byte** do próximo dado da fila (Seq = próximo byte não enviado), enviado quando a janela anunciada é zero. Ela obriga o receptor a responder com um ACK que traz a janela atual. Sem isso, se o Window Update do receptor se perdesse (ACKs puros não são retransmitidos), os dois lados ficariam esperando um pelo outro para sempre, num *deadlock*. Como a janela é zero, o receptor descarta o byte e o ACK continua com o mesmo número (8193). O transmissor então reenvia o mesmo byte na sonda seguinte.

Filtro: `tcp.analysis.zero_window_probe`. Sondas do primeiro ciclo:

| Quadro | Tempo (s) | Seq | Intervalo |
|---|---|---|---|
| 15 (ZeroWindow) | 0,216 | | |
| 16 | 0,417 | 8193 | 0,2 s após o ZeroWindow |
| 18 | 0,817 | 8193 | **+0,4 s** |
| 20 | 1,617 | 8193 | **+0,8 s** |
| 22 (Window Update) | 2,013 | | a janela abre e as sondas param |

O padrão se repete nos cinco ciclos da fase lenta (17 sondas no total). Os intervalos **são o persist timer**. O primeiro vale o RTO (mínimo de 200 ms) e cada novo disparo **dobra** o intervalo (recuo exponencial: 0,2 → 0,4 → 0,8 → 1,6 s…, limitado a 60 s no Linux). Quando chega um Window Update, o timer é desligado e o recuo volta ao valor inicial. Por isso cada ciclo recomeça em 0,2 s.

> Na captura real, o formato da sonda depende do sistema. Windows e BSD enviam 1 byte novo, e o Wireshark mostra `[TCP ZeroWindowProbe]`, como aqui. O **Linux** envia um segmento sem dados com Seq = último byte confirmado − 1, e o Wireshark rotula esse segmento como **`[TCP Keep-Alive]`**, com resposta `[TCP Keep-Alive ACK] [TCP ZeroWindow]`. É a mesma função com outro formato. Os intervalos seguem o mesmo persist timer.

### 5. O receptor volta a ler rápido: Window Update

Em t ≈ 15 s o receptor esvazia o buffer. O TCP percebe que a janela, que era 0, agora é de pelo menos 1 MSS e envia na hora, sem esperar dados nem sonda, um ACK puro com a nova janela:

| Quadro | Tempo (s) | Marca | ACK | Window |
|---|---|---|---|---|
| 64 | 14,617 | ZeroWindow, ZeroWindowProbeAck | 15493 | 0 |
| **65** | **15,013** | **`[TCP Window Update]`** | 15493 | **7300** |
| 66–70 | 15,014 | dados, 5 × 1460 (o último marcado Window Full) | | |
| 71–74 | 15,015 | ACKs | 16953…21333 | 5840 |

O Wireshark marca o quadro como Window Update porque ele não tem dados, repete o mesmo ACK do segmento anterior e só muda o campo Window (filtro `tcp.analysis.window_update`). O papel dele é **avisar o transmissor de que há espaço de novo**. Ao recebê-lo, o transmissor desliga o persist timer e volta a enviar: em 1 ms saem 5 segmentos (7300 bytes) e os 84 KB restantes vão em cerca de 30 ms. O mesmo mecanismo gera os Window Updates de 1460 bytes da fase lenta (quadros 22, 31, 40, 49 e 58). Lá, o receptor só abre a janela quando o espaço livre chega a 1 MSS, para não anunciar janelas minúsculas (SWS no receptor).

### 6. Controle de fluxo × controle de congestionamento

| | Controle de fluxo | Controle de congestionamento |
|---|---|---|
| Protege | o **buffer do receptor** | a **rede** (filas dos roteadores) |
| Janela | **rwnd**, calculada pelo receptor | **cwnd**, estimada pelo transmissor |
| Onde aparece | campo Window de todo segmento TCP | em lugar nenhum do cabeçalho, é estado interno do transmissor |
| Sinal | espaço livre informado explicitamente | perdas, ACKs duplicados, atraso, ECN |

O transmissor pode ter em voo no máximo **min(rwnd, cwnd)** bytes. Este experimento evidencia o controle de fluxo porque o gargalo é a aplicação receptora, que lê ~512 bytes/s, e não a rede: não há perdas nem retransmissões na captura, e o enlace fica ocioso a maior parte do tempo. Com a rwnd chegando a zero, ela é sempre o mínimo, e a cwnd não tem efeito visível. Além disso, a cwnd nem pode ser vista no Wireshark, porque não viaja no cabeçalho. Só é possível inferi-la pelo número de bytes em voo, e aqui esse número é limitado pela rwnd (ver o gráfico).

### 7. Quem anuncia a janela e os ACKs com janela zero

A janela acompanhada é anunciada pelo **receptor**. Ela aparece nos segmentos no sentido **receptor → transmissor** (192.168.0.20:5000 → 192.168.0.10:54012), que são os ACKs. O campo Window dos segmentos do transmissor (502 × 128) é a janela de recepção do próprio transmissor. Ela não muda porque o receptor não envia dados.

Os ACKs **continuam sendo enviados** com a janela em zero, sempre em resposta a algum segmento: ao segmento que encheu o buffer (quadro 15) e a cada sonda (quadros 17, 19, 21…). Eles carregam **Window = 0** e o mesmo número de ACK (8193), porque o byte da sonda foi descartado. O Wireshark marca esses quadros como `[TCP ZeroWindow] [TCP ZeroWindowProbeAck]`. Quando o receptor finalmente tem espaço, o ACK seguinte já sai com Window > 0 e vira o Window Update.

```
   15  0.215700  192.168.0.20:5000 -> 192.168.0.10:54012  [TCP ZeroWindow] [ACK] Ack=8193 Win=0
   16  0.416705  192.168.0.10:54012 -> 192.168.0.20:5000  [TCP ZeroWindowProbe] Seq=8193 Len=1
   17  0.417709  192.168.0.20:5000 -> 192.168.0.10:54012  [TCP ZeroWindow] [TCP ZeroWindowProbeAck] Ack=8193 Win=0
   18  0.816705  192.168.0.10:54012 -> 192.168.0.20:5000  [TCP ZeroWindowProbe] Seq=8193 Len=1
   19  0.817709  192.168.0.20:5000 -> 192.168.0.10:54012  [TCP ZeroWindow] [TCP ZeroWindowProbeAck] Ack=8193 Win=0
   20  1.616705  192.168.0.10:54012 -> 192.168.0.20:5000  [TCP ZeroWindowProbe] Seq=8193 Len=1
   21  1.617709  192.168.0.20:5000 -> 192.168.0.10:54012  [TCP ZeroWindow] [TCP ZeroWindowProbeAck] Ack=8193 Win=0
   22  2.013156  192.168.0.20:5000 -> 192.168.0.10:54012  [TCP Window Update] [ACK] Ack=8193 Win=1460
```

## Arquivos

| Arquivo | Conteúdo |
|---|---|
| [receptor.py](receptor.py) | receptor lento → rápido |
| [transmissor.py](transmissor.py) | transmissor contínuo |
| [simulador_fluxo_tcp.py](simulador_fluxo_tcp.py) | simulação, geração do `.pcapng`, análise e gráfico |
| [resultados/captura_controle_fluxo_simulada.pcapng](resultados/captura_controle_fluxo_simulada.pcapng) | captura (simulada) |
| [resultados/grafico_janela.png](resultados/grafico_janela.png) | gráfico da questão 2 |
| [resultados/resumo.txt](resultados/resumo.txt), [resultados/pacotes.csv](resultados/pacotes.csv) | saída da análise |

Como reproduzir: `python simulador_fluxo_tcp.py`. Experimento real, em máquinas com Wireshark: `python receptor.py 5000 4096 512 1 15` e, em outro terminal, `python transmissor.py <ip_do_receptor> 5000`.
