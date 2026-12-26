#!/bin/bash
# ocd.sh <cfg/script.tcl> [OUT]: run an openocd_riscv script (VexRiscv debug over BSCANE2) on the card's JTAG.
#   JTAG_ADAPTER=hs2 (default): a Digilent HS2 selected by serial in cfg/usb_tentalab.cfg (edit it for another
#     cable); openocd_riscv from the docker image zta-openocd-riscv (Dockerfile). A Vivado hw_server must not hold it.
#   JTAG_ADAPTER=gpio: bit-banged on the TentaLab CM5 GPIO pins (cfg/gpio_tentalab.cfg), with a native
#     openocd_riscv built with linuxgpiod (build_openocd_gpio.sh): OPENOCD = its binary (default: openocd in PATH).
# The script runs with cfg/ as working directory (image paths are ../img, ../storetest, ...; grab.tcl writes
# ../$OUT.rgb = jtag/$OUT.rgb). OCD_TIMEOUT bounds the run (and kills the docker container): default 300 s, 1800 s
# with gpio (the ELF load takes ~11 min there).
S=$(cd "$(dirname "$0")" && pwd); export OUT="${2:-frame}"
case "${JTAG_ADAPTER:-hs2}" in
gpio)
  O=${OPENOCD:-openocd}
  [ -x "$(command -v "$O")" ] || { echo "ocd.sh: no openocd_riscv at '$O' (set OPENOCD, see build_openocd_gpio.sh)"; exit 1; }
  P=$(dirname "$(command -v "$O")")/../share/openocd/scripts
  cd "$S/cfg" && exec timeout -s KILL "${OCD_TIMEOUT:-1800}" "$O" -s "$P" -f gpio_tentalab.cfg -f "$S/$1" ;;
hs2)
  N=zta_ocd_$$
  timeout -s KILL "${OCD_TIMEOUT:-300}" docker run --rm --name "$N" --privileged -e OUT -v /dev/bus/usb:/dev/bus/usb \
    -v "$S":/w -w /w/cfg zta-openocd-riscv /openocd_riscv/src/openocd -s /openocd_riscv/tcl -f usb_tentalab.cfg -f "/w/$1"
  rc=$?; docker kill "$N" >/dev/null 2>&1; exit $rc ;;
*) echo "ocd.sh: JTAG_ADAPTER must be hs2 or gpio"; exit 1 ;;
esac
