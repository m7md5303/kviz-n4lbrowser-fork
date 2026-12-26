#!/usr/bin/env python3
"""elf2chunks.py <elf> <outdir>: write the SHF_ALLOC sections with contents (all but NOBITS) of an ELF32 as merged binary chunks and a
load.tcl for openocd (load_image <bin> <addr> bin), i.e. what gdb `load` writes (NOBITS such as the heap are skipped)."""
import struct, sys, os
elf, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
f = open(elf, 'rb'); h = f.read(52)
assert h[:4] == b'\x7fELF' and h[4] == 1 and h[5] == 1
shoff, = struct.unpack_from('<I', h, 32); shentsize, shnum = struct.unpack_from('<HH', h, 46)
secs = []
for i in range(shnum):
    f.seek(shoff + i * shentsize)
    name, typ, flags, addr, off, size = struct.unpack('<IIIIII', f.read(24))
    if typ != 8 and flags & 2 and size:          # SHF_ALLOC with file contents (PROGBITS, INIT_ARRAY, ...; not NOBITS)
        secs.append((addr, off, size))
secs.sort(); chunks = []
for a, o, s in secs:
    if chunks and a <= chunks[-1][0] + len(chunks[-1][1]) + 64:
        c = chunks[-1]; end = c[0] + len(c[1])
        if a > end: c[1].extend(b'\0' * (a - end))
        f.seek(o); d = f.read(s); start = a - c[0]
        c[1][start:start + s] = d
    else:
        f.seek(o); chunks.append([a, bytearray(f.read(s))])
tcl = open(os.path.join(out, 'load.tcl'), 'w'); total = 0
for a, d in chunks:
    p = os.path.join(out, 'chunk_%08x.bin' % a); open(p, 'wb').write(d); total += len(d)
    tcl.write('puts "load 0x%08x %d bytes"\nload_image %s 0x%08x bin\n' % (a, len(d), os.path.basename(p), a))
    # no verify_image: the vexriscv target has no checksum_memory; read back with dump_image instead
print(len(chunks), 'chunks', total, 'bytes'); [print(' 0x%08x %9d' % (a, len(d))) for a, d in chunks]
