#!/usr/bin/env python3
"""rgb2png.py <in.rgb> <out.png> [w h]: raw interleaved RGB888 (ztachip display buffer) -> PNG (stdlib only)."""
import sys, zlib, struct
src, dst = sys.argv[1], sys.argv[2]; w = int(sys.argv[3]) if len(sys.argv) > 3 else 640; h = int(sys.argv[4]) if len(sys.argv) > 4 else 480
d = open(src, 'rb').read()[:w * h * 3]
raw = b''.join(b'\0' + d[y * w * 3:(y + 1) * w * 3] for y in range(h))
def chunk(t, b): return struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
open(dst, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) +
                      chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))
