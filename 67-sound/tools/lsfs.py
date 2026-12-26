#!/usr/bin/env python3
# Chapter 66: list a directory of a Lee Davison 6502 ROM filesystem image,
# without the board. The image is the one tools/mkfs.py writes; the format is
# described in README.md.
#
#   python3 tools/lsfs.py build/fs.img
#   python3 tools/lsfs.py build/fs.img /tools
#
# A directory is printed with a slash after its name; a file with its length,
# four hexadecimal digits, as the monitor's DIR command prints it.
import argparse
import os
import sys

FLAG_DIRECTORY = 0x40
FLAG_DELETED = 0x80


class Error(Exception):
    pass


def parse_header(image, offset):
    """Return (flags, length, name, payload) for the header at offset."""
    if not 0 <= offset <= len(image) - 3:
        raise Error("the header at $%04X is outside the image" % offset)
    flags = image[offset]
    length = image[offset + 1] | image[offset + 2] << 8
    end = image.find(b"\0", offset + 3)
    if end < 0:
        raise Error("the name of the header at $%04X has no end" % offset)
    name = image[offset + 3:end]
    payload = end + 1
    if payload + length > len(image):
        raise Error("the payload of %s runs past the image" % display_name(name))
    return flags, length, name, payload


def display_name(name):
    if name:
        return os.fsdecode(name)
    return "/"


def root_directory(image):
    flags, length, name, payload = parse_header(image, 0)
    if not flags & FLAG_DIRECTORY:
        raise Error("the root is not a directory")
    if flags & FLAG_DELETED:
        raise Error("the root is deleted")
    if name:
        raise Error("the root has a name")
    return payload, length


def entries(image, payload, length):
    """Yield the headers in a directory payload, deleted ones left out."""
    if length % 2:
        raise Error("a directory payload has an odd length: %d bytes" % length)
    for at in range(payload, payload + length, 2):
        offset = image[at] | image[at + 1] << 8
        header = parse_header(image, offset)
        if header[0] & FLAG_DELETED:
            continue
        yield header


def resolve(image, path):
    """Return the header of the directory that path names."""
    if not path.startswith("/"):
        raise Error("the path must begin with /")
    parts = [os.fsencode(part) for part in path.split("/") if part]
    payload, length = root_directory(image)
    header = (FLAG_DIRECTORY, length, b"", payload)
    for part in parts:
        found = None
        for entry in entries(image, payload, length):
            if entry[2] == part:
                found = entry
                break
        if found is None:
            raise Error("%s: not found" % display_name(part))
        if not found[0] & FLAG_DIRECTORY:
            raise Error("%s: not a directory" % os.fsdecode(part))
        header = found
        payload, length = found[3], found[1]
    return header


def listing(image, path="/"):
    """Return the lines that DIR would print for the directory path."""
    flags, length, name, payload = resolve(image, path)
    lines = []
    for entry_flags, entry_length, entry_name, entry_payload in entries(image, payload, length):
        if entry_flags & FLAG_DIRECTORY:
            lines.append("%s/" % display_name(entry_name))
        else:
            lines.append("%s %04X" % (display_name(entry_name), entry_length))
    return lines


def load(path):
    try:
        with open(path, "rb") as src:
            return src.read()
    except OSError as exc:
        raise Error("%s: %s" % (path, exc.strerror or exc)) from exc


def main():
    parser = argparse.ArgumentParser(
        description="List a directory of a Lee Davison 6502 ROM filesystem image.")
    parser.add_argument("image", help="the .img file to read")
    parser.add_argument("path", nargs="?", default="/",
                        help="the directory to list (default: /)")
    args = parser.parse_args()

    try:
        for line in listing(load(args.image), args.path):
            print(line)
    except Error as exc:
        sys.exit("lsfs: %s" % exc)


if __name__ == "__main__":
    main()
