# =============================================================================
# fila.S — Fila de inteiros no heap (buffer circular) em RISC-V RV32, SEM libc
# Organização de Computadores — UFMT — Exercício 2
#
# Montar e rodar:
#   riscv64-linux-gnu-as -march=rv32im -mabi=ilp32 fila.S -g -o fila.o
#   riscv64-linux-gnu-ld -m elf32lriscv fila.o -o fila
#   qemu-riscv32-static ./fila
#
# Só usa chamadas de sistema do Linux (instrução ecall):
#   número da chamada em a7, argumentos em a0..a5, retorno em a0.
#   O kernel preserva todos os outros registradores (só a0 muda).
#     read  (63): read(fd, buffer, quantidade)  -> bytes lidos, 0 = EOF
#     write (64): write(fd, buffer, quantidade) -> bytes escritos
#     exit  (93): exit(codigo)                  -> não retorna
#     brk  (214): brk(endereco)                 -> novo program break
#
# -----------------------------------------------------------------------------
# HEAP E PROGRAM BREAK
#   O espaço de endereços de um processo tem, de baixo para cima: o código
#   (.text), os dados (.data/.bss), o HEAP e, lá no alto, a PILHA (que
#   cresce para baixo). O heap é a região de memória dinâmica: o programa
#   pede mais espaço enquanto executa.
#   O "program break" é o endereço do FIM do heap (o primeiro byte depois
#   dele não pertence ao processo). Ele começa logo depois do .bss.
#   A chamada brk(endereco) move o break: aumentar o break = alocar memória.
#     - brk(0) não muda nada e só devolve o break atual;
#     - brk(novo) tenta mover o break para 'novo' e devolve o break
#       resultante. Se falhar, o kernel devolve o break ANTIGO (menor que o
#       pedido) — é assim que detectamos a falha.
#   (O malloc da libc é construído em cima de brk/mmap; aqui fazemos à mão.)
#
# -----------------------------------------------------------------------------
# ESTRUTURA DA FILA: buffer circular com cabeçalho, tudo num bloco do heap
#
#   endereço base (alinhado em 4 bytes)
#   +0  capacidade  (4 bytes)  quantos inteiros cabem
#   +4  quantidade  (4 bytes)  quantos inteiros há agora
#   +8  inicio      (4 bytes)  índice do primeiro elemento (o próximo a sair)
#   +12 fim         (4 bytes)  índice da posição livre onde entra o próximo
#   +16 dados[0], dados[1], ..., dados[capacidade-1]   (4 bytes cada)
#   tamanho total = 16 + 4 * capacidade bytes
#
#   Por que buffer circular? Enfileirar escreve em dados[fim] e avança 'fim';
#   desenfileirar lê dados[inicio] e avança 'inicio'. Quando um índice chega
#   ao fim do vetor, ele volta para 0 e reaproveita as posições já liberadas.
#   Assim as duas operações custam O(1), sem deslocar elementos, e a memória
#   é pedida ao brk uma única vez (o brk só cresce/encolhe no topo do heap,
#   então não daria para "devolver" um nó do meio como o free faz).
#   O campo 'quantidade' separa os casos "vazia" (0) e "cheia" (= capacidade),
#   que nos dois casos têm inicio == fim.
#
#   A capacidade é escolhida pelo usuário no início, entre 1 e CAP_MAX.
#   CAP_MAX garante que 16 + 4*capacidade cabe em 32 bits sem overflow.
#
# CONVENÇÃO DE CHAMADA (ABI ilp32 do RISC-V):
#   a0-a7 argumentos; a0 (e a1) retorno; t0-t6 temporários (não preservados);
#   s0-s11 preservados por quem é chamado; ra = endereço de retorno.
#   Registradores têm 4 bytes (RV32): salvos com sw / restaurados com lw.
#   Funções FOLHA (não chamam ninguém; ecall não é chamada de função) não
#   precisam salvar ra. Funções NÃO FOLHA têm prólogo/epílogo na pilha, com
#   frame múltiplo de 16 bytes (sp deve ficar alinhado em 16).
#
# .option norelax: sem a libc ninguém inicializa o registrador gp. Com
# "relaxation", o ligador poderia trocar 'la' por um acesso relativo ao gp,
# gerando endereços errados. norelax mantém 'la' como auipc + addi.
# =============================================================================
    .option norelax

# ---------------- Constantes --------------------------------------------------
    .equ SYS_READ,   63
    .equ SYS_WRITE,  64
    .equ SYS_EXIT,   93
    .equ SYS_BRK,    214
    .equ STDIN,      0
    .equ STDOUT,     1

    .equ F_CAP,      0      # offsets do cabeçalho da fila
    .equ F_QTD,      4
    .equ F_INI,      8
    .equ F_FIM,      12
    .equ F_DADOS,    16     # início do vetor de dados
    .equ CAB_TAM,    16     # tamanho do cabeçalho

    .equ CAP_MAX,    500000000  # 16 + 4*500000000 = 2000000016 < 2^31
    .equ TAM_LINHA,  64         # tamanho do buffer de leitura de linha

    # status devolvido por ler_inteiro em a1
    .equ LEU_OK,        1
    .equ LEU_INVALIDO,  0
    .equ LEU_VAZIO,     2
    .equ LEU_EOF,      -1

# ---------------- Dados -------------------------------------------------------
    .section .rodata
msg_titulo:     .asciz "===== FILA CIRCULAR NO HEAP (brk, sem libc) =====\n"
msg_cap:        .asciz "Capacidade da fila (1 a 500000000): "
msg_cap_inv:    .asciz "Capacidade invalida.\n"
msg_brk_falhou: .asciz "Erro: brk falhou, memoria insuficiente. Tente uma capacidade menor.\n"
msg_criada1:    .asciz "Fila criada: capacidade "
msg_criada2:    .asciz ", "
msg_criada3:    .asciz " bytes alocados no heap com brk.\n"
msg_menu:       .asciz "\n1-Enfileirar 2-Desenfileirar 3-Exibir 4-Tamanho 5-Vazia/cheia? 0-Sair\nOpcao: "
msg_valor:      .asciz "Valor: "
msg_enfileirado:.asciz "Enfileirado: "
msg_desenf:     .asciz "Desenfileirado: "
msg_cheia_erro: .asciz "Erro: fila cheia, nao foi possivel enfileirar.\n"
msg_vazia_erro: .asciz "Erro: fila vazia, nada para desenfileirar.\n"
msg_fila:       .asciz "Fila (inicio -> fim): "
msg_fila_vazia: .asciz "Fila: (vazia)"
msg_ini_idx:    .asciz "  [inicio="
msg_fim_idx:    .asciz ", fim="
msg_fecha:      .asciz "]\n"
msg_tamanho1:   .asciz "Tamanho: "
msg_tamanho2:   .asciz " de "
msg_esta_vazia: .asciz "A fila esta vazia.\n"
msg_esta_cheia: .asciz "A fila esta cheia.\n"
msg_nem_nem:    .asciz "A fila nao esta vazia nem cheia.\n"
msg_opcao_inv:  .asciz "Opcao invalida.\n"
msg_entr_inv:   .asciz "Entrada invalida: digite um numero inteiro (ex.: 42 ou -7).\n"
msg_entr_vazia: .asciz "Entrada vazia: digite um numero.\n"
msg_saindo:     .asciz "Saindo. Memoria do heap devolvida com brk.\n"
msg_espaco:     .asciz " "
msg_nl:         .asciz "\n"

    .section .bss
    .align 2
linha:  .space TAM_LINHA        # buffer da última linha lida

# ---------------- Código ------------------------------------------------------
    .section .text
    .globl _start

# -----------------------------------------------------------------------------
# print_str — escreve uma string terminada em '\0' na saída padrão
#   Parâmetros: a0 = endereço da string
#   Retorno:    nenhum
#   Folha (só usa ecall). Registradores: t0 = início, t1 = ponteiro, t2 = byte
# -----------------------------------------------------------------------------
print_str:
    mv   t0, a0                 # t0 = início da string
    mv   t1, a0                 # t1 = percorre até achar o '\0'
print_str_conta:
    lbu  t2, 0(t1)
    beqz t2, print_str_escreve
    addi t1, t1, 1
    j    print_str_conta
print_str_escreve:
    li   a0, STDOUT             # write(1, string, tamanho)
    mv   a1, t0
    sub  a2, t1, t0             # tamanho = fim - início
    li   a7, SYS_WRITE
    ecall
    ret

# -----------------------------------------------------------------------------
# itoa — converte um inteiro (com sinal) em texto decimal
#   Parâmetros: a0 = valor, a1 = buffer de pelo menos 12 bytes
#               ("-2147483648" tem 11 caracteres + '\0')
#   Retorno:    a0 = endereço do primeiro caractere (dentro do buffer)
#   Folha. Registradores: t0 = posição de escrita (de trás para frente),
#     t1 = magnitude, t2 = 10, t3 = 1 se negativo, t4 = dígito
#   Os dígitos saem do menos para o mais significativo (resto da divisão
#   por 10), por isso são escritos do fim do buffer para o começo.
# -----------------------------------------------------------------------------
itoa:
    addi t0, a1, 11             # t0 aponta para o último byte do buffer
    sb   zero, 0(t0)            # terminador '\0'
    mv   t1, a0
    li   t3, 0
    bgez a0, itoa_converte
    li   t3, 1                  # é negativo
    sub  t1, zero, a0           # magnitude = -valor. Tratada como SEM sinal
                                # (divu/remu), funciona até para -2147483648
itoa_converte:
    li   t2, 10
itoa_loop:                      # do { ... } while (t1 != 0): 0 vira "0"
    remu t4, t1, t2             # dígito = magnitude % 10
    divu t1, t1, t2             # magnitude = magnitude / 10
    addi t4, t4, 48             # 48 = código ASCII de '0'
    addi t0, t0, -1
    sb   t4, 0(t0)
    bnez t1, itoa_loop

    beqz t3, itoa_fim
    li   t4, 45                 # 45 = código ASCII de '-'
    addi t0, t0, -1
    sb   t4, 0(t0)
itoa_fim:
    mv   a0, t0
    ret

# -----------------------------------------------------------------------------
# print_int — escreve um inteiro na saída padrão
#   Parâmetros: a0 = valor
#   Retorno:    nenhum
#   Não folha. Frame de 16 bytes: buffer de 12 bytes em 0..11(sp) para o
#   itoa e ra em 12(sp).
# -----------------------------------------------------------------------------
print_int:
    addi sp, sp, -16
    sw   ra, 12(sp)

    mv   a1, sp                 # buffer = área 0..11 do frame
    call itoa                   # a0 = início do texto
    call print_str

    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# atoi — converte texto decimal em inteiro, aceitando sinal
#   Formato aceito: espaços, um '-' ou '+' opcional, um ou mais dígitos,
#   espaços. Qualquer outra coisa, ou valor fora de 32 bits, é inválido.
#   Parâmetros: a0 = string terminada em '\0'
#   Retorno:    a0 = valor; a1 = 1 se válido, 0 se inválido
#   Folha. Registradores: t0 = ponteiro, t1 = caractere/dígito,
#     t2 = constantes, t3 = 1 se negativo, t4 = magnitude, t5 = nº de dígitos
# -----------------------------------------------------------------------------
atoi:
    mv   t0, a0
atoi_espacos:                   # pula espaços iniciais
    lbu  t1, 0(t0)
    li   t2, 32                 # 32 = ' '
    bne  t1, t2, atoi_sinal
    addi t0, t0, 1
    j    atoi_espacos

atoi_sinal:
    li   t3, 0
    li   t2, 45                 # '-'
    bne  t1, t2, atoi_mais
    li   t3, 1
    addi t0, t0, 1
    j    atoi_digitos
atoi_mais:
    li   t2, 43                 # '+'
    bne  t1, t2, atoi_digitos
    addi t0, t0, 1

atoi_digitos:
    li   t4, 0                  # magnitude = 0
    li   t5, 0                  # dígitos lidos = 0
atoi_loop:
    lbu  t1, 0(t0)
    li   t2, 48                 # '0'
    blt  t1, t2, atoi_fim_digitos
    li   t2, 57                 # '9'
    bgt  t1, t2, atoi_fim_digitos
    addi t1, t1, -48            # caractere -> valor do dígito

    # magnitude = magnitude * 10 + dígito, verificando overflow.
    # Se magnitude > 214748364, magnitude*10 já passa do limite de 32 bits.
    li   t2, 214748364
    bgtu t4, t2, atoi_invalido
    li   t2, 10
    mul  t4, t4, t2
    add  t4, t4, t1
    # limite: 2147483647 para positivo, 2147483648 para negativo
    li   t2, 2147483647
    add  t2, t2, t3             # + 1 se for negativo
    bgtu t4, t2, atoi_invalido  # comparação sem sinal

    addi t5, t5, 1
    addi t0, t0, 1
    j    atoi_loop

atoi_fim_digitos:
    beqz t5, atoi_invalido      # nenhum dígito (ex.: "", "-", "abc")
atoi_espacos_fim:               # só espaços podem vir depois dos dígitos
    lbu  t1, 0(t0)
    beqz t1, atoi_ok
    li   t2, 32
    bne  t1, t2, atoi_invalido  # ex.: "12abc"
    addi t0, t0, 1
    j    atoi_espacos_fim

atoi_ok:
    mv   a0, t4
    beqz t3, atoi_ok_ret
    sub  a0, zero, t4           # aplica o sinal negativo
atoi_ok_ret:
    li   a1, 1
    ret

atoi_invalido:
    li   a0, 0
    li   a1, 0
    ret

# -----------------------------------------------------------------------------
# ler_linha — lê uma linha da entrada padrão, byte a byte, com read
#   Lê até '\n' (que não é guardado) e coloca '\0' no final. '\r' é ignorado.
#   Ler 1 byte por vez funciona igual para teclado e para pipe/arquivo e
#   nunca consome caracteres da linha seguinte.
#   Parâmetros: a0 = buffer, a1 = tamanho do buffer
#   Retorno:    a0 = nº de caracteres da linha (>= 0)
#               a0 = -1 se chegou ao fim da entrada (EOF) sem ler nada
#               a0 = -2 se a linha não coube no buffer (o resto é descartado)
#   Folha. Registradores: t0 = buffer, t1 = máximo de caracteres,
#     t2 = caracteres guardados, t3 = 1 se estourou, t4 = byte, t5 = temp.
#   Os t's sobrevivem ao ecall porque o kernel só altera a0.
# -----------------------------------------------------------------------------
ler_linha:
    mv   t0, a0
    addi t1, a1, -1             # 1 byte reservado para o '\0'
    li   t2, 0
    li   t3, 0

ler_linha_loop:
    li   a0, STDIN              # read(0, &buffer[n], 1)
    add  a1, t0, t2             # se estourou, n não avança: o byte extra
    li   a2, 1                  # cai em buffer[max] (vaga do '\0') e é
    li   a7, SYS_READ           # sobrescrito (descartado)
    ecall
    blez a0, ler_linha_eof      # 0 = EOF; negativo = erro (tratado igual)

    add  t5, t0, t2
    lbu  t4, 0(t5)              # t4 = byte lido
    li   t5, 10                 # '\n'
    beq  t4, t5, ler_linha_fim
    li   t5, 13                 # '\r' (ignorado)
    beq  t4, t5, ler_linha_loop
    bge  t2, t1, ler_linha_estourou
    addi t2, t2, 1              # guarda o byte (já está no buffer)
    j    ler_linha_loop

ler_linha_estourou:
    li   t3, 1
    j    ler_linha_loop

ler_linha_eof:
    beqz t3, ler_linha_eof2
    j    ler_linha_fim          # estourou: devolve -2 em ler_linha_fim
ler_linha_eof2:
    bnez t2, ler_linha_fim      # última linha sem '\n': devolve o que leu
    add  t5, t0, t2
    sb   zero, 0(t5)
    li   a0, -1
    ret

ler_linha_fim:
    add  t5, t0, t2
    sb   zero, 0(t5)            # termina a string
    mv   a0, t2
    beqz t3, ler_linha_ret
    li   a0, -2
ler_linha_ret:
    ret

# -----------------------------------------------------------------------------
# ler_inteiro — mostra uma mensagem, lê uma linha e converte para inteiro
#   Parâmetros: a0 = mensagem
#   Retorno:    a0 = valor lido (válido só se a1 == LEU_OK)
#               a1 = LEU_OK (1), LEU_INVALIDO (0), LEU_VAZIO (2) ou LEU_EOF (-1)
#   Não folha. Frame de 16 bytes: ra em 12(sp)
# -----------------------------------------------------------------------------
ler_inteiro:
    addi sp, sp, -16
    sw   ra, 12(sp)

    call print_str              # mostra a mensagem
    la   a0, linha
    li   a1, TAM_LINHA
    call ler_linha              # a0 = tamanho, -1 (EOF) ou -2 (longa)

    li   t0, -1
    beq  a0, t0, ler_inteiro_eof
    bltz a0, ler_inteiro_invalido   # -2: linha longa demais
    beqz a0, ler_inteiro_vazio

    la   a0, linha
    call atoi                   # a0 = valor, a1 = 1 (válido) ou 0 (inválido)
    j    ler_inteiro_fim

ler_inteiro_eof:
    li   a1, LEU_EOF
    j    ler_inteiro_fim
ler_inteiro_invalido:
    li   a1, LEU_INVALIDO
    j    ler_inteiro_fim
ler_inteiro_vazio:
    li   a1, LEU_VAZIO

ler_inteiro_fim:
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# fila_criar — aloca a fila no heap com brk e inicializa o cabeçalho
#   Parâmetros: a0 = capacidade (1..CAP_MAX)
#   Retorno:    a0 = endereço da fila, ou 0 se o brk falhar
#   Folha. Registradores: t0 = capacidade, t1 = base da fila,
#     t2 = tamanho em bytes, t3 = novo break desejado
# -----------------------------------------------------------------------------
fila_criar:
    mv   t0, a0

    li   a0, 0                  # brk(0): só consulta o break atual
    li   a7, SYS_BRK
    ecall                       # a0 = break atual = início da área livre

    addi t1, a0, 3              # arredonda para cima até múltiplo de 4,
    andi t1, t1, -4             # para os 'sw'/'lw' ficarem alinhados

    slli t2, t0, 2              # tamanho = capacidade * 4 ...
    addi t2, t2, CAB_TAM        #           ... + 16 do cabeçalho
    add  t3, t1, t2             # novo break = base + tamanho
    bltu t3, t1, fila_criar_falha   # a soma passou de 2^32 (deu a volta)

    mv   a0, t3                 # brk(novo break)
    li   a7, SYS_BRK
    ecall                       # a0 = break resultante
    bltu a0, t3, fila_criar_falha   # ficou abaixo do pedido: falhou

    sw   t0, F_CAP(t1)          # capacidade = parâmetro
    sw   zero, F_QTD(t1)        # quantidade = 0
    sw   zero, F_INI(t1)        # inicio = 0
    sw   zero, F_FIM(t1)        # fim = 0
    mv   a0, t1
    ret

fila_criar_falha:
    li   a0, 0
    ret

# -----------------------------------------------------------------------------
# fila_liberar — devolve a memória da fila ao sistema
#   Move o break de volta para o início da fila com brk(fila).
#   Parâmetros: a0 = endereço da fila
#   Retorno:    nenhum.  Folha.
# -----------------------------------------------------------------------------
fila_liberar:
    li   a7, SYS_BRK            # brk(fila): a0 já é o endereço
    ecall
    ret

# -----------------------------------------------------------------------------
# fila_enfileirar — coloca um valor no fim da fila
#   Parâmetros: a0 = fila, a1 = valor
#   Retorno:    a0 = 0 se conseguiu, -1 se a fila estava cheia
#   Folha. Registradores: t0 = quantidade, t1 = capacidade, t2 = fim,
#     t3 = endereço de dados[fim]
# -----------------------------------------------------------------------------
fila_enfileirar:
    lw   t0, F_QTD(a0)
    lw   t1, F_CAP(a0)
    beq  t0, t1, fila_enfileirar_cheia

    lw   t2, F_FIM(a0)
    slli t3, t2, 2              # deslocamento = fim * 4
    add  t3, t3, a0
    sw   a1, F_DADOS(t3)        # dados[fim] = valor

    addi t2, t2, 1              # fim = fim + 1
    bne  t2, t1, fila_enfileirar_sem_volta
    li   t2, 0                  # passou do último: volta para 0 (circular)
fila_enfileirar_sem_volta:
    sw   t2, F_FIM(a0)
    addi t0, t0, 1
    sw   t0, F_QTD(a0)          # quantidade++
    li   a0, 0
    ret

fila_enfileirar_cheia:
    li   a0, -1
    ret

# -----------------------------------------------------------------------------
# fila_desenfileirar — retira o valor do início da fila
#   Parâmetros: a0 = fila
#   Retorno:    a0 = 0 se conseguiu, -1 se a fila estava vazia
#               a1 = valor retirado (quando a0 = 0)
#   Folha. Registradores: t0 = quantidade, t1 = capacidade, t2 = inicio,
#     t3 = endereço de dados[inicio]
# -----------------------------------------------------------------------------
fila_desenfileirar:
    lw   t0, F_QTD(a0)
    beqz t0, fila_desenfileirar_vazia

    lw   t2, F_INI(a0)
    slli t3, t2, 2
    add  t3, t3, a0
    lw   a1, F_DADOS(t3)        # valor = dados[inicio]

    lw   t1, F_CAP(a0)
    addi t2, t2, 1              # inicio = inicio + 1
    bne  t2, t1, fila_desenfileirar_sem_volta
    li   t2, 0                  # volta para 0 (circular)
fila_desenfileirar_sem_volta:
    sw   t2, F_INI(a0)
    addi t0, t0, -1
    sw   t0, F_QTD(a0)          # quantidade--
    li   a0, 0
    ret

fila_desenfileirar_vazia:
    li   a0, -1
    li   a1, 0
    ret

# -----------------------------------------------------------------------------
# fila_tamanho / fila_vazia / fila_cheia — consultas (folhas)
#   Parâmetros: a0 = fila
#   Retorno:    fila_tamanho: a0 = quantidade
#               fila_vazia:   a0 = 1 se quantidade == 0, senão 0
#               fila_cheia:   a0 = 1 se quantidade == capacidade, senão 0
# -----------------------------------------------------------------------------
fila_tamanho:
    lw   a0, F_QTD(a0)
    ret

fila_vazia:
    lw   t0, F_QTD(a0)
    seqz a0, t0                 # a0 = (quantidade == 0)
    ret

fila_cheia:
    lw   t0, F_QTD(a0)
    lw   t1, F_CAP(a0)
    sub  t0, t0, t1
    seqz a0, t0                 # a0 = (quantidade - capacidade == 0)
    ret

# -----------------------------------------------------------------------------
# fila_exibir — mostra os elementos do início ao fim e os índices internos
#   Ex.: "Fila (inicio -> fim): 10 20 30   [inicio=3, fim=1]"
#   Parâmetros: a0 = fila
#   Retorno:    nenhum
#   Não folha. Registradores: s0 = fila, s1 = elementos que faltam mostrar,
#     s2 = índice atual no vetor
#   Frame de 16 bytes: ra 12(sp), s0 8(sp), s1 4(sp), s2 0(sp)
# -----------------------------------------------------------------------------
fila_exibir:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)
    sw   s2, 0(sp)

    mv   s0, a0
    lw   s1, F_QTD(s0)
    bnez s1, fila_exibir_tem

    la   a0, msg_fila_vazia
    call print_str
    j    fila_exibir_indices

fila_exibir_tem:
    la   a0, msg_fila
    call print_str
    lw   s2, F_INI(s0)          # começa no índice 'inicio'

fila_exibir_loop:
    beqz s1, fila_exibir_indices
    slli t0, s2, 2
    add  t0, t0, s0
    lw   a0, F_DADOS(t0)        # a0 = dados[índice]
    call print_int
    la   a0, msg_espaco
    call print_str

    addi s2, s2, 1              # próximo índice, com volta circular
    lw   t0, F_CAP(s0)
    bne  s2, t0, fila_exibir_sem_volta
    li   s2, 0
fila_exibir_sem_volta:
    addi s1, s1, -1
    j    fila_exibir_loop

fila_exibir_indices:            # "  [inicio=X, fim=Y]"
    la   a0, msg_ini_idx
    call print_str
    lw   a0, F_INI(s0)
    call print_int
    la   a0, msg_fim_idx
    call print_str
    lw   a0, F_FIM(s0)
    call print_int
    la   a0, msg_fecha
    call print_str

    lw   s2, 0(sp)
    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# _start — ponto de entrada (não há main nem libc)
#   Pede a capacidade, cria a fila e executa o menu até "0" ou EOF.
#   _start não é chamada por ninguém e nunca retorna (termina com exit),
#   por isso não tem prólogo: não há ra nem s's de um chamador a preservar.
#   Registradores: s0 = endereço da fila, s1 = valores guardados
#     entre chamadas (capacidade, valor enfileirado/desenfileirado)
# -----------------------------------------------------------------------------
_start:
    la   a0, msg_titulo
    call print_str

pedir_capacidade:
    la   a0, msg_cap
    call ler_inteiro            # a0 = valor, a1 = status
    li   t0, LEU_EOF
    beq  a1, t0, sair_sem_fila
    li   t0, LEU_OK
    bne  a1, t0, capacidade_invalida
    blez a0, capacidade_invalida    # precisa ser >= 1
    li   t0, CAP_MAX
    bgt  a0, t0, capacidade_invalida

    mv   s1, a0                 # s1 = capacidade
    call fila_criar
    beqz a0, brk_falhou
    mv   s0, a0                 # s0 = fila

    la   a0, msg_criada1        # "Fila criada: capacidade N, B bytes ..."
    call print_str
    mv   a0, s1
    call print_int
    la   a0, msg_criada2
    call print_str
    slli a0, s1, 2
    addi a0, a0, CAB_TAM        # bytes = 16 + 4 * capacidade
    call print_int
    la   a0, msg_criada3
    call print_str
    j    menu

capacidade_invalida:
    la   a0, msg_cap_inv
    call print_str
    j    pedir_capacidade

brk_falhou:
    la   a0, msg_brk_falhou
    call print_str
    j    pedir_capacidade

# ---------------- menu ----------------
menu:
    la   a0, msg_menu
    call ler_inteiro
    li   t0, LEU_EOF
    beq  a1, t0, sair
    li   t0, LEU_VAZIO
    beq  a1, t0, entrada_vazia
    beqz a1, entrada_invalida   # LEU_INVALIDO = 0

    beqz a0, sair
    li   t0, 1
    beq  a0, t0, op_enfileirar
    li   t0, 2
    beq  a0, t0, op_desenfileirar
    li   t0, 3
    beq  a0, t0, op_exibir
    li   t0, 4
    beq  a0, t0, op_tamanho
    li   t0, 5
    beq  a0, t0, op_estado

    la   a0, msg_opcao_inv
    call print_str
    j    menu

entrada_invalida:
    la   a0, msg_entr_inv
    call print_str
    j    menu

entrada_vazia:
    la   a0, msg_entr_vazia
    call print_str
    j    menu

# ---- 1: enfileirar ----
op_enfileirar:
    la   a0, msg_valor
    call ler_inteiro
    li   t0, LEU_EOF
    beq  a1, t0, sair
    li   t0, LEU_VAZIO
    beq  a1, t0, entrada_vazia
    beqz a1, entrada_invalida

    mv   s1, a0                 # s1 = valor
    mv   a1, a0                 # fila_enfileirar(fila, valor)
    mv   a0, s0
    call fila_enfileirar
    bnez a0, op_enfileirar_cheia

    la   a0, msg_enfileirado
    call print_str
    mv   a0, s1
    call print_int
    la   a0, msg_nl
    call print_str
    j    menu

op_enfileirar_cheia:
    la   a0, msg_cheia_erro
    call print_str
    j    menu

# ---- 2: desenfileirar ----
op_desenfileirar:
    mv   a0, s0
    call fila_desenfileirar     # a0 = status, a1 = valor
    bnez a0, op_desenfileirar_vazia

    mv   s1, a1                 # guarda o valor (print_str destrói a1)
    la   a0, msg_desenf
    call print_str
    mv   a0, s1
    call print_int
    la   a0, msg_nl
    call print_str
    j    menu

op_desenfileirar_vazia:
    la   a0, msg_vazia_erro
    call print_str
    j    menu

# ---- 3: exibir ----
op_exibir:
    mv   a0, s0
    call fila_exibir
    j    menu

# ---- 4: tamanho ----
op_tamanho:
    la   a0, msg_tamanho1       # "Tamanho: Q de C"
    call print_str
    mv   a0, s0
    call fila_tamanho
    call print_int
    la   a0, msg_tamanho2
    call print_str
    lw   a0, F_CAP(s0)
    call print_int
    la   a0, msg_nl
    call print_str
    j    menu

# ---- 5: vazia ou cheia? ----
op_estado:
    mv   a0, s0
    call fila_vazia
    la   t1, msg_esta_vazia
    bnez a0, op_estado_imprime
    mv   a0, s0
    call fila_cheia
    la   t1, msg_esta_cheia
    bnez a0, op_estado_imprime
    la   t1, msg_nem_nem
op_estado_imprime:
    mv   a0, t1
    call print_str
    j    menu

# ---- 0 (ou EOF): sair ----
sair:
    mv   a0, s0
    call fila_liberar           # brk(fila): devolve o heap
    la   a0, msg_saindo
    call print_str

sair_sem_fila:
    li   a0, 0                  # exit(0)
    li   a7, SYS_EXIT
    ecall
