#!/usr/bin/env python3
"""patch_soc.py [--singleclk] [--clk-main-div N] <files/soc.v> <out soc_k480t.v>

Build-time copy of ZTAChip's generated files/soc.v for the K480T builds (files/soc.v itself is never modified).
Every edit is anchored on exact text and counted, so a different soc.v fails loudly instead of being half-patched.

1. Camera emulator power-on reset (always). soc.v ties camera_emu's rst_n to `wire RESET`, which nothing drives.
   Vivado makes it 0 (emulator held in reset, no frames); tied to 1, Vivado folds the emulator's uninitialised
   go_emu flop to constant 1 and no frame ever starts (tb/camera/tb_camera.v shows both). Here RESET is low for
   8 CAMERA_PCLK cycles after configuration, then high: defined behaviour in every flow.

2. --singleclk: replaces ZTAChip's five double-pumped RAM wrappers (HW/src/util/ram2r1w.vhd, ramw.vhd, ramw2.vhd
   upstream; ram2r1w_4096_4096_12_12_32_32 is the CPU TCM) with single-clock equivalents on the 1x `clock`;
   `clock_x2` is left unconnected inside them. The originals use the 1x clock as data (address/half select, write
   enable) and as the enable of a SYNC_LATCH (a LUT3 latch) on RAMs clocked by clock_x2. nextpnr does not time
   clock-as-data, and openXC7 builds of the original failed on hardware (demo hang; a register-based rewrite of
   the double pumping broke the TCM). After this patch every RAM path is an ordinary 1x path.

   Why upstream double-pumps: ramw/ramw2 split each word into two halves at twice the depth so shallow memories
   waste less block RAM (config.vhd min_mem_depth_c); ram2r1w gets 2 reads + 1 write per cycle out of a 2-port
   RAM. The xc7k480t has far more block RAM than this design uses, so the replacements just spend more of it:
   ram2r1w becomes two RAM copies (one per read port, both written), ramw/ramw2 one full-width RAM.

   Equivalence (memory_sdpram[_be]: synchronous read, 1 cycle latency, read-first on a same-edge collision).
   Inputs presented during 1x cycle k-1 = W/A_{k-1}; consumers sample the outputs at 1x edge k+1.
     original ram2r1w: W_{k-1} is written at the clock_x2 edge mid-cycle k; read1 (address1_b, at 1x edge k, held
       by the latch) and read2 (address2_r, mid-cycle k, read-first against W_{k-1}) both return mem with W_<=k-2.
     original ramw/ramw2: upper half of W_{k-1} written at edge k, lower half mid-cycle k; the upper half is read
       at edge k and the lower half mid-cycle k, each read-first against its own half: q = mem with W_<=k-2.
     replacement: one 1x RAM per read port, writing the live inputs at edge k (= W_{k-1}) and reading the live
       address at edge k, read-first: returns mem with W_<=k-2 at edge k+1. Same values, latency, collision rule.
   tb/singleclk/ checks this by simulation against the original wrappers (with clock-as-data delay and RAM
   clock-to-out), including same-address read/write collisions and partial byte enables.

3. --clk-main-div N: clk_main = 1000 MHz VCO / N (rtl/clk_mmcm_diff_k480t.v, `K480T_CLK_MAIN_DIV`). Two SoC
   blocks count clk_main cycles for real time, and for N != 10 both are rescaled (N = 10 leaves soc.v unchanged):
   - uart_115200: 868 cycles per bit (115200 baud at 100 MHz) and a half-bit start offset, so the SoC UART stays
     at the 115200 baud the 16550 behind BAR0 expects (tb/clkdiv/);
   - timer (the APB TIME register, milliseconds; the firmware's MPY_GetTimeMsec and NeuralNet time slices):
     100000 cycles per tick, so a tick stays 1 ms (tb/clkdiv/).
"""
import argparse
import re
import sys

ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
ap.add_argument('--singleclk', action='store_true', help='single-clock RAM wrappers (no clock_x2)')
ap.add_argument('--clk-main-div', type=int, default=10, help='MMCM CLKOUT1 divider (VCO 1000 MHz), default 10')
ap.add_argument('src')
ap.add_argument('dst')
args = ap.parse_args()
text = open(args.src).read()


def fail(msg):
    sys.exit('patch_soc.py: ' + msg)


def replace_once(text, old, new, what):
    n = text.count(old)
    if n != 1:
        fail('%s: expected exactly 1 match, found %d' % (what, n))
    return text.replace(old, new)


# 1. camera emulator power-on reset ------------------------------------------------------------------------------
text = replace_once(
    text, '\n  wire RESET;\n',
    "\n  reg [3:0] k480t_cam_por = 4'd0; always @(posedge CAMERA_PCLK) if (!k480t_cam_por[3]) "
    "k480t_cam_por <= k480t_cam_por + 4'd1; wire RESET = k480t_cam_por[3]; "
    "// k480t build: camera_emu power-on reset (was undriven)\n",
    'camera emulator reset (wire RESET)')
print('patch_soc: camera_emu RESET -> power-on reset on CAMERA_PCLK')

# 2. single-clock RAM wrappers -----------------------------------------------------------------------------------
if args.singleclk:
    done = []

    def ram(prim, inst, n, a, w, read_addr, q):
        ports = ['.address_a(address_a)']
        if prim == 'DPRAM_BE':
            ports += ['.byteena_a(byteena_a)', '.clock0(clock)']
        else:
            ports += ['.clock(clock)']
        ports += ['.data_a(data_a)', '.wren_a(wren_a)', '.address_b(%s)' % read_addr, '.q_b(%s)' % q]
        return ('  %s #(.numwords_a(%d), .numwords_b(%d), .widthad_a(%d), .widthad_b(%d), .width_a(%d), .width_b(%d))\n'
                '    %s (%s);\n') % (prim, n, n, a, a, w, w, inst, ', '.join(ports))

    def repl(m):
        name, kind, nums, body = m.group(1), m.group(2), m.group(3), m.group(4)
        na, nb, aa, ab, wa, wb = (int(x) for x in nums.split('_'))
        if (na, aa, wa) != (nb, ab, wb) or (1 << aa) != na:
            fail('%s: asymmetric or non-power-of-2 wrapper not handled' % name)
        if 'clock_x2' not in body or 'SYNC_LATCH' not in body:
            fail('%s: does not look like a double-pumped wrapper' % name)
        header = body[:body.index(');\n') + 3]
        # the original port lists, checked so the generated body cannot silently mis-wire
        expect = {'ram2r1w': ['clock', 'clock_x2', 'address_a', 'byteena_a', 'data_a', 'wren_a', 'address1_b',
                              'address2_b', 'q1_b', 'q2_b'],
                  'ramw': ['clock', 'clock_x2', 'address_a', 'byteena_a', 'data_a', 'wren_a', 'address_b', 'q_b'],
                  'ramw2': ['clock', 'clock_x2', 'address_a', 'data_a', 'wren_a', 'address_b', 'q_b']}[kind]
        ports = re.findall(r'(?:input|output)\s+(?:\[\d+:0\]\s+)?(\w+)', header)
        if ports != expect:
            fail('%s: unexpected ports %s' % (name, ports))
        for p, wexp in (('data_a', wa), ('address_a', aa), ('byteena_a', wa // 8)):
            mm = re.search(r'\[(\d+):0\] %s\b' % p, header)
            if p in ports and (mm is None or int(mm.group(1)) + 1 != wexp):
                fail('%s: width of %s is not %d' % (name, p, wexp))
        note = '  // k480t: single-clock replacement of the double-pumped wrapper (clock_x2 unused), see scripts/patch_soc.py\n'
        if kind == 'ram2r1w':
            new = (note + ram('DPRAM_BE', 'k480t_ram1', na, aa, wa, 'address1_b', 'q1_b')
                   + ram('DPRAM_BE', 'k480t_ram2', na, aa, wa, 'address2_b', 'q2_b'))
        elif kind == 'ramw':
            new = note + ram('DPRAM_BE', 'k480t_ram', na, aa, wa, 'address_b', 'q_b')
        else:
            new = note + ram('DPRAM', 'k480t_ram', na, aa, wa, 'address_b', 'q_b')
        done.append('%s -> %s' % (name, 'two 1x RAMs' if kind == 'ram2r1w' else 'one full-width 1x RAM'))
        return 'module %s\n%s%sendmodule\n' % (name, header, new)

    text = re.sub(r'^module ((ram2r1w|ramw2|ramw)_(\d+_\d+_\d+_\d+_\d+_\d+))\n(.*?)^endmodule\n', repl, text,
                  flags=re.S | re.M)
    if 'SYNC_LATCH #(' in text:
        fail('a SYNC_LATCH instance was left unpatched')
    if len(done) != 5:
        fail('expected 5 double-pumped modules, patched %d: %s' % (len(done), done))
    for d in done:
        print('patch_soc: ' + d)

# 3. UART bit period for clk_main != 100 MHz ---------------------------------------------------------------------
if args.clk_main_div != 10:
    hz = 1000e6 / args.clk_main_div
    period = round(hz / 115200)          # clk_main cycles per bit (868 at 100 MHz)
    if not 16 <= period <= 1024:         # the counters are 10 bits wide
        fail('--clk-main-div %d: %d cycles per UART bit does not fit uart_115200' % (args.clk_main_div, period))
    m = re.search(r'^module uart_115200\n.*?^endmodule\n', text, re.S | re.M)
    if not m:
        fail('module uart_115200 not found')
    u = m.group(0)
    wrap_old = " == 32'b%s;" % format(867, '032b')       # count == 867: end of a bit
    half_old = " ? 10'b%s : rx_clk_count_r;" % format(434, '010b')  # start bit seen: jump to half a bit
    if u.count(wrap_old) != 2 or u.count(half_old) != 1:
        fail('uart_115200: expected 2 bit-period compares and 1 half-bit preset, found %d / %d'
             % (u.count(wrap_old), u.count(half_old)))
    u2 = (u.replace(wrap_old, " == 32'b%s;" % format(period - 1, '032b'))
           .replace(half_old, " ? 10'b%s : rx_clk_count_r;" % format(period // 2, '010b')))
    text = text.replace(u, u2)
    print('patch_soc: uart_115200 bit period 868 -> %d clk_main cycles (clk_main %.3f MHz, %.0f baud)'
          % (period, hz / 1e6, hz / period))

    # timer: usec_r (17 bits) counts 0..99999 at 100 MHz, then time_r (ms) increments
    tick = round(hz / 1000)
    if not 1000 <= tick <= 1 << 17:
        fail('--clk-main-div %d: %d cycles per ms does not fit the timer' % (args.clk_main_div, tick))
    m = re.search(r'^module timer\n.*?^endmodule\n', text, re.S | re.M)
    if not m:
        fail('module timer not found')
    t = m.group(0)
    tick_old = " == 32'b%s;" % format(99999, '032b')     # usec_r == 99999: end of a millisecond
    if t.count(tick_old) != 1:
        fail('timer: expected 1 compare with 99999 (1 ms at 100 MHz), found %d' % t.count(tick_old))
    t2 = t.replace(tick_old, " == 32'b%s;" % format(tick - 1, '032b'))
    text = text.replace(t, t2)
    print('patch_soc: timer 1 ms = 100000 -> %d clk_main cycles' % tick)

open(args.dst, 'w').write(text)
