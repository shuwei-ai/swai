#!/usr/bin/env python3
"""Deterministically pack tools/python_sdk/swai_ui into entry/src/main/resources/rawfile/swai_ui.zip."""
from __future__ import annotations

import os
import zipfile

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SRC_DIR = os.path.join(REPO_ROOT, "tools", "python_sdk", "swai_ui")
OUT_ZIP = os.path.join(REPO_ROOT, "entry", "src", "main", "resources", "rawfile", "swai_ui.zip")


def pack() -> str:
    py_files = sorted(
        f for f in os.listdir(SRC_DIR)
        if f.endswith(".py") and os.path.isfile(os.path.join(SRC_DIR, f))
    )
    if not py_files:
        raise RuntimeError(f"No .py files found in {SRC_DIR}")

    os.makedirs(os.path.dirname(OUT_ZIP), exist_ok=True)
    with zipfile.ZipFile(OUT_ZIP, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for fname in py_files:
            full_path = os.path.join(SRC_DIR, fname)
            arcname = f"swai_ui/{fname}"
            info = zipfile.ZipInfo(arcname, date_time=(2025, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(full_path, "rb") as fp:
                zf.writestr(info, fp.read())
    return OUT_ZIP


if __name__ == "__main__":
    out = pack()
    print(f"Packed {out} ({os.path.getsize(out)} bytes)")
