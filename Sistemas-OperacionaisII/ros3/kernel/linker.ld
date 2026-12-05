OUTPUT_ARCH(riscv)
ENTRY(_start)

SECTIONS
{
    /* O OpenSBI ocupa o início da RAM e salta para 0x80200000 em modo S */
    . = 0x80200000;

    .text : {
        *(.text.boot)   /* o código de boot vem primeiro */
        *(.text*)
    }
    .rodata : { *(.rodata*) *(.srodata*) }
    .data   : { *(.data*) *(.sdata*) }
    .bss    : {
        __bss_start = .;
        *(.bss*) *(.sbss*) *(COMMON)
        __bss_end = .;
    }

    . = ALIGN(16);
    . += 16384;         /* pilha de 16 KiB */
    __stack_top = .;
}
