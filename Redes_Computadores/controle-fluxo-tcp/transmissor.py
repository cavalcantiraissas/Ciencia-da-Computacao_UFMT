"""Transmissor TCP: envia dados o mais rápido possível, em blocos grandes.

Quando a janela anunciada pelo receptor chega a zero, o buffer de envio enche
e send() bloqueia: o programa mostra o total enviado parado nesses momentos.

Uso: python transmissor.py [host] [porta] [bloco_bytes] [total_bytes]
"""
import socket
import sys
import time


def main():
    host = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
    porta = int(sys.argv[2]) if len(sys.argv) > 2 else 5000
    bloco = int(sys.argv[3]) if len(sys.argv) > 3 else 65536
    total = int(sys.argv[4]) if len(sys.argv) > 4 else 200_000

    dados = bytes(i % 256 for i in range(bloco))

    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as cliente:
        cliente.connect((host, porta))
        print(f"Conectado a {host}:{porta}, enviando {total} bytes em blocos de {bloco}")
        inicio = time.monotonic()
        ultimo_aviso = inicio
        enviados = 0

        while enviados < total:
            n = cliente.send(dados[: min(bloco, total - enviados)])
            enviados += n
            agora = time.monotonic()
            if agora - ultimo_aviso >= 1.0:
                print(f"[{agora - inicio:6.2f}s] enviados {enviados} bytes")
                ultimo_aviso = agora

        print(f"Fim: {enviados} bytes em {time.monotonic() - inicio:.2f}s")


if __name__ == "__main__":
    main()
