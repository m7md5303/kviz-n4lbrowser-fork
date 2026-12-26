ENTRY(_start)
SECTIONS { . = 0x0f200000; .text : { *(.text.start) *(.text*) } }
