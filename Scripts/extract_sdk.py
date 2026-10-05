#!/usr/bin/env python3
"""Extract the iPhoneOS SDK from an Xcode .xip on Linux — no Mac required.

Two archive layouts exist and both are handled:

* Classic (Xcode <= 16): the .xip is a plain xar archive whose table of
  contents lists every file directly.  We read the TOC and unpack only
  members under `iPhoneOS.platform/Developer/SDKs/`.

* Xcode 26+ wrapper: the xar TOC contains only `Metadata` + `Content`.
  `Content` is a pbzx stream ('pbzx' + u64 chunk-size hint + chunks of
  [usize u64][clen u64] + xz-or-raw payload) inflating to a ~12.5 GB
  old-style `070707` cpio archive (octal fields, 76-byte headers, name
  right after the header, no padding) of Xcode.app.  We stream that
  archive with a read-ahead thread pool and write only cpio members whose
  path contains the SDK marker.

Usage:
    python3 Scripts/extract_sdk.py /path/to/Xcode.xip [dest_dir]

Prints `SDK=<path>` on success.  Stdlib only, no dependencies, no root.
"""

from __future__ import annotations

import bz2
import gzip
import lzma
import os
import stat
import struct
import sys
import xml.etree.ElementTree as ET
import zlib
from concurrent.futures import ThreadPoolExecutor

SDK_MARKER = "iPhoneOS.platform/Developer/SDKs/"
WRAPPER_MEMBERS = ("Metadata", "Content")

# cpio `070707` (odc) layout, all fields ASCII octal:
CPIO_HDR = 76
MODE_OFF, MODE_LEN = 18, 6
NS_OFF, NS_LEN = 59, 6
FS_OFF, FS_LEN = 65, 11
XZ_MAGIC = b"\xfd7zX"


def decompress(data: bytes, style: str | None) -> bytes:
    """Member encodings Apple's archiver uses; unknown style = stored plain."""
    style = (style or "application/octet-stream").lower()
    if style in (
        "application/gzip",
        "application/x-gzip",
        "application/gzip-compressed",
    ):
        return gzip.decompress(data)
    if style in ("application/bzip2", "application/x-bzip2"):
        return bz2.decompress(data)
    if "lzma" in style:
        return lzma.decompress(data)
    if style in ("application/zlib", "application/x-zlib"):
        return zlib.decompress(data)
    return data


def read_toc(f):
    """Return (toc_xml_bytes, heap_start_offset) from an open xar stream."""
    header = f.read(28)
    if len(header) < 28 or header[:4] != b"xar!":
        sys.exit("error: not an Xcode .xip / xar archive (bad magic)")
    # struct xar_header { magic u32, header_size u16, version u16,
    #   toc_length_compressed u64, toc_length_uncompressed u64, checksum_alg u32 }
    _magic, hdr_size, _version, toc_c, _toc_u, _ckalg = struct.unpack(">IHHQQI", header)
    if hdr_size > 28:
        header += f.read(hdr_size - 28)
    compressed = f.read(toc_c)
    for attempt in (
        lambda b: gzip.decompress(b),
        lambda b: zlib.decompress(b),
        lambda b: zlib.decompress(b, -15),
    ):
        try:
            return attempt(compressed), hdr_size + toc_c
        except Exception:
            continue
    sys.exit("error: cannot decompress the archive table of contents")


def collect_files(node, prefix, out):
    """Flatten the TOC's nested <file> tree into (path, data_element) pairs."""
    for child in node.findall("file"):
        name = child.findtext("name") or ""
        path = f"{prefix}/{name}" if prefix else name
        data = child.find("data")
        if data is not None:  # directories carry no <data>
            out.append((path, data))
        collect_files(child, path, out)


def default_dest() -> str:
    return os.path.abspath(
        os.path.join(
            os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".ios-sdk"
        )
    )


def sdk_root_for(dest: str, sample_path: str) -> str:
    """On-disk root: everything up to and including <marker>/<name>.sdk."""
    head = sample_path.split(SDK_MARKER, 1)[0]  # e.g. Xcode.app/Contents/.../
    rel = sample_path.split(SDK_MARKER, 1)[1].split("/", 1)[0]
    return os.path.join(dest, head + SDK_MARKER + rel)


def extract_from_toc(members, xip, heap_start, dest):
    """Classic layout: every file is listed in the xar TOC."""
    sdk_members = []
    for path, data in members:
        if SDK_MARKER in path:
            offset = int(data.findtext("offset", "0"))
            length = int(data.findtext("length", "0"))
            enc = data.find("encoding")
            style = enc.get("style") if enc is not None else None
            sdk_members.append((path, heap_start + offset, length, style))
    if not sdk_members:
        sys.exit("error: archive contains no iPhoneOS SDK")

    sdk_root = sdk_root_for(dest, sdk_members[0][0])
    if os.path.isdir(sdk_root):
        print(f"SDK={sdk_root} (already extracted)")
        return

    fd = os.open(xip, os.O_RDONLY)
    done = 0

    def worker(item):
        nonlocal done
        path, off, length, style = item
        blob = decompress(os.pread(fd, length, off), style)
        target = os.path.join(dest, path)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as fh:
            fh.write(blob)
        done += 1
        if done % 2000 == 0:
            print(f"  ... {done}/{len(sdk_members)} files", flush=True)

    # I/O + zlib run mostly outside the GIL, so threads behave like workers.
    with ThreadPoolExecutor(max_workers=8) as pool:
        list(pool.map(worker, sdk_members))
    os.close(fd)
    print(f"extracted {done} files")
    print(f"SDK={sdk_root}")


# --- Xcode 26 wrapper: pbzx -> cpio ------------------------------------- #


def pbzx_table(fd, coff, clen):
    """Walk chunk headers; return [(payload_off, clen, usize, is_xz)]."""
    if os.pread(fd, 4, coff) != b"pbzx":
        sys.exit("error: Content member is not pbzx")
    pos = coff + 12  # magic + u64 chunk-size hint
    end = coff + clen
    table = []
    while pos < end:
        usize, clen_ = struct.unpack(">QQ", os.pread(fd, 16, pos))
        if usize == 0 or clen_ == 0 or usize > 1 << 24 or clen_ > 100_000_000:
            sys.exit(f"error: bad pbzx chunk header at +{pos - coff}")
        head = os.pread(fd, 6, pos + 16)
        table.append((pos + 16, clen_, usize, head.startswith(XZ_MAGIC)))
        pos += 16 + clen_
    if pos != end:
        sys.exit("error: pbzx chunk chain does not end at the member boundary")
    return table


def extract_from_wrapper(xip, content_off, content_len, dest):
    fd = os.open(xip, os.O_RDONLY)
    table = pbzx_table(fd, content_off, content_len)
    total = len(table)
    print(f"pbzx: {total} chunks, stream ~{sum(t[2] for t in table) // (1 << 30)} GiB")

    buf = bytearray()
    pos = 0  # parse cursor; compacted when it grows past COMPACT_AT
    COMPACT_AT = 1 << 23
    phase = "hdr"  # hdr -> name -> data -> hdr ...
    mode = ns = fs = 0
    path = ""
    fh = None
    writing = symlinking = False
    remaining = 0
    files = 0
    matched = 0
    sdk_rel = ""
    sdk_sample = ""
    samples = []
    done = False
    trailers = 0

    def open_entry(name):
        nonlocal matched, sdk_rel, sdk_sample, writing, symlinking, fh, files
        nonlocal trailers
        if name == "TRAILER!!!":
            # xbs_sortcpio concatenates several cpio sections; each ends with
            # TRAILER!!! and the next header follows immediately.  Don't stop
            # here — consume this entry's data, then the hdr phase either
            # matches the next "070707" (continue) or ends gracefully.
            trailers += 1
            print(f"  ... trailer #{trailers} ({files} files so far)", flush=True)
            return False
        p = name[2:] if name.startswith("./") else name
        if len(samples) < 6:
            samples.append(p)
        if SDK_MARKER in p:
            matched += 1
            if not sdk_rel:
                sdk_rel = p.split(SDK_MARKER, 1)[1].split("/", 1)[0]
                sdk_sample = p
            ftype = stat.S_IFMT(mode)
            target = os.path.join(dest, p)
            if ftype in (stat.S_IFREG, stat.S_IFLNK):
                os.makedirs(os.path.dirname(target), exist_ok=True)
                fh = open(target, "wb")
                writing = True
                symlinking = ftype == stat.S_IFLNK
                files += 1
            elif ftype == stat.S_IFDIR:
                os.makedirs(target, exist_ok=True)
        return False

    def end_entry():
        nonlocal fh, writing, symlinking
        if writing:
            fh.close()
            if symlinking:
                target = os.path.join(dest, path)
                with open(target, "rb") as r:
                    linkto = r.read().decode("utf-8", "replace")
                os.unlink(target)
                try:
                    os.symlink(linkto, target)
                except OSError:
                    pass
            writing = symlinking = False
            fh = None

    def consume():
        nonlocal pos, phase, mode, ns, fs, path, remaining, done
        while not done:
            avail = len(buf) - pos
            if phase == "hdr":
                if avail < CPIO_HDR:
                    return
                h = bytes(buf[pos : pos + CPIO_HDR])
                pos += CPIO_HDR
                if h[:6] != b"070707":
                    if trailers:
                        # Junk (or EOF padding) after the last section's
                        # trailer: a clean end of the concatenated stream.
                        done = True
                        return
                    sys.exit(f"error: cpio magic mismatch (got {h[:6]!r})")
                mode = int(h[MODE_OFF : MODE_OFF + MODE_LEN], 8)
                ns = int(h[NS_OFF : NS_OFF + NS_LEN], 8)
                fs = int(h[FS_OFF : FS_OFF + FS_LEN], 8)
                phase = "name"
            elif phase == "name":
                if avail < ns:
                    return
                name = (
                    bytes(buf[pos : pos + ns])
                    .rstrip(b"\x00")
                    .decode("utf-8", "replace")
                )
                pos += ns
                path = name[2:] if name.startswith("./") else name
                if open_entry(name):
                    done = True
                    return
                remaining = fs
                phase = "data"
            else:  # data
                if remaining == 0:
                    end_entry()
                    phase = "hdr"
                    continue
                if avail == 0:
                    return
                take = avail if avail < remaining else remaining
                if writing:
                    fh.write(memoryview(buf)[pos : pos + take])
                pos += take
                remaining -= take
                if remaining == 0:
                    end_entry()
                    phase = "hdr"

    with ThreadPoolExecutor(max_workers=8) as pool:
        futures = {}

        def submit(i):
            off, cl, us, xz = table[i]

            def work():
                raw = os.pread(fd, cl, off)
                return lzma.decompress(raw) if xz else raw

            return pool.submit(work)

        window = 12
        for i in range(min(window, total)):
            futures[i] = submit(i)
        i = 0
        while i < total:
            buf += futures.pop(i).result()
            j = i + window
            if j < total:
                futures[j] = submit(j)
            i += 1
            if not done:
                consume()
            if pos > COMPACT_AT:
                del buf[:pos]
                pos = 0
            if i % 100 == 0:
                print(f"  ... chunk {i}/{total} ({files} files)", flush=True)
    os.close(fd)
    if matched == 0:
        sys.exit(
            "error: no iPhoneOS SDK entries in stream; sample paths: "
            + "; ".join(samples)
        )
    print(f"extracted {files} files")
    print(f"SDK={sdk_root_for(dest, sdk_sample)}")


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    xip = sys.argv[1]
    dest = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else default_dest()

    with open(xip, "rb") as f:
        toc_bytes, heap_start = read_toc(f)

    root = ET.fromstring(toc_bytes)
    toc = root.find("toc")
    members = []
    collect_files(toc if toc is not None else root, "", members)
    names = [p for p, _ in members]

    if any(SDK_MARKER in p for p in names):
        extract_from_toc(members, xip, heap_start, dest)
    elif all(n in names for n in WRAPPER_MEMBERS):
        by_path = dict(members)
        c = by_path["Content"]
        coff = heap_start + int(c.findtext("offset"))
        clen = int(c.findtext("length"))
        extract_from_wrapper(xip, coff, clen, dest)
    else:
        sys.exit("error: archive contains no iPhoneOS SDK")


if __name__ == "__main__":
    main()
