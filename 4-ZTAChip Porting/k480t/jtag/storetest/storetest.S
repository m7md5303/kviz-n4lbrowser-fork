# storetest: CPU load/store check, runs from DDR3 at 0x0f200000 (the TCM at 0-0x3fff is data only, not on the I-bus).
# Stores word / half / byte to DDR3 (every one is a partial write -> read-modify-write in axi_rmw_nodm, the board
# has no DM pins) and to the TCM, reads everything back and leaves the results in the TCM at 0x3000 for
# cfg/storetest.tcl to check: 0x3000 = 0x600d600d when all read-backs matched, else 0x0bad0bad; 0x3004.. = values.
   .section .text.start
   .globl _start
_start:
   li   s0, 0x0f100000          # DDR3 scratch
   li   s1, 0x00003000          # TCM results
   li   s2, 0x00003100          # TCM scratch
   li   t0, 0x12345678
   sw   t0, 0(s0)               # DDR3 word
   li   t1, 0xbeef
   sh   t1, 4(s0)               # DDR3 half (low)
   li   t1, 0x5a
   sb   t1, 7(s0)               # DDR3 byte (top)
   li   t1, 0x0bad0000
   sw   t1, 8(s0)
   li   t1, 0x00c3
   sh   t1, 10(s0)              # DDR3 half (high)
   sw   t0, 0(s2)               # TCM word
   li   t1, 0xa5
   sb   t1, 1(s2)               # TCM byte
   fence
   lw   a0, 0(s0)               # expect 0x12345678
   lw   a1, 4(s0)               # expect 0x5a??beef: byte 6 is whatever was there; check bytes 0,1,3 below
   lw   a2, 8(s0)               # expect 0x00c30000
   lw   a3, 0(s2)               # expect 0x1234a578
   sw   a0, 4(s1)
   sw   a1, 8(s1)
   sw   a2, 12(s1)
   sw   a3, 16(s1)
   li   t2, 0x0bad0bad
   bne  a0, t0, 9f
   li   t1, 0xffff
   and  t3, a1, t1
   li   t1, 0xbeef
   bne  t3, t1, 9f
   srli t3, a1, 24
   li   t1, 0x5a
   bne  t3, t1, 9f
   li   t1, 0x00c30000
   bne  a2, t1, 9f
   li   t1, 0x1234a578
   bne  a3, t1, 9f
   li   t2, 0x600d600d
9: sw   t2, 0(s1)
1: j    1b
