#!/usr/bin/env python3
"""Extract the iPhoneOS SDK from an Xcode .xip on Linux — no Mac required.

Xcode ships as a .xip, which is Apple's xar format: a 28-byte header, a
compressed XML table of contents, then a heap of compressed file payloads.
Extracting Xcode whole expands to ~20 GB and takes forever; the build only
ever needs the iOS SDK (~2–3 GB), so this reads the TOC directly and unpacks
only members whose path sits under `iPhoneOS.platform/Developer/SDKs/`.

Usage:
    python3 Scripts/extract_sdk.py /path/to/Xcode_16.x.xip [dest_dir]

Prints `SDK=<path>` on success. Stdlib only, no dependencies, no root.
"""

from __future__ import annotations

import gzip
import bz2
import lzma
import os
import struct
import sys
import xml.etree.ElementTree as ET
import zlib
from concurrent.futures import ThreadPoolExecutor

SDK_MARKER = "iPhoneOS.platform/Developer/SDKs/"


# Member encodings used by Apple's archiver. Everything in an Xcode payload
# is one of these three; an unknown style is stored plainly.
def decompress(data: bytes, style: str | None) -> bytes:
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


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    xip = sys.argv[1]
    dest = sys.argv[2] if len(sys.argv) > 2 else None

    with open(xip, "rb") as f:
        toc_bytes, heap_start = read_toc(f)

    root = ET.fromstring(toc_bytes)
    toc = root.find("toc")
    members = []
    collect_files(toc if toc is not None else root, "", members)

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

    # The common directory component after the marker is e.g. iPhoneOS18.5.sdk.
    sdk_rel = min(
        (p.split(SDK_MARKER, 1)[1].split("/", 1)[0] for p, _, _, _ in sdk_members),
        key=len,
    )
    if not dest:
        dest = os.path.join(
            os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".ios-sdk"
        )
    dest = os.path.abspath(dest)
    sdk_root = os.path.join(dest, SDK_MARKER + sdk_rel)

    if os.path.isdir(sdk_root):
        print(f"SDK={sdk_root} (already extracted)")
        return

    fd = os.open(xip, os.O_RDONLY)
    done = 0

    def worker(item):
        nonlocal done
        path, off, length, style = item
        raw = os.pread(fd, length, off)
        blob = decompress(raw, style)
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

    # SDK tools should stay executable; the archiver stores modes in <mode>.
    print(f"extracted {done} files")
    print(f"SDK={sdk_root}")


if __name__ == "__main__":
    main()
