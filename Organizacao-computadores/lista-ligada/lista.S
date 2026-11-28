# =============================================================================
# lista.S — Lista ligada (simplesmente encadeada) de inteiros em RISC-V (RV64)
# Organização de Computadores — UFMT — Exercício 1
#
# Compilar:  riscv64-linux-gnu-gcc -static -g -o lista lista.S
# Executar:  qemu-riscv64-static ./lista
#
# Usa funções da libc: malloc, free, printf, scanf, getchar.
#
# -----------------------------------------------------------------------------
# LAYOUT DE UM NÓ NA MEMÓRIA (equivale ao struct em C abaixo)
#
#     struct No {
#         int        valor;   // 4 bytes
#         struct No *prox;    // 8 bytes (ponteiro em RV64)
#     };
#
#   offset 0  : valor   (4 bytes, int de 32 bits)  -> acessado com sw / lw
#   offset 4  : padding (4 bytes não usados)
#   offset 8  : prox    (8 bytes, ponteiro)        -> acessado com sd / ld
#   tamanho total = 16 bytes
#
#   Por que o padding? Em RV64 um ponteiro tem 8 bytes e deve ficar em um
#   endereço múltiplo de 8 (alinhamento natural). Como 'valor' ocupa só os
#   bytes 0..3, o próximo múltiplo de 8 livre é o 8; os bytes 4..7 sobram.
#   O tamanho total (16) também é múltiplo de 8, como o C faria.
#
# -----------------------------------------------------------------------------
# REPRESENTAÇÃO DA LISTA
#   A lista é representada pela variável global 'cabeca' (um ponteiro para o
#   primeiro nó; 0 = NULL = lista vazia). As funções que podem mudar a cabeça
#   recebem o ENDEREÇO de 'cabeca' (equivalente a 'No **lista' em C), para
#   poderem escrever nela.
#
#   Posições começam em 0: a cabeça é a posição 0 e, numa lista com n nós,
#   a cauda é a posição n-1.
#     - inserir aceita posições de 0 até n  (n = inserir depois da cauda)
#     - remover aceita posições de 0 até n-1
#
# CÓDIGOS DE RETORNO das funções de inserção e remoção (em a0):
#    0 = sucesso
#   -1 = posição inválida
#   -2 = falha do malloc (sem memória)
#   -3 = lista vazia (nada a remover)
#
# CONVENÇÃO DE CHAMADA (ABI do RISC-V) seguida em todas as funções:
#   a0-a7 : argumentos; a0 (e a1) também levam o valor de retorno
#   t0-t6 : temporários; a função chamada PODE destruí-los
#   s0-s11: salvos; se a função usar, precisa guardar e restaurar
#   ra    : endereço de retorno; 'call' sobrescreve, então quem chama outra
#           função guarda ra na pilha no prólogo
#   sp    : sempre múltiplo de 16 (por isso os frames têm 16 ou 32 bytes)
# =============================================================================

# ---------------- Constantes (só nomes para números; não ocupam memória) -----
    .equ NO_VALOR,   0      # offset do campo valor
    .equ NO_PROX,    8      # offset do campo prox
    .equ NO_TAMANHO, 16     # bytes pedidos ao malloc para cada nó

    .equ OK,          0
    .equ ERRO_POS,   -1
    .equ ERRO_MEM,   -2
    .equ ERRO_VAZIA, -3

# ---------------- Dados -------------------------------------------------------
    .section .data
    .align 3                # alinha em 2^3 = 8 bytes (para o .dword)
cabeca:   .dword 0          # No *cabeca = NULL (lista começa vazia)
opcao:    .word  0          # opção lida do menu
posicao:  .word  0          # posição lida do usuário
valor:    .word  0          # valor lido do usuário / valor removido

    .section .rodata        # strings somente leitura
fmt_int:        .asciz "%d"
msg_menu:       .asciz "\n===== LISTA LIGADA =====\n1 - Inserir no inicio\n2 - Inserir no fim\n3 - Inserir na posicao\n4 - Remover da posicao\n5 - Exibir lista\n0 - Sair\nOpcao: "
msg_valor:      .asciz "Valor: "
msg_posicao:    .asciz "Posicao (0 = inicio): "
msg_ok:         .asciz "OK.\n"
msg_erro_pos:   .asciz "Erro: posicao invalida.\n"
msg_erro_mem:   .asciz "Erro: falha ao alocar memoria (malloc retornou NULL).\n"
msg_erro_vazia: .asciz "Erro: a lista esta vazia.\n"
msg_removido:   .asciz "Removido o valor %d.\n"
msg_opcao_inv:  .asciz "Opcao invalida.\n"
msg_entrada_inv:.asciz "Entrada invalida: digite um numero inteiro.\n"
msg_vazia:      .asciz "Lista: (vazia)\n"
msg_lista:      .asciz "Lista: "
fmt_elemento:   .asciz "[%d]=%d -> "
fmt_lista_fim:  .asciz "NULL   (tamanho = %d)\n"
msg_liberados:  .asciz "Saindo. %d no(s) liberado(s) com free().\n"

# ---------------- Código ------------------------------------------------------
    .section .text
    .globl main

# -----------------------------------------------------------------------------
# criar_no — aloca um nó com malloc e o inicializa
#   Parâmetros: a0 = valor (int)
#   Retorno:    a0 = endereço do novo nó, ou 0 (NULL) se o malloc falhar
#   Registradores: s0 guarda o valor durante a chamada ao malloc
#   Frame: 16 bytes -> ra em 8(sp), s0 em 0(sp)
# -----------------------------------------------------------------------------
criar_no:
    addi sp, sp, -16
    sd   ra, 8(sp)
    sd   s0, 0(sp)

    mv   s0, a0                 # s0 = valor (a0 será usado para o malloc)
    li   a0, NO_TAMANHO         # malloc(16)
    call malloc                 # a0 = ponteiro ou NULL
    beqz a0, criar_no_fim       # malloc falhou: devolve NULL como está

    sw   s0, NO_VALOR(a0)       # novo->valor = valor
    sd   zero, NO_PROX(a0)      # novo->prox  = NULL

criar_no_fim:
    ld   s0, 0(sp)
    ld   ra, 8(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# inserir_inicio — insere um nó novo antes da cabeça atual
#   Parâmetros: a0 = &cabeca (No **), a1 = valor
#   Retorno:    a0 = OK ou ERRO_MEM
#   Registradores: s0 = &cabeca (precisa sobreviver à chamada de criar_no);
#                  t0 = cabeça antiga
#   Frame: 16 bytes -> ra em 8(sp), s0 em 0(sp)
# -----------------------------------------------------------------------------
inserir_inicio:
    addi sp, sp, -16
    sd   ra, 8(sp)
    sd   s0, 0(sp)

    mv   s0, a0                 # s0 = &cabeca
    mv   a0, a1                 # argumento de criar_no = valor
    call criar_no               # a0 = novo nó ou NULL
    beqz a0, inserir_inicio_sem_mem

    ld   t0, 0(s0)              # t0 = cabeca (pode ser NULL: lista vazia)
    sd   t0, NO_PROX(a0)        # novo->prox = cabeca antiga
    sd   a0, 0(s0)              # cabeca = novo
    li   a0, OK
    j    inserir_inicio_fim

inserir_inicio_sem_mem:
    li   a0, ERRO_MEM

inserir_inicio_fim:
    ld   s0, 0(sp)
    ld   ra, 8(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# inserir_fim — insere um nó novo depois da cauda
#   Parâmetros: a0 = &cabeca (No **), a1 = valor
#   Retorno:    a0 = OK ou ERRO_MEM
#   Registradores: s0 = &cabeca; t0 = nó atual no percurso; t1 = t0->prox
#   Frame: 16 bytes -> ra em 8(sp), s0 em 0(sp)
# -----------------------------------------------------------------------------
inserir_fim:
    addi sp, sp, -16
    sd   ra, 8(sp)
    sd   s0, 0(sp)

    mv   s0, a0                 # s0 = &cabeca
    mv   a0, a1
    call criar_no               # a0 = novo nó ou NULL
    beqz a0, inserir_fim_sem_mem

    ld   t0, 0(s0)              # t0 = cabeca
    beqz t0, inserir_fim_vazia  # lista vazia: o novo nó vira a cabeça

inserir_fim_loop:               # anda até o nó cujo prox é NULL (a cauda)
    ld   t1, NO_PROX(t0)        # t1 = atual->prox
    beqz t1, inserir_fim_achou
    mv   t0, t1                 # atual = atual->prox
    j    inserir_fim_loop

inserir_fim_achou:
    sd   a0, NO_PROX(t0)        # cauda->prox = novo
    li   a0, OK
    j    inserir_fim_fim

inserir_fim_vazia:
    sd   a0, 0(s0)              # cabeca = novo
    li   a0, OK
    j    inserir_fim_fim

inserir_fim_sem_mem:
    li   a0, ERRO_MEM

inserir_fim_fim:
    ld   s0, 0(sp)
    ld   ra, 8(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# inserir_pos — insere um nó novo para que ele fique na posição 'pos'
#   Parâmetros: a0 = &cabeca (No **), a1 = pos, a2 = valor
#   Retorno:    a0 = OK, ERRO_POS ou ERRO_MEM
#   Casos:  pos < 0        -> ERRO_POS
#           pos == 0       -> mesmo que inserir_inicio
#           1 <= pos <= n  -> anda até o nó da posição pos-1 ("anterior")
#                             e liga o novo depois dele (pos == n cai na cauda)
#           pos > n        -> ERRO_POS
#   A posição é validada ANTES do malloc, assim um erro não aloca nada.
#   Registradores: t0 = nó atual no percurso; t1 = passos que faltam;
#                  s0 = nó anterior (precisa sobreviver à chamada de criar_no)
#   Frame: 16 bytes -> ra em 8(sp), s0 em 0(sp)
# -----------------------------------------------------------------------------
inserir_pos:
    addi sp, sp, -16
    sd   ra, 8(sp)
    sd   s0, 0(sp)

    bltz a1, inserir_pos_erro_pos   # posição negativa
    bnez a1, inserir_pos_meio

    # pos == 0: reaproveita inserir_inicio(a0 = &cabeca, a1 = valor)
    mv   a1, a2
    call inserir_inicio             # a0 já tem o código de retorno
    j    inserir_pos_fim

inserir_pos_meio:
    ld   t0, 0(a0)                  # t0 = cabeca (posição 0)
    beqz t0, inserir_pos_erro_pos   # lista vazia e pos > 0
    addi t1, a1, -1                 # t1 = pos-1 passos até o anterior

inserir_pos_loop:
    beqz t1, inserir_pos_achou      # chegou no nó da posição pos-1
    ld   t0, NO_PROX(t0)            # avança um nó
    beqz t0, inserir_pos_erro_pos   # acabou a lista antes: pos > n
    addi t1, t1, -1
    j    inserir_pos_loop

inserir_pos_achou:
    mv   s0, t0                     # s0 = anterior (t0 seria perdido no call)
    mv   a0, a2
    call criar_no                   # a0 = novo nó ou NULL
    beqz a0, inserir_pos_sem_mem

    ld   t0, NO_PROX(s0)            # t0 = anterior->prox
    sd   t0, NO_PROX(a0)            # novo->prox = anterior->prox
    sd   a0, NO_PROX(s0)            # anterior->prox = novo
    li   a0, OK
    j    inserir_pos_fim

inserir_pos_erro_pos:
    li   a0, ERRO_POS
    j    inserir_pos_fim

inserir_pos_sem_mem:
    li   a0, ERRO_MEM

inserir_pos_fim:
    ld   s0, 0(sp)
    ld   ra, 8(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# remover_pos — remove o nó da posição 'pos' e libera sua memória com free
#   Parâmetros: a0 = &cabeca (No **), a1 = pos,
#               a2 = endereço (int *) onde gravar o valor removido
#   Retorno:    a0 = OK, ERRO_VAZIA ou ERRO_POS
#   Casos:  lista vazia       -> ERRO_VAZIA
#           pos < 0 ou pos>=n -> ERRO_POS
#           pos == 0          -> remove a cabeça (cabeca = cabeca->prox);
#                                se era o único nó, a cabeça vira NULL
#           pos >= 1          -> anterior->prox = alvo->prox
#                                (se o alvo era a cauda, anterior vira a cauda)
#   Registradores: t0 = nó atual / anterior; t1 = contador ou temporário;
#                  s0 = nó a remover ("alvo")
#   Frame: 16 bytes -> ra em 8(sp), s0 em 0(sp)
# -----------------------------------------------------------------------------
remover_pos:
    addi sp, sp, -16
    sd   ra, 8(sp)
    sd   s0, 0(sp)

    ld   t0, 0(a0)                  # t0 = cabeca
    beqz t0, remover_pos_vazia
    bltz a1, remover_pos_erro_pos
    bnez a1, remover_pos_meio

    # pos == 0: remove a cabeça
    mv   s0, t0                     # alvo = cabeca
    ld   t1, NO_PROX(s0)            # t1 = cabeca->prox
    sd   t1, 0(a0)                  # cabeca = cabeca->prox
    j    remover_pos_liberar

remover_pos_meio:
    addi t1, a1, -1                 # t1 = pos-1 passos até o anterior

remover_pos_loop:
    beqz t1, remover_pos_achou
    ld   t0, NO_PROX(t0)
    beqz t0, remover_pos_erro_pos   # lista acabou antes
    addi t1, t1, -1
    j    remover_pos_loop

remover_pos_achou:                  # t0 = anterior (posição pos-1)
    ld   s0, NO_PROX(t0)            # alvo = anterior->prox
    beqz s0, remover_pos_erro_pos   # não existe nó na posição pos (pos == n)
    ld   t1, NO_PROX(s0)            # t1 = alvo->prox
    sd   t1, NO_PROX(t0)            # anterior->prox = alvo->prox

remover_pos_liberar:
    lw   t1, NO_VALOR(s0)
    sw   t1, 0(a2)                  # *valor_removido = alvo->valor
    mv   a0, s0
    call free                       # free(alvo)
    li   a0, OK
    j    remover_pos_fim

remover_pos_vazia:
    li   a0, ERRO_VAZIA
    j    remover_pos_fim

remover_pos_erro_pos:
    li   a0, ERRO_POS

remover_pos_fim:
    ld   s0, 0(sp)
    ld   ra, 8(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# exibir — imprime a lista no formato  [0]=10 -> [1]=20 -> NULL (tamanho = 2)
#   Parâmetros: a0 = cabeca (No *; só lê, por isso não precisa de No **)
#   Retorno:    nenhum
#   Registradores: s0 = nó atual; s1 = índice (no fim, é o tamanho)
#   Frame: 32 bytes -> ra em 24(sp), s0 em 16(sp), s1 em 8(sp), 0(sp) livre
#          (3 registradores = 24 bytes, arredondado para 32, múltiplo de 16)
# -----------------------------------------------------------------------------
exibir:
    addi sp, sp, -32
    sd   ra, 24(sp)
    sd   s0, 16(sp)
    sd   s1, 8(sp)

    mv   s0, a0                     # atual = cabeca
    li   s1, 0                      # índice = 0
    bnez s0, exibir_nao_vazia

    la   a0, msg_vazia
    call printf
    j    exibir_fim

exibir_nao_vazia:
    la   a0, msg_lista
    call printf

exibir_loop:
    beqz s0, exibir_rodape
    la   a0, fmt_elemento           # printf("[%d]=%d -> ", indice, valor)
    mv   a1, s1
    lw   a2, NO_VALOR(s0)
    call printf
    ld   s0, NO_PROX(s0)            # atual = atual->prox
    addi s1, s1, 1                  # índice++
    j    exibir_loop

exibir_rodape:
    la   a0, fmt_lista_fim          # printf("NULL (tamanho = %d)\n", s1)
    mv   a1, s1
    call printf

exibir_fim:
    ld   s1, 8(sp)
    ld   s0, 16(sp)
    ld   ra, 24(sp)
    addi sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# liberar_lista — libera todos os nós com free e deixa a cabeça em NULL
#   Parâmetros: a0 = &cabeca (No **)
#   Retorno:    a0 = quantidade de nós liberados
#   Registradores: s0 = nó atual; s1 = &cabeca; s2 = contador
#   Importante: o 'prox' é lido ANTES do free; depois do free o nó não
#               pode mais ser acessado.
#   Frame: 32 bytes -> ra 24(sp), s0 16(sp), s1 8(sp), s2 0(sp)
# -----------------------------------------------------------------------------
liberar_lista:
    addi sp, sp, -32
    sd   ra, 24(sp)
    sd   s0, 16(sp)
    sd   s1, 8(sp)
    sd   s2, 0(sp)

    mv   s1, a0                     # s1 = &cabeca
    ld   s0, 0(s1)                  # atual = cabeca
    li   s2, 0                      # contador = 0

liberar_lista_loop:
    beqz s0, liberar_lista_fim
    mv   a0, s0                     # argumento do free = atual
    ld   s0, NO_PROX(s0)            # atual = atual->prox (antes do free!)
    call free
    addi s2, s2, 1
    j    liberar_lista_loop

liberar_lista_fim:
    sd   zero, 0(s1)                # cabeca = NULL
    mv   a0, s2                     # retorna o contador

    ld   s2, 0(sp)
    ld   s1, 8(sp)
    ld   s0, 16(sp)
    ld   ra, 24(sp)
    addi sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# ler_inteiro — mostra uma mensagem e lê um inteiro com scanf("%d")
#   Parâmetros: a0 = mensagem a mostrar, a1 = endereço (int *) de destino
#   Retorno:    a0 =  1 -> leu um número
#               a0 =  0 -> o usuário digitou algo que não é número; o resto
#                          da linha é descartado com getchar (senão o scanf
#                          tentaria ler o mesmo texto para sempre)
#               a0 = -1 -> fim da entrada (EOF, ex.: Ctrl+D)
#   Registradores: s0 = destino e depois o retorno; t0 = constantes
#   Frame: 16 bytes -> ra em 8(sp), s0 em 0(sp)
# -----------------------------------------------------------------------------
ler_inteiro:
    addi sp, sp, -16
    sd   ra, 8(sp)
    sd   s0, 0(sp)

    mv   s0, a1                     # s0 = destino (a1 seria perdido no printf)
    call printf                     # a0 já é a mensagem

    la   a0, fmt_int                # scanf("%d", destino)
    mv   a1, s0
    call scanf
    mv   s0, a0                     # s0 = retorno do scanf (1, 0 ou -1)

    li   t0, 1
    beq  s0, t0, ler_inteiro_fim    # leu um número
    bltz s0, ler_inteiro_fim        # EOF

ler_inteiro_descarta:               # retorno 0: joga fora até o '\n'
    call getchar
    bltz a0, ler_inteiro_eof        # EOF no meio da linha
    li   t0, 10                     # 10 = código ASCII de '\n'
    bne  a0, t0, ler_inteiro_descarta
    j    ler_inteiro_fim            # s0 continua 0

ler_inteiro_eof:
    li   s0, -1

ler_inteiro_fim:
    mv   a0, s0
    ld   s0, 0(sp)
    ld   ra, 8(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# informar_resultado — imprime a mensagem correspondente a um código
#   Parâmetros: a0 = código (OK, ERRO_POS, ERRO_MEM ou ERRO_VAZIA)
#   Retorno:    nenhum
#   Registradores: t0 = código comparado; t1 = mensagem escolhida
#   Frame: 16 bytes -> ra em 8(sp), 0(sp) livre
# -----------------------------------------------------------------------------
informar_resultado:
    addi sp, sp, -16
    sd   ra, 8(sp)

    la   t1, msg_ok
    beqz a0, informar_resultado_imprime
    la   t1, msg_erro_pos
    li   t0, ERRO_POS
    beq  a0, t0, informar_resultado_imprime
    la   t1, msg_erro_mem
    li   t0, ERRO_MEM
    beq  a0, t0, informar_resultado_imprime
    la   t1, msg_erro_vazia         # único código restante: ERRO_VAZIA

informar_resultado_imprime:
    mv   a0, t1
    call printf

    ld   ra, 8(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# main — menu interativo
#   Lê a opção, lê os dados necessários e chama a função da operação.
#   Em "0 - Sair" ou no fim da entrada (EOF), libera a lista e retorna 0.
#   Registradores: t0 = opção lida; t1 = constante de comparação
#   Frame: 16 bytes -> ra em 8(sp), 0(sp) livre
# -----------------------------------------------------------------------------
main:
    addi sp, sp, -16
    sd   ra, 8(sp)

menu:
    la   a0, msg_menu
    la   a1, opcao
    call ler_inteiro
    bltz a0, sair                   # EOF
    beqz a0, entrada_invalida

    la   t0, opcao
    lw   t0, 0(t0)                  # t0 = opção
    beqz t0, sair
    li   t1, 1
    beq  t0, t1, op_inserir_inicio
    li   t1, 2
    beq  t0, t1, op_inserir_fim
    li   t1, 3
    beq  t0, t1, op_inserir_pos
    li   t1, 4
    beq  t0, t1, op_remover_pos
    li   t1, 5
    beq  t0, t1, op_exibir

    la   a0, msg_opcao_inv          # nenhuma das opções
    call printf
    j    menu

entrada_invalida:
    la   a0, msg_entrada_inv
    call printf
    j    menu

# ---- 1: inserir no início ----
op_inserir_inicio:
    la   a0, msg_valor
    la   a1, valor
    call ler_inteiro
    bltz a0, sair
    beqz a0, entrada_invalida

    la   a0, cabeca                 # inserir_inicio(&cabeca, valor)
    la   t0, valor
    lw   a1, 0(t0)
    call inserir_inicio
    call informar_resultado         # a0 = código devolvido
    j    menu

# ---- 2: inserir no fim ----
op_inserir_fim:
    la   a0, msg_valor
    la   a1, valor
    call ler_inteiro
    bltz a0, sair
    beqz a0, entrada_invalida

    la   a0, cabeca                 # inserir_fim(&cabeca, valor)
    la   t0, valor
    lw   a1, 0(t0)
    call inserir_fim
    call informar_resultado
    j    menu

# ---- 3: inserir na posição ----
op_inserir_pos:
    la   a0, msg_posicao
    la   a1, posicao
    call ler_inteiro
    bltz a0, sair
    beqz a0, entrada_invalida

    la   a0, msg_valor
    la   a1, valor
    call ler_inteiro
    bltz a0, sair
    beqz a0, entrada_invalida

    la   a0, cabeca                 # inserir_pos(&cabeca, posicao, valor)
    la   t0, posicao
    lw   a1, 0(t0)
    la   t0, valor
    lw   a2, 0(t0)
    call inserir_pos
    call informar_resultado
    j    menu

# ---- 4: remover da posição ----
op_remover_pos:
    la   a0, msg_posicao
    la   a1, posicao
    call ler_inteiro
    bltz a0, sair
    beqz a0, entrada_invalida

    la   a0, cabeca                 # remover_pos(&cabeca, posicao, &valor)
    la   t0, posicao
    lw   a1, 0(t0)
    la   a2, valor
    call remover_pos
    bnez a0, op_remover_erro

    la   a0, msg_removido           # printf("Removido o valor %d.\n", valor)
    la   t0, valor
    lw   a1, 0(t0)
    call printf
    j    menu

op_remover_erro:
    call informar_resultado         # a0 = código de erro
    j    menu

# ---- 5: exibir ----
op_exibir:
    la   t0, cabeca
    ld   a0, 0(t0)                  # exibir(cabeca)
    call exibir
    j    menu

# ---- 0 (ou EOF): sair ----
sair:
    la   a0, cabeca
    call liberar_lista              # a0 = nós liberados
    mv   a1, a0
    la   a0, msg_liberados
    call printf

    li   a0, 0                      # return 0
    ld   ra, 8(sp)
    addi sp, sp, 16
    ret
