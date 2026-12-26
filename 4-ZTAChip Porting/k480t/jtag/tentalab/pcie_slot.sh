#!/bin/sh
# pcie_slot.sh <port 1-4> [gen1|gen2]: (re)bring up the card behind a PI7C9X2G608 downstream port without rebooting.
#   port: 1 = FPGA0 (J14), 2 = FPGA1 (J15), 3 = FPGA2 (J22), 4 = FPGA3 (J37) -> bridge function 02:0<port>.0
#   1. clear LnkCtl2 Enter Compliance (bit 4; port 2 powers up with it set and only a power cycle clears it)
#   2. optionally set the target link speed (gen1 = 2.5 GT/s cap, gen2 = 5 GT/s)
#   3. remove the old device node, retrain the link (Link Disable pulse), rescan the bus
P=${1:?usage: pcie_slot.sh <port 1-4> [gen1|gen2]}; D=0000:02:0$P.0
case "$2" in gen1) T=1;; gen2) T=2;; "") T=;; *) echo "speed must be gen1 or gen2"; exit 1;; esac
[ -e /sys/bus/pci/devices/$D ] || { echo "no bridge port $D (is the CM5 PCIe link up?)"; exit 1; }
for d in /sys/bus/pci/devices/$D/0000:*:*; do [ -e "$d/remove" ] && echo 1 > "$d/remove"; done
if [ -n "$T" ]; then setpci -s $D CAP_EXP+30.w=000$T:001f; else setpci -s $D CAP_EXP+30.w=0000:0010; fi
setpci -s $D CAP_EXP+10.w=0010:0010; sleep 0.2; setpci -s $D CAP_EXP+10.w=0000:0010; sleep 1
echo 1 > /sys/bus/pci/rescan; sleep 0.5
echo "port $P ($D): LnkCtl2=$(setpci -s $D CAP_EXP+30.w) LnkSta=$(setpci -s $D CAP_EXP+12.w)"
lspci -nn -s $(setpci -s $D SECONDARY_BUS.b): 2>/dev/null | sed "s/^/  /"
lspci -vv -s $(setpci -s $D SECONDARY_BUS.b): 2>/dev/null | grep -m1 "LnkSta:" | sed "s/^\s*/  /"
