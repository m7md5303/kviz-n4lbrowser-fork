// iotest: bare-metal ZTAChip SoC I/O test (VexRiscv, runs from DDR3 at 0x0f100000, loaded over JTAG).
//  - prints a banner on the SoC UART (-> pcie_7x 16550 -> /dev/ttyS* on the PCIe host)
//  - echoes received characters, lower case converted to upper case
//  - led[3:0] = pushbutton[3:0] (BAR0 0x24 -> 0x20), prints "pb=N" when the buttons change
//  - camera emulator: frame buffers at CAM_BUF(0..3), prints "cam=N" when the current-frame index changes
// APB register map of this SoC build (soc.v gpio/uart APB decode, and what ztachip.elf accesses); it differs from
// upstream ztachip SW/src/soc.h. An address no APB slave claims never gets pready and stalls the CPU.
#define APB ((volatile unsigned int *)0xC0000000)
#define APB_LED              (0x00/4)
#define APB_PB               (0x08/4)
#define APB_UART_READ        (0x3C/4)
#define APB_UART_WRITE       (0x40/4)
#define APB_UART_READ_AVAIL  (0x44/4)
#define APB_UART_WRITE_AVAIL (0x48/4)
#define APB_CAMERA_ENABLE    (0x0C/4)
#define APB_CAMERA_CURR      (0x10/4)
#define APB_CAMERA_BUFFER    (0x14/4)   // 4 frame buffers, 640 x 480 x 3 bytes (+2 lines), as CameraInit()
#define CAM_BUF(n)           (0x0e000000u + (n) * 0x100000u)

static void putc_(char c) { while (APB[APB_UART_WRITE_AVAIL] == 0); APB[APB_UART_WRITE] = (unsigned char)c; }
static void puts_(const char *s) { while (*s) putc_(*s++); }
static void puthex(unsigned int v) { for (int i = 28; i >= 0; i -= 4) putc_("0123456789abcdef"[(v >> i) & 0xf]); }

void main(void) {
   unsigned int pb_last = 0xffffffff;
   volatile unsigned int *beat = (volatile unsigned int *)0x0f0ff000;   // heartbeat counter (read over JTAG)
   unsigned int cam_last = 0xffffffff, cam_changes = 0;
   puts_("\r\nZTAChip k480t iotest: UART echo (upper case), led = pushbutton, camera frames\r\n");
   for (int n = 0; n < 4; n++) APB[APB_CAMERA_BUFFER + n] = CAM_BUF(n);
   APB[APB_CAMERA_ENABLE] = 1;
   for (;;) {
      unsigned int pb = APB[APB_PB] & 0xf;
      (*beat)++;
      if (pb != pb_last) {
         APB[APB_LED] = pb;
         puts_("pb="); putc_("0123456789abcdef"[pb]); puts_("\r\n");
         pb_last = pb;
      }
      unsigned int cam = APB[APB_CAMERA_CURR];
      beat[1] = cam;
      if (cam != cam_last) {
         cam_last = cam; beat[2] = ++cam_changes;
         if (cam_changes <= 8 || (cam_changes & 63) == 0) { puts_("cam="); puthex(cam); puts_(" #"); puthex(cam_changes); puts_("\r\n"); }
      }
      if (APB[APB_UART_READ_AVAIL] != 0) {
         char c = (char)APB[APB_UART_READ];
         if (c >= 'a' && c <= 'z') c -= 32;
         putc_(c);
      }
   }
}
