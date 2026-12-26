# symbol addresses (camera_last_read 0x4088, curr_video 0x408c, buffer_vga 0x6a58, buffer_camera 0x6a68, testcase 0x0c67eb98) are those of the shipped ztachip.elf
# grab.tcl: halt, dump the last displayed VGA frame (640x480 RGB) to ../$env(OUT).rgb, print testcase, resume
source attach.tcl
halt
mem2array bv 32 0x00006a58 4
mem2array cv 32 0x0000408c 1
mem2array tc 32 0x0c67eb98 1
set last [expr {($cv(0) + 3) % 4}]
set fb $bv($last)
puts [format "GRAB pc=%s curr_video=%d testcase=%d fb=0x%08x bufs=0x%08x 0x%08x 0x%08x 0x%08x" [reg pc] $cv(0) $tc(0) $fb $bv(0) $bv(1) $bv(2) $bv(3)]
if {$fb != 0} { dump_image ../$::env(OUT).rgb $fb [expr {640*480*3}] }
resume
shutdown
