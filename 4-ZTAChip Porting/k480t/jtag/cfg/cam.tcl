# symbol addresses (camera_last_read 0x4088, curr_video 0x408c, buffer_vga 0x6a58, buffer_camera 0x6a68, testcase 0x0c67eb98) are those of the shipped ztachip.elf
source attach.tcl
halt
mem2array bc 32 0x6a68 4
mem2array cc 32 0x4090 1
puts [format "CAM bufs 0x%08x 0x%08x 0x%08x 0x%08x cur_cap 0x%08x" $bc(0) $bc(1) $bc(2) $bc(3) $cc(0)]
for {set i 0} {$i < 4} {incr i} { if {$bc($i) != 0} { puts "CAM $i [mdw [expr {$bc($i) + 640*240*3}] 8]" } }
resume
shutdown
