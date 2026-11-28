/*
 * link.ld — script do ligador para o terminal UART bare-metal
 * Máquina QEMU "virt" (RV32): a RAM começa em 0x80000000.
 *
 * Sem sistema operacional, ninguém decide onde o programa fica na memória:
 * este script diz ao ligador (ld) em que endereço colocar cada seção e
 * cria os símbolos que o _start usa (início/fim do .bss e topo da pilha).
 */

/* Arquitetura do arquivo de saída. */
OUTPUT_ARCH("riscv")

/* Ponto de entrada gravado no cabeçalho do ELF (o QEMU começa por aqui). */
ENTRY(_start)

/* Regiões de memória da máquina: 128 MB de RAM a partir de 0x80000000
   (o padrão da virt). rwx = pode ler, escrever e executar. */
MEMORY
{
    RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 128M
}

SECTIONS
{
    /* Código. A seção .text.inicio (só tem o _start) vem PRIMEIRO, para
       que o _start fique exatamente em 0x80000000. Depois vem o resto. */
    .text : {
        *(.text.inicio)
        *(.text .text.*)
    } > RAM

    /* Dados somente leitura (as strings das mensagens). */
    .rodata : ALIGN(4) {
        *(.rodata .rodata.*)
    } > RAM

    /* Dados com valor inicial (este programa quase não usa). */
    .data : ALIGN(4) {
        *(.data .data.*)
    } > RAM

    /* Dados sem valor inicial (buffers). NOLOAD: não ocupam espaço no
       arquivo. Como não há loader do SO para zerá-los, o _start zera a
       faixa __bss_inicio .. __bss_fim (alinhada em 4 para usar sw). */
    .bss (NOLOAD) : ALIGN(4) {
        __bss_inicio = .;
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_fim = .;
    } > RAM

    /* Pilha: 16 KB reservados logo depois do .bss. A pilha cresce para
       baixo, então o sp começa no TOPO (endereço mais alto), alinhado em
       16 bytes como pede a ABI. */
    .pilha (NOLOAD) : ALIGN(16) {
        . = . + 0x4000;
        __pilha_topo = .;
    } > RAM
}
