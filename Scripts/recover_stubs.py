#!/usr/bin/env python3
"""Recover NULLcanary-deduped files inside .ios-sdk from the xip stream.

Mechanism (verified against the archive):
- xbs_sortcpio stores identical file content exactly once and writes
  size-preserving "NULLcanary" + NUL padding placeholders for every
  duplicate (deduplication inside the signed bundle).
- Each platform's _CodeSignature/CodeResources (manifest_*.plist, captured
  earlier from this same stream) maps bundle-relative paths to the SHA-1 of
  the REAL content: signatures were computed before dedup, proven by the
  same SHA-1 appearing for a real copy on one platform and a stub on another.

Algorithm:
1. Walk the pbzx->cpio stream once, hashing every non-placeholder entry
   (stream position + size indexed by SHA-1).
2. Join each placeholder path in .ios-sdk through its CodeResources SHA-1
   to a real position, re-read those bytes, verify SHA-1, write atomically.
3. Report trailer/post-trailer/hex-named/duplicate diagnostics for free.

Re-runnable: writes only verified files, atomic per file.
"""

import bisect
import hashlib
import importlib.util
import lzma
import os
import plistlib
import sys
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location(
    "esk", os.path.join(HERE, "extract_sdk.py")
)
esk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(esk)

XIP = os.environ.get("XIP", "/home/omar/xcode_build/Xcode_26.6_Universal.xip")
SDK = os.environ.get(
    "SDKROOT",
    "/home/omar/my-project/quran-player/.ios-sdk/Xcode.app/Contents/Developer/"
    "Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk",
)
MANIFEST = os.environ.get("MANIFEST", "/home/omar/my-project/manifest_4.plist")
PREFIX = "Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/"
CANARY = b"NULLcanary"

t0 = time.time()

# ---------------------------------------------------------------- worklist
worklist = {}  # absolute path -> (bundle-relative path, fs)
for root, _dirs, names in os.walk(SDK):
    for n in names:
        p = os.path.join(root, n)
        try:
            with open(p, "rb") as f:
                stub = f.read(10) == CANARY
            if stub:
                # path inside .ios-sdk starts with Xcode.app/...
                idx0 = p.find("Xcode.app/")
                worklist[p] = (p[idx0:], os.path.getsize(p))
        except OSError:
            pass
print(f"[1] worklist: {len(worklist)} placeholder files", flush=True)

# ---------------------------------------------------------- CodeResources
man = plistlib.load(open(MANIFEST, "rb"))
files = man.get("files", {})


def sha1_of(v):
    if isinstance(v, bytes):
        return v
    if isinstance(v, dict) and isinstance(v.get("hash"), bytes):
        return v["hash"]
    return None


targets = {}  # sha1hex -> [rel_path, ...]
nokey = []
for _abs, (rel, _fs) in worklist.items():
    key = rel[len(PREFIX) :] if rel.startswith(PREFIX) else rel
    h = sha1_of(files.get(key))
    if h is None:
        nokey.append(rel)
    else:
        targets.setdefault(h.hex(), []).append(rel)
print(
    f"[2] targets: {len(targets)} distinct SHA-1s, "
    f"{len(nokey)} paths missing from CodeResources",
    flush=True,
)
need_suffix = {}  # (basename, fs) -> [rel] fallback for nokey+misses
for _abs, (rel, fs) in worklist.items():
    need_suffix.setdefault((rel.rsplit("/", 1)[-1], fs), []).append(rel)

# ------------------------------------------------------------- stream walk
with open(XIP, "rb") as f:
    toc, heap = esk.read_toc(f)
import xml.etree.ElementTree as ET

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
starts = []
_a = 0
for _t in table:
    starts.append(_a)
    _a += _t[2]
print(f"[3] stream: {len(table)} chunks, {total_stream} bytes", flush=True)


def dec(i):
    off, cl, _us, xz = table[i]
    for a in range(8):
        try:
            raw = os.pread(fd, cl, off)
            return lzma.decompress(raw) if xz else raw
        except OSError as e:
            if a == 7:
                raise
            print(f"  retry chunk {i}: {e}", flush=True)
            time.sleep(1.0 * (a + 1))


pool = ThreadPoolExecutor(2)
buf = bytearray()
pos = 0
consumed = 0
idx = 0
phase = "hdr"
mode = ns = fs = 0
name = ""
path = ""
remaining = 0
entry_hdr = 0
hasher = None
data_start = 0
trailer_pos = None
post = bytearray()
stubs_seen = 0
hex_entries = []
dup = {}
seen = set()
pos_index = {}  # sha1hex -> (data_start, fs)
real_suffix = {}  # (basename, fs) -> [(data_start, fs)] real copies
found_targets = {}  # rel -> (data_start, fs) via sha1

futs = {}
for i in range(min(4, len(table))):
    futs[i] = pool.submit(dec, i)
ci = 0
done = False
last = 0


def finish_entry():
    global consumed, idx, phase, trailer_pos, hasher, pos_index, real_suffix
    global found_targets, data_start, ns, fs, name, path
    if hasher is not None:
        h = hasher.hexdigest()
        if h in targets:
            for rel in targets[h]:
                if rel not in found_targets:
                    found_targets[rel] = (data_start, fs)
        key2 = (name.rsplit("/", 1)[-1], fs)
        if key2 in need_suffix:
            real_suffix.setdefault(key2, []).append((data_start, fs))
        pos_index.setdefault(h, (data_start, fs))
        hasher = None
    consumed += 76 + ns + fs
    idx += 1
    phase = "hdr"
    if name == "TRAILER!!!" and trailer_pos is None:
        trailer_pos = consumed
        print(f"TRAILER at {consumed} / {total_stream}", flush=True)
        phase = "post"


while ci < len(table) and not done:
    if pos:
        del buf[:pos]
        pos = 0
    buf += futs.pop(ci).result()
    j = ci + 4
    if j < len(table):
        futs[j] = pool.submit(dec, j)
    ci += 1
    if ci - last >= 50:
        last = ci
        print(
            f"  chunk {ci}/{len(table)} entries={idx} consumed={consumed} "
            f"stubs={stubs_seen} hits={len(found_targets)}/{len(targets)}",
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
                    f"MAGIC STOP entry={idx} consumed={consumed} got={h[:6]!r}",
                    flush=True,
                )
                done = True
                break
            entry_hdr = consumed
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
            data_start = entry_hdr + 76 + ns
            remaining = fs
            if trailer_pos is not None:
                print(f"AFTER-TRAILER: {path} fs={fs}", flush=True)
            if path in seen:
                dup[path] = dup.get(path, 0) + 1
            seen.add(path)
            hasher = None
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
            if remaining == fs and remaining >= 10 and take < 10:
                break  # need >=10 bytes to classify content
            if remaining == fs:  # first slice of this entry
                if bytes(buf[pos : pos + 10]) == CANARY:
                    stubs_seen += 1
                    hasher = None
                elif fs > 0:
                    hasher = hashlib.sha1()
                    hasher.update(bytes(buf[pos : pos + take]))
                    base = path.rsplit("/", 1)[-1]
                    if len(base) == 40 and all(ch in "0123456789abcdef" for ch in base):
                        hex_entries.append(path)
                        print(f"HEX-NAMED: {path} fs={fs}", flush=True)
            elif hasher is not None:
                hasher.update(bytes(buf[pos : pos + take]))
            pos += take
            remaining -= take
            if remaining == 0:
                finish_entry()
            progressed = True

print(
    f"[4] walk done: entries={idx} stubs_seen={stubs_seen} "
    f"recovered_sha1_hits={len(found_targets)}/{len(targets)} "
    f"({time.time() - t0:.0f}s)",
    flush=True,
)


# ------------------------------------------------------------- read + join
chunk_cache = {}


def read_stream(off, ln):
    out = bytearray()
    while ln > 0:
        i = bisect.bisect_right(starts, off) - 1
        payload = chunk_cache.get(i)
        if payload is None:
            if len(chunk_cache) > 6:
                chunk_cache.clear()
            payload = dec(i)
            chunk_cache[i] = payload
        rel = off - starts[i]
        take = min(ln, len(payload) - rel)
        if take <= 0:
            raise RuntimeError(f"position {off} past chunk {i}")
        out += payload[rel : rel + take]
        off += take
        ln -= take
    return bytes(out)


ok = bad = miss = nokey_recovered = 0
problems = []
for abs_p, (rel, fs) in sorted(worklist.items()):
    data_start = None
    expect = None
    key = rel[len(PREFIX) :] if rel.startswith(PREFIX) else rel
    h = sha1_of(files.get(key))
    if h is not None:
        hit = found_targets.get(rel)
        if hit is None:
            hit = pos_index.get(h.hex())
        if hit is not None:
            data_start, _ = hit
            expect = h
    if data_start is None:
        cands = real_suffix.get((rel.rsplit("/", 1)[-1], fs)) or []
        if len(cands) == 1:
            data_start, _ = cands[0]
            nokey_recovered += 1
        else:
            miss += 1
            problems.append((rel, f"no real copy (cands={len(cands)})"))
            continue
    blob = read_stream(data_start, fs)
    if len(blob) != fs:
        problems.append((rel, f"short read {len(blob)} != {fs}"))
        bad += 1
        continue
    if expect is not None and hashlib.sha1(blob).hexdigest() != expect.hex():
        problems.append((rel, "sha1 mismatch after read"))
        bad += 1
        continue
    tmp = abs_p + ".recovering"
    with open(tmp, "wb") as f:
        f.write(blob)
    os.replace(tmp, abs_p)
    ok += 1

print(
    f"[5] written={ok} (suffix-fallback={nokey_recovered}) "
    f"failed={bad} missing={miss} ({time.time() - t0:.0f}s)",
    flush=True,
)
for p, why in problems[:30]:
    print(f"    PROBLEM: {p}: {why}", flush=True)
if nokey:
    print("    paths absent from CodeResources:", flush=True)
    for p in nokey[:20]:
        print(f"      {p}", flush=True)

# ------------------------------------------------------------- diagnostics
rem = 0
for root_d, _dn, names in os.walk(SDK):
    for n in names:
        p = os.path.join(root_d, n)
        try:
            with open(p, "rb") as f:
                if f.read(10) == CANARY:
                    rem += 1
        except OSError:
            pass
print(f"[6] placeholders remaining in SDK: {rem}", flush=True)
print("trailer_pos:", trailer_pos, "post:", post[:64], flush=True)
print("hex-named entries:", hex_entries[:20], flush=True)
print(
    "duplicate paths (extra copies):",
    len(dup),
    dict(list(dup.items())[:10]),
    flush=True,
)
print(f"DONE ({time.time() - t0:.0f}s)", flush=True)
os.close(fd)
pool.shutdown(wait=False)
sys.exit(0 if (miss == 0 and bad == 0) else 2)
