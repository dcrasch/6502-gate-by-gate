#!/usr/bin/env python3
"""Build a real FAT32 image for the monitor's SD-card simulation tests.

Requires dosfstools and mtools. The image is a superfloppy by default or an MBR
partition with --mbr, with 512-byte sectors and one sector per cluster. The
first file crosses several clusters to exercise FAT chain traversal.
"""

import argparse
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile


def run(*args):
    subprocess.run(args, check=True, stdout=subprocess.DEVNULL)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("program", type=Path, help="write the expected program bytes here")
    parser.add_argument("--mbr", action="store_true", help="place the volume in an MBR partition at LBA 2048")
    args = parser.parse_args()
    args.image.parent.mkdir(parents=True, exist_ok=True)
    args.program.parent.mkdir(parents=True, exist_ok=True)

    # LDA #$2A; STA $8000; BRK, followed by a recognizable multi-sector payload.
    program = bytes((0xA9, 0x2A, 0x8D, 0x00, 0x80, 0x00)) + bytes(
        (i * 37 + 11) & 0xFF for i in range(1500)
    )
    args.program.write_bytes(program)
    sectors = 40 * 1024 * 1024 // 512
    partition_start = 2048 if args.mbr else 0
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        volume = root / "volume.img"
        with volume.open("wb") as image:
            image.truncate(sectors * 512)
        run("mkfs.fat", "-F", "32", "-s", "1", "-h", str(partition_start),
            "-n", "TESTCARD", str(volume))
        (root / "PROG.BIN").write_bytes(program)
        (root / "TOOBIG.BIN").write_bytes(bytes(0x7E01))
        (root / "EMPTY.BIN").write_bytes(b"")
        for name in ("PROG.BIN", "TOOBIG.BIN", "EMPTY.BIN"):
            run("mcopy", "-i", str(volume), str(root / name), "::" + name)
        with args.image.open("wb") as image:
            if args.mbr:
                mbr = bytearray(512)
                # Partition type 0C: FAT32 with LBA addressing. CHS fields are
                # saturated because the test uses the LBA fields exclusively.
                mbr[446:462] = b"\x00\xfe\xff\xff\x0c\xfe\xff\xff" + struct.pack(
                    "<II", partition_start, sectors
                )
                mbr[510:512] = b"\x55\xaa"
                image.write(mbr)
                image.write(bytes((partition_start - 1) * 512))
            with volume.open("rb") as source:
                shutil.copyfileobj(source, image)


if __name__ == "__main__":
    main()
