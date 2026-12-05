/*
 * Ponto de entrada de todo trap em modo S (o stvec aponta para cá).
 * Salva os registradores na pilha, chama trap_handler(frame) em C,
 * restaura tudo e volta com sret para o sepc (possivelmente alterado).
 */
    .section .text
    .globl trap_entry
    .align 4                        /* stvec exige endereço alinhado a 4 */

#define FRAME_SIZE (33 * 8)

trap_entry:
    addi    sp, sp, -FRAME_SIZE

    sd      ra,   0*8(sp)
    sd      gp,   2*8(sp)
    sd      tp,   3*8(sp)
    sd      t0,   4*8(sp)
    sd      t1,   5*8(sp)
    sd      t2,   6*8(sp)
    sd      s0,   7*8(sp)
    sd      s1,   8*8(sp)
    sd      a0,   9*8(sp)
    sd      a1,  10*8(sp)
    sd      a2,  11*8(sp)
    sd      a3,  12*8(sp)
    sd      a4,  13*8(sp)
    sd      a5,  14*8(sp)
    sd      a6,  15*8(sp)
    sd      a7,  16*8(sp)
    sd      s2,  17*8(sp)
    sd      s3,  18*8(sp)
    sd      s4,  19*8(sp)
    sd      s5,  20*8(sp)
    sd      s6,  21*8(sp)
    sd      s7,  22*8(sp)
    sd      s8,  23*8(sp)
    sd      s9,  24*8(sp)
    sd      s10, 25*8(sp)
    sd      s11, 26*8(sp)
    sd      t3,  27*8(sp)
    sd      t4,  28*8(sp)
    sd      t5,  29*8(sp)
    sd      t6,  30*8(sp)

    addi    t0, sp, FRAME_SIZE      /* sp de antes do trap */
    sd      t0,   1*8(sp)
    csrr    t0, sepc
    sd      t0,  31*8(sp)
    csrr    t0, sstatus
    sd      t0,  32*8(sp)

    mv      a0, sp                  /* a0 = struct trap_frame * */
    call    trap_handler

    ld      t0,  31*8(sp)
    csrw    sepc, t0                /* o handler pode ter mudado o sepc */
    ld      t0,  32*8(sp)
    csrw    sstatus, t0

    ld      ra,   0*8(sp)
    ld      gp,   2*8(sp)
    ld      tp,   3*8(sp)
    ld      t0,   4*8(sp)
    ld      t1,   5*8(sp)
    ld      t2,   6*8(sp)
    ld      s0,   7*8(sp)
    ld      s1,   8*8(sp)
    ld      a0,   9*8(sp)
    ld      a1,  10*8(sp)
    ld      a2,  11*8(sp)
    ld      a3,  12*8(sp)
    ld      a4,  13*8(sp)
    ld      a5,  14*8(sp)
    ld      a6,  15*8(sp)
    ld      a7,  16*8(sp)
    ld      s2,  17*8(sp)
    ld      s3,  18*8(sp)
    ld      s4,  19*8(sp)
    ld      s5,  20*8(sp)
    ld      s6,  21*8(sp)
    ld      s7,  22*8(sp)
    ld      s8,  23*8(sp)
    ld      s9,  24*8(sp)
    ld      s10, 25*8(sp)
    ld      s11, 26*8(sp)
    ld      t3,  27*8(sp)
    ld      t4,  28*8(sp)
    ld      t5,  29*8(sp)
    ld      t6,  30*8(sp)

    addi    sp, sp, FRAME_SIZE
    sret
