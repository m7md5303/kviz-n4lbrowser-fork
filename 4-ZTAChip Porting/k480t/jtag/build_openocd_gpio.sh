#!/bin/bash
# build_openocd_gpio.sh [prefix]: build openocd_riscv (SpinalHDL fork, the commit of the Dockerfile) natively with
# the linuxgpiod (GPIO bit-bang) adapter, e.g. on the Raspberry Pi that drives the card's JTAG, and install it to
# prefix (default ~/zta_k480t_tools/openocd); then use: JTAG_ADAPTER=gpio OPENOCD=<prefix>/bin/openocd ./ocd.sh ...
# Debian / Raspberry Pi OS packages: sudo apt install git build-essential autoconf automake libtool texinfo
#   pkg-config libyaml-dev libgpiod-dev libusb-1.0-0-dev
set -e
PREFIX=${1:-$HOME/zta_k480t_tools/openocd}
COMMIT=a0220ad302589de0e9ed41344ccf5a87118cf54b
SRC=$(dirname "$PREFIX")/openocd_riscv
[ -d "$SRC" ] || git clone https://github.com/SpinalHDL/openocd_riscv "$SRC"
cd "$SRC"
git checkout -q $COMMIT
git submodule update --init --depth 1 || true
./bootstrap
./configure --prefix="$PREFIX" --enable-linuxgpiod --disable-werror
grep -q '^#define BUILD_LINUXGPIOD 1' config.h || { echo "linuxgpiod not enabled (libgpiod-dev missing?)"; exit 1; }
make -j"$(nproc)"
make install
"$PREFIX/bin/openocd" --version
