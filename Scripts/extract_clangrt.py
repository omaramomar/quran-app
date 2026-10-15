#!/usr/bin/env python3
"""Extract the arm64 slice of Xcode's libclang_rt.ios.a into .ios-sdk/clangrt/.

Why this exists: Swift's #available lowering calls ___isPlatformVersionAtLeast,
which no SDK tbd declares — it is provided by compiler-rt's os_version_check.c.o,
and real Xcode links libclang_rt.ios.a into every binary it produces.  Linux
Swift toolchains ship no darwin clang_rt, so we pull the archive from the Xcode
toolchain inside the .xip (it is a FAT Mach-O file; llvm-ar cannot read it) and
hand the linker its arm64 slice.  Scripts/build_ipa.sh appends that slice to
every link line.

Usage:
    python3 Scripts/extract_clangrt.py /path/to/Xcode.xip [out_dir]

Re-runnable: re-extracts, re-slices, overwrites the output.
"""

import glob
import importlib.util
import os
import shutil
import struct
import sys

CPU_TYPE_ARM64 = 0x0100000C
CPU_SUBTYPE_ARM64_ALL = 0
FAT_MAGIC = 0xCAFEBABE
ARCHIVE_MAGIC = b"!<arch>\n"

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)


def load_extractor():
    spec = importlib.util.spec_from_file_location(
        "extract_sdk", os.path.join(HERE, "extract_sdk.py")
    )
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def arm64_slice(fat: bytes) -> bytes:
    """Return the plain archive bytes for the arm64 (not arm64e) slice."""
    if fat[:8] == ARCHIVE_MAGIC:
        return fat  # already a thin archive
    magic, n = struct.unpack(">II", fat[:8])
    if magic != FAT_MAGIC:
        sys.exit(f"error: unexpected magic {magic:#x} in libclang_rt.ios.a")
    for i in range(n):
        cputype, cpusub, off, size, _align = struct.unpack(
            ">IIIII", fat[8 + 20 * i : 28 + 20 * i]
        )
        if cputype == CPU_TYPE_ARM64 and cpusub == CPU_SUBTYPE_ARM64_ALL:
            blob = fat[off : off + size]
            if blob[:8] != ARCHIVE_MAGIC:
                sys.exit("error: arm64 slice is not an ar archive")
            return blob
    sys.exit("error: no arm64 slice in libclang_rt.ios.a")


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    xip = sys.argv[1]
    out_dir = os.path.abspath(
        sys.argv[2] if len(sys.argv) > 2 else os.path.join(REPO, ".ios-sdk", "clangrt")
    )
    scratch = os.path.join(REPO, ".ios-sdk", "clangrt-fat")

    # Marker-targeted run of the SDK extractor: only `.../lib/darwin/...`
    # members are written (~65 MB instead of the whole toolchain).
    extractor = load_extractor()
    extractor.SDK_MARKER = "lib/darwin/"
    sys.argv = ["extract_sdk.py", xip, scratch]
    extractor.main()

    hits = glob.glob(os.path.join(scratch, "**", "libclang_rt.ios.a"), recursive=True)
    if not hits:
        sys.exit("error: libclang_rt.ios.a not found in extraction")
    blob = arm64_slice(open(hits[0], "rb").read())
    os.makedirs(out_dir, exist_ok=True)
    out = os.path.join(out_dir, "libclang_rt.arm64.a")
    with open(out, "wb") as f:
        f.write(blob)
    shutil.rmtree(scratch, ignore_errors=True)
    print(f"wrote {out} ({len(blob)} bytes, arm64 slice of {hits[0]})")


if __name__ == "__main__":
    main()
