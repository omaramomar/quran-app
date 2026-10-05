#!/usr/bin/env python3
"""Focused probe: how are NULLcanary stub entries linked to their real copies?

Walks only the first N pbzx chunks (early-stop once the watched files are
seen), printing the FULL 76-byte cpio header of every occurrence of a few
paths, so we can compare ino/nlink/size between the real copy and its stub.

Read-only, memory-bounded.
"""

from __future__ import annotations

import importlib.util
import lzma
import os
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location(
    "esk", os.path.join(os.path.dirname(os.path.abspath(__file__)), "extract_sdk.py")
)
esk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(esk)

XIP = os.environ.get("XIP", "/mnt/c/Users/omarm/Downloads/Xcode_26.6_Universal.xip")
WATCH = (
    b"usr/include/Availability.h",
    b"usr/include/err.h",
    b"usr/include/module.modulemap",
    b"usr/lib/swift/shims/System.h",
)

with open(XIP, "rb") as f:
    toc, heap = esk.read_toc(f)
root = ET.fromstring(toc)
lst = []
esk.collect_files(root.find("toc"), "", lst)
members = dict(lst)
c = members["Content"]
coff = heap + int(c.findtext("offset"))
clen = int(c.findtext("length"))

fd = os.open(XIP, os.O_RDONLY)
table = esk.pbzx_table(fd, coff, clen)
print("chunks", len(table), flush=True)


def dec(i):
    off, cl, us, xz = table[i]
    raw = os.pread(fd, cl, off)
    return lzma.decompress(raw) if xz else raw


# ino(str) -> [(path, stub, fs)]
by_ino: dict[str, list] = {}
hits: list[tuple[str, str, bytes]] = []  # (path, ino, header)
stubs_seen = 0
entries = 0

buf = bytearray()
pos = 0
phase = "hdr"
ns = fs = 0
name = b""
rem = 0
stop = False

MAX_CHUNKS = 90
for ci in range(min(MAX_CHUNKS, len(table))):
    buf += dec(ci)
    prog = True
    while prog and not stop:
        prog = False
        avail = len(buf) - pos
        if phase == "hdr":
            if avail < 76:
                break
            h = bytes(buf[pos : pos + 76])
            pos += 76
            if h[:6] != b"070707":
                print("MAGIC FAIL", h[:6], "entry", entries, flush=True)
                stop = True
                break
            ns = int(h[59:65], 8)
            fs = int(h[65:76], 8)
            phase = "name"
            prog = True
        elif phase == "name":
            if avail < ns:
                break
            name = bytes(buf[pos : pos + ns]).rstrip(b"\0")
            pos += ns
            rem = fs
            phase = "data"
            prog = True
        else:
            if rem == 0:
                # entry finished (we never buffered data)
                entries += 1
                phase = "hdr"
                prog = True
                continue
            take = min(avail, rem)
            if take == 0:
                break
            head = bytes(buf[pos : pos + min(take, 16)])
            if rem == fs:  # first data slice of this entry
                is_stub = head.startswith(b"NULLcanary")
                p = name.decode("utf8", "replace")
                ino = h[6:12].decode("latin1")
                if is_stub:
                    stubs_seen += 1
                rec = by_ino.setdefault(ino, [])
                if len(rec) < 6:
                    rec.append((p, is_stub, fs, h))
                if any(name.endswith(w) for w in WATCH):
                    hits.append((p, ino, h))
                    print(
                        f"HIT {p}\n     ino={ino} mode={h[12:18]} nlink={h[30:36]} "
                        f"fs={fs} stub={is_stub}",
                        flush=True,
                    )
            pos += take
            rem -= take
            if rem == 0:
                entries += 1
                phase = "hdr"
    if pos > (1 << 23):
        del buf[:pos]
        pos = 0
    # early stop: we have both a real and a stub copy of every watched file
    if len(hits) >= 12:
        print("early stop at chunk", ci, flush=True)
        stop = True
        break

print("\nentries walked:", entries, " stubs seen:", stubs_seen, flush=True)

# inos that map to BOTH a real and a stub entry
print("\n=== inos carrying both real + stub entries ===", flush=True)
shown = 0
for ino, recs in by_ino.items():
    if any(not r[1] for r in recs) and any(r[1] for r in recs):
        print(f"ino {ino}:")
        for p, is_stub, fs_, h in recs:
            print(f"    {'STUB' if is_stub else 'REAL'} fs={fs_} nlink={h[30:36]} {p}")
        shown += 1
        if shown >= 6:
            break
if shown == 0:
    print("(none in walked range)")

# also: distribution of ino values for stubs
print("\n=== sample stub entries (ino, path) ===", flush=True)
n = 0
for ino, recs in by_ino.items():
    for p, is_stub, fs_, h in recs:
        if is_stub:
            print(f"  ino={ino} nlink={h[30:36]} fs={fs_} {p}")
            n += 1
            break
    if n >= 8:
        break
print("DONE", flush=True)
os.close(fd)
