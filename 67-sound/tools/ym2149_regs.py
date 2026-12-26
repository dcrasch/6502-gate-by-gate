#!/usr/bin/env python3
"""Convert a YM2149 example file into the compact register stream used by
ym2149.s.

The source is a YM2/YM3/YM4/YM5/YM6 file as found in the ym2149-rs examples
(https://github.com/slippyex/ym2149-rs/tree/main/examples). LHA-compressed
YM files are unpacked with bsdtar when it is installed.

The output is a sequence of frames at 50 Hz. Each changed register is
stored as two bytes: the register number (0..13) and its value. A 0xFF
byte ends the frame. Registers that did not change since the previous frame
are left out, and the YM5/YM6 sentinel 0xFF in register 13 means "do not
write register 13"; the 6502 player relies on this format.
"""
import argparse
import struct
import subprocess
import sys


def unpack(path: str, data: bytes) -> bytes:
    if data[:4] in (b"YM2!", b"YM3!", b"YM3b", b"YM4!", b"YM5!", b"YM6!"):
        return data
    try:
        return subprocess.check_output(["bsdtar", "-xOf", path])
    except (OSError, subprocess.CalledProcessError) as exc:
        raise SystemExit(
            "the file is LHA-compressed and bsdtar could not unpack it"
        ) from exc


def parse_ym(data: bytes):
    magic = data[:4]
    if magic == b"YM2!":
        payload = data[4:]
        if len(payload) % 14:
            raise ValueError("YM2 payload is not a multiple of 14 bytes")
        frames = len(payload) // 14
        return [
            [payload[j + frames * r] for r in range(14)] + [0, 0]
            for j in range(frames)
        ]

    if magic in (b"YM3!", b"YM3b"):
        payload = data[4:]
        if len(payload) % 14:
            raise ValueError("YM3 payload is not a multiple of 14 bytes")
        frames = len(payload) // 14
        return [
            [payload[j + frames * r] for r in range(14)] + [0, 0]
            for j in range(frames)
        ]

    if magic in (b"YM4!", b"YM5!", b"YM6!"):
        frame_count = struct.unpack(">I", data[12:16])[0]
        attributes = struct.unpack(">I", data[16:20])[0]
        digidrum_count = struct.unpack(">H", data[20:22])[0]
        extra_size = struct.unpack(">H", data[32:34])[0]
        offset = 34 + extra_size
        # Digidrum sizes and payloads (rare in the examples used here).
        if magic == b"YM6!":
            for _ in range(digidrum_count):
                size = struct.unpack(">I", data[offset:offset + 4])[0]
                offset += 4 + size
            offset += extra_size
        else:
            for _ in range(digidrum_count):
                size = struct.unpack(">I", data[offset:offset + 4])[0]
                offset += 4 + size
        # Song name, author, comment, each NUL-terminated.
        for _ in range(3):
            offset = data.index(0, offset) + 1
        body = data[offset:offset + frame_count * 16]
        if len(body) != frame_count * 16:
            raise ValueError("truncated register data")
        if attributes & 1:
            # Interleaved: all frames' R0, then all frames' R1, ...
            return [
                [body[r * frame_count + j] for r in range(16)]
                for j in range(frame_count)
            ]
        return [list(body[j * 16:(j + 1) * 16]) for j in range(frame_count)]

    raise ValueError(f"unknown YM header {data[:4]!r}")


def encode_frames(frames, start: int, count: int):
    prev = [0] * 14
    out = bytearray()
    for frame in frames[start:start + count]:
        for r in range(14):
            if r == 13 and frame[13] == 0xFF:
                continue
            if frame[r] != prev[r]:
                out.append(r)
                out.append(frame[r])
                prev[r] = frame[r]
        out.append(0xFF)
    return bytes(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("input")
    ap.add_argument("--output", required=True)
    ap.add_argument("--start", type=int, default=0)
    ap.add_argument("--frames", type=int, default=None,
                    help="number of frames (20ms each) to keep; default all")
    ap.add_argument("--end-marker", action="store_true",
                    help="append $FE for the hardware boot player")
    args = ap.parse_args()

    data = unpack(args.input, open(args.input, "rb").read())
    frames = parse_ym(data)
    count = len(frames) - args.start
    if args.frames is not None:
        count = min(count, args.frames)
    packed = encode_frames(frames, args.start, count)
    if args.end_marker:
        packed += b"\xFE"
    open(args.output, "wb").write(packed)
    print(f"{args.input}: {len(frames)} frames, keeping {count} "
          f"({count / 50:.2f} s), {len(packed)} bytes")


if __name__ == "__main__":
    main()
