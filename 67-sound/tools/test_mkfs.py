#!/usr/bin/env python3
# Chapter 66: tests for tools/mkfs.py, the builder of Lee Davison filesystem
# images. The image is parsed here a second time, independently of the
# builder, so that a mistake in one cannot hide in the other.
import os
import tempfile
import unittest

import mkfs

SECTOR = 512


def parse(image):
    """Read the root and its files from an image. Returns (root, files)."""
    flags = image[0]
    length = image[1] | image[2] << 8
    end = image.index(0, 3)
    root_name = image[3:end]
    root_payload = end + 1
    files = []
    for at in range(root_payload, root_payload + length, 2):
        header = image[at] | image[at + 1] << 8
        entry_flags = image[header]
        entry_length = image[header + 1] | image[header + 2] << 8
        name_end = image.index(0, header + 3)
        name = image[header + 3:name_end]
        payload = name_end + 1
        files.append((name, entry_flags, entry_length,
                      image[payload:payload + entry_length], header))
    return (flags, root_name, length, root_payload), files


class BuildTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)

    def host(self, name, data):
        path = os.path.join(self.dir.name, name)
        with open(path, "wb") as out:
            out.write(data)
        return path

    def build(self, *paths):
        return mkfs.build(list(paths))[0]

    def test_one_file(self):
        image = self.build(self.host("hello.bin", b"hello"))
        root, files = parse(image)
        self.assertEqual(root[0], 0x40)
        self.assertEqual(root[1], b"")
        self.assertEqual(root[2], 2)
        self.assertEqual(root[3], 4)
        self.assertEqual(len(files), 1)
        name, flags, length, payload, header = files[0]
        self.assertEqual(name, b"hello.bin")
        self.assertEqual(flags, 0)
        self.assertEqual(length, 5)
        self.assertEqual(payload, b"hello")
        self.assertEqual(header, 6)
        self.assertEqual(len(image) % SECTOR, 0)

    def test_two_files_in_order(self):
        image = self.build(self.host("a", b"one"), self.host("b", b"two"))
        root, files = parse(image)
        self.assertEqual([f[0] for f in files], [b"a", b"b"])
        self.assertEqual(files[0][3], b"one")
        self.assertEqual(files[1][3], b"two")
        self.assertLess(files[0][4], files[1][4])

    def test_empty_file(self):
        image = self.build(self.host("empty", b""))
        root, files = parse(image)
        self.assertEqual(files[0][2], 0)
        self.assertEqual(files[0][3], b"")

    def test_case_is_kept(self):
        image = self.build(self.host("Tessel.BIN", b"x"))
        root, files = parse(image)
        self.assertEqual(files[0][0], b"Tessel.BIN")

    def test_padding(self):
        image = self.build(self.host("x", b"a" * 100))
        self.assertEqual(len(image), SECTOR)
        self.assertEqual(image[-1], 0)

    def test_largest_fitting_image(self):
        image = self.build(self.host("big", b"\xAA" * 65000))
        self.assertLessEqual(len(image), 65536)
        self.assertEqual(len(image) % SECTOR, 0)
        root, files = parse(image)
        self.assertEqual(files[0][2], 65000)
        self.assertEqual(files[0][3], b"\xAA" * 65000)

    def test_too_large_image(self):
        paths = [self.host("a", b"\x00" * 22000),
                 self.host("b", b"\x00" * 22000),
                 self.host("c", b"\x00" * 22000)]
        with self.assertRaises(mkfs.Error):
            self.build(*paths)

    def test_single_file_too_large(self):
        with self.assertRaises(mkfs.Error):
            self.build(self.host("big", b"\x00" * 65536))

    def test_duplicate_name(self):
        first = self.host("same", b"1")
        other_dir = os.path.join(self.dir.name, "other")
        os.mkdir(other_dir)
        second = os.path.join(other_dir, "same")
        with open(second, "wb") as out:
            out.write(b"2")
        with self.assertRaises(mkfs.Error):
            self.build(first, second)

    def test_no_files(self):
        with self.assertRaises(mkfs.Error):
            self.build()

    def test_missing_file(self):
        with self.assertRaises(mkfs.Error):
            self.build(os.path.join(self.dir.name, "not-there"))

    def test_hex_file(self):
        image = self.build(self.host("x", b"\x01\x02"))
        hex_path = os.path.join(self.dir.name, "card.hex")
        mkfs.write_hex(image, hex_path)
        with open(hex_path) as src:
            lines = src.read().splitlines()
        self.assertEqual(len(lines), 65536)
        self.assertEqual(lines[0], "40")
        self.assertEqual(lines[4], "06")


if __name__ == "__main__":
    unittest.main()
