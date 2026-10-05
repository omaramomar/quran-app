#!/usr/bin/env python3
"""Apply the local cross-compile patches to an extracted iPhoneOS SDK.

Two patches, both idempotent — safe to run before every build:

1. swiftinterface compiler version: the SDK ships interfaces stamped with
   the Xcode-bundled compiler version, and swiftc refuses to load a
   .swiftinterface whose `swift-compiler-version` and
   `-interface-compiler-version` do not match itself exactly.  Stamp them
   with the local compiler's version.

2. SwiftShims module: building the target's Swift.swiftmodule needs
   `import SwiftShims`, but swiftc silently drops `-Xcc` flags in that
   mode, so `-Xcc -fmodule-map-file=...` cannot expose it.  Instead the
   declarations from `usr/lib/swift/shims/module.modulemap` are appended
   to `usr/include/module.modulemap`, which sits in the clang importer's
   automatic include path; header paths are rebased relative to
   `usr/include`.

Usage:
    python3 Scripts/patch_sdk.py <path/to/iPhoneOS.sdk>

Prints `patched interfaces=<n> modulemap=<yes|no>` on success.
"""

from __future__ import annotations

import os
import re
import sys

LOCAL_COMPILER_VERSION = "6.4"
MARKER = "// appended: shims modules for cross-compile"

VERSION_RE = re.compile(r"^// swift-compiler-version: .*$", re.M)
FLAG_RE = re.compile(r"-interface-compiler-version \d+(?:\.\d+)*")
HEADER_RE = re.compile(r'header "([^"]+)"')


def patch_interfaces(sdk: str) -> int:
    """Stamp every .swiftinterface with the local compiler's version."""
    count = 0
    version_line = (
        f"// swift-compiler-version: Swift version {LOCAL_COMPILER_VERSION} "
        f"(swift-{LOCAL_COMPILER_VERSION}-RELEASE)"
    )
    for root, _dirs, files in os.walk(sdk):
        for name in files:
            if not name.endswith(".swiftinterface"):
                continue
            path = os.path.join(root, name)
            with open(path, "r", encoding="utf-8") as fh:
                text = fh.read()
            new = VERSION_RE.sub(version_line, text, count=1)
            new = FLAG_RE.sub(
                f"-interface-compiler-version {LOCAL_COMPILER_VERSION}", new
            )
            if new != text:
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(new)
                count += 1
    return count


def patch_modulemap(sdk: str) -> bool:
    """Append the shims module declarations to usr/include's module map."""
    include_map = os.path.join(sdk, "usr", "include", "module.modulemap")
    shims_map = os.path.join(sdk, "usr", "lib", "swift", "shims", "module.modulemap")
    with open(include_map, "r", encoding="utf-8") as fh:
        text = fh.read()
    if MARKER in text:
        return False
    with open(shims_map, "r", encoding="utf-8") as fh:
        block = fh.read()
    # Apple declares the headers relative to usr/lib/swift/shims; rebase
    # them so the same targets resolve from usr/include.
    block = HEADER_RE.sub(r'header "../lib/swift/shims/\1"', block)
    with open(include_map, "w", encoding="utf-8") as fh:
        fh.write(text + "\n" + MARKER + "\n" + block)
    return True


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sdk = os.path.abspath(sys.argv[1])
    if not os.path.isdir(os.path.join(sdk, "usr", "include")):
        sys.exit("error: not an SDK directory (no usr/include)")
    interfaces = patch_interfaces(sdk)
    modulemap = patch_modulemap(sdk)
    print(f"patched interfaces={interfaces} modulemap={'yes' if modulemap else 'no'}")


if __name__ == "__main__":
    main()
