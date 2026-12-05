CROSS   ?= riscv64-unknown-elf-
CC      = $(CROSS)gcc
OBJDUMP = $(CROSS)objdump

CFLAGS  = -march=rv64imac_zicsr -mabi=lp64 -mcmodel=medany \
          -ffreestanding -nostdlib -O0 -g -Wall -Wextra
LDFLAGS = -T linker.ld -nostdlib

OBJS = boot.o main.o uart.o kprintf.o sbi.o trapvec.o trap.o timer.o

all: kernel.elf

kernel.elf: $(OBJS) linker.ld
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $(OBJS)

%.o: %.c *.h
	$(CC) $(CFLAGS) -c $< -o $@

%.o: %.S
	$(CC) $(CFLAGS) -c $< -o $@

# -bios default: o QEMU carrega o OpenSBI, que roda em modo M e
# entrega a CPU ao kernel em modo S no endereço 0x80200000
QEMU ?= qemu-system-riscv64
BIOS ?= default
QEMUFLAGS = -machine virt -bios $(BIOS) -nographic -kernel kernel.elf

# Para sair do QEMU: Ctrl-A depois X
run: kernel.elf
	$(QEMU) $(QEMUFLAGS)

# Espera o GDB na porta 1234; em outro terminal: ./dev make -C kernel gdb
debug: kernel.elf
	$(QEMU) $(QEMUFLAGS) -s -S

gdb:
	gdb-multiarch kernel.elf -ex "target remote :1234"

disasm: kernel.elf
	$(OBJDUMP) -d kernel.elf

clean:
	rm -f *.o kernel.elf

.PHONY: all run debug gdb disasm clean
