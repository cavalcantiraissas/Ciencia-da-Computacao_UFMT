#include <stdarg.h>
#include "kprintf.h"
#include "uart.h"

static void print_unsigned(unsigned long v, unsigned int base)
{
    const char *digits = "0123456789abcdef";
    char buf[24];
    int i = 0;

    do {
        buf[i++] = digits[v % base];
        v /= base;
    } while (v != 0);

    while (i > 0)
        uart_putc(buf[--i]);
}

static void print_signed(long v)
{
    if (v < 0) {
        uart_putc('-');
        print_unsigned((unsigned long)(-(v + 1)) + 1, 10);
    } else {
        print_unsigned((unsigned long)v, 10);
    }
}

void kprintf(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);

    for (; *fmt; fmt++) {
        if (*fmt != '%') {
            if (*fmt == '\n')
                uart_putc('\r');
            uart_putc(*fmt);
            continue;
        }

        fmt++;
        int is_long = 0;
        while (*fmt == 'l') {
            is_long = 1;
            fmt++;
        }

        switch (*fmt) {
        case 'c':
            uart_putc((char)va_arg(ap, int));
            break;
        case 's': {
            const char *s = va_arg(ap, const char *);
            uart_puts(s ? s : "(null)");
            break;
        }
        case 'd':
            print_signed(is_long ? va_arg(ap, long) : va_arg(ap, int));
            break;
        case 'u':
            print_unsigned(is_long ? va_arg(ap, unsigned long)
                                   : va_arg(ap, unsigned int), 10);
            break;
        case 'x':
            print_unsigned(is_long ? va_arg(ap, unsigned long)
                                   : va_arg(ap, unsigned int), 16);
            break;
        case 'p':
            uart_puts("0x");
            print_unsigned((unsigned long)va_arg(ap, void *), 16);
            break;
        case '%':
            uart_putc('%');
            break;
        case '\0':
            fmt--;          /* '%' no fim da string: para o laço */
            break;
        default:
            uart_putc('%');
            uart_putc(*fmt);
            break;
        }
    }

    va_end(ap);
}
