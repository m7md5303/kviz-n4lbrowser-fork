#!/bin/bash
# build.sh: storetest.bin (load at 0x0f200000) with the riscv binutils in the zta-openocd-riscv image (../Dockerfile)
cd "$(dirname "$0")" || exit 1
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD":/b -w /b zta-openocd-riscv sh -c '
riscv64-unknown-elf-gcc -march=rv32im -mabi=ilp32 -nostdlib -T link.ld storetest.S -o storetest.elf &&
riscv64-unknown-elf-objcopy -O binary storetest.elf storetest.bin && riscv64-unknown-elf-size storetest.elf'
