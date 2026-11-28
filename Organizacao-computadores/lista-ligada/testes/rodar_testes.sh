#!/bin/sh
# Compila a versão normal e a versão de teste e roda todos os cenários.
# Versão de teste: o pré-processador troca malloc/free de lista.S por
# teste_malloc/teste_free (definidas em contador_malloc.c), que contam as
# chamadas e podem simular falha do malloc (FALHAR_APOS=N).
set -e
cd "$(dirname "$0")"
riscv64-linux-gnu-gcc -static -g -o ../lista ../lista.S

# o -D vale SÓ para lista.S (se valesse para contador_malloc.c, o malloc
# real dentro de teste_malloc também seria renomeado -> recursão infinita)
riscv64-linux-gnu-gcc -c -g -Dmalloc=teste_malloc -Dfree=teste_free \
    -o lista_teste.o ../lista.S
riscv64-linux-gnu-gcc -static -g -o lista_teste lista_teste.o contador_malloc.c

for t in 0*.txt; do
  echo "################ $t ################"
  echo "Entrada: $(tr '\n' ' ' < "$t")"
  if [ "$t" = 06_falha_malloc.txt ]; then
    echo "(FALHAR_APOS=2: do 3o malloc em diante retorna NULL)"
    FALHAR_APOS=2 qemu-riscv64-static ./lista_teste < "$t"
  else
    qemu-riscv64-static ./lista_teste < "$t"
  fi
  echo
done
