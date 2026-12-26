# storetest.tcl: soft-reset + halt the VexRiscv, run storetest/storetest.bin (CPU word/half/byte stores to DDR3 and
# TCM), check its result word, then JTAG word/half/byte stores to DDR3 and the TCM. Prints STORETEST PASS / FAIL.
# Overwrites DDR3 at 0x0f100000 and 0x0f200000 and the TCM at 0x3000-0x3110 (reload the ELF afterwards).
set SPINAL_SIM no
set MURAX_CPU0_YAML cpu0.yaml
source soc_init.cfg
targets saxon.cpu0
halt
set fail 0
proc word {addr} { mem2array v 32 $addr 1; return $v(0) }
proc check {what got exp} {
  global fail
  if {$got != $exp} { set fail 1; puts [format "STORETEST %-12s 0x%08x expected 0x%08x  BAD" $what $got $exp] } \
  else { puts [format "STORETEST %-12s 0x%08x ok" $what $got] }
}
mww 0x3000 0
load_image ../storetest/storetest.bin 0x0f200000 bin
resume 0x0f200000
sleep 200
halt
check "cpu result" [word 0x3000] 0x600d600d
check "cpu ddr" [word 0x3004] 0x12345678
check "cpu tcm" [word 0x3010] 0x1234a578
# JTAG (debug-bus) stores: DDR3 word / half / byte, TCM word / byte
mww 0x0f100040 0x13579bdf
mww 0x0f100044 0x2468ace0
mwh 0x0f100046 0x5555
mwb 0x0f100044 0xc3
check "jtag ddr w" [word 0x0f100040] 0x13579bdf
check "jtag ddr hb" [word 0x0f100044] 0x5555acc3
mww 0x3100 0x11223344
mwb 0x3102 0x99
check "jtag tcm" [word 0x3100] 0x11993344
puts [expr {$fail ? "STORETEST FAIL" : "STORETEST PASS"}]
shutdown
