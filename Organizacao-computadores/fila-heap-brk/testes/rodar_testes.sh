#!/bin/sh
# Monta fila.S e roda todos os cenários; depois confere chamadas de sistema
# (strace) e símbolos (nm). Uso: sh testes/rodar_testes.sh
set -e
cd "$(dirname "$0")"
riscv64-linux-gnu-as -march=rv32im -mabi=ilp32 ../fila.S -g -o ../fila.o
riscv64-linux-gnu-ld -m elf32lriscv ../fila.o -o ../fila

for t in 0*.txt; do
  echo "######## $t ########"
  if [ "$t" = 05_falha_brk.txt ]; then
    # -R limita o espaço de endereços do processo emulado a 256 MB,
    # então o brk de ~2 GB pedido pela capacidade máxima tem que falhar.
    qemu-riscv32-static -R 0x10000000 ../fila < "$t" || true
  else
    qemu-riscv32-static ../fila < "$t" || true
  fi
  echo
done

echo "######## strace (só devem aparecer brk, read, write e exit) ########"
printf '2\n1\n-7\n2\n0\n' | qemu-riscv32-static -strace ../fila 2>&1 >/dev/null \
  | grep -oE '^[0-9]+ [a-z_]+' | awk '{print $2}' | sort | uniq -c

echo "######## nm: símbolos indefinidos (deve ficar vazio = nada da libc) ########"
riscv64-linux-gnu-nm -u ../fila
echo "######## nm: símbolos globais (só _start) ########"
riscv64-linux-gnu-nm -g ../fila
