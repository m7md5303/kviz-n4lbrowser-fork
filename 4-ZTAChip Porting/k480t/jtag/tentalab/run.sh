#!/bin/bash
# tentalab/run.sh <bit | -> [ztachip.elf | cfg/<script>.tcl]: the whole flow ON the TentaLab CM5 (Raspberry Pi),
# with the card's JTAG bit-banged on the CM5 GPIO pins (no HS2 cable). Run as a sudo-capable user in the gpio group.
#  1. program the FPGA1 card over GPIO JTAG (openFPGALoader -c libgpiod, ~3 min); "-" skips programming
#  2. PCIe: PERST by rebinding the CM5 PCIe controller, check the PI7C9X2G608 bridge over SMBus (br5.sh), bring up
#     bridge port 2 at Gen1 (pcie_slot.sh; the slot lane is bodged), list 10ee:0481
#  3. load the pcie_7x UART driver (PCIE_DRV) and capture the ZTAChip console to host/console.log (pid in
#     host/console.pid)
#  4. with an ELF: convert it to img/ chunks (elf2chunks.py), load it over JTAG and start it (cfg/load_run.tcl);
#     with a .tcl: run that openocd script instead (e.g. cfg/storetest.tcl); default: cfg/load_run.tcl with img/
#     (GPIO bit-bang moves ~10 KB/s: the 8.6 MB demo load takes ~15 min)
# Lab-specific (override from the environment): PCIE_DRV (pcie_7x_uart.ko built for the running kernel),
# OPENOCD (openocd_riscv with linuxgpiod, ../build_openocd_gpio.sh), JTAG_PINS (TDI:TDO:TCK:TMS), SLOT (bridge port).
J=$(cd "$(dirname "$0")/.." && pwd); K=$(dirname "$J"); T=$J/tentalab
BIT=${1:?usage: run.sh <bit | -> [ztachip.elf | cfg/<script>.tcl]}; ARG=${2:-}
PCIE_DRV=${PCIE_DRV:-$HOME/zta_k480t/bin/pcie_7x_uart.ko}
export OPENOCD=${OPENOCD:-$HOME/zta_k480t_tools/openocd/bin/openocd} JTAG_ADAPTER=gpio
JTAG_PINS=${JTAG_PINS:-21:20:16:12}; SLOT=${SLOT:-2}
RUN=cfg/load_run.tcl; ELF=; case "$ARG" in *.tcl) RUN=$ARG;; "") ;; *) ELF=$ARG;; esac
if [ -n "$ELF" ]; then python3 -I "$J/elf2chunks.py" "$ELF" "$J/img" || exit 1; fi
[ "$RUN" != cfg/load_run.tcl ] || [ -f "$J/img/load.tcl" ] || { echo "no img/load.tcl: pass the ELF (ztachip.elf) once"; exit 1; }
[ -f "$PCIE_DRV" ] || { echo "no driver module $PCIE_DRV (set PCIE_DRV)"; exit 1; }

# stop the console capture and unload the driver before the device goes away
[ -f "$K/host/console.pid" ] && sudo kill "$(cat "$K/host/console.pid")" 2>/dev/null; rm -f "$K/host/console.pid"
sudo rmmod pcie_7x_uart 2>/dev/null
PORT=$(printf '0000:02:%02x.0' "$SLOT")
for d in /sys/bus/pci/devices/$PORT/0000:*:*; do [ -e "$d/remove" ] && echo 1 | sudo tee "$d/remove" >/dev/null; done

if [ "$BIT" != - ]; then
  s=$(date +%s)
  openFPGALoader -c libgpiod --pins="$JTAG_PINS" "$BIT" 2>&1 | grep -E 'done|rror' | tail -2
  echo "programmed $(basename "$BIT") in $(( $(date +%s) - s )) s"
fi

ls /dev/i2c-5 >/dev/null 2>&1 || sudo dtoverlay i2c-gpio i2c_gpio_sda=38 i2c_gpio_scl=39 bus=5 i2c_gpio_delay_us=5
sleep 1
cd /sys/bus/platform/drivers/brcm-pcie && { echo 1000110000.pcie | sudo tee unbind >/dev/null; sleep 2
  echo 1000110000.pcie | sudo tee bind >/dev/null; sleep 6; }
id=$(sudo "$T/br5.sh" 0 0x00); [ "$id" = b60812d8 ] || { echo "bridge not answering on SMBus ($id)"; exit 1; }
sudo timeout 20 "$T/pcie_slot.sh" "$SLOT" gen1 | grep -E 'LnkSta=|10ee'
lspci -d 10ee:0481 | grep -q . || { echo "no 10ee:0481 behind the bridge"; exit 1; }

sudo insmod "$PCIE_DRV" && sleep 1
TTY=$(dmesg | grep -oE 'ttyS[0-9]+ at MMIO' | tail -1 | cut -d' ' -f1)
cd "$K/host" && sudo python3 zta_gpio.py status | head -1
sudo sh -c "nohup python3 -u zta_console.py /dev/$TTY 86400 > console.log 2>&1 & echo \$! > console.pid"
echo "console /dev/$TTY -> $K/host/console.log"

cd "$J" && OCD_TIMEOUT=${OCD_TIMEOUT:-2400} ./ocd.sh "$RUN" 2>&1 | grep -E 'load took|resumed|STORETEST (PASS|FAIL)|BAD|^TT |IOTEST|VARS|GRAB|Error: [^E]'
