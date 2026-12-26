ENTRY(_start)
SECTIONS {
   . = 0x0f100000;
   .text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) }
   .data : { *(.data*) *(.sdata*) *(.bss*) *(.sbss*) }
}
