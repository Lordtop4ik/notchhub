#!/usr/bin/env python3
"""Build a standards-compliant Debian .deb package for NotchHub Linux on any OS."""

from __future__ import annotations

import hashlib
import io
import os
import tarfile
import time
from pathlib import Path

PACKAGE_NAME = "notchhub"
VERSION = "1.0.3"
ARCH = "all"

ROOT_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = ROOT_DIR.parent
SRC_PKG = ROOT_DIR / "notchhub"
ASSETS_DIR = ROOT_DIR / "assets"
GNOME_EXT_DIR = ROOT_DIR / "gnome-extension"
DIST_DIR = PROJECT_ROOT / "dist"


LAUNCHER_SCRIPT = """#!/bin/sh
# NotchHub Linux launcher
# Prefer native Wayland so drag-and-drop into Telegram/Nautilus/browsers works seamlessly;
# top-center positioning on GNOME Wayland is handled by the bundled notchhub-anchor extension.
if [ "$(id -u)" = "0" ]; then
    echo "Warning: NotchHub should be run as your normal desktop user (not root) so MPRIS and drag-and-drop work." >&2
fi
if [ -z "${QT_QPA_PLATFORM:-}" ]; then
    export QT_QPA_PLATFORM="wayland;xcb"
fi
export PYTHONPATH="/usr/lib/notchhub${PYTHONPATH:+:$PYTHONPATH}"
exec python3 -m notchhub.app "$@"
"""

POSTINST_SCRIPT = """#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
"""

POSTRM_SCRIPT = """#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
"""

COPYRIGHT_TEXT = """Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: NotchHub
Source: https://local/notchhub

Files: *
Copyright: 2026 NotchHub Contributors
License: MIT
 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:
 .
 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.
 .
 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
"""

LINUX_README = """# NotchHub for Ubuntu 26.04 (Linux)

Interactive top-center notch utility for Linux desktops (GNOME/Wayland, KDE, X11).

## Install
```bash
sudo apt update
sudo apt install ./notchhub_1.0.0_all.deb
```

## Run
Launch **NotchHub** from the Ubuntu Applications menu or run:
```bash
notchhub
```

## Notes for Ubuntu 26.04 (GNOME / Wayland)
- By default, `notchhub` uses `QT_QPA_PLATFORM="xcb;wayland"` so it can anchor cleanly at the top center of your screen.
- Open **Settings -> General -> Top Offset** (`0 px` to overlay the top edge, or `32 px` to sit right below the GNOME top bar).
- Use the **System Tray icon** in the top-right corner to toggle the notch, switch tabs, lock it open, or open Settings.
- For the **Mirror** webcam tab, make sure `python3-pyqt6.qtmultimedia` is installed (installed automatically as a Recommended package by `apt`).
"""


def _add_tar_dir(tf: tarfile.TarFile, arcname: str, mtime: int) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.type = tarfile.DIRTYPE
    info.mode = 0o755
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    info.mtime = mtime
    tf.addfile(info)


def _add_tar_bytes(
    tf: tarfile.TarFile, arcname: str, data: bytes, mode: int, mtime: int
) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.type = tarfile.REGTYPE
    info.size = len(data)
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    info.mtime = mtime
    tf.addfile(info, io.BytesIO(data))


def _ensure_parent_dirs(
    tf: tarfile.TarFile, rel_path: str, created: set[str], mtime: int
) -> None:
    parts = rel_path.strip("/").split("/")[:-1]
    acc = "."
    if acc not in created:
        _add_tar_dir(tf, "./", mtime)
        created.add(acc)
    for part in parts:
        acc = f"{acc}/{part}"
        if acc not in created:
            _add_tar_dir(tf, f"{acc}/", mtime)
            created.add(acc)


def _ar_member(name: str, data: bytes, mtime: int) -> bytes:
    """Create a single GNU/Debian ar archive member."""
    if len(name) > 16:
        raise ValueError(f"ar member name too long: {name}")
    header = (
        f"{name:<16}"
        f"{mtime:<12d}"
        f"{0:<6d}"
        f"{0:<6d}"
        f"{0o100644:<8o}"
        f"{len(data):<10d}"
        "`\n"
    ).encode("ascii")
    assert len(header) == 60
    pad = b"\n" if len(data) % 2 == 1 else b""
    return header + data + pad


def build_deb(output_path: Path | None = None) -> Path:
    mtime = int(time.time())
    DIST_DIR.mkdir(parents=True, exist_ok=True)
    out_file = output_path or (DIST_DIR / f"{PACKAGE_NAME}_{VERSION}_{ARCH}.deb")

    # Collect payload files: (relative path without leading ./, bytes, mode)
    payload: list[tuple[str, bytes, int]] = []

    # 1. Launcher script
    payload.append(("usr/bin/notchhub", LAUNCHER_SCRIPT.encode("utf-8"), 0o755))

    # 2. Python package modules
    for py_file in sorted(SRC_PKG.glob("*.py")):
        rel = f"usr/lib/notchhub/notchhub/{py_file.name}"
        payload.append((rel, py_file.read_bytes(), 0o644))

    # 3. Desktop entry & SVG icon
    payload.append(
        (
            "usr/share/applications/notchhub.desktop",
            (ASSETS_DIR / "notchhub.desktop").read_bytes(),
            0o644,
        )
    )
    payload.append(
        (
            "usr/share/icons/hicolor/scalable/apps/notchhub.svg",
            (ASSETS_DIR / "notchhub.svg").read_bytes(),
            0o644,
        )
    )

    # 4. Bundled GNOME Shell extension for top-center anchoring on Wayland
    for ext_file in ("metadata.json", "extension.js"):
        payload.append(
            (
                f"usr/share/gnome-shell/extensions/notchhub-anchor@notchhub.local/{ext_file}",
                (GNOME_EXT_DIR / ext_file).read_bytes(),
                0o644,
            )
        )

    # 5. Docs & copyright
    payload.append(
        ("usr/share/doc/notchhub/README.md", LINUX_README.encode("utf-8"), 0o644)
    )
    payload.append(
        ("usr/share/doc/notchhub/copyright", COPYRIGHT_TEXT.encode("utf-8"), 0o644)
    )

    # Build data.tar.gz and md5sums
    data_buf = io.BytesIO()
    md5_lines: list[str] = []
    total_bytes = 0
    created_dirs: set[str] = set()

    with tarfile.open(fileobj=data_buf, mode="w:gz", format=tarfile.GNU_FORMAT) as tf:
        for rel, content, mode in payload:
            _ensure_parent_dirs(tf, rel, created_dirs, mtime)
            _add_tar_bytes(tf, f"./{rel}", content, mode, mtime)
            digest = hashlib.md5(content).hexdigest()
            md5_lines.append(f"{digest}  {rel}")
            total_bytes += len(content)

    data_tar_gz = data_buf.getvalue()
    installed_kb = max(1, (total_bytes + 1023) // 1024)

    control_text = (
        f"Package: {PACKAGE_NAME}\n"
        f"Version: {VERSION}\n"
        f"Section: utils\n"
        f"Priority: optional\n"
        f"Architecture: {ARCH}\n"
        f"Maintainer: NotchHub <notchhub@local>\n"
        f"Installed-Size: {installed_kb}\n"
        f"Depends: python3 (>= 3.10), python3-pyqt6, python3-dbus\n"
        f"Recommends: python3-pyqt6.qtmultimedia, libnotify-bin, xdg-utils\n"
        f"Description: Interactive notch utility for Linux desktops\n"
        f" NotchHub brings an interactive Dynamic Island / notch bar to Ubuntu\n"
        f" and Linux desktops with MPRIS media controls, drag-and-drop file tray,\n"
        f" quick notes, tasks, countdown timer, clipboard history, downloads\n"
        f" monitor, and webcam mirror.\n"
    )

    # Build control.tar.gz
    ctrl_buf = io.BytesIO()
    with tarfile.open(fileobj=ctrl_buf, mode="w:gz", format=tarfile.GNU_FORMAT) as tf:
        _add_tar_dir(tf, "./", mtime)
        _add_tar_bytes(tf, "./control", control_text.encode("utf-8"), 0o644, mtime)
        _add_tar_bytes(
            tf,
            "./md5sums",
            ("\n".join(md5_lines) + "\n").encode("utf-8"),
            0o644,
            mtime,
        )
        _add_tar_bytes(tf, "./postinst", POSTINST_SCRIPT.encode("utf-8"), 0o755, mtime)
        _add_tar_bytes(tf, "./postrm", POSTRM_SCRIPT.encode("utf-8"), 0o755, mtime)

    control_tar_gz = ctrl_buf.getvalue()

    # Assemble final .deb (ar archive)
    deb_bytes = (
        b"!<arch>\n"
        + _ar_member("debian-binary", b"2.0\n", mtime)
        + _ar_member("control.tar.gz", control_tar_gz, mtime)
        + _ar_member("data.tar.gz", data_tar_gz, mtime)
    )
    out_file.write_bytes(deb_bytes)
    return out_file


if __name__ == "__main__":
    out = build_deb()
    print(f"Built {out} ({out.stat().st_size} bytes)")
