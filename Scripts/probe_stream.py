#!/usr/bin/env python3
"""One-off diagnostic v3: map the macro-structure of the xip's Content stream.

v3 fixes: no unbounded buffering (manifest captured per-entry only), every
finding printed IMMEDIATELY (logs survive kills), watch hits carry stub-ness,
post-trailer keeps parsing if cpio magic continues. Read-only, runs detached.
"""

import importlib.util
import lzma
import os

import re
import sys
import time
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor

spec = importlib.util.spec_from_file_location(
    "esk", os.path.join(os.path.dirname(os.path.abspath(__file__)), "extract_sdk.py")
)
esk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(esk)

XIP = os.environ.get("XIP", "/mnt/c/Users/omarm/Downloads/Xcode_26.6_Universal.xip")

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
total_stream = sum(t[2] for t in table)
print(f"chunks={len(table)} decompressed_total={total_stream}", flush=True)

WATCH = (
    "/usr/include/err.h",
    "/usr/include/Availability.h",
    "/usr/include/module.modulemap",
    "/usr/lib/swift/shims/System.h",
    "/Swift.swiftmodule/arm64e-apple-ios.swiftinterface",
    "/Swift.swiftmodule/arm64-apple-ios.swiftinterface",
)
NEEDLE = b"<key>Developer/SDKs"


def dec(i):
    off, cl, us, xz = table[i]
    for a in range(6):
        try:
            raw = os.pread(fd, cl, off)
            return lzma.decompress(raw) if xz else raw
        except OSError as e:
            if a == 5:
                raise
            print(f"  retry chunk {i}: {e}", flush=True)
            time.sleep(1.5 * (a + 1))


pool = ThreadPoolExecutor(2)
window = 3
buf = bytearray()
pos = 0
consumed = 0
idx = 0
phase = "hdr"
mode = ns = fs = 0
name = ""
remaining = 0
trailer_pos = None
stubs = 0
stub_samples = []
hex_entries = []
dup_names = {}
seen_names = set()
watch_seen = set()
manifests = []
manifest_name = None
manifest_buf = bytearray()
post = bytearray()
path = ""

futs = {}
for i in range(min(window, len(table))):
    futs[i] = pool.submit(dec, i)
ci = 0
done = False
last_report = 0


def finish_entry():
    global consumed, idx, phase, trailer_pos, manifest_name, manifest_buf, path
    global manifests
    if manifest_name is not None:
        if manifest_buf:
            n = len(manifests)
            out = f"/home/omar/my-project/manifest_{n}.plist"
            with open(out, "wb") as f:
                f.write(manifest_buf)
            print(
                f"MANIFEST dumped: {manifest_name} ({len(manifest_buf)} bytes) -> {out}",
                flush=True,
            )
            manifests.append((manifest_name, len(manifest_buf), out))
        manifest_name = None
        manifest_buf = bytearray()
    consumed += 76 + ns + fs
    idx += 1
    phase = "hdr"
    if name == "TRAILER!!!" and trailer_pos is None:
        trailer_pos = consumed
        print(
            f"TRAILER at consumed={consumed} idx={idx} stream_total={total_stream}",
            flush=True,
        )
        phase = "post"


while ci < len(table) and not done:
    buf += futs.pop(ci).result()
    j = ci + window
    if j < len(table):
        futs[j] = pool.submit(dec, j)
    ci += 1
    if ci - last_report >= 50:
        last_report = ci
        print(
            f"  chunk {ci}/{len(table)} entries={idx} consumed={consumed} stubs={stubs}",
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
                print(
                    f"MAGIC STOP at entry={idx} consumed={consumed} got={h[:6]!r}",
                    flush=True,
                )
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
            name = bytes(buf[pos : pos + ns]).rstrip(b"\0").decode("utf-8", "replace")
            pos += ns
            path = name[2:] if name.startswith("./") else name
            remaining = fs
            if trailer_pos is not None:
                print(f"AFTER-TRAILER entry: {path} fs={fs}", flush=True)
            if path in seen_names:
                dup_names[path] = dup_names.get(path, 0) + 1
            seen_names.add(path)
            phase = "data"
            progressed = True
        elif phase == "post":
            if len(post) < 76:
                take = min(avail, 76 - len(post))
                post += bytes(buf[pos : pos + take])
                pos += take
                if len(post) >= 76 and post[:6] == b"070707":
                    print("POST-TRAILER cpio continues — resuming parse", flush=True)
                    phase = "hdr"
                elif len(post) >= 64:
                    print(f"post-trailer bytes: {post[:64]!r}", flush=True)
                    done = True
            else:
                done = True
            progressed = True
        else:
            if remaining == 0:
                finish_entry()
                progressed = True
                continue
            take = min(avail, remaining)
            if take == 0:
                break
            sl = bytes(buf[pos : pos + take])
            if manifest_name == name:
                manifest_buf += sl
            if fs > 0 and remaining == fs:
                if sl.startswith(b"NULLcanary"):
                    stubs += 1
                    if path not in stub_samples:
                        stub_samples.append(path)
                        if len(stub_samples) <= 5:
                            print(f"STUB: {path} fs={fs}", flush=True)
                base = path.rsplit("/", 1)[-1]
                if re.fullmatch(r"[0-9a-f]{40}", base) and len(hex_entries) < 20:
                    hex_entries.append(path)
                    print(f"HEX-NAMED: {path} fs={fs}", flush=True)
                for w in WATCH:
                    if path.endswith(w):
                        key = (path, sl.startswith(b"NULLcanary"))
                        if key not in watch_seen:
                            watch_seen.add(key)
                            print(
                                f"WATCH: {path} fs={fs} stub={sl.startswith(b'NULLcanary')}",
                                flush=True,
                            )
            if manifest_name is None and NEEDLE in sl:
                manifest_name = name
                manifest_buf = bytearray(sl)
                print(
                    f"MANIFEST entry starts: {name} fs={fs} at consumed={consumed}",
                    flush=True,
                )
            pos += take
            remaining -= take
            if remaining == 0:
                finish_entry()
            progressed = True

if manifest_name is not None and manifest_buf:
    with open("/home/omar/my-project/manifest_tail.plist", "wb") as f:
        f.write(manifest_buf)

print("\n=== SUMMARY ===", flush=True)
print("entries walked:", idx)
print("bytes consumed:", consumed, "of", total_stream)
print("trailer_pos:", trailer_pos)
print("bytes after trailer:", post[:76])
print("manifests:", manifests)
print("stub entries:", stubs)
print("stub samples (first 20):")
for s in stub_samples:
    print("   ", s)
print("hex-named entries:", hex_entries)
print("duplicate names (path: extra copies):", dict(list(dup_names.items())[:20]))
print("DONE", flush=True)
os.close(fd)
pool.shutdown(wait=False)
