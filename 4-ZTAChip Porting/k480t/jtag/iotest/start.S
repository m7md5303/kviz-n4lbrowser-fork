   .section .text.start
   .globl _start
_start:
   li sp, 0x0f1f0000
   call main
1: j 1b
