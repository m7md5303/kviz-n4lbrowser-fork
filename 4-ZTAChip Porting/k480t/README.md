# ZTAChip on the YPCB-00338-1P1 (K480T) card: Kintex-7 xc7k480tffg1156-2, UberDDR3, PCIe

This directory ports the ZTAChip SoC + vision demo of `4-ZTAChip Porting` (the parent directory, used read-only:
`files/`, `uberfiles/`, `main.v`) from the AX7325B board to the YPCB-00338-1P1 Kintex-7 card. UberDDR3 drives DDR3
channel 0 (one byte lane), and a PCIe Gen1 x1 endpoint (regymm/pcie_7x) replaces the board UART and buttons: the
ZTAChip UART is a 16550 behind BAR0 (`/dev/ttyS*` on the PCIe host), and buttons, LEDs and status are BAR0 registers.
The ELF is loaded over JTAG (VexRiscv debug through BSCANE2).

| flow | configuration (defaults) | hardware result (TentaLab, CM5 host) |
|---|---|---|
| `Makefile.vivado` (Vivado 2023.2) | as delivered: double-pumped RAMs, clk_main 100 MHz, image ROM | PCIe, UART, DDR3, full vision demo |
| `Makefile.openxc7` (openXC7: docker image or nix) | double-pumped RAMs as delivered, clk_main 83.33 MHz (clock_x2 166.67 MHz), colour-bar camera, fixed DDR3 PHY | built in `regymm/openxc7:202611` (`--seed 3`, 5 h): PCIe, UART at 115200 both ways, buttons / LEDs, DDR3, TCM, CPU/JTAG stores, full vision demo (all 6 modes, correct classifier/detector output), reset |

## Requirements

- Vivado flow: Vivado 2023.2 with a license that covers the xc7k480t (the free Standard edition does not).
- openXC7 flow (license-free): docker with the image `regymm/openxc7:202611` (yosys 0.68, openXC7/nextpnr 42d06c5
  with the xc7k480t chip database built in, prjxray), or nix with flakes (pinned `github:openxc7/toolchain-nix`).
- Loading / debugging: docker (openocd_riscv image, `jtag/Dockerfile`), a Digilent HS2 (or other FT232H) JTAG cable,
  openFPGALoader. Tests: iverilog, python3. PCIe host: kernel headers for the `pcie_7x_uart` driver, picocom.

## Build

Run make in this directory (all paths are relative; the parent's name has a space, which make cannot handle in
absolute paths).

    source /opt/Xilinx/Vivado/2023.2/settings64.sh
    make -f Makefile.vivado                 # -> build_vivado/top.bit   (~15 min)
    make -f Makefile.openxc7 docker         # -> build_openxc7/top.bit  (hours: nextpnr router2)
    make -f Makefile.openxc7 nix            #    the same with the nix toolchain instead of docker
    make -f Makefile.vivado program         # openFPGALoader -c digilent_hs2, build_vivado/top.bit
    make -f Makefile.openxc7 program        #                             build_openxc7/top.bit

`make -f Makefile.openxc7 docker` runs `make -f Makefile.openxc7` inside `IMAGE` (default `regymm/openxc7:202611`)
as the calling user, with the parent directory mounted (fasm2frames + xc7frames2bit write the bitstream).
`make -f Makefile.openxc7 nix` does the same in the dev shell of `github:openxc7/toolchain-nix` at the commit in
`TOOLCHAIN` (yosys 0.67, nextpnr-himbaechel 1.0.0, fpga-as); its xc7k480t chip database is generated into
`chipdb/<toolchain commit>/` on first use (~10 min; not removed by `clean`). Inside either environment plain
`make -f Makefile.openxc7` works; the toolchain (`TOOLS=image|nix`) is part of `build_*/config`.

After programming, the PCIe host has to see the endpoint again: reset the slot / downstream port (PERST or a hot
reset) and rescan (`echo 1 | sudo tee /sys/bus/pci/rescan`; `lspci -d 10ee:0481`), or reboot the host.

Options (`common.mk`; changing one rebuilds everything, via `build_*/config`):

| option | values | meaning |
|---|---|---|
| `DPUMP` | `orig` (default), `single` | ZTAChip's double-pumped RAM wrappers as delivered, or single-clock replacements (below) |
| `CLK_MAIN_DIV` | 9..20: `10` (Vivado default), `12` (openXC7 default) | clk_main = 1000 MHz / N (100, 83.33 MHz, ...); the SoC UART and timer are rescaled to match. With `orig`, N must be even: clock_x2 = 2 x clk_main |
| `CAMERA` | `rom` (Vivado default), `pattern` (openXC7 default) | camera emulator image: the delivered 640x480 ROM (~135 RAMB36, makes openXC7 routing much slower), or `rtl/camera_rom_pattern.v` moving colour bars |
| `PHY` | `orig` (Vivado default), `k480t` (openXC7 default) | DDR3 PHY: delivered `uberfiles/ddr3_phy.v`, or `rtl/ddr3_phy_k480t.v` (needed for openXC7) |
| `BUILDDIR` | `build_<name>` | build directory (default `build_vivado` / `build_openxc7`) |

## What differs from the delivered design, and why

Board (all flows):
- **No DM pins** (tied low on this card): UberDDR3 implements `wstrb` only through DM, so every partial write would
  clobber the rest of the 64-bit word, and ZTAChip relies on partial writes (single 32-bit stores, and 2-beat bursts
  with partial strobes from the vision demo). `rtl/axi_rmw_nodm.v` sits between `soc_base` and UberDDR3: full-strobe
  bursts pass unchanged, everything else is written beat by beat, partial beats as read / merge / write.
- **UberDDR3 `BIST_MODE=0`**: the delivered controller's BIST writes per byte (needs DM); a BIST read error resets
  the controller, so calibration never completed.
- **HR banks, no ODELAYE2**: `ODELAY_SUPPORTED=0` with a 333 MHz @ 90 deg clock (`rtl/clk_mmcm_diff_k480t.v` adds
  CLKOUT6). DDR3 is MT41K256M8 (x8); with `BYTE_LANES=1` the SoC sees 256 MB, as on the AX7325B. `MICRON_SIM=0`.
- **PCIe instead of board UART / buttons** (`rtl/pcie_7x_top_uart_zta.v`, `rtl/k480t_top.v`), see "Host interface".

Yosys / openXC7 (all harmless for Vivado, so they are in every flow):
- **SoC power-on reset** (`soc_por` in `rtl/main_k480t.v`). `main.v` ties `soc_base`'s `clk_reset` / `SDRAM_reset`
  to 1 and relies on registers being initialised by configuration. Vivado turns async-reset values into flop INITs;
  yosys removes a constant-inactive async reset and leaves the flops uninitialised (63k of them), so the AXI write
  merge FIFO came up non-empty, sent W without AW, and every CPU store to DDR3 hung.
- **Camera emulator reset** (build-time patch, below). `soc.v` leaves the emulator's `rst_n` (`wire RESET`)
  undriven: Vivado ties it to 0 (no frames); tied to 1, Vivado folds the uninitialised `go_emu` flop to 1 and no frame
  ever starts (`tb/camera/`). It is now a power-on reset on `CAMERA_PCLK`.
- **RMW shim buffer `(* ram_style = "distributed" *)`**: otherwise yosys maps it to an SDP RAMB36E1 with
  WRITE_FIRST, which 7-series SDP does not support (a same-address read during a write returns garbage).

openXC7 only (`Makefile.openxc7` defaults):
- **`PHY=k480t`**: the delivered PHY builds the DQS / CK clocks as `!i_ddr3_clk` in fabric; nextpnr then feeds the
  I/O tiles' OCLK from fabric routing and DDR3 never calibrates. `rtl/ddr3_phy_k480t.v` = the delivered PHY + the
  upstream UberDDR3 fix 3efda30 (DQS OSERDES `IS_CLK_INVERTED`, CK from an ODDR). The Makefile stops if a fabric
  OCLK shows up in the FASM.
- **Double-pumped RAMs (`DPUMP`)**: five RAM wrappers in `soc.v` (`ram2r1w_*`, `ramw_*`, `ramw2_*`; `ram2r1w_4096_4096_12_12_32_32`
  is the CPU's TCM at 0x0-0x3fff) run their RAM on the 200 MHz `clock_x2` and use the 100 MHz clock as *data* (half /
  address select, write enable) and as the enable of a `SYNC_LATCH` (a LUT latch). Upstream does this to get 2 reads
  + 1 write out of a 2-port RAM, and to save block RAM on shallow memories. nextpnr does not time clock-as-data: the
  openXC7 build of the original hung the demo after ~10 s at 100 / 200 MHz, and a register-based rewrite of the
  double pumping broke the TCM (nextpnr's `-o hold-fix` found nothing). The same original-RAM placement with the MMCM
  re-divided in the bitstream to 83.33 / 166.67 MHz did run the demo correctly (TCM, stores, all modes), so that hang
  was most likely setup timing (nextpnr reported 68.7 MHz Fmax for clk_main), not the clock-as-data paths as such.
  So openXC7 keeps the delivered RAMs (`DPUMP=orig`) at 83.33 MHz. clock_x2 must then be 166.67 MHz, out of range
  for the DDR3 IDELAYCTRL (190-210 MHz), which therefore gets the 200 MHz oscillator directly. With nextpnr from
  toolchain-nix 68a64b21 the original RAMs also routed much faster (2.4 h against 15 h). The alternative,
  `DPUMP=single`, has every path timed: `scripts/patch_soc.py --singleclk` replaces each wrapper with
  plain single-clock RAMs on clk_main (`ram2r1w` = two RAM copies, one per read port, both written; `ramw`/`ramw2` =
  one full-width RAM): same read latency and the same read-first collision behaviour (derivation in the script,
  simulation in `tb/singleclk/`), at the cost of more block RAM. Yosys maps them all READ_FIRST.
- **`CLK_MAIN_DIV=12` (83.33 MHz)**: at 100 MHz the openXC7 bitstream runs but the accelerator computes wrong results
  (ImgClassifier 0.99 for every class), although nextpnr reports only the power-on-reset fanout as failing: its timing
  model is optimistic for this design. The same placement with clk_main at 71 or 83 MHz gave correct output.
  Two SoC blocks count clk_main cycles for real time: the UART (868 clocks per bit) and the APB TIME register
  (100000 clocks per ms, used by the firmware for time slices and fps). `scripts/patch_soc.py --clk-main-div`
  rescales both (`tb/clkdiv/`).

Build-time patch: both Makefiles build from `build_*/soc_k480t.v`, made by `scripts/patch_soc.py` from
`../files/soc.v` (camera reset always; `--singleclk` with `DPUMP=single`; UART / timer rescale when
`CLK_MAIN_DIV` != 10).
Each edit is anchored on exact text and counted, so a different `soc.v` makes the build fail instead of half-patching.

## Clocks

| source | pins | use |
|---|---|---|
| PCIe slot refclk 100 MHz | J8/J7 (MGTREFCLK0_116) | GTX + pipe MMCM -> `user_clk` 62.5 MHz: 16550, GPIO registers |
| 200 MHz differential oscillator | AH27/AH28 (bank 12) | `clk_mmcm_diff_k480t`: clock_x2 (200, or 2 x clk_main with `DPUMP=orig`) / clk_main 100 or 83.33 / 83.33 (UberDDR3 controller) / 333 + 333 @ 90 deg (DDR3) / 25 / 12.5 MHz; IDELAYCTRL reference 200 MHz (= clock_x2, or the oscillator through its own BUFG when clock_x2 is not 200 MHz) |

The two domains only meet at the UART lines and the GPIO registers (2-FF synchronised, quasi-static);
`set_clock_groups` makes the 200 MHz tree asynchronous to the PCIe clocks (nextpnr ignores it).

## Host interface (BAR0, 10ee:0481)

| offset | register |
|---|---|
| 0x00-0x1C | 16550 (regshift 2, 62.5 MHz clock, reset baud 115200), wired to ZTAChip's `uart_115200` |
| 0x20 GPIO_IN (RO) | [3:0] SoC `led`, [7:4] `vga_s`, [8] DDR3 calibrated, [9] MMCM locked, [10] a multi-beat write needed per-beat RMW (sticky), [31:16] RMW count |
| 0x24 GPIO_OUT (RW) | [3:0] SoC `pushbutton`, [8] reset (UberDDR3, RMW shim, clock MMCM and so the whole SoC) |
| 0x28 GPIO_IN2 (RO) | [15:0] multi-beat writes handled per beat, [31:16] last one's {awlen, awburst, 3'b0, awsize} |

    make -C pcie_7x/pcie_7x_uart && sudo insmod pcie_7x/pcie_7x_uart/pcie_7x_uart.ko  # unchanged pcie_7x driver
    picocom -b 115200 /dev/ttySx                     # the SoC console (dmesg: "ttySx at MMIO")
    sudo python3 host/zta_gpio.py [status|button <hex>|reset|watch]
    sudo python3 host/zta_console.py /dev/ttySx 86400 > host/console.log &   # console capture for the panel
    sudo python3 host/zta_gui.py                     # web panel on 127.0.0.1:8480 (ssh -L 8480:localhost:8480 ...)

The web panel shows the SoC LEDs / `vga_s` (with a 1 kHz trace), DDR3 / MMCM status and the RMW counters, has the
four push buttons (button 0 switches the vision demo mode), the reset, and the console (`host/console.log`; send
goes to the tty). Board LEDs: N30 yellow = PCIe link up, M30 green = DDR3 calibrated, P30 red = UART activity.

The reset (SW2 / R28, or BAR0 0x24[8], `zta_gpio.py reset`) resets UberDDR3, the RMW shim and the clock MMCM, and
through the SoC power-on reset the whole SoC including the CPU: reload the ELF afterwards.

## Running the ZTAChip program (`jtag/`)

`openocd_riscv` (SpinalHDL fork with the `vexriscv` target) runs in docker (`jtag/Dockerfile`, image
`zta-openocd-riscv`, also has the riscv gcc / binutils). The configs are ztachip's `tools/openocd` ones plus
`cfg/usb_tentalab.cfg` for a Digilent HS2 (selected by serial: edit it for your cable). A Vivado `hw_server` must not
hold the cable.

    docker build -t zta-openocd-riscv jtag/
    unzip "../software files/ztachip_elf_extract_me.zip"           # ztachip.elf
    python3 jtag/elf2chunks.py ztachip.elf jtag/img                 # once: image chunks + img/load.tcl
    jtag/ocd.sh cfg/load_run.tcl                                    # load (8.6 MB, ~55 s) and start the demo
    jtag/ocd.sh cfg/vars.tcl                                        # pc, camera frame, display buffer, demo mode
    jtag/ocd.sh cfg/grab.tcl frame && python3 jtag/rgb2png.py jtag/frame.rgb frame.png   # last displayed frame

`jtag/tentalab_run.sh <bit> [ztachip.elf | cfg/<script>.tcl]` does all of it on the TentaLab test rig from a PC with
the HS2 (program + PCIe bring-up with an external script, driver and console on the Pi host, load and run); it is
specific to that lab: override `PI`, `PI_KEY`, `PI_DRV` and `TL_UART` (the program + PERST + rescan script, not
included).

### JTAG from the PCIe host's GPIO pins (TentaLab CM5)

Without a USB cable, the PCIe host (a Raspberry Pi CM5 on TentaLab) can bit-bang the card's JTAG on four GPIO pins:
TCK GPIO16, TMS GPIO12, TDI GPIO21, TDO GPIO20 (gpiochip0). Both tools run natively on the Pi:

    openFPGALoader -c libgpiod --pins=21:20:16:12 top.bit       # TDI:TDO:TCK:TMS; ~190 s
    jtag/build_openocd_gpio.sh                                  # once: openocd_riscv + linuxgpiod -> ~/zta_k480t_tools/openocd
    JTAG_ADAPTER=gpio OPENOCD=~/zta_k480t_tools/openocd/bin/openocd jtag/ocd.sh cfg/storetest.tcl

`JTAG_ADAPTER=gpio` makes `ocd.sh` run that openocd with `cfg/gpio_tentalab.cfg` (linuxgpiod) instead of docker and
the HS2; the scripts are the same. The user needs access to `/dev/gpiochip0` (group gpio), no root. Bit-banging is
slow: ~13 KB/s over JTAG, so the 8.6 MB ELF load takes ~11 min and a frame grab ~2 min. Disconnect the HS2 from the
card: both would drive the JTAG lines. `jtag/tentalab/run.sh <bit | -> [ztachip.elf | cfg/<script>.tcl]` is the
whole flow on the Pi (program over GPIO, PERST by rebinding the CM5 PCIe controller, bridge check and slot bring-up
with the lab's `br5.sh` / `pcie_slot.sh`, driver, console capture to `host/console.log`, then the ELF or script);
it is specific to that rig (`PCIE_DRV`, `SLOT`, `JTAG_PINS`, `OPENOCD` from the environment).

- The demo needs ~1 min after the load before frames move. Push button 0 (`zta_gpio.py button 1`, then `0`) cycles
  ImgClassifier / ObjectDetect / EdgeDetect / PointOfInterest / MotionDetect / multitasking.
- `elf2chunks.py` writes what gdb `load` writes (allocated sections with contents, including `.ctors`; not the 200 MB
  NOBITS heap). `verify_image` is not supported by the vexriscv target.
- The reset PC is 0x80000000 and `mtvec` is hard-wired to 0x80000020, where nothing is mapped: any trap wedges the
  debug port until the FPGA is reprogrammed or the ELF is reloaded with `cfg/load_run.tcl` (soft reset). The TCM
  (0x0-0x3fff) is data only; test code runs from DDR3. DDR3 contents survive reprogramming.
- This SoC's APB map (0xC0000000..) is not upstream ztachip's `soc.h`: LED 0x00, buttons 0x08, camera 0x0C / 0x10 /
  0x14.., video 0x24.., UART read / write / read-avail / write-avail 0x3C / 0x40 / 0x44 / 0x48. An unclaimed APB
  address never gets `pready` and stalls the CPU. Do not read APB registers from openocd either: it hung the debug
  port.
- The camera image colours are garbled with `CAMERA=rom` on any board: `image_data.text` stores RGB555 low byte first,
  the camera block takes the first byte as the high byte. `camera_rom_pattern.v` emits clean colours.

## Tests

Simulation (iverilog):

    iverilog -g2012 -o tb.vvp tb/tb_axi_rmw_nodm.v rtl/axi_rmw_nodm.v && vvp tb.vvp   # RMW shim vs a no-DM memory
    tb/singleclk/run.sh      # patch_soc.py --singleclk wrappers == delivered double-pumped wrappers == golden model
    tb/clkdiv/run.sh         # patch_soc.py --clk-main-div keeps the SoC UART at 115200 baud and the timer at 1 ms
    tb/camera/               # camera emulator + camera block (see the header of tb_camera.v)

Hardware: see the next section.

## Verifying a bitstream on hardware

Setup: the card in a PCIe slot of a Linux host (below "host"), a Digilent HS2 on the card's JTAG header, connected to
the machine with docker that runs `jtag/` (it can be the host). Build the openocd image, the test programs and the
ELF chunks once:

    docker build -t zta-openocd-riscv jtag/
    jtag/storetest/build.sh && jtag/iotest/build.sh
    unzip "../software files/ztachip_elf_extract_me.zip" && python3 jtag/elf2chunks.py ztachip.elf jtag/img

1. Program and re-enumerate. `make -f Makefile.openxc7 program` (or `Makefile.vivado`), then on the host make the
   endpoint visible again (reset / rescan the slot, or reboot) and check it:

       lspci -d 10ee:0481                       # one device
       sudo python3 host/zta_gpio.py            # calib=1 mmcm_locked=1

   LEDs: yellow (N30) = PCIe link, green (M30) = DDR3 calibrated. calib=0 means the DDR3 PHY does not work (see
   `PHY`); no device means PCIe (or that the host was not re-enumerated).
2. Console. On the host:

       make -C pcie_7x/pcie_7x_uart && sudo insmod pcie_7x/pcie_7x_uart/pcie_7x_uart.ko
       dmesg | grep 'ttyS.*MMIO'                # -> /dev/ttySx
       picocom -b 115200 /dev/ttySx             # keep it open for steps 3 and 5

3. Memory and CPU tests over JTAG (each prints its result; seconds each):

       jtag/ocd.sh cfg/tcmtest.tcl     # TT words 11223344 55667788 99aabbcc ddeeff00, TT part 5a00beef,
                                       # TT 0x100 a5a5a5a5 (TCM word / halfword / byte writes)
       jtag/ocd.sh cfg/storetest.tcl   # STORETEST PASS (CPU word / half / byte stores to DDR3 through the RMW shim
                                       # and to the TCM, plus JTAG stores); FAIL lists the bad words
       jtag/ocd.sh cfg/iotest.tcl      # IOTEST pc=0x0f10.... (bare-metal test running from DDR3)

   With iotest running, the console shows `ZTAChip k480t iotest: UART echo (upper case), ...`; typed text comes
   back in upper case (both UART directions at 115200 baud, i.e. the clk_main rescale is right);
   `sudo python3 host/zta_gpio.py button 5` prints `pb=5` and `zta_gpio.py` then shows led=5; `cam=... #...`
   lines show camera frames arriving. Set the buttons back with `button 0`.
4. The vision demo:

       jtag/ocd.sh cfg/load_run.tcl    # load ztachip.elf (8.6 MB, ~55 s; soft-resets the CPU) and run it

   wait 1-2 minutes, then repeat a few times, ~30 s apart:

       jtag/ocd.sh cfg/vars.tcl        # VARS pc=... cam_last=... curr_video=... testcase=N

   pc, cam_last (0..3) and curr_video must keep changing; a constant pc and cam_last means the demo hung.
5. Check the computed results, not only that it runs. Grab the displayed frame in ImgClassifier (testcase=0) and
   ObjectDetect (testcase=1) mode. The mode lives in DDR3, so after a reload the demo starts in the mode it was in
   (0 only on a cold board); `vars.tcl` / `grab.tcl` print it, and button 0 steps 0 -> 1 -> ... -> 5 -> 0:

       sudo python3 host/zta_gpio.py button 1; sudo python3 host/zta_gpio.py button 0    # next mode
       # wait ~40 s, until the mode has switched
       jtag/ocd.sh cfg/grab.tcl tc0 && python3 jtag/rgb2png.py jtag/tc0.rgb tc0.png   # when it printed testcase=0
       jtag/ocd.sh cfg/grab.tcl tc1 && python3 jtag/rgb2png.py jtag/tc1.rgb tc1.png   # when it printed testcase=1

   Correct: tc0.png has five labels with plausible, different scores (around 0.4-0.5 for the colour-bar pattern),
   which change between grabs; tc1.png has red boxes with labels around 0.6-0.8. Wrong (timing failure in the
   accelerator): every class at 0.99, or the same frame forever. Cycling on through the six modes (EdgeDetect,
   PointOfInterest, MotionDetect, multitasking) is optional.
6. Optional, reset: `sudo python3 host/zta_gpio.py reset`, then `jtag/ocd.sh cfg/vars.tcl` shows pc=0x80000000
   (the CPU was reset with the rest of the SoC); reload with step 4.

On the TentaLab rig, `jtag/tentalab_run.sh <bit> cfg/storetest.tcl` (or `ztachip.elf`) does steps 1-2 and the run
from a PC with the HS2; on the CM5 itself, with GPIO JTAG, `jtag/tentalab/run.sh` (above) does, and the commands
above work there with `JTAG_ADAPTER=gpio`.

## Files

- `Makefile.vivado`, `Makefile.openxc7`, `common.mk` (sources, options, soc.v patch rule), `scripts/vivado.tcl`,
  `scripts/patch_soc.py`.
- `rtl/k480t_top.v` board top; `rtl/main_k480t.v` from `../main.v` (header lists the changes);
  `rtl/clk_mmcm_diff_k480t.v` from `../files/clk_mmcm_diff.v` (+ CLKOUT6, `K480T_CLK_MAIN_DIV`);
  `rtl/axi_rmw_nodm.v` RMW shim; `rtl/ddr3_phy_k480t.v` delivered PHY + upstream fix; `rtl/camera_rom_pattern.v`;
  `rtl/pcie_7x_top_uart_zta.v` from `pcie_7x/src/uart16550/pcie_7x_top_uart.v` (header lists the diff: status /
  GPIO registers, 16550 at 115200, MSI vector 0).
- `pcie_7x/`: unmodified files from regymm/pcie_7x (commit in `pcie_7x/SOURCE`): the sources used here, the K480T
  constraints (`pcie_7x_ypcb_k480t.xdc`: PCIe, LEDs) and the UART driver. Its two Makefiles are upstream's and need
  files not copied here; they are not used. `rtl/pcie_7x_top_uart_zta.v` must stay instantiated as
  `pcie_7x_top_aximm_i` so the clock constraints of that XDC apply.
- `k480t_zta.xdc`: DDR3 channel 0 lane 0 + address / command (from UberDDR3's `ypcb_00338_1p1` example), 200 MHz
  clock, SW2, INTERNAL_VREF, configuration, clock groups.
- `host/`: BAR0 GPIO tool, UART console capture, web control panel (Python standard library).
- `jtag/`: openocd docker image, configs and scripts, ELF loader, frame grabber, test programs, TentaLab runner;
  `cfg/gpio_tentalab.cfg`, `build_openocd_gpio.sh` and `tentalab/` (runner + bridge scripts) for GPIO JTAG on the CM5.
- `tb/`: testbenches above.

## Notes and known issues

- Vivado (`DPUMP=orig`, 100 MHz, default options): setup met (WNS +0.009 ns, the clk_main <-> clk_uber FIFOs in
  `axi_merge`); 586 hold violations (WHS -0.40 ns), all `SYNC_LATCH` outputs
  (enable = clk_main) into clk_main flops, inherent to the delivered RAM wrappers (the AX7325B design has them too);
  the demo works. `DPUMP=single` removes them.
- openXC7: the only failing clk_main path nextpnr reports (57.6 MHz in the tested build) is the power-on-reset
  release fanout across the chip (quasi-static); do not trust its margins on this design anyway (see
  `CLK_MAIN_DIV`). Routing time depends a lot on the placement: 2-15 h, and some seeds do not converge (the
  default seed in the 202611 image stalled at ~4600 overused wires after 25 h; hence `--seed 3` in `PNR_ARGS`).
  The `CAMERA=rom` build may not converge at all.
- nextpnr (openXC7/nextpnr up to at least 12b4fb47, the toolchain-nix pin) does not use the PCIE_2_1 input delays
  that Vivado routes through (PCIE_INT_INTERFACE); without them 64-bit MSI behind a PCIe switch wedged the link.
  The pcie_7x copy (e57d00a) works around it in the design: `oxc7_hold_buf` in `pcie_block.v` puts a kept LUT1 on
  those 216 inputs (TRN TX data / control, MIM RX / TX read data, CFGINTERRUPT); yosys keeps all of them.
- Banks 14/15 are 1.8 V on the board, but the verified `pcie_7x_ypcb_k480t.xdc` uses LVCMOS33 there, so SW2 (R28)
  does too. AC24 is the board reset input (unused).
- `pcie_7x_ypcb_k480t.xdc` creates a clock on `PIPE_TXOUTCLK_OUT`, which does not exist in this netlist, so 92
  GTX / PIPE registers are untimed in Vivado (same in pcie_7x's own K480T build).
