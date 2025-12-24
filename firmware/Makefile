
# 指定编译器路径
CC = /home/taterli/riscv32-unknown-elf.gcc-rve-13.2.0/bin/riscv32-unknown-elf-gcc
OBJCOPY = /home/taterli/riscv32-unknown-elf.gcc-rve-13.2.0/bin/riscv32-unknown-elf-objcopy

# 默认编译固件
all: firmware.bin

help:
	@echo ""
	@echo "固件编译:"
	@echo "  make all        - 编译"
	@echo "  make clean      - 清理"
	@echo ""

firmware.elf: firmware.S firmware.c firmware.lds
	$(CC) -Os -ffreestanding -nostdlib -o firmware.elf firmware.S firmware.c \
		--std=gnu99 -Wl,-Bstatic,-T,firmware.lds,-Map,firmware.map,--strip-debug -lgcc

firmware.bin: firmware.elf
	$(OBJCOPY) -O binary firmware.elf firmware.bin

clean:
	rm -f firmware.bin firmware.elf firmware.map

.PHONY: all clean help
