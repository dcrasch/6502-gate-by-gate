#!/usr/bin/env python3
# Chapter 66: build an SD card image for Lee Davison's 6502 ROM filesystem
# from a list of host files. The image begins at sector 0 of the card; it is
# not a FAT filesystem.
#
#   python3 tools/mkfs.py build/fs.img prog.bin ../65-write-and-run-c-code/build/tessel.bin
#
# The files land in the root directory, each under its host basename, with
# its case kept. The filesystem uses 16-bit offsets and lengths, so the image
# can be no larger than 65,536 bytes and a single file no larger than 65,535
# bytes. The image is padded to a whole number of 512-byte sectors.
#
# The layout is Lee Davison's (https://6502.org/users/mycorner/6502/filesys/):
#
#   offset 0   the root header: $40 (directory), length (2 bytes little
#              endian), $00 (its empty name)
#   offset 4   the root payload: one little-endian 16-bit pointer for each
#              file, to that file's header
#   after that each file's header (flag $00, length, name, $00), then its
#              payload
#
# --hex FILE also writes a 64 KiB memory image as text, one byte on each
# line, for the SD card model in the test benches.
import argparse
import os
import sys

SECTOR = 512
MAX_IMAGE = 65536
MAX_FILE = 65535
MAX_NAME = 255
FLAG_DIRECTORY = 0x40


class Error(Exception):
    pass


def word(value, what):
    if not 0 <= value <= 0xFFFF:
        raise Error("%s is too large for a 16-bit word: %d" % (what, value))
    return bytes((value & 0xFF, value >> 8))


def build(paths):
    entries = []
    seen = {}
    for path in paths:
        try:
            with open(path, "rb") as src:
                data = src.read()
        except OSError as exc:
            raise Error("%s: %s" % (path, exc.strerror or exc)) from exc
        name = os.path.basename(os.path.normpath(path))
        raw = os.fsencode(name)
        if not raw:
            raise Error("%s: the file has no name" % path)
        if len(raw) > MAX_NAME:
            raise Error("%s: the name is %d bytes, more than %d" % (path, len(raw), MAX_NAME))
        if b"/" in raw or b"\0" in raw:
            raise Error("%s: a filename cannot contain / or a null byte" % path)
        if len(data) > MAX_FILE:
            raise Error("%s: %d bytes, more than %d" % (path, len(data), MAX_FILE))
        if raw in seen:
            raise Error("two files are named %s: %s and %s" % (name, seen[raw], path))
        seen[raw] = path
        entries.append((name, raw, data))

    if not entries:
        raise Error("at least one file is needed")

    root_length = 2 * len(entries)
    if root_length > 0xFFFF:
        raise Error("too many files for a 16-bit root directory")

    at = 4 + root_length
    headers = []
    for name, raw, data in entries:
        headers.append(at)
        at += 1 + 2 + len(raw) + 1 + len(data)

    size = (at + SECTOR - 1) // SECTOR * SECTOR
    if size > MAX_IMAGE:
        raise Error("the files need %d bytes, more than the filesystem's %d" % (size, MAX_IMAGE))

    image = bytearray(size)
    image[0] = FLAG_DIRECTORY
    image[1:3] = word(root_length, "the root directory length")
    image[3] = 0
    for index, header in enumerate(headers):
        image[4 + 2 * index:6 + 2 * index] = word(header, "a root entry")

    for (name, raw, data), header in zip(entries, headers):
        image[header] = 0
        image[header + 1:header + 3] = word(len(data), "the length of %s" % name)
        image[header + 3:header + 3 + len(raw)] = raw
        image[header + 3 + len(raw)] = 0
        payload = header + 4 + len(raw)
        image[payload:payload + len(data)] = data

    return bytes(image), list(zip([entry[0] for entry in entries], headers,
                                  [len(entry[2]) for entry in entries]))


def write_hex(image, path):
    padded = image + bytes(MAX_IMAGE - len(image))
    with open(path, "w") as out:
        for byte in padded:
            out.write("%02x\n" % byte)


def main():
    parser = argparse.ArgumentParser(
        description="Build a Lee Davison 6502 ROM filesystem image for the SD card.")
    parser.add_argument("image", help="the .img file to write")
    parser.add_argument("files", nargs="+", help="host files to put in the root directory")
    parser.add_argument("--hex", metavar="FILE",
                        help="also write a 64 KiB text memory image for the test benches")
    args = parser.parse_args()

    try:
        image, entries = build(args.files)
    except Error as exc:
        sys.exit("mkfs: %s" % exc)

    with open(args.image, "wb") as out:
        out.write(image)
    if args.hex:
        write_hex(image, args.hex)

    for name, header, length in entries:
        print("%s: %d bytes, header at $%04X" % (name, length, header))
    print("%s: %d bytes, %d sectors%s" %
          (args.image, len(image), len(image) // SECTOR,
           "; %s written" % args.hex if args.hex else ""))


if __name__ == "__main__":
    main()
