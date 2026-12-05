#ifndef TRAP_H
#define TRAP_H

/* Registradores salvos pelo trap_entry (trapvec.S), na ordem da pilha */
struct trap_frame {
    unsigned long ra, sp, gp, tp;
    unsigned long t0, t1, t2;
    unsigned long s0, s1;
    unsigned long a0, a1, a2, a3, a4, a5, a6, a7;
    unsigned long s2, s3, s4, s5, s6, s7, s8, s9, s10, s11;
    unsigned long t3, t4, t5, t6;
    unsigned long sepc;
    unsigned long sstatus;
};

void trap_init(void);
void trap_handler(struct trap_frame *tf);

#endif
