#!/bin/bash
# tentalab_run.sh <bit> [elf | cfg/<script>.tcl]: TentaLab FPGA1 (K480T card behind the PI7C9X2G608, CM5 host at 192.168.123.7):
#  1. unload the pcie_7x UART driver on the Pi, program the FPGA + PERST + Gen1 slot bring-up
#     (~/FAcc/WP1-Baseboard/ibert/tl_uart.sh, Vivado hw_server), then stop that hw_server (frees the cable)
#  2. load ~/uart_repo_drv/pcie_7x_uart.ko (unchanged pcie_7x driver) and log the ZTAChip console to
#     ~/zta_k480t/console.log on the Pi (host/zta_console.py)
#  3. load the ELF over JTAG (openocd_riscv, VexRiscv BSCANE2) and start it, or run the given openocd script instead
BIT=$(realpath "${1:?usage: tentalab_run.sh <bit> [elf | cfg/<script>.tcl]}") || exit 1; ELF=${2:-}; J=$(cd "$(dirname "$0")" && pwd)
RUN=cfg/load_run.tcl; case "$ELF" in *.tcl) RUN=$ELF; ELF=;; esac
# lab specifics, override from the environment
PI=${PI:-pi@192.168.123.7}; PI_KEY=${PI_KEY:-$HOME/.ssh/id_rsa_windows}; TL_UART=${TL_UART:-$HOME/FAcc/WP1-Baseboard/ibert/tl_uart.sh}
PI_DRV=${PI_DRV:-'~/uart_repo_drv/pcie_7x_uart.ko'}   # path on the Pi
pi() { ssh -o ConnectTimeout=5 -o ServerAliveInterval=3 -o ServerAliveCountMax=5 -i "$PI_KEY" "$PI" "$@"; }
if [ -n "$ELF" ]; then python3 -I "$J/elf2chunks.py" "$ELF" "$J/img" || exit 1; fi
[ "$RUN" != cfg/load_run.tcl ] || [ -f "$J/img/load.tcl" ] || { echo "no img/load.tcl: pass the ELF (ztachip.elf) once"; exit 1; }
pi 'p=$(pgrep -f "[p]ython3 -u zta_console"); [ -n "$p" ] && sudo kill $p; sleep 1; sudo rmmod pcie_7x_uart 2>/dev/null; true'
"$TL_UART" "$BIT" 2>&1 | grep -E 'PROGRAMMED|LnkSta=' | head -2
for p in $(pgrep -x hw_server); do kill $p; done; sleep 2
pi 'mkdir -p zta_k480t'; scp -q -i "$PI_KEY" "$J/../host/zta_gpio.py" "$J/../host/zta_console.py" "$J/../host/zta_gui.py" "$PI:zta_k480t/"
pi "sudo insmod $PI_DRV;"'  sleep 1; t=$(dmesg | grep -oE "ttyS[0-9]+ at MMIO" | tail -1 | cut -d" " -f1); cd ~/zta_k480t; sudo python3 zta_gpio.py status | head -1; sudo nohup python3 -u zta_console.py /dev/$t 7200 > console.log 2>&1 & echo "console on $t"'
OCD_TIMEOUT=${OCD_TIMEOUT:-200} "$J/ocd.sh" "$RUN" 2>&1 | grep -A1 -E 'load took|resumed|PROBE|Error' | grep -vE 'Socket|^--' 
