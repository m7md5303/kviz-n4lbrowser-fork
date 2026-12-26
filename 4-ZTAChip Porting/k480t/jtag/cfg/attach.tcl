# attach to the running VexRiscv without resetting it (soc_init.cfg does soft_reset_halt)
set SPINAL_SIM no
set MURAX_CPU0_YAML cpu0.yaml
target create saxon.cpu0 vexriscv -endian little -chain-position $TAP_NAME -coreid 0 -dbgbase 0xFFB80000
vexriscv readWaitCycles 40
vexriscv cpuConfigFile $MURAX_CPU0_YAML
vexriscv jtagMapping 3 3 0 1 2 2
targets saxon.cpu0
poll_period 50
init
