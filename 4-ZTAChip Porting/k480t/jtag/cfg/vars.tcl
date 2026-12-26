# symbol addresses (camera_last_read 0x4088, curr_video 0x408c, buffer_vga 0x6a58, buffer_camera 0x6a68, testcase 0x0c67eb98) are those of the shipped ztachip.elf
source attach.tcl
halt
set pc [lindex [split [string trim [reg pc]] " "] end]
set ra [lindex [split [string trim [reg x1]] " "] end]
mem2array v 32 0x4084 4
mem2array tc 32 0x0c67eb98 1
puts [format "VARS pc=%s ra=%s cam_last=%d curr_video=%d testcase=%d" $pc $ra $v(1) $v(2) $tc(0)]
resume
shutdown
