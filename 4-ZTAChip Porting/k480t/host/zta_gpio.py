#!/usr/bin/env python3
"""ZTAChip GPIO over PCIe (k480t_top BAR0 0x20 / 0x24), next to the 16550 UART at 0x00-0x1C.

  sudo ./zta_gpio.py                 # show status
  sudo ./zta_gpio.py button a        # pushbutton[3:0] = 0xa (hex digit, held until changed)
  sudo ./zta_gpio.py reset           # pulse GPIO_OUT[8]: resets UberDDR3, RMW shim, MMCM and so the SoC/CPU
  sudo ./zta_gpio.py watch           # print status changes (led / vga_s)

The UART itself is used through pcie_7x/pcie_7x_uart (kernel 8250 driver), e.g. picocom -b 115200 /dev/ttyS4.
"""
import mmap, os, struct, sys, time, glob

VENDOR, DEVICE = 0x10ee, 0x0481
GPIO_IN, GPIO_OUT, GPIO_IN2 = 0x20, 0x24, 0x28


def find_dev():
    for d in glob.glob('/sys/bus/pci/devices/*'):
        try:
            v = int(open(d + '/vendor').read(), 16)
            p = int(open(d + '/device').read(), 16)
        except OSError:
            continue
        if (v, p) == (VENDOR, DEVICE):
            return d
    sys.exit('no %04x:%04x device found' % (VENDOR, DEVICE))


class Bar:
    def __init__(self, dev):
        self.fd = os.open(dev + '/resource0', os.O_RDWR | os.O_SYNC)
        self.m = mmap.mmap(self.fd, 4096, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE)

    def rd(self, off):
        return struct.unpack('<I', self.m[off:off + 4])[0]

    def wr(self, off, val):
        self.m[off:off + 4] = struct.pack('<I', val & 0xffffffff)


def status(v):
    return ('led=%x vga_s=%x calib=%d mmcm_locked=%d burst_partial=%d rmw_count=%d'
            % (v & 0xf, (v >> 4) & 0xf, (v >> 8) & 1, (v >> 9) & 1, (v >> 10) & 1, v >> 16))


def status2(v):
    i = v >> 16
    return ('pburst_count=%d last: awlen=%d awburst=%d awsize=%d' % (v & 0xffff, i >> 8, (i >> 6) & 3, i & 7))


def main():
    bar = Bar(find_dev())
    cmd = sys.argv[1:] or ['status']
    if cmd[0] == 'status':
        print(status(bar.rd(GPIO_IN)), ' out=%08x' % bar.rd(GPIO_OUT))
        print(status2(bar.rd(GPIO_IN2)))
    elif cmd[0] == 'button':
        out = bar.rd(GPIO_OUT)
        bar.wr(GPIO_OUT, (out & ~0xf) | (int(cmd[1], 16) & 0xf))
    elif cmd[0] == 'reset':
        out = bar.rd(GPIO_OUT)
        bar.wr(GPIO_OUT, out | 0x100)
        time.sleep(0.1)
        bar.wr(GPIO_OUT, out & ~0x100)
    elif cmd[0] == 'watch':
        last = None
        while True:
            v = bar.rd(GPIO_IN) & 0x7ff
            if v != last:
                print(time.strftime('%H:%M:%S'), status(v))
                last = v
            time.sleep(0.05)
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main()
