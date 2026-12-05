#include "uart.h"

/* UART 16550 da máquina virt do QEMU */
#define UART_BASE 0x10000000UL
#define UART_THR  0     /* registrador de transmissão (escrita) */
#define UART_RBR  0     /* registrador de recepção (leitura) */
#define UART_LSR  5     /* registrador de estado da linha */
#define LSR_DR    0x01  /* há um byte recebido */
#define LSR_THRE  0x20  /* transmissor livre */

static volatile unsigned char *const uart = (volatile unsigned char *)UART_BASE;

void uart_putc(char c)
{
    while ((uart[UART_LSR] & LSR_THRE) == 0)
        ;
    uart[UART_THR] = (unsigned char)c;
}

void uart_puts(const char *s)
{
    while (*s) {
        if (*s == '\n')
            uart_putc('\r');
        uart_putc(*s++);
    }
}

/* Espera (polling) até chegar uma tecla */
char uart_getc(void)
{
    while ((uart[UART_LSR] & LSR_DR) == 0)
        ;
    return (char)uart[UART_RBR];
}
