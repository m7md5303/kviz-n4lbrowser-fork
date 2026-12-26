#!/usr/bin/env python3
"""ZTAChip K480T control panel: a small web GUI on the PCIe host for the k480t_top BAR0 GPIO registers.

  sudo python3 zta_gui.py [--port 8480] [--host 127.0.0.1] [--log <dir of zta_gui.py>/console.log]

then, from a workstation:  ssh -L 8480:localhost:8480 pi@<host>   and open http://localhost:8480

Shows the SoC LEDs and vga_s (live, with a scrolling trace and toggle rates), DDR3 calib / MMCM lock and the RMW
shim counters; drives the four SoC push buttons (momentary or latched) and the reset (UberDDR3 + shim + MMCM, so the whole SoC)
(GPIO_OUT[8]); shows the ZTAChip UART console (the log zta_console.py writes) and sends lines to the 16550 tty.
Python standard library only. Needs root for /sys/bus/pci/.../resource0. Survives FPGA reprogramming / rescans
(re-finds 10ee:0481). Register map: k480t_top.v (BAR0 0x20 GPIO_IN, 0x24 GPIO_OUT, 0x28 GPIO_IN2).
"""
import argparse, glob, json, mmap, os, struct, threading, time
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VENDOR, DEVICE = 0x10ee, 0x0481
GPIO_IN, GPIO_OUT, GPIO_IN2 = 0x20, 0x24, 0x28
SAMPLE_HZ = 1000          # BAR0 polling rate of the sampler thread
HISTORY_S = 20            # seconds of LED / vga_s changes kept for the trace


def find_dev():
    for d in sorted(glob.glob('/sys/bus/pci/devices/*')):
        try:
            if (int(open(d + '/vendor').read(), 16), int(open(d + '/device').read(), 16)) == (VENDOR, DEVICE):
                return d
        except OSError:
            pass
    return None


class Board:
    """BAR0 access plus a sampler thread that records every change of GPIO_IN[7:0] (led, vga_s)."""

    def __init__(self):
        self.lock = threading.Lock()
        self.dev = self.m = None
        self.fd = -1
        self.t0 = time.monotonic()
        self.seq = 0
        self.events = deque()          # (seq, t, led|vga_s<<4)
        self.gin = self.gin2 = self.gout = None
        self.last8 = None
        threading.Thread(target=self._sampler, daemon=True).start()

    # --- BAR0 -------------------------------------------------------------------------------------------------
    def _open(self):
        dev = find_dev()
        if dev is None:
            return False
        fd = os.open(dev + '/resource0', os.O_RDWR | os.O_SYNC)
        self.m = mmap.mmap(fd, 4096, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE)
        self.fd, self.dev = fd, dev
        return True

    def _close(self):
        try:
            if self.m is not None:
                self.m.close()
            if self.fd >= 0:
                os.close(self.fd)
        except (OSError, ValueError):
            pass
        self.m, self.fd, self.dev = None, -1, None

    def _rd(self, off):
        return struct.unpack('<I', self.m[off:off + 4])[0]

    def _wr(self, off, val):
        self.m[off:off + 4] = struct.pack('<I', val & 0xffffffff)

    def write_out(self, fn):
        """GPIO_OUT read-modify-write under the lock; fn(old) -> new."""
        with self.lock:
            if self.m is None:
                raise IOError('no device')
            self._wr(GPIO_OUT, fn(self._rd(GPIO_OUT)))
            self.gout = self._rd(GPIO_OUT)
            return self.gout

    # --- sampler ----------------------------------------------------------------------------------------------
    def _sampler(self):
        period = 1.0 / SAMPLE_HZ
        next_check = next_slow = 0
        while True:
            now = time.monotonic()
            with self.lock:
                if now >= next_check:              # device gone (removed for reprogramming) or new?
                    next_check = now + 0.5
                    if self.dev is not None and not os.path.exists(self.dev + '/resource0'):
                        self._close()
                    if self.dev is None:
                        try:
                            self._open()
                        except OSError:
                            self._close()
                if self.m is not None:
                    try:
                        gin = self._rd(GPIO_IN)
                        if gin == 0xffffffff:      # completion timeout / link down
                            self.gin = None
                        else:
                            self.gin = gin
                            if now >= next_slow:           # counters / outputs ~10x per second
                                next_slow = now + 0.1
                                self.gin2, self.gout = self._rd(GPIO_IN2), self._rd(GPIO_OUT)
                            v = gin & 0xff
                            if v != self.last8:
                                self.last8 = v
                                self.seq += 1
                                self.events.append((self.seq, now - self.t0, v))
                    except (OSError, ValueError):
                        self._close()
                lim = now - self.t0 - HISTORY_S
                while self.events and self.events[0][1] < lim and len(self.events) > 1:
                    self.events.popleft()
            time.sleep(period if self.m is not None else 0.2)

    def state(self, since):
        with self.lock:
            now = time.monotonic() - self.t0
            ev = [(t, v) for s, t, v in self.events if s > since]
            # toggles per second over the last second, per bit (led0..3, vga_s0..3)
            recent = [v for s, t, v in self.events if t >= now - 1.0]
            prev = None
            for s, t, v in self.events:
                if t < now - 1.0:
                    prev = v
            rates = [0] * 8
            for v in recent:
                if prev is not None:
                    d = v ^ prev
                    for b in range(8):
                        rates[b] += (d >> b) & 1
                prev = v
            g, g2, o = self.gin, self.gin2, self.gout
            st = {'dev': os.path.basename(self.dev) if self.dev else None, 'now': now, 'seq': self.seq,
                  'events': ev, 'rates': rates, 'ok': g is not None}
            if g is not None:
                st.update(led=g & 0xf, vga_s=(g >> 4) & 0xf, calib=(g >> 8) & 1, locked=(g >> 9) & 1,
                          burst_partial=(g >> 10) & 1, rmw_count=g >> 16)
            if g2 is not None:
                i = g2 >> 16
                st.update(pburst_count=g2 & 0xffff, pburst_len=(i >> 8) + 1, pburst_type=(i >> 6) & 3,
                          pburst_size=1 << (i & 7))
            if o is not None:
                st.update(buttons=o & 0xf, ddr_reset=(o >> 8) & 1)
            return st


class Console:
    """Tail of the console log written by zta_console.py; lines are sent straight to the 16550 tty."""

    def __init__(self, path):
        self.path = path

    def read(self, off):
        try:
            size = os.path.getsize(self.path)
        except OSError:
            return {'off': 0, 'text': '', 'reset': off != 0, 'missing': True}
        reset = off > size or off < 0
        if reset:
            off = 0
        start = max(off, size - 65536)
        with open(self.path, 'rb') as f:
            f.seek(start)
            data = f.read(size - start)
        return {'off': size, 'text': data.decode('latin-1'), 'reset': reset}

    @staticmethod
    def tty(dev):
        t = glob.glob(dev + '/*/*/tty/ttyS*') if dev else []
        return '/dev/' + os.path.basename(t[0]) if t else None

    def send(self, dev, text):
        tty = self.tty(dev)
        if tty is None:
            raise IOError('no tty for the device (is pcie_7x_uart loaded?)')
        fd = os.open(tty, os.O_WRONLY | os.O_NOCTTY | os.O_NONBLOCK)
        try:
            os.write(fd, text.encode('latin-1', 'replace'))
        finally:
            os.close(fd)
        return tty


PAGE = r'''<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>ZTAChip K480T panel</title>
<style>
:root { --bg:#f6f6f4; --card:#fff; --ink:#1d1d1b; --mute:#6b6b66; --line:#e2e1dc; --on:#2f9e44; --amber:#e8a317;
        --red:#d9480f; --blue:#1971c2; --off:#d7d6d0; --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
@media (prefers-color-scheme: dark) { :root { --bg:#151514; --card:#1f1f1d; --ink:#ecebe6; --mute:#9b9a93;
        --line:#33332f; --off:#3a3a36; } }
* { box-sizing:border-box; }
body { margin:0; background:var(--bg); color:var(--ink); font:14px/1.45 system-ui, sans-serif; }
header { display:flex; align-items:center; gap:12px; padding:14px 22px; border-bottom:1px solid var(--line); flex-wrap:wrap; }
header h1 { font-size:16px; margin:0 8px 0 0; font-weight:600; }
.chip { font-size:12px; padding:2px 9px; border-radius:99px; background:var(--off); color:var(--ink); }
.chip.good { background:var(--on); color:#fff; } .chip.bad { background:var(--red); color:#fff; }
main { display:grid; grid-template-columns: repeat(auto-fit, minmax(340px, 1fr)); gap:16px; padding:16px 22px; }
section { background:var(--card); border:1px solid var(--line); border-radius:10px; padding:14px 16px; }
section.wide { grid-column: 1 / -1; }
h2 { font-size:12px; text-transform:uppercase; letter-spacing:.06em; color:var(--mute); margin:0 0 12px; font-weight:600; }
.row { display:flex; gap:18px; align-items:flex-end; flex-wrap:wrap; }
.lamp { display:flex; flex-direction:column; align-items:center; gap:6px; min-width:44px; }
.dot { width:30px; height:30px; border-radius:50%; background:var(--off); transition: background 60ms, box-shadow 60ms; }
.dot.led.on { background:var(--amber); box-shadow:0 0 14px var(--amber); }
.dot.vga.on { background:var(--blue); box-shadow:0 0 14px var(--blue); }
.lbl { font-size:12px; color:var(--mute); font-family:var(--mono); }
.rate { font-size:11px; color:var(--mute); font-family:var(--mono); min-height:1em; }
.hex { font: 600 28px var(--mono); margin-left:auto; }
canvas { width:100%; height:190px; display:block; }
button { font:inherit; border:1px solid var(--line); background:var(--bg); color:var(--ink); border-radius:8px;
         padding:10px 14px; cursor:pointer; user-select:none; touch-action:none; }
button:hover { border-color:var(--mute); }
button.pb { width:64px; height:64px; border-radius:50%; font: 600 15px var(--mono); }
button.pb.down { background:var(--on); color:#fff; border-color:var(--on); }
button.warn:hover { border-color:var(--red); color:var(--red); }
label.latch { font-size:12px; color:var(--mute); display:flex; gap:5px; align-items:center; }
table { border-collapse:collapse; width:100%; font-size:13px; }
td { padding:4px 0; border-bottom:1px solid var(--line); } td:last-child { text-align:right; font-family:var(--mono); }
pre { background:var(--bg); border:1px solid var(--line); border-radius:8px; height:260px; overflow:auto; margin:0 0 10px;
      padding:10px; font:12.5px/1.4 var(--mono); white-space:pre-wrap; word-break:break-all; }
form { display:flex; gap:8px; } input[type=text] { flex:1; font:13px var(--mono); padding:9px 10px; border-radius:8px;
      border:1px solid var(--line); background:var(--bg); color:var(--ink); }
.note { font-size:12px; color:var(--mute); margin:10px 0 0; }
.legend { display:flex; gap:14px; font-size:12px; color:var(--mute); margin-top:6px; }
.sw { display:inline-block; width:10px; height:10px; border-radius:2px; margin-right:5px; vertical-align:-1px; }
</style></head><body>
<header><h1>ZTAChip · K480T</h1>
  <span class="chip" id="c-dev">device —</span><span class="chip" id="c-cal">DDR3 calib</span>
  <span class="chip" id="c-lock">MMCM lock</span><span class="chip" id="c-rst">DDR3 reset</span></header>
<main>
<section><h2>SoC LEDs</h2>
  <div class="row" id="leds"></div></section>
<section><h2>VGA_s</h2>
  <div class="row" id="vgas"></div></section>
<section class="wide"><h2>Trace (last 10 s)</h2><canvas id="trace"></canvas>
  <div class="legend"><span><span class="sw" style="background:var(--amber)"></span>led[3:0]</span>
  <span><span class="sw" style="background:var(--blue)"></span>vga_s[3:0]</span></div></section>
<section><h2>Push buttons</h2>
  <div class="row" id="pbs"></div>
  <p class="note">Hold to press; tick "latch" to keep a button down. The vision demo switches ObjectDetect /
  EdgeDetect on button 0.</p></section>
<section><h2>Memory system</h2>
  <table>
    <tr><td>RMW (partial writes)</td><td id="t-rmw">—</td></tr>
    <tr><td>Per-beat bursts</td><td id="t-pb">—</td></tr>
    <tr><td>Last per-beat burst</td><td id="t-pbi">—</td></tr>
    <tr><td>Partial burst seen</td><td id="t-bp">—</td></tr>
  </table>
  <p class="note"><button class="warn" id="ddrrst">Reset UberDDR3 + RMW shim</button></p>
  <p class="note">Resets UberDDR3, the RMW shim and the clock MMCM, and with it the whole SoC: the CPU stops (reload the ELF).</p></section>
<section class="wide"><h2>UART console</h2><pre id="con"></pre>
  <form id="f"><input type="text" id="tx" placeholder="text to send (CR LF appended)" autocomplete="off">
  <button>Send</button></form><p class="note" id="con-note"></p></section>
</main>
<script>
const $ = id => document.getElementById(id);
const css = n => getComputedStyle(document.documentElement).getPropertyValue(n).trim();
function lamps(el, cls, pfx) { for (let i = 3; i >= 0; i--) el.insertAdjacentHTML('beforeend',
  `<div class="lamp"><div class="dot ${cls}" id="${pfx}${i}"></div><div class="lbl">${pfx}[${i}]</div>
   <div class="rate" id="${pfx}r${i}"></div></div>`);
  el.insertAdjacentHTML('beforeend', `<div class="hex" id="${pfx}hex">-</div>`); }
lamps($('leds'), 'led', 'led'); lamps($('vgas'), 'vga', 'vga_s');
let buttons = 0, held = 0, latched = 0;
for (let i = 3; i >= 0; i--) $('pbs').insertAdjacentHTML('beforeend',
  `<div class="lamp"><button class="pb" id="pb${i}">${i}</button>
   <label class="latch"><input type="checkbox" id="la${i}">latch</label></div>`);
async function post(url, body) { const r = await fetch(url, {method:'POST', headers:{'Content-Type':'application/json'},
  body: JSON.stringify(body || {})}); const j = await r.json(); if (!r.ok) alert(j.error || r.status); return j; }
function pushButtons() { post('/api/buttons', {value: (held | latched) & 15}); }
for (let i = 0; i < 4; i++) {
  const b = $('pb' + i), bit = 1 << i;
  b.addEventListener('pointerdown', e => { b.setPointerCapture(e.pointerId); held |= bit; pushButtons(); });
  const up = () => { if (held & bit) { held &= ~bit; pushButtons(); } };
  b.addEventListener('pointerup', up); b.addEventListener('pointercancel', up);
  $('la' + i).addEventListener('change', e => { latched = e.target.checked ? latched | bit : latched & ~bit; pushButtons(); });
}
$('ddrrst').onclick = () => { if (confirm('Pulse the UberDDR3 + RMW shim reset?')) post('/api/reset'); };
$('f').onsubmit = async e => { e.preventDefault(); const t = $('tx').value; $('tx').value = '';
  const j = await post('/api/send', {text: t + '\r\n'}); if (j.tty) $('con-note').textContent = 'sent to ' + j.tty; };

let seq = 0, off = 0, events = [], now = 0, nowAt = 0, lastV = null;
function chip(id, txt, good) { const c = $(id); c.textContent = txt; c.className = 'chip ' + (good === null ? '' : good ? 'good' : 'bad'); }
async function poll() {
  try {
    const s = await (await fetch('/api/state?since=' + seq + '&off=' + off)).json();
    chip('c-dev', s.dev ? 'PCIe ' + s.dev : 'no device', !!s.dev && s.ok);
    if (s.seq < seq) events = [];               // server restarted
    seq = s.seq; now = s.now; nowAt = performance.now();
    for (const e of s.events) events.push(e);
    while (events.length > 1 && events[1][0] < now - 12) events.shift();
    if (s.ok) {
      chip('c-cal', 'DDR3 calib ' + (s.calib ? 'done' : 'pending'), !!s.calib);
      chip('c-lock', 'MMCM ' + (s.locked ? 'locked' : 'unlocked'), !!s.locked);
      chip('c-rst', s.ddr_reset ? 'DDR3 in reset' : 'DDR3 running', !s.ddr_reset);
      for (let i = 0; i < 4; i++) {
        $('led' + i).classList.toggle('on', !!((s.led >> i) & 1));
        $('vga_s' + i).classList.toggle('on', !!((s.vga_s >> i) & 1));
        $('ledr' + i).textContent = s.rates[i] ? s.rates[i] + '/s' : '';
        $('vga_sr' + i).textContent = s.rates[4 + i] ? s.rates[4 + i] + '/s' : '';
      }
      $('ledhex').textContent = s.led.toString(16); $('vga_shex').textContent = s.vga_s.toString(16);
      $('t-rmw').textContent = s.rmw_count; $('t-bp').textContent = s.burst_partial ? 'yes' : 'no';
      if (s.pburst_count !== undefined) { $('t-pb').textContent = s.pburst_count;
        $('t-pbi').textContent = s.pburst_count ? `${s.pburst_len} beats × ${s.pburst_size} B, ` +
          ['FIXED','INCR','WRAP','?'][s.pburst_type] : '—'; }
      if (s.buttons !== undefined) for (let i = 0; i < 4; i++) $('pb' + i).classList.toggle('down', !!((s.buttons >> i) & 1));
    } else { chip('c-cal', 'DDR3 calib', null); chip('c-lock', 'MMCM lock', null); chip('c-rst', 'DDR3 reset', null); }
    const c = s.console, con = $('con');
    if (c) { const stick = con.scrollTop + con.clientHeight >= con.scrollHeight - 4;
      if (c.reset) con.textContent = ''; if (c.text) con.textContent = (con.textContent + c.text).slice(-65536);
      off = c.off; if (stick) con.scrollTop = con.scrollHeight;
      $('con-note').textContent = c.missing ? 'console log not found (started by jtag/tentalab_run.sh)' : ''; }
  } catch (e) { chip('c-dev', 'GUI server unreachable', false); }
  setTimeout(poll, 80);
}
function draw() {
  const cv = $('trace'), dpr = devicePixelRatio || 1, W = cv.clientWidth, H = cv.clientHeight;
  if (cv.width !== W * dpr) { cv.width = W * dpr; cv.height = H * dpr; }
  const g = cv.getContext('2d'); g.setTransform(dpr, 0, 0, dpr, 0, 0); g.clearRect(0, 0, W, H);
  const L = 58, span = 10, t1 = now + (performance.now() - nowAt) / 1000, t0 = t1 - span;
  const x = t => L + (t - t0) / span * (W - L - 6), lh = H / 8;
  g.font = '11px ' + css('--mono'); g.textBaseline = 'middle';
  for (let k = 0; k < 8; k++) {
    const b = k < 4 ? 3 - k : 7 - (k - 4), y0 = k * lh, hi = y0 + lh * .2, lo = y0 + lh * .8;
    g.fillStyle = css('--mute'); g.fillText(k < 4 ? `led[${b}]` : `vga_s[${b - 4}]`, 0, y0 + lh / 2);
    g.strokeStyle = css('--line'); g.beginPath(); g.moveTo(L, lo + .5); g.lineTo(W, lo + .5); g.stroke();
    g.strokeStyle = k < 4 ? css('--amber') : css('--blue'); g.lineWidth = 1.5; g.beginPath();
    let first = true, py = null;
    for (let i = 0; i < events.length; i++) {
      const ta = events[i][0], tb = i + 1 < events.length ? events[i + 1][0] : t1;
      if (tb < t0) continue;
      const y = (events[i][1] >> b) & 1 ? hi : lo, xa = x(Math.max(ta, t0)), xb = x(tb);
      if (first) { g.moveTo(xa, y); first = false; } else { g.lineTo(xa, py); g.lineTo(xa, y); }
      g.lineTo(xb, y); py = y;
    }
    g.stroke(); g.lineWidth = 1;
  }
  requestAnimationFrame(draw);
}
poll(); requestAnimationFrame(draw);
</script></body></html>'''


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--host', default='127.0.0.1')
    ap.add_argument('--port', type=int, default=8480)
    ap.add_argument('--log', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), 'console.log'))
    a = ap.parse_args()
    board, console = Board(), Console(os.path.expanduser(a.log))

    class H(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _send(self, code, body, ctype='application/json'):
            b = body if isinstance(body, bytes) else json.dumps(body).encode()
            self.send_response(code)
            self.send_header('Content-Type', ctype)
            self.send_header('Content-Length', str(len(b)))
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            self.wfile.write(b)

        def do_GET(self):
            path, _, q = self.path.partition('?')
            args = dict(p.split('=', 1) for p in q.split('&') if '=' in p)
            if path == '/':
                return self._send(200, PAGE.encode(), 'text/html; charset=utf-8')
            if path == '/api/state':
                st = board.state(int(args.get('since', 0)))
                st['console'] = console.read(int(args.get('off', 0)))
                return self._send(200, st)
            self._send(404, {'error': 'not found'})

        def do_POST(self):
            n = int(self.headers.get('Content-Length', 0))
            try:
                body = json.loads(self.rfile.read(n) or b'{}')
                if self.path == '/api/buttons':
                    v = int(body['value']) & 0xf
                    return self._send(200, {'out': board.write_out(lambda o: (o & ~0xf) | v)})
                if self.path == '/api/reset':
                    board.write_out(lambda o: o | 0x100)
                    time.sleep(0.1)
                    return self._send(200, {'out': board.write_out(lambda o: o & ~0x100)})
                if self.path == '/api/send':
                    return self._send(200, {'tty': console.send(board.dev, str(body.get('text', '')))})
                self._send(404, {'error': 'not found'})
            except Exception as e:  # report to the page instead of dropping the connection
                self._send(500, {'error': str(e)})

    srv = ThreadingHTTPServer((a.host, a.port), H)
    print('ZTAChip panel on http://%s:%d  (ssh -L %d:localhost:%d ...)' % (a.host, a.port, a.port, a.port), flush=True)
    srv.serve_forever()


if __name__ == '__main__':
    main()
