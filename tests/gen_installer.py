#!/usr/bin/env python3
"""Generate small Clickteam-style installers and their synthetic source files."""

import bz2
from pathlib import Path
import random
import struct
import sys
import zlib


NAMES = ("PPTP.EXE", "PPTP.BRO", "PPTP.ORB")


def table_row(path, offset, stored, size):
    name = path.encode("ascii") + b"\0"
    row = bytearray(68 + len(name))
    struct.pack_into("<H", row, 0, len(row))
    struct.pack_into("<II", row, 6, offset, stored)
    struct.pack_into("<I", row, 18, size)
    row[68:] = name
    return bytes(row)


def pe_header():
    header = bytearray(0x400)
    header[:2] = b"MZ"
    struct.pack_into("<I", header, 0x3C, 64)
    struct.pack_into("<4sHHIIIHH", header, 64, b"PE\0\0", 0x14C, 1, 0, 0, 0, 0xE0, 0x102)
    optional = 64 + 24
    struct.pack_into("<H", header, optional, 0x10B)
    struct.pack_into("<I", header, optional + 60, len(header))
    struct.pack_into("<8sIIIII", header, optional + 0xE0, b".text", 0, 0, 0x200, len(header), 0)
    return bytes(header) + b"\x90" * 0x200


def make_installer(directory, files, *, split=False, corrupt=False, exe_name="peril\\PPTP.EXE"):
    directory.mkdir()
    # A non-file action and an unrelated file exercise filtering of table rows.
    rows = [struct.pack("<HH", 4, 5)]
    payload = bytearray()
    entries = [(exe_name, files[NAMES[0]]), ("peril\\pptp.bro", files[NAMES[1]]),
               ("PERIL\\PpTp.OrB", files[NAMES[2]]), ("other\\extra.txt", b"synthetic extra")]
    for path, content in entries:
        compressed = bz2.compress(content)
        if corrupt and path == "PERIL\\PpTp.OrB":
            compressed = b"!" + compressed[1:]
        stored = b"\x02" + compressed
        rows.append(table_row(path, len(payload), len(stored), len(content)))
        payload.extend(stored)

    table = struct.pack("<HH", len(rows), 0) + b"".join(rows)
    table_block = struct.pack("<IB", len(table), 1) + zlib.compress(table)
    # Split within the BRO stream so at least one entry spans both volumes.
    split_at = 6000 if split else len(payload)
    first, second = payload[:split_at], payload[split_at:]
    exe = pe_header() + bytes.fromhex("77 77 67 54 29 48")
    exe += struct.pack("<HHI", 0x143A, 0, len(table_block)) + table_block
    exe += struct.pack("<HHII", 0x7F7F, 0, len(payload), len(first)) + first
    (directory / "Install-PP1.exe").write_bytes(exe)
    if second:
        (directory / "Install-PP1.D01").write_bytes(struct.pack("<I", len(second)) + second)


def generate(root):
    root.mkdir()
    rng = random.Random(1)
    files = {name: bytes(rng.getrandbits(8) for _ in range(size))
             for name, size in zip(NAMES, (4096, 8192, 65536))}
    original = root / "original"
    original.mkdir()
    for name, content in files.items():
        (original / name).write_bytes(content)

    make_installer(root / "single", files)
    make_installer(root / "split", files, split=True)
    make_installer(root / "bad-stream", files, corrupt=True)
    make_installer(root / "bad-companion-stream", files, split=True, corrupt=True)
    make_installer(root / "traversal", files, exe_name="peril\\..\\PPTP.EXE")
    make_installer(root / "odd-name", files, exe_name="peril\\PPTP\t.EXE")

    installer = "Install-PP1.exe"
    companion = "Install-PP1.D01"
    exe = (root / "split" / installer).read_bytes()
    volume = (root / "split" / companion).read_bytes()
    companions = {
        "lowercase": ("Install-PP1.d01", volume),
        "missing": (None, None),
        "truncated": (companion, volume[:-1]),
        "bad-length": (companion, b"\0" * 4 + volume[4:]),
        "installer path ; # = [é]": (companion, volume),
    }
    for label, (name, content) in companions.items():
        directory = root / label
        directory.mkdir()
        (directory / installer).write_bytes(exe)
        if name is not None:
            (directory / name).write_bytes(content)


if __name__ == "__main__":
    generate(Path(sys.argv[1]))
