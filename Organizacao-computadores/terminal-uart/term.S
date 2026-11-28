# =============================================================================
# term.S — Terminal interativo pela UART NS16550A, bare-metal, RISC-V RV32
# Organização de Computadores — UFMT — Exercício 3
#
# Montar e rodar:
#   riscv64-linux-gnu-as -march=rv32im -mabi=ilp32 term.S -g -o term.o
#   riscv64-linux-gnu-ld -m elf32lriscv -T link.ld term.o -o term.elf
#   qemu-system-riscv32 -machine virt -nographic -bios none -kernel term.elf
#   (para sair do QEMU sem o comando Q: Ctrl-A e depois X)
#
# -----------------------------------------------------------------------------
# BARE-METAL x PROGRAMA SOBRE O LINUX
#   Nos exercícios 1 e 2 o programa rodava SOBRE o Linux: o kernel carregava
#   o ELF, criava a pilha, e o programa pedia serviços com ecall (read, write,
#   brk...). O kernel é quem falava com o hardware.
#   Aqui não há sistema operacional: o QEMU coloca o programa na RAM em
#   0x80000000 e a CPU começa a executar o _start em modo máquina (M-mode).
#   Não existe ecall para pedir serviços, não existe libc, ninguém cria a
#   pilha nem zera o .bss. O próprio programa:
#     - aponta o sp para uma área de pilha definida no link.ld;
#     - zera o .bss;
#     - conversa DIRETAMENTE com o dispositivo (a UART) lendo e escrevendo
#       nos registradores dele, que aparecem como endereços de memória.
#
# MMIO (memory-mapped I/O): os registradores da UART ficam em endereços
#   fixos a partir de 0x10000000. Um 'sb' nesses endereços não grava na RAM:
#   envia o byte ao dispositivo. Um 'lbu' lê o estado do dispositivo.
#   Cada registrador tem 1 byte, então só usamos lbu/sb nele.
#
# Registradores da NS16550A usados (offset a partir de 0x10000000):
#   +0 RBR (leitura)  byte recebido        | THR (escrita) byte a transmitir
#   +0 DLL, +1 DLM    divisor da taxa (baud) — só quando LCR.DLAB = 1
#   +1 IER            habilita interrupções
#   +2 FCR (escrita)  controle do FIFO
#   +3 LCR            formato do quadro (bits, paridade, stop) e bit DLAB
#   +4 MCR            controle de modem
#   +5 LSR            estado da linha: bit 0 = dado disponível (DR),
#                     bit 5 = THR vazio / transmissor pronto (THRE)
#   +6 MSR            estado de modem
#
# POLLING: em vez de interrupções, as funções ficam lendo o LSR em laço até
#   o bit desejado ficar 1 (bit 0 para receber, bit 5 para transmitir).
#   É mais simples (não precisa configurar vetor de traps, mtvec, mie,
#   PLIC...) e o terminal não tem nada para fazer enquanto espera o usuário.
#
# Convenção de chamada (ABI ilp32): a0-a7 argumentos, a0/a1 retorno,
#   t0-t6 temporários, s0-s11 e sp preservados, ra salvo pelas funções que
#   chamam outras. Registradores de 4 bytes (sw/lw); frames múltiplos de 16.
#
# .option norelax: sem a libc ninguém inicializa o gp; isso impede o
#   ligador de trocar 'la' por acessos relativos ao gp.
# =============================================================================
    .option norelax

# ---------------- Constantes --------------------------------------------------
    .equ UART_BASE, 0x10000000
    .equ UART_RBR,  0           # leitura
    .equ UART_THR,  0           # escrita
    .equ UART_DLL,  0           # com DLAB = 1
    .equ UART_IER,  1
    .equ UART_DLM,  1           # com DLAB = 1
    .equ UART_FCR,  2           # escrita
    .equ UART_LCR,  3
    .equ UART_MCR,  4
    .equ UART_LSR,  5
    .equ UART_MSR,  6

    .equ LSR_DR,    0x01        # bit 0: há dado recebido para ler
    .equ LSR_THRE,  0x20        # bit 5: THR vazio, pode transmitir
    .equ LSR_TEMT,  0x40        # bit 6: transmissor totalmente vazio

    # Dispositivo "sifive_test" da virt: escrever 0x5555 desliga a máquina
    .equ TESTE_BASE,     0x100000
    .equ TESTE_DESLIGAR, 0x5555

    .equ TAM_COMANDO,  32       # buffer da linha de comando
    .equ TAM_MENSAGEM, 128      # buffer do comando E (até 127 caracteres)

    # códigos ASCII
    .equ ASCII_BS,    8         # backspace (Ctrl-H)
    .equ ASCII_LF,    10        # '\n'
    .equ ASCII_CR,    13        # '\r' (o Enter do terminal do QEMU)
    .equ ASCII_ESPACO, 32
    .equ ASCII_TIL,   126       # '~', último caractere imprimível
    .equ ASCII_DEL,   127       # tecla Backspace na maioria dos terminais

# ---------------- Dados -------------------------------------------------------
    .section .rodata
msg_boas_vindas:
    .asciz "\n=== Terminal UART (RISC-V bare-metal, QEMU virt) ===\nDigite H para ajuda.\n"
msg_prompt:     .asciz "> "
msg_ajuda:
    .ascii "Comandos disponiveis (maiuscula ou minuscula):\n"
    .ascii "  H  mostra esta ajuda\n"
    .ascii "  E  pede uma mensagem e a exibe (eco)\n"
    .ascii "  S  mostra o estado dos registradores da UART\n"
    .asciz "  Q  encerra o terminal\n"
msg_pede_msg:   .asciz "Mensagem: "
msg_eco:        .asciz "Eco: "
msg_eco_vazia:  .asciz "Eco: (mensagem vazia)\n"
msg_truncada:   .asciz "(aviso: limite de 127 caracteres; o excesso foi descartado)\n"
msg_desc1:      .asciz "Comando desconhecido: \""
msg_desc2:      .asciz "\". Digite H para ajuda.\n"
msg_tchau:      .asciz "Encerrando o terminal. Ate logo!\n"
msg_nl:         .asciz "\n"
msg_apagar:     .asciz "\b \b"      # volta, escreve espaço, volta de novo
msg_0x:         .asciz "0x"
digitos_hex:    .ascii "0123456789ABCDEF"

msg_st_titulo:  .asciz "Registradores da UART (base 0x10000000):\n"
msg_st_lsr:     .asciz "  LSR (+5) = "
msg_sim:        .asciz "sim\n"
msg_nao:        .asciz "nao\n"
msg_bit0:       .asciz "    bit 0 DR   dado disponivel para leitura ......... "
msg_bit1:       .asciz "    bit 1 OE   erro: dado perdido (overrun) ......... "
msg_bit2:       .asciz "    bit 2 PE   erro de paridade ..................... "
msg_bit3:       .asciz "    bit 3 FE   erro de enquadramento (framing) ...... "
msg_bit4:       .asciz "    bit 4 BI   sinal de break recebido .............. "
msg_bit5:       .asciz "    bit 5 THRE transmissor pronto (THR vazio) ....... "
msg_bit6:       .asciz "    bit 6 TEMT transmissor totalmente vazio ......... "
msg_bit7:       .asciz "    bit 7      erro em algum byte do FIFO de entrada  "
msg_st_lcr:     .asciz "  LCR (+3) = "
msg_st_lcr_c:   .asciz "   (0x03 = 8 bits, sem paridade, 1 stop bit)\n"
msg_st_ier:     .asciz "  IER (+1) = "
msg_st_ier_c:   .asciz "   (0x00 = interrupcoes desligadas: modo polling)\n"
msg_st_mcr:     .asciz "  MCR (+4) = "
msg_st_mcr_c:   .asciz "   (controle de modem, nao usado; 0x08 = OUT2, valor de reset)\n"
msg_st_msr:     .asciz "  MSR (+6) = "
msg_st_msr_c:   .asciz "   (estado de modem: bits 7..4 = DCD, RI, DSR, CTS)\n"

    .align 2
tabela_bits_lsr:                    # vetor de ponteiros: uma string por bit
    .word msg_bit0, msg_bit1, msg_bit2, msg_bit3
    .word msg_bit4, msg_bit5, msg_bit6, msg_bit7

    .section .bss
buf_comando:    .space TAM_COMANDO
buf_mensagem:   .space TAM_MENSAGEM

# ---------------- Código ------------------------------------------------------

# -----------------------------------------------------------------------------
# _start — primeira instrução executada (endereço 0x80000000, ver link.ld)
#   1) configura a pilha (antes de qualquer call, pois as funções usam sp);
#   2) zera o .bss;  3) inicializa a UART;  4) laço do terminal;
#   5) no comando Q, desliga a máquina.
#   _start não é chamada por ninguém, então não salva nada.
# -----------------------------------------------------------------------------
    .section .text.inicio, "ax"
    .globl _start
_start:
    la   sp, __pilha_topo           # sp = topo da pilha (símbolo do link.ld)

    la   t0, __bss_inicio           # zera o .bss, 4 bytes por vez
    la   t1, __bss_fim
zera_bss:
    bgeu t0, t1, zera_bss_fim
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    zera_bss
zera_bss_fim:

    call uart_init
    la   a0, msg_boas_vindas
    call uart_puts

laco_terminal:
    la   a0, msg_prompt             # "> "
    call uart_puts
    la   a0, buf_comando            # lê a linha do comando (com eco)
    li   a1, TAM_COMANDO
    call ler_linha
    la   a0, buf_comando
    call interpretar_comando        # a0 = 1 se foi Q
    beqz a0, laco_terminal

    call desligar                   # não retorna

    .section .text

# -----------------------------------------------------------------------------
# uart_init — configura a UART: 8 bits, sem paridade, 1 stop bit, FIFO ligado
#   Parâmetros: nenhum.  Retorno: nenhum.
#   Folha. Registradores: t0 = base da UART, t1 = valor a escrever
# -----------------------------------------------------------------------------
uart_init:
    li   t0, UART_BASE

    sb   zero, UART_IER(t0)         # IER = 0x00: desliga todas as
                                    # interrupções da UART (usamos polling)

    li   t1, 0x80                   # LCR = 0x80: liga o bit 7 (DLAB), que
    sb   t1, UART_LCR(t0)           # faz os offsets +0/+1 virarem DLL/DLM

    li   t1, 3                      # divisor = 3 -> 1.8432 MHz/(16*3) =
    sb   t1, UART_DLL(t0)           # 38400 baud (DLL = byte baixo,
    sb   zero, UART_DLM(t0)         #  DLM = byte alto = 0). No QEMU a taxa
                                    # não muda nada, mas no hardware real sim

    li   t1, 0x03                   # LCR = 0x03: bits 1..0 = 11 -> 8 bits
    sb   t1, UART_LCR(t0)           # por caractere; bit 2 = 0 -> 1 stop
                                    # bit; bit 3 = 0 -> sem paridade;
                                    # bit 7 = 0 -> DLAB desligado de novo

    li   t1, 0x07                   # FCR = 0x07: bit 0 liga os FIFOs,
    sb   t1, UART_FCR(t0)           # bit 1 limpa o FIFO de recepção,
                                    # bit 2 limpa o FIFO de transmissão
    ret

# -----------------------------------------------------------------------------
# uart_putc — envia um caractere (espera o transmissor ficar pronto)
#   Parâmetros: a0 = caractere.  Retorno: nenhum.
#   Folha. Registradores: t0 = base, t1 = LSR
# -----------------------------------------------------------------------------
uart_putc:
    li   t0, UART_BASE
uart_putc_espera:                   # polling: espera LSR bit 5 (THRE) = 1
    lbu  t1, UART_LSR(t0)
    andi t1, t1, LSR_THRE
    beqz t1, uart_putc_espera
    sb   a0, UART_THR(t0)           # escrever no THR = transmitir
    ret

# -----------------------------------------------------------------------------
# uart_getc — recebe um caractere (espera até chegar um)
#   Parâmetros: nenhum.  Retorno: a0 = caractere recebido.
#   Folha. Registradores: t0 = base, t1 = LSR
# -----------------------------------------------------------------------------
uart_getc:
    li   t0, UART_BASE
uart_getc_espera:                   # polling: espera LSR bit 0 (DR) = 1
    lbu  t1, UART_LSR(t0)
    andi t1, t1, LSR_DR
    beqz t1, uart_getc_espera
    lbu  a0, UART_RBR(t0)           # ler o RBR = retirar o byte recebido
    ret

# -----------------------------------------------------------------------------
# uart_puts — envia uma string terminada em '\0'
#   Cada '\n' é enviado como "\r\n": o terminal está em modo "cru" (raw), e
#   '\n' só desce uma linha; o '\r' volta o cursor para a coluna 0.
#   Parâmetros: a0 = endereço da string.  Retorno: nenhum.
#   Não folha. s0 = ponteiro na string. Frame 16: ra 12(sp), s0 8(sp)
# -----------------------------------------------------------------------------
uart_puts:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)

    mv   s0, a0
uart_puts_laco:
    lbu  a0, 0(s0)
    beqz a0, uart_puts_fim
    li   t0, ASCII_LF
    bne  a0, t0, uart_puts_envia
    li   a0, ASCII_CR               # antes do '\n', manda um '\r'
    call uart_putc
    li   a0, ASCII_LF
uart_puts_envia:
    call uart_putc
    addi s0, s0, 1
    j    uart_puts_laco

uart_puts_fim:
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# uart_put_hex8 — envia um byte em hexadecimal, no formato 0xHH
#   Parâmetros: a0 = byte (0..255).  Retorno: nenhum.
#   Não folha. s0 = byte. Frame 16: ra 12(sp), s0 8(sp)
# -----------------------------------------------------------------------------
uart_put_hex8:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)

    mv   s0, a0
    la   a0, msg_0x
    call uart_puts

    srli t0, s0, 4                  # nibble alto = byte >> 4
    andi t0, t0, 0xF
    la   t1, digitos_hex
    add  t1, t1, t0
    lbu  a0, 0(t1)                  # a0 = digitos_hex[nibble]
    call uart_putc

    andi t0, s0, 0xF                # nibble baixo
    la   t1, digitos_hex
    add  t1, t1, t0
    lbu  a0, 0(t1)
    call uart_putc

    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# ler_linha — lê uma linha da UART, ecoando o que é digitado
#   O terminal do QEMU NÃO mostra o que o usuário digita: cada caractere
#   aceito é reenviado (eco) para aparecer na tela.
#     Enter ('\r' do teclado, ou '\n' vindo de pipe) -> termina a linha
#     Backspace (8 ou 127) -> apaga o último caractere (na tela: "\b \b")
#     caracteres imprimíveis (32..126) -> guardados e ecoados
#     outros caracteres de controle -> ignorados
#     buffer cheio -> os caracteres a mais são descartados (sem eco)
#   Parâmetros: a0 = buffer, a1 = tamanho do buffer (inclui o '\0')
#   Retorno:    a0 = quantidade de caracteres lidos
#               a1 = 1 se algum caractere foi descartado por falta de espaço
#   Não folha. s0 = buffer, s1 = máximo de caracteres, s2 = quantidade,
#     s3 = descartou?  Frame 32: ra 28, s0 24, s1 20, s2 16, s3 12
# -----------------------------------------------------------------------------
ler_linha:
    addi sp, sp, -32
    sw   ra, 28(sp)
    sw   s0, 24(sp)
    sw   s1, 20(sp)
    sw   s2, 16(sp)
    sw   s3, 12(sp)

    mv   s0, a0
    addi s1, a1, -1                 # 1 byte reservado para o '\0'
    li   s2, 0
    li   s3, 0

ler_linha_laco:
    call uart_getc                  # a0 = caractere
    li   t0, ASCII_CR
    beq  a0, t0, ler_linha_fim
    li   t0, ASCII_LF
    beq  a0, t0, ler_linha_fim
    li   t0, ASCII_BS
    beq  a0, t0, ler_linha_apagar
    li   t0, ASCII_DEL
    beq  a0, t0, ler_linha_apagar
    li   t0, ASCII_ESPACO
    blt  a0, t0, ler_linha_laco     # outro controle: ignora
    li   t0, ASCII_TIL
    bgt  a0, t0, ler_linha_laco     # fora do ASCII imprimível: ignora

    bge  s2, s1, ler_linha_cheio
    add  t0, s0, s2
    sb   a0, 0(t0)                  # buffer[n] = caractere
    addi s2, s2, 1
    call uart_putc                  # eco (a0 ainda é o caractere)
    j    ler_linha_laco

ler_linha_cheio:
    li   s3, 1                      # descarta e lembra que descartou
    j    ler_linha_laco

ler_linha_apagar:
    beqz s2, ler_linha_laco         # nada para apagar
    addi s2, s2, -1
    la   a0, msg_apagar             # apaga o caractere na tela
    call uart_puts
    j    ler_linha_laco

ler_linha_fim:
    add  t0, s0, s2
    sb   zero, 0(t0)                # termina a string
    la   a0, msg_nl                 # pula de linha na tela
    call uart_puts
    mv   a0, s2
    mv   a1, s3

    lw   s3, 12(sp)
    lw   s2, 16(sp)
    lw   s1, 20(sp)
    lw   s0, 24(sp)
    lw   ra, 28(sp)
    addi sp, sp, 32
    ret

# -----------------------------------------------------------------------------
# interpretar_comando — decide e executa o comando de uma linha
#   Aceita uma letra (H, E, S, Q, maiúscula ou minúscula), com espaços antes
#   ou depois. Linha vazia: não faz nada. Qualquer outra coisa: erro.
#   Parâmetros: a0 = linha (string)
#   Retorno:    a0 = 1 se o comando foi Q (encerrar), senão 0
#   Não folha. s0 = início da linha sem espaços. Frame 16: ra 12, s0 8
# -----------------------------------------------------------------------------
interpretar_comando:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)

    mv   s0, a0
interp_pula_espacos:
    lbu  t0, 0(s0)
    li   t1, ASCII_ESPACO
    bne  t0, t1, interp_testa_vazia
    addi s0, s0, 1
    j    interp_pula_espacos

interp_testa_vazia:
    beqz t0, interp_continuar       # linha vazia: volta ao prompt

    addi t2, s0, 1                  # depois da letra só pode haver espaços
interp_resto:
    lbu  t1, 0(t2)
    beqz t1, interp_letra
    li   t3, ASCII_ESPACO
    bne  t1, t3, interp_desconhecido
    addi t2, t2, 1
    j    interp_resto

interp_letra:                       # t0 = a letra
    li   t1, 97                     # 'a'
    blt  t0, t1, interp_compara
    li   t1, 122                    # 'z'
    bgt  t0, t1, interp_compara
    addi t0, t0, -32                # minúscula -> maiúscula ('a'-'A' = 32)
interp_compara:
    li   t1, 72                     # 'H'
    beq  t0, t1, interp_h
    li   t1, 69                     # 'E'
    beq  t0, t1, interp_e
    li   t1, 83                     # 'S'
    beq  t0, t1, interp_s
    li   t1, 81                     # 'Q'
    beq  t0, t1, interp_q

interp_desconhecido:
    la   a0, msg_desc1              # Comando desconhecido: "xyz". ...
    call uart_puts
    mv   a0, s0
    call uart_puts
    la   a0, msg_desc2
    call uart_puts
    j    interp_continuar

interp_h:
    call cmd_ajuda
    j    interp_continuar
interp_e:
    call cmd_eco
    j    interp_continuar
interp_s:
    call cmd_status
    j    interp_continuar

interp_q:
    la   a0, msg_tchau
    call uart_puts
    li   a0, 1                      # pede para encerrar
    j    interp_fim

interp_continuar:
    li   a0, 0
interp_fim:
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# cmd_ajuda — comando H: mostra a lista de comandos
#   Parâmetros/retorno: nenhum.  Não folha. Frame 16: ra 12(sp)
# -----------------------------------------------------------------------------
cmd_ajuda:
    addi sp, sp, -16
    sw   ra, 12(sp)
    la   a0, msg_ajuda
    call uart_puts
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# cmd_eco — comando E: pede uma mensagem e a mostra de volta
#   Parâmetros/retorno: nenhum.
#   Não folha. s0 = tamanho lido, s1 = 1 se a mensagem foi cortada.
#   Frame 16: ra 12(sp), s0 8(sp), s1 4(sp)
# -----------------------------------------------------------------------------
cmd_eco:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)

    la   a0, msg_pede_msg
    call uart_puts
    la   a0, buf_mensagem
    li   a1, TAM_MENSAGEM
    call ler_linha                  # a0 = tamanho, a1 = cortou?
    mv   s0, a0
    mv   s1, a1

    beqz s0, cmd_eco_vazia
    la   a0, msg_eco                # "Eco: <mensagem>"
    call uart_puts
    la   a0, buf_mensagem
    call uart_puts
    la   a0, msg_nl
    call uart_puts
    beqz s1, cmd_eco_fim
    la   a0, msg_truncada
    call uart_puts
    j    cmd_eco_fim

cmd_eco_vazia:
    la   a0, msg_eco_vazia
    call uart_puts

cmd_eco_fim:
    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# mostrar_registrador — imprime "<rótulo>0xHH<comentário>" de um registrador
#   Parâmetros: a0 = rótulo, a1 = offset do registrador, a2 = comentário
#   Retorno: nenhum.
#   Não folha. s0 = offset, s1 = comentário.
#   Frame 16: ra 12(sp), s0 8(sp), s1 4(sp)
# -----------------------------------------------------------------------------
mostrar_registrador:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)

    mv   s0, a1
    mv   s1, a2
    call uart_puts                  # rótulo (a0)
    li   t0, UART_BASE
    add  t0, t0, s0
    lbu  a0, 0(t0)                  # lê o registrador (MMIO)
    call uart_put_hex8
    mv   a0, s1
    call uart_puts                  # comentário

    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# cmd_status — comando S: mostra o LSR bit a bit e outros registradores
#   O LSR é lido UMA vez, no início, antes de imprimir qualquer coisa
#   (imprimir mexe no transmissor). Na NS16550 real, ler o LSR também
#   zera os bits de erro (1 a 4).
#   Não lemos o RBR: isso retiraria um byte recebido.
#   Parâmetros/retorno: nenhum.
#   Não folha. s0 = valor do LSR, s1 = número do bit, s2 = ponteiro na
#   tabela de strings.  Frame 16: ra 12, s0 8, s1 4, s2 0
# -----------------------------------------------------------------------------
cmd_status:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)
    sw   s2, 0(sp)

    li   t0, UART_BASE
    lbu  s0, UART_LSR(t0)           # s0 = LSR

    la   a0, msg_st_titulo
    call uart_puts
    la   a0, msg_st_lsr
    call uart_puts
    mv   a0, s0
    call uart_put_hex8
    la   a0, msg_nl
    call uart_puts

    li   s1, 0                      # bit = 0
    la   s2, tabela_bits_lsr
cmd_status_laco:
    li   t0, 8
    beq  s1, t0, cmd_status_outros
    lw   a0, 0(s2)                  # a0 = tabela[bit] (descrição do bit)
    call uart_puts
    srl  t0, s0, s1                 # t0 = (LSR >> bit) & 1
    andi t0, t0, 1
    la   a0, msg_sim
    bnez t0, cmd_status_imprime
    la   a0, msg_nao
cmd_status_imprime:
    call uart_puts
    addi s1, s1, 1
    addi s2, s2, 4                  # próximo ponteiro (4 bytes em RV32)
    j    cmd_status_laco

cmd_status_outros:
    la   a0, msg_st_lcr
    li   a1, UART_LCR
    la   a2, msg_st_lcr_c
    call mostrar_registrador
    la   a0, msg_st_ier
    li   a1, UART_IER
    la   a2, msg_st_ier_c
    call mostrar_registrador
    la   a0, msg_st_mcr
    li   a1, UART_MCR
    la   a2, msg_st_mcr_c
    call mostrar_registrador
    la   a0, msg_st_msr
    li   a1, UART_MSR
    la   a2, msg_st_msr_c
    call mostrar_registrador

    lw   s2, 0(sp)
    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

# -----------------------------------------------------------------------------
# desligar — encerra: espera a UART terminar de transmitir e desliga a virt
#   Escolha: escrever 0x5555 no dispositivo de teste (0x100000) faz o QEMU
#   terminar sozinho (código de saída 0). Isso devolve o terminal do
#   computador ao usuário e permite rodar testes automáticos com pipe.
#   Se o desligamento não acontecer (ex.: outra placa sem esse
#   dispositivo), a CPU fica parada em um laço com wfi.
#   Parâmetros: nenhum.  Não retorna.  Folha.
# -----------------------------------------------------------------------------
desligar:
    li   t0, UART_BASE
desligar_espera:                    # espera LSR bit 6 (TEMT): tudo enviado
    lbu  t1, UART_LSR(t0)
    andi t1, t1, LSR_TEMT
    beqz t1, desligar_espera

    li   t0, TESTE_BASE
    li   t1, TESTE_DESLIGAR
    sw   t1, 0(t0)                  # desliga a máquina virt

desligar_parar:                     # plano B: CPU dormindo para sempre
    wfi                             # espera interrupção (nenhuma está
    j    desligar_parar             # ligada, então dorme; se acordar, volta)
