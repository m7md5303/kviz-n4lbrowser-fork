#!/usr/bin/env python3
"""zta_console.py <tty> [seconds] [send]: hold the pcie_7x 16550 open at 115200 raw, print what ZTAChip sends,
optionally send a string (\\r\\n appended) after 1 s, and report the MSI count of the port's IRQ while it was open."""
import os, sys, termios, time, re

tty = sys.argv[1]; T = float(sys.argv[2]) if len(sys.argv) > 2 else 5; send = sys.argv[3] if len(sys.argv) > 3 else None
fd = os.open(tty, os.O_RDWR | os.O_NOCTTY)
a = termios.tcgetattr(fd)
a[0] = 0; a[1] = 0; a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; a[3] = 0; a[4] = a[5] = termios.B115200
a[6][termios.VMIN] = 0; a[6][termios.VTIME] = 1
termios.tcsetattr(fd, termios.TCSANOW, a)


IRQ = open('/sys/class/tty/%s/irq' % os.path.basename(tty)).read().strip()


def irq_count():
    for l in open('/proc/interrupts'):
        f = l.split()
        if f and f[0] == IRQ + ':':
            return IRQ, sum(int(x) for x in f[1:] if x.isdigit())
    return IRQ, 0


irq, c0 = irq_count()
rx = b''; t0 = time.time(); sent = False
while time.time() - t0 < T:
    if send is not None and not sent and time.time() - t0 > 1:
        os.write(fd, send.encode() + b'\r\n'); sent = True
    d = os.read(fd, 4096)
    if d:
        rx += d; sys.stdout.write(d.decode('latin-1')); sys.stdout.flush()
irq, c1 = irq_count()
print(f'\n--- {len(rx)} bytes in {T:.0f} s, irq {irq}: {c1 - c0} interrupts')
