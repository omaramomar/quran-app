#!/usr/bin/env python3
"""Memory-safe full walk of the Xcode 26 wrapper cpio stream.

Answers, once and for all:
  * are there duplicate paths (one real copy + one NULLcanary stub)?
  * do the 40-hex content-addressed entries carry the real bytes?
  * where is TRAILER!!! and what follows it?
  * for watched files: every occurrence, its size and first bytes.

Read-only. Bounded memory (buffer compacted). Run detached:
    setsid python3 Scripts/probe2.py > probe2.log 2>&1 < /dev/null &
"""

from __future__ import annotations

import importlib.util
import lzma
import os
import re
import sys
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor

spec = importlib.util.spec_from_file_location(
    "esk", os.path.join(os.path.dirname(os.path.abspath(__file__)), "extract_sdk.py")
)
esk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(esk)

XIP = os.environ.get("XIP", "/mnt/c/Users/omarm/Downloads/Xcode_26.6_Universal.xip")

WATCH = (
    "usr/include/module.modulemap",
    "OSLog.framework/Headers/Store.h",
    "usr/lib/swift/shims/System.h",
    "/Swift.swiftmodule/arm64-apple-ios.swiftinterface",
    "Foundation.framework/Headers/Foundation.h",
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
total = len(table)
print(f"chunks={total}", flush=True)

CANARY = b"NULLcanary"
HEX40 = re.compile(rb"/([0-9a-f]{40})$")

# name -> list of (fs, first16)
occ: dict[str, list[tuple[int, bytes, bool]]] = {}
watch_obs: list[str] = []
stubs = 0
stub_names: set[str] = set()
real_names: set[str] = set()
hex_entries: list[tuple[str, int, bytes]] = []
dup_real: list[str] = []
post = bytearray()
trailer_at = None
idx = 0


def dec(i):
    off, cl, us, xz = table[i]
    raw = os.pread(fd, cl, off)
    return lzma.decompress(raw) if xz else raw


buf = bytearray()
pos = 0
phase = "hdr"
mode = ns = fs = 0
name = ""
remaining = 0
done = False
fh = None
first16 = bytearray()


def finish_entry():
    global idx, stubs, trailer_at, done, phase
    path = name[2:] if name.startswith("./") else name
    if path == "TRAILER!!!":
        trailer_at = idx
        print(f"TRAILER at entry {idx}", flush=True)
        phase = "post"
        idx += 1
        return
    head = bytes(first16)
    is_stub = head.startswith(CANARY)
    lst_ = occ.setdefault(path, [])
    lst_.append((fs, head, is_stub))
    if is_stub:
        stubs += 1
        stub_names.add(path)
    else:
        real_names.add(path)
    if HEX40.search(path.encode()) and len(hex_entries) < 12:
        hex_entries.append((path, fs, head))
    for w in WATCH:
        if path.endswith(w) and len(watch_obs) < 40:
            watch_obs.append(f"{path} fs={fs} stub={is_stub} head={head[:20]!r}")
    idx += 1


with ThreadPoolExecutor(max_workers=4) as pool:
    futs = {}

    def submit(i):
        return pool.submit(dec, i)

    window = 4
    for i in range(min(window, total)):
        futs[i] = submit(i)
    ci = 0
    last = 0
    while ci < total and not done:
        buf += futs.pop(ci).result()
        j = ci + window
        if j < total:
            futs[j] = submit(j)
        ci += 1
        if ci - last >= 25:
            last = ci
            print(
                f"  chunk {ci}/{total} entries={idx} stubs={stubs} "
                f"dups={len(occ) and sum(1 for v in occ.values() if len(v) > 1)}",
                flush=True,
            )
        progressed = True
        while progressed and not done:
            progressed = False
            avail = len(buf) - pos
            if phase == "hdr":
                if avail < 76:
                    break
                h = bytes(buf[pos : pos + 76])
                pos += 76
                if h[:6] != b"070707":
                    print(f"MAGIC FAIL at entry {idx}: {h[:6]!r}", flush=True)
                    done = True
                    break
                mode = int(h[18:24], 8)
                ns = int(h[59:65], 8)
                fs = int(h[65:76], 8)
                phase = "name"
                progressed = True
            elif phase == "name":
                if avail < ns:
                    break
                name = (
                    bytes(buf[pos : pos + ns]).rstrip(b"\0").decode("utf-8", "replace")
                )
                pos += ns
                remaining = fs
                first16 = bytearray()
                phase = "data"
                progressed = True
            elif phase == "post":
                take = min(avail, 96 - len(post))
                if take:
                    post += bytes(buf[pos : pos + take])
                    pos += take
                if len(post) >= 96:
                    done = True
                progressed = True
                if not done and take == 0:
                    break
            else:  # data
                if remaining == 0:
                    finish_entry()
                    phase = "hdr"
                    progressed = True
                    continue
                take = min(avail, remaining, 16 - len(first16))
                if take:
                    first16 += bytes(buf[pos : pos + take])
                    pos += take
                    remaining -= take
                    progressed = True
                else:
                    take = min(avail, remaining)
                    if take == 0:
                        break
                    pos += take
                    remaining -= take
                    progressed = True
                if remaining == 0:
                    finish_entry()
                    phase = "hdr"
        if pos > (1 << 23):
            del buf[:pos]
            pos = 0
os.close(fd)

dups = {k: v for k, v in occ.items() if len(v) > 1}
stub_only = {k for k, v in occ.items() if all(x[2] for x in v)}
real_only = {k for k, v in occ.items() if not any(x[2] for x in v)}
both = {k for k, v in occ.items() if any(x[2] for x in v) and not all(x[2] for x in v)}

print("\n=== SUMMARY ===", flush=True)
print("entries walked:", idx)
print("distinct paths:", len(occ))
print("duplicate paths:", len(dups))
print("stub data occurrences:", stubs, "distinct stub paths:", len(stub_names))
print("paths with BOTH real and stub copies:", len(both))
for k in list(both)[:10]:
    print("   both:", k, occ[k])
print("stub-only paths:", len(stub_only), " real-only:", len(real_only))
print("trailer:", trailer_at, " bytes after:", bytes(post[:48]))
print("hex-named entries:")
for h in hex_entries:
    print("   ", h)
print("watched occurrences:")
for w in watch_obs:
    print("   ", w)
print("sample dups:")
for k in list(dups)[:10]:
    print("   ", k, dups[k])
print("DONE", flush=True)
