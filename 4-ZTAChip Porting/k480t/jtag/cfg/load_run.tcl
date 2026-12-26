# load_run.tcl: soft-reset + halt the VexRiscv, load the ELF image chunks (img/load.tcl from elf2chunks.py) and
# start at the ELF entry 0x0 (what `load` + `continue` in the original gdb flow do; the reset PC is 0x80000000)
set SPINAL_SIM no
set MURAX_CPU0_YAML cpu0.yaml
source soc_init.cfg
targets saxon.cpu0
halt
cd ../img
set t0 [clock milliseconds]
source load.tcl
puts "load took [expr {([clock milliseconds] - $t0) / 1000.0}] s"
resume 0
puts "resumed at 0x0"
shutdown
