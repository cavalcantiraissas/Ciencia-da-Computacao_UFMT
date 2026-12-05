#include "uart.h"
#include "kprintf.h"
#include "sbi.h"
#include "trap.h"
#include "timer.h"

#define LINE_MAX 64

static int str_eq(const char *a, const char *b)
{
    while (*a && *a == *b) {
        a++;
        b++;
    }
    return *a == *b;
}

/* Lê uma linha com eco; trata backspace e termina no Enter */
static void read_line(char *buf, int max)
{
    int n = 0;

    for (;;) {
        char c = uart_getc();

        if (c == '\r' || c == '\n') {
            uart_puts("\n");
            break;
        }
        if (c == 0x7f || c == '\b') {
            if (n > 0) {
                n--;
                uart_puts("\b \b");
            }
            continue;
        }
        if (c >= ' ' && n < max - 1) {
            buf[n++] = c;
            uart_putc(c);
        }
    }
    buf[n] = '\0';
}

static unsigned long hart;

static void cmd_help(void)
{
    kprintf("comandos:\n");
    kprintf("  help   mostra esta ajuda\n");
    kprintf("  info   mostra o hart e os CSRs do modo S\n");
    kprintf("  trap   executa uma instrucao ilegal (testa o tratador)\n");
    kprintf("  ticks  mostra os ticks do timer desde o boot (1 por segundo)\n");
}

static void cmd_ticks(void)
{
    kprintf("ticks = %lu\n", timer_ticks());
}

static void cmd_info(void)
{
    unsigned long sstatus, sie, stvec;
    __asm__ volatile("csrr %0, sstatus" : "=r"(sstatus));
    __asm__ volatile("csrr %0, sie" : "=r"(sie));
    __asm__ volatile("csrr %0, stvec" : "=r"(stvec));

    struct sbiret spec = sbi_call(SBI_EXT_BASE, SBI_FID_GET_SPEC_VERSION, 0, 0);
    struct sbiret impl = sbi_call(SBI_EXT_BASE, SBI_FID_GET_IMPL_ID, 0, 0);

    kprintf("hart    = %lu\n", hart);
    kprintf("SBI     = v%lu.%lu (impl id %ld)\n",
            ((unsigned long)spec.value >> 24) & 0x7f,
            (unsigned long)spec.value & 0xffffff, impl.value);
    kprintf("sstatus = 0x%lx\n", sstatus);
    kprintf("sie     = 0x%lx\n", sie);
    kprintf("stvec   = 0x%lx\n", stvec);
}

static void cmd_trap(void)
{
    /* csrrw x0, cycle, x0: escrever num CSR só de leitura é ilegal */
    __asm__ volatile(".option push\n"
                     ".option norvc\n"
                     ".4byte 0xc0001073\n"
                     ".option pop");
    kprintf("voltei do trap\n");
}

int main(unsigned long hartid, unsigned long dtb)
{
    (void)dtb;
    hart = hartid;

    kprintf("\nros3: kernel em modo S sobre o OpenSBI (hart %lu)\n", hart);

    trap_init();
    timer_init();

    kprintf("digite help para ver os comandos\n");

    char line[LINE_MAX];
    for (;;) {
        kprintf("ros3> ");
        read_line(line, LINE_MAX);

        if (line[0] == '\0')
            continue;
        else if (str_eq(line, "help"))
            cmd_help();
        else if (str_eq(line, "info"))
            cmd_info();
        else if (str_eq(line, "trap"))
            cmd_trap();
        else if (str_eq(line, "ticks"))
            cmd_ticks();
        else
            kprintf("comando desconhecido: %s\n", line);
    }
}
