#!/bin/sh
# Monta term.S e roda uma sessão no QEMU com a entrada vinda de um pipe.
# \r = Enter (como o teclado do QEMU envia), \177 = Backspace (DEL).
# Como o pipe entrega tudo de uma vez, os próximos comandos já estão no
# FIFO quando o S lê o LSR, por isso aqui o bit 0 (DR) aparece "sim".
# 'cat -v' deixa visíveis os bytes de controle (^M = \r, ^H = \b).
# Para uma sessão tecla a tecla (estilo expect), use sessao.py (python3).
set -e
cd "$(dirname "$0")"
riscv64-linux-gnu-as -march=rv32im -mabi=ilp32 ../term.S -g -o ../term.o
riscv64-linux-gnu-ld -m elf32lriscv -T ../link.ld ../term.o -o ../term.elf

printf 'H\re\rOla, UART!\rS\rx\rhelp\r\r   s   \rE\r\rE\rabcx\177d\rq\r' \
  | timeout 20 qemu-system-riscv32 -machine virt -nographic -bios none \
      -kernel ../term.elf | cat -v
