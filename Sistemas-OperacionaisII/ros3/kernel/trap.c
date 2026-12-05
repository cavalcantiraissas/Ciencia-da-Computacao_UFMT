#include "trap.h"
#include "kprintf.h"
#include "timer.h"

#define SCAUSE_INTERRUPT (1UL << 63)
#define EXC_ILLEGAL_INSTRUCTION 2
#define IRQ_S_TIMER 5

extern void trap_entry(void);

void trap_init(void)
{
    /* Modo direto (bits 1:0 = 0): todo trap vai para trap_entry */
    __asm__ volatile("csrw stvec, %0" : : "r"((unsigned long)trap_entry));
}

void trap_handler(struct trap_frame *tf)
{
    unsigned long scause, stval;
    __asm__ volatile("csrr %0, scause" : "=r"(scause));
    __asm__ volatile("csrr %0, stval" : "=r"(stval));

    unsigned long code = scause & ~SCAUSE_INTERRUPT;

    if (scause & SCAUSE_INTERRUPT) {
        /*
         * Interrupção: o sepc NÃO avança. O sret precisa voltar
         * exatamente para a instrução que foi pausada.
         */
        if (code == IRQ_S_TIMER) {
            timer_handle_irq();
        } else {
            kprintf("[trap] interrupcao nao tratada (code=%u)\n",
                    (unsigned int)code);
        }
        return;
    }

    if (code == EXC_ILLEGAL_INSTRUCTION) {
        kprintf("[trap] instrucao ilegal em sepc=0x%lx (stval=0x%lx)\n",
                tf->sepc, stval);
        tf->sepc += 4;          /* pula a instrução com defeito */
        return;
    }

    kprintf("[trap] excecao fatal: scause=%lu sepc=0x%lx stval=0x%lx\n",
            scause, tf->sepc, stval);
    for (;;)
        __asm__ volatile("wfi");
}
