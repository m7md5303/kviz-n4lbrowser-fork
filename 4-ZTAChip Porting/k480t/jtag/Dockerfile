FROM debian:bookworm
RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates build-essential autoconf automake libtool \
    pkg-config libusb-1.0-0-dev libyaml-dev texinfo usbutils python3 && rm -rf /var/lib/apt/lists/*
# the tested openocd_riscv commit (a0220ad, 2025-03-10)
ARG OPENOCD_COMMIT=a0220ad302589de0e9ed41344ccf5a87118cf54b
RUN git clone https://github.com/SpinalHDL/openocd_riscv /openocd_riscv && cd /openocd_riscv && git checkout $OPENOCD_COMMIT && \
    (git submodule update --init --depth 1 || true) && ./bootstrap && \
    ./configure --enable-ftdi --disable-werror && \
    make -j8 && git log -1 --format='%h %ad' > /openocd_riscv/VERSION
RUN apt-get update && apt-get install -y --no-install-recommends binutils-riscv64-unknown-elf gdb-multiarch && rm -rf /var/lib/apt/lists/*
RUN apt-get update && apt-get install -y --no-install-recommends gcc-riscv64-unknown-elf && rm -rf /var/lib/apt/lists/*
