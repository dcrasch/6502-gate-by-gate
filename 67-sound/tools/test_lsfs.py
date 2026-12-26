#!/usr/bin/env python3
# Chapter 66: tests for tools/lsfs.py, the host-side directory lister. Each
# image is built here by hand, so that the lister is checked against the
# format rather than against another reader.
import os
import tempfile
import unittest

import lsfs
import mkfs

SECTOR = 512


def word(value):
    return bytes((value & 0xFF, value >> 8))


def root_with(entries, size=SECTOR):
    """Build an image whose root points at headers placed by the caller.

    entries is a list of (flags, name, data), and each header is put after the
    root's payload. Returns (image, payload offsets).
    """
    image = bytearray(size)
    root_length = 2 * len(entries)
    at = 4 + root_length
    offsets = []
    for flags, name, data in entries:
        offsets.append(at)
        at += 1 + 2 + len(name) + 1 + len(data)
    if at > size:
        raise ValueError("the image is too small")
    image[0] = lsfs.FLAG_DIRECTORY
    image[1:3] = word(root_length)
    image[3] = 0
    for index, offset in enumerate(offsets):
        image[4 + 2 * index:6 + 2 * index] = word(offset)
    for (flags, name, data), offset in zip(entries, offsets):
        image[offset] = flags
        image[offset + 1:offset + 3] = word(len(data))
        image[offset + 3:offset + 3 + len(name)] = name
        image[offset + 3 + len(name)] = 0
        payload = offset + 4 + len(name)
        image[payload:payload + len(data)] = data
    return bytes(image), offsets


class ListingTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)

    def host(self, name, data):
        path = os.path.join(self.dir.name, name)
        with open(path, "wb") as out:
            out.write(data)
        return path

    def test_root_from_mkfs(self):
        image, _ = mkfs.build([self.host("prog.bin", b"\xA9\x2A\x8D\x00\x80\x60")])
        self.assertEqual(lsfs.listing(image), ["prog.bin 0006"])

    def test_root_is_the_default(self):
        image, _ = root_with([(0, b"hello", b"hi")])
        self.assertEqual(lsfs.listing(image), ["hello 0002"])
        self.assertEqual(lsfs.listing(image, "/"), ["hello 0002"])

    def test_empty_root(self):
        image, _ = root_with([])
        self.assertEqual(lsfs.listing(image), [])

    def test_directory_and_nested_file(self):
        image = bytearray(SECTOR)
        # Root: header at 0, payload at 4, one pointer to a directory header.
        directory_at = 6
        image[0] = lsfs.FLAG_DIRECTORY
        image[1:3] = word(2)
        image[3] = 0
        image[4:6] = word(directory_at)
        # Directory "tools": header at 6, payload at 15, one pointer to a file.
        directory_payload = directory_at + 1 + 2 + len(b"tools") + 1
        file_at = directory_payload + 2
        image[directory_at] = lsfs.FLAG_DIRECTORY
        image[directory_at + 1:directory_at + 3] = word(2)
        image[directory_at + 3:directory_at + 8] = b"tools"
        image[directory_at + 8] = 0
        image[directory_payload:directory_payload + 2] = word(file_at)
        # A file "a.bin" of three bytes.
        payload = file_at + 1 + 2 + len(b"a.bin") + 1
        image[file_at] = 0
        image[file_at + 1:file_at + 3] = word(3)
        image[file_at + 3:file_at + 8] = b"a.bin"
        image[file_at + 8] = 0
        image[payload:payload + 3] = b"xyz"
        image = bytes(image)

        self.assertEqual(lsfs.listing(image), ["tools/"])
        self.assertEqual(lsfs.listing(image, "/tools"), ["a.bin 0003"])
        self.assertEqual(lsfs.listing(image, "/tools/"), ["a.bin 0003"])

    def test_case_is_kept(self):
        image, _ = root_with([(0, b"Tessel.BIN", b"x")])
        self.assertEqual(lsfs.listing(image), ["Tessel.BIN 0001"])
        with self.assertRaises(lsfs.Error):
            lsfs.listing(image, "/tessel.bin")

    def test_deleted_entries_are_left_out(self):
        image, _ = root_with([
            (lsfs.FLAG_DELETED, b"old", b"gone"),
            (0, b"new", b"here"),
        ])
        self.assertEqual(lsfs.listing(image), ["new 0004"])

    def test_file_length_uses_four_hex_digits(self):
        image, _ = root_with([(0, b"big", b"\x00" * 0x1234)], size=0x2000)
        self.assertEqual(lsfs.listing(image), ["big 1234"])

    def test_a_file_is_not_a_directory(self):
        image, _ = root_with([(0, b"prog.bin", b"x")])
        with self.assertRaises(lsfs.Error):
            lsfs.listing(image, "/prog.bin")

    def test_missing_entry(self):
        image, _ = root_with([(0, b"prog.bin", b"x")])
        with self.assertRaises(lsfs.Error):
            lsfs.listing(image, "/missing")

    def test_root_must_be_a_directory(self):
        image = bytearray(SECTOR)
        image[0] = 0
        image[1:3] = word(0)
        image[3] = 0
        with self.assertRaises(lsfs.Error):
            lsfs.listing(bytes(image))

    def test_root_must_have_no_name(self):
        image = bytearray(SECTOR)
        image[0] = lsfs.FLAG_DIRECTORY
        image[1:3] = word(0)
        image[3:5] = b"x\0"
        with self.assertRaises(lsfs.Error):
            lsfs.listing(bytes(image))

    def test_odd_directory_length(self):
        image = bytearray(SECTOR)
        image[0] = lsfs.FLAG_DIRECTORY
        image[1:3] = word(1)
        image[3] = 0
        with self.assertRaises(lsfs.Error):
            lsfs.listing(bytes(image))

    def test_header_outside_the_image(self):
        image = bytearray(SECTOR)
        image[0] = lsfs.FLAG_DIRECTORY
        image[1:3] = word(2)
        image[3] = 0
        image[4:6] = word(0xFFFE)
        with self.assertRaises(lsfs.Error):
            lsfs.listing(bytes(image))

    def test_payload_past_the_image(self):
        image, _ = root_with([(0, b"bad", b"x")])
        image = bytearray(image)
        # The file's header begins at 6; make its length run past the image.
        image[7:9] = word(0xFFFF)
        with self.assertRaises(lsfs.Error):
            lsfs.listing(bytes(image))


if __name__ == "__main__":
    unittest.main()
