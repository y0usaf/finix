import struct
import sys

google, patched, interp, rpath = sys.argv[1:]
DT_STRTAB, DT_STRSZ, DT_RUNPATH = 5, 10, 29


def sections(path):
    with open(path, "rb") as fh:
        data = fh.read()
    shoff = struct.unpack_from("<Q", data, 0x28)[0]
    size, count, names = struct.unpack_from("<HHH", data, 0x3A)
    headers = [struct.unpack_from("<IIQQQQIIQQ", data, shoff + i * size) for i in range(count)]
    strtab = headers[names]
    table = data[strtab[4] : strtab[4] + strtab[5]]
    out = []
    for h in headers:
        name = table[h[0] : table.index(b"\0", h[0])].decode()
        out.append((name, h[1], b"" if h[1] == 8 else data[h[4] : h[4] + h[5]]))
    return out


def dynamic(blob, drop):
    entries = [struct.unpack_from("<qQ", blob, i) for i in range(0, len(blob), 16)]
    return [(tag, None if tag in (DT_STRTAB, DT_STRSZ) else value) for tag, value in entries if tag not in drop]


a, b = sections(google), sections(patched)
by_name = {n: (t, y) for n, t, y in b}
if sorted((n, t) for n, t, _ in a) != sorted((n, t) for n, (t, _) in by_name.items()) or len(by_name) != len(b):
    sys.exit("section table differs beyond the loader rewrite")
name_a = lambda i: a[i][0] if i < len(a) else i
name_b = lambda i: b[i][0] if i < len(b) else i
for name, _, x in a:
    y = by_name[name][1]
    if name == ".interp":
        ok = y == interp.encode() + b"\0"
    elif name == ".dynstr":
        ok = y == x + rpath.encode() + b"\0"
    elif name == ".dynamic":
        ok = dynamic(x, ()) == dynamic(y, (DT_RUNPATH,)) and any(t == DT_RUNPATH for t, _ in dynamic(y, ()))
    elif name == ".dynsym":
        ok = len(x) == len(y) and all(
            x[i : i + 6] + x[i + 8 : i + 24] == y[i : i + 6] + y[i + 8 : i + 24]
            and name_a(struct.unpack_from("<H", x, i + 6)[0]) == name_b(struct.unpack_from("<H", y, i + 6)[0])
            for i in range(0, len(x), 24)
        )
    else:
        ok = x == y
    if not ok:
        sys.exit(f"section {name} differs beyond the loader rewrite")
print(f"{patched}: Google's sections byte-identical except .interp={interp}, RUNPATH={rpath}")
