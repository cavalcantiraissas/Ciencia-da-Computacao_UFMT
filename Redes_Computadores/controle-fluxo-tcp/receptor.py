"""Receptor TCP lento, para observar o controle de fluxo (rwnd) no Wireshark.

Fase lenta: lê poucos bytes por vez com uma pausa entre as leituras, mais
devagar do que o transmissor envia. O buffer de recepção enche e a janela
anunciada cai até zero.
Fase rápida: depois de FASE_LENTA segundos, lê o buffer sem pausa. A janela
volta a abrir e o Wireshark mostra o TCP Window Update.

Uso: python receptor.py [porta] [rcvbuf] [bytes_por_leitura] [pausa_s] [fase_lenta_s]
"""
import socket
import sys
import time


def main():
    porta = int(sys.argv[1]) if len(sys.argv) > 1 else 5000
    rcvbuf = int(sys.argv[2]) if len(sys.argv) > 2 else 4096
    bytes_leitura = int(sys.argv[3]) if len(sys.argv) > 3 else 512
    pausa = float(sys.argv[4]) if len(sys.argv) > 4 else 1.0
    fase_lenta = float(sys.argv[5]) if len(sys.argv) > 5 else 15.0

    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as servidor:
        servidor.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        # Tem de ser antes do listen: o socket aceito herda o buffer, e o
        # fator de Window Scale é decidido no SYN-ACK a partir dele.
        servidor.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, rcvbuf)
        servidor.bind(("0.0.0.0", porta))
        servidor.listen(1)
        efetivo = servidor.getsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF)
        print(f"Receptor na porta {porta}, SO_RCVBUF pedido={rcvbuf} efetivo={efetivo}")

        conexao, endereco = servidor.accept()
        with conexao:
            print(f"Conexão de {endereco[0]}:{endereco[1]}")
            inicio = time.monotonic()
            total = 0

            print(f"Fase lenta: recv({bytes_leitura}) a cada {pausa}s por {fase_lenta}s")
            while time.monotonic() - inicio < fase_lenta:
                dados = conexao.recv(bytes_leitura)
                if not dados:
                    break
                total += len(dados)
                print(f"[{time.monotonic() - inicio:6.2f}s] lidos {total} bytes")
                time.sleep(pausa)

            print("Fase rápida: lendo o buffer sem pausa")
            while True:
                dados = conexao.recv(65536)
                if not dados:
                    break
                total += len(dados)

            duracao = time.monotonic() - inicio
            print(f"Fim: {total} bytes em {duracao:.2f}s")


if __name__ == "__main__":
    main()
