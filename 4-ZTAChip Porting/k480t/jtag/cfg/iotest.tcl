# iotest.tcl: soft-reset + halt the VexRiscv, load iotest/iotest.bin (iotest/build.sh) at 0x0f100000 and start it there
set SPINAL_SIM no
set MURAX_CPU0_YAML cpu0.yaml
source soc_init.cfg
targets saxon.cpu0
halt
load_image ../iotest/iotest.bin 0x0f100000 bin
puts "IOTEST loaded: [mdw 0x0f100000 2]"
resume 0x0f100000
sleep 500
halt
puts "IOTEST pc=[reg pc] beat=[mdw 0x0f0ff000 1]"
resume
shutdown
