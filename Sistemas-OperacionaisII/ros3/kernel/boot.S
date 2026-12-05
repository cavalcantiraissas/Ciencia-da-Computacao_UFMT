    .section .text.boot, "ax"
    .globl _start

/*
 * O OpenSBI entra aqui em modo S com:
 *   a0 = hartid deste hart
 *   a1 = endereço da device tree
 * Em modo S não dá para ler mhartid, por isso o hartid vem em a0.
 */
_start:
    la      sp, __stack_top

    la      t0, __bss_start
    la      t1, __bss_end
bss_loop:
    bgeu    t0, t1, bss_done
    sb      zero, 0(t0)
    addi    t0, t0, 1
    j       bss_loop
bss_done:
    call    main                    /* a0 e a1 seguem intactos para main */

park:
    wfi
    j       park
