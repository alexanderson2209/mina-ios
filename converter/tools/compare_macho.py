"""Do two converted program files differ in anything but the signature and the order of their load commands?
usage: compare_macho.py <a> <b>"""
import struct, sys


def read(path):
    b = open(path, "rb").read()
    kind, n, size, flags = struct.unpack_from("<4I", b, 12)
    at, commands, end, first = 32, [], len(b), len(b)
    for _ in range(n):
        cmd, length = struct.unpack_from("<II", b, at)
        c = bytearray(b[at:at + length])
        if cmd == 0x1d:
            end = struct.unpack_from("<I", c, 8)[0]
            c = None
        elif cmd == 0x19:
            if c[8:24].rstrip(b"\0") == b"__LINKEDIT":  # its sizes include the signature
                struct.pack_into("<Q", c, 32, 0); struct.pack_into("<Q", c, 48, 0)
            for i in range(struct.unpack_from("<I", c, 64)[0]):
                off = struct.unpack_from("<I", c, 72 + 80 * i + 48)[0]
                first = min(first, off or first)
        if c is not None:
            commands.append(bytes(c))
        at += length
    return (kind, flags), commands, b[first:end], first


(ha, ca, da, fa), (hb, cb, db, fb) = read(sys.argv[1]), read(sys.argv[2])
order = [c for c in ca if c[:4] in (b"\x0c\0\0\0", b"\x18\0\0\x80")] == [c for c in cb if c[:4] in (b"\x0c\0\0\0", b"\x18\0\0\x80")]
checks = {"kind and flags": ha == hb, "load commands": sorted(ca) == sorted(cb), "order of libraries": order,
          "code and data": da == db and fa == fb}
for name, same in checks.items():
    print("same     " if same else "DIFFERENT", name)
if not checks["load commands"]:
    for label, x, y in (("only in a", ca, cb), ("only in b", cb, ca)):
        for c in x:
            if c not in y:
                print(label, hex(struct.unpack_from("<I", c)[0]), len(c), c[:200])
if not checks["code and data"]:
    d = [i for i in range(min(len(da), len(db))) if da[i] != db[i]]
    print(len(da), len(db), "first differences at", [hex(fa + i) for i in d[:8]], "count", len(d))
sys.exit(not all(checks.values()))
