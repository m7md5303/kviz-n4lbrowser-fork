#!/bin/bash
# build.sh: iotest.bin (load at 0x0f100000) with the riscv gcc in the zta-openocd-riscv image
cd "$(dirname "$0")" || exit 1
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD":/b -w /b zta-openocd-riscv sh -c '
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -Os -nostdlib -ffreestanding -fno-pic -T link.ld start.S iotest.c -o iotest.elf &&
riscv64-unknown-elf-objcopy -O binary iotest.elf iotest.bin && riscv64-unknown-elf-size iotest.elf'
