#!/usr/bin/env python3
r"""Publish a finished IPA to the GitHub repo in one step.

Usage:
    python3 Scripts/release.py 33
    python3 Scripts/release.py 34 /path/to/Quran\ App\ V34.ipa

Copies the build into Releases/, records its checksum, commits and pushes.
The token comes from $GITHUB_TOKEN, or from the local OpenCode config when
running on the build machine. It is never written to the repo or printed.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RELEASES = ROOT / "Releases"
README = RELEASES / "README.md"
REMOTE = "https://github.com/omaricothebest2/quran-app.git"


def git(*args: str, redact: str | None = None) -> str:
    # Authentication is carried by the temporary tokenized remote URL. An
    # extra Authorization header makes GitHub reject the push as invalid.
    command = ["git", "-C", str(ROOT), *args]
    result = subprocess.run(command, capture_output=True, text=True)
    output = (result.stdout + result.stderr).replace(redact or "", "<token>")
    if result.returncode:
        raise SystemExit(f"git {' '.join(args[:2])} failed:\n{output}")
    return output


def token_from_env_or_config() -> str:
    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if token:
        return token
    config = Path("/home/omar/my-project/opencode.json")
    if config.exists():
        match = re.search(
            r'"GITHUB_PERSONAL_ACCESS_TOKEN"\s*:\s*"([^"]+)"',
            config.read_text(encoding="utf-8"),
        )
        if match:
            return match.group(1)
    raise SystemExit("No GitHub token: set GITHUB_TOKEN or configure OpenCode.")


def add_row(version: int, checksum: str) -> None:
    row = f"| V{version} | `Quran App V{version}.ipa` | `{checksum}` |"
    text = README.read_text(encoding="utf-8")
    if re.search(rf"^\| V{version} \|", text, re.M):
        raise SystemExit(f"V{version} is already listed in {README}")
    lines = text.splitlines()
    for index, line in enumerate(lines):
        if line.startswith("| ---"):
            lines.insert(index + 1, row)
            break
    else:
        raise SystemExit("Could not find the release table header")
    README.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    if len(sys.argv) < 2:
        raise SystemExit("usage: release.py <version> [ipa path]")
    version = sys.argv[1]
    if not re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", version):
        raise SystemExit(f"invalid version: {version}")
    source = Path(
        sys.argv[2]
        if len(sys.argv) > 2
        else f"/mnt/c/Users/omarm/Downloads/Quran App V{version}.ipa"
    )
    if not source.is_file():
        raise SystemExit(f"IPA not found: {source}")

    # The next build will stamp this number into the bundle, so Settings
    # always shows the same release as the IPA name.
    (ROOT / "VERSION").write_text(f"{version}\n", encoding="utf-8")
    project = ROOT / "project.yml"
    text = project.read_text(encoding="utf-8")
    text = re.sub(r'(CFBundleShortVersionString: )"[0-9.]+"', rf'\1"{version}.0"', text)
    text = re.sub(r'(CFBundleVersion: )"[0-9.]+"', rf'\1"{version}"', text)
    project.write_text(text, encoding="utf-8")

    RELEASES.mkdir(exist_ok=True)
    target = RELEASES / f"Quran App V{version}.ipa"
    shutil.copyfile(source, target)
    checksum = hashlib.md5(target.read_bytes()).hexdigest()
    add_row(version, checksum)

    token = token_from_env_or_config()
    git("add", "-f", str(target.relative_to(ROOT)), str(README.relative_to(ROOT)))
    git("commit", "-m", f"release: Quran App V{version} ({checksum})")
    git(
        "remote",
        "set-url",
        "origin",
        REMOTE.replace("github.com", f"x-access-token:{token}@github.com"),
    )
    try:
        git("push", "origin", "main", redact=token)
    finally:
        git("remote", "set-url", "origin", REMOTE)

    print(
        f"Published Quran App V{version} — {target.stat().st_size} B — md5 {checksum}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
