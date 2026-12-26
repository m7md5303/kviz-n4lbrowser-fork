#!/bin/sh
# Bridge (PI7C9X2G608, SMBus mode, addr 0x68, bus 5) config register access. Needs REFCLK running.
#   br5.sh <port> <reg>            -> read  32-bit reg (prints hex)
#   br5.sh <port> <reg> <value>    -> write 32-bit reg
p=$1; a=$(($2))
b1=$(( p >> 1 )); b2=$(( ((p & 1) << 7) | (0xf << 2) | ((a >> 10) & 3) )); b3=$(( (a >> 2) & 0xff ))
T=/usr/sbin/i2ctransfer
if [ -n "$3" ]; then v=$(($3))
  $T -y 5 w10@0x68 0xBE 0x08 0x03 $b1 $b2 $b3 $(( (v>>24)&255 )) $(( (v>>16)&255 )) $(( (v>>8)&255 )) $(( v&255 ))
else
  $T -y 5 w6@0x68 0xBA 0x04 0x04 $b1 $b2 $b3 && $T -y 5 w1@0x68 0xBD r5 2>&1 | awk "{printf \"%s%s%s%s\n\", \$2,\$3,\$4,\$5}" | sed "s/0x//g"
fi
