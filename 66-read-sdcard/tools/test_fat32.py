#!/usr/bin/env python3
"""Unit tests for bootmon65/fat32.s, using py65 and a simulated FPGA reader.

Run from this chapter with ``make test-fat32`` or ``python3 tools/test_fat32.py``.

Requires ca65, ld65 and py65 (``python3 -m pip install py65``). Tests using
tools/make_fat_fixture.py additionally require mkfs.fat and mcopy; those tests
are skipped when either host tool is unavailable.
"""

from pathlib import Path
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest

try:
    from py65.devices.mpu6502 import MPU
except ImportError:
    MPU = None

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "bootmon65" / "fat32.s"


class SparseImage:
    """A large zero-filled card whose nonzero sectors are kept in a dictionary."""

    def __init__(self, sectors):
        self.length = sectors * 512
        self.sectors = {}

    def __len__(self):
        return self.length

    def __getitem__(self, index):
        sector, offset = divmod(index, 512)
        return self.sectors.get(sector, bytes(512))[offset]

    def write_sector(self, number, contents):
        assert len(contents) == 512
        self.sectors[number] = bytes(contents)


class CardMemory:
    """64 KiB RAM plus the chapter's streaming SD register interface."""

    def __init__(self, image, program=b"", ready=True):
        self.data = bytearray(65536)
        self.image = image
        self.ready = ready
        self.lba = 0
        self.selected = 0
        self.position = 0
        self.starts = 0
        self.data[0xC000:0xC000 + len(program)] = program

    def __getitem__(self, address):
        if isinstance(address, slice):
            return self.data[address]
        if address == 0x8030:
            start = self.lba * 512
            value = self.image[start + self.position] if start + self.position < len(self.image) else 0
            if self.position < 511:
                self.position += 1
            return value
        if address == 0x8031:
            # A started, present sector is immediately ready in this host model.
            return 0x83 if self.ready and self.lba * 512 < len(self.image) else 0x03
        return self.data[address]

    def __setitem__(self, address, value):
        value &= 0xFF
        if address == 0x8032:
            self.lba = self.selected
            self.position = 0
            self.starts += 1
        elif 0x8033 <= address <= 0x8036:
            shift = (address - 0x8033) * 8
            self.selected = (self.selected & ~(0xFF << shift)) | (value << shift)
        else:
            self.data[address] = value


class Fat32Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if MPU is None:
            raise unittest.SkipTest("py65 is not installed")
        cls.tmp = tempfile.TemporaryDirectory()
        tmp = Path(cls.tmp.name)
        cfg = tmp / "fat32.cfg"
        cfg.write_text(
            "MEMORY { ROM: start = $C000, size = $4000, type = ro, file = %O, fill = yes; }\n"
            "SEGMENTS { CODE: load = ROM, type = ro; "
            "RODATA: load = ROM, type = ro, optional = yes; }\n"
        )
        obj = tmp / "fat32.o"
        binary = tmp / "fat32.bin"
        labels = tmp / "fat32.lbl"
        subprocess.run(["ca65", "-o", str(obj), str(SOURCE)], cwd=ROOT, check=True)
        subprocess.run(["ld65", "-C", str(cfg), "-Ln", str(labels), "-o", str(binary), str(obj)], check=True)
        cls.program = binary.read_bytes()
        cls.symbols = {}
        for line in labels.read_text().splitlines():
            fields = line.split()
            if len(fields) >= 3 and fields[0] == "al":
                cls.symbols[fields[2].lstrip(".")] = int(fields[1], 16)

        cls.fixture_dir = None
        if shutil.which("mkfs.fat") and shutil.which("mcopy"):
            cls.fixture_dir = tmp / "fixtures"
            cls.fixture_dir.mkdir()
            for kind, extra in (("super", []), ("mbr", ["--mbr"])):
                subprocess.run(
                    [sys.executable, str(ROOT / "tools" / "make_fat_fixture.py"),
                     str(cls.fixture_dir / (kind + ".img")),
                     str(cls.fixture_dir / (kind + ".bin")), *extra],
                    cwd=ROOT, check=True,
                )

    @classmethod
    def tearDownClass(cls):
        if hasattr(cls, "tmp"):
            cls.tmp.cleanup()

    def machine(self, image, ready=True, short_timeout=False):
        program = self.program
        if short_timeout:
            # Keep timeout tests fast without changing the assembled logic:
            # LDA #$40 / STA fat32_wait+2 becomes LDA #1 / STA ...
            program = bytearray(program)
            signature = b"\xA9\x40\x85\x60"
            offset = program.find(signature)
            self.assertGreaterEqual(offset, 0)
            self.assertEqual(program.find(signature, offset + 1), -1)
            program[offset + 1] = 1
        memory = CardMemory(image, program, ready=ready)
        return MPU(memory=memory, pc=0xC000), memory

    def call(self, mpu, name, limit=2_000_000):
        return_address = 0xFF00
        pushed = return_address - 1
        mpu.memory[0x01FE] = pushed & 0xFF
        mpu.memory[0x01FF] = pushed >> 8
        mpu.sp = 0xFD
        mpu.pc = self.symbols[name]
        for _ in range(limit):
            if mpu.pc == return_address:
                return bool(mpu.p & mpu.CARRY), mpu.a
            mpu.step()
        self.fail(f"{name} did not return (PC=${mpu.pc:04X})")

    def mount(self, image):
        mpu, memory = self.machine(image)
        ok, _ = self.call(mpu, "fat32_init")
        self.assertTrue(ok, f"mount error ${memory[0x53]:02X}")
        return mpu, memory

    def load(self, mpu, index, destination):
        mpu.memory[0x50] = index
        mpu.memory[0x51] = destination & 0xFF
        mpu.memory[0x52] = destination >> 8
        return self.call(mpu, "fat32_load_index")

    @staticmethod
    def entry(name, attr=0, cluster=0, size=0):
        result = bytearray(32)
        result[:11] = name.ljust(11, b" ")[:11]
        result[11] = attr
        struct.pack_into("<H", result, 20, (cluster >> 16) & 0xFFFF)
        struct.pack_into("<H", result, 26, cluster & 0xFFFF)
        struct.pack_into("<I", result, 28, size)
        return result

    def minimal_image(self, entries):
        """One-FAT superfloppy: FAT at LBA 1, root cluster 2 at LBA 2."""
        image = bytearray(512 * 16)
        bpb = image[:512]
        struct.pack_into("<H", bpb, 11, 512)
        bpb[13] = 1
        struct.pack_into("<H", bpb, 14, 1)
        bpb[16] = 1
        struct.pack_into("<I", bpb, 36, 1)
        struct.pack_into("<I", bpb, 44, 2)
        bpb[510:512] = b"\x55\xaa"
        image[:512] = bpb
        struct.pack_into("<I", image, 512 + 2 * 4, 0x0FFFFFF8)  # root EOC
        root = bytearray(512)
        offset = 0
        for item in entries:
            root[offset:offset + 32] = item
            offset += 32
        image[2 * 512:3 * 512] = root
        return image

    def test_minimal_iteration_skips_all_nonvisible_entry_kinds(self):
        entries = [
            self.entry(b"TESTCARD   ", attr=0x08),
            self.entry(b"\xE5DELETED  ", attr=0x00),
            self.entry(b"LONGNAME   ", attr=0x0F),
            self.entry(b"HIDDEN     ", attr=0x02),
            self.entry(b"SYSTEM     ", attr=0x04),
            self.entry(b"PROG    BIN", attr=0x00, cluster=3, size=0),
            self.entry(b"EMPTY   BIN", attr=0x00, cluster=0, size=0),
        ]
        mpu, memory = self.mount(self.minimal_image(entries))
        self.call(mpu, "fat32_openrootdir")
        for expected_index, expected_name in ((1, b"PROG    BIN"), (2, b"EMPTY   BIN")):
            ok, index = self.call(mpu, "fat32_readdir")
            self.assertTrue(ok)
            self.assertEqual(index, expected_index)
            pointer = memory[0x30] | memory[0x31] << 8
            self.assertEqual(bytes(memory.data[pointer:pointer + 11]), expected_name)
        ok, value = self.call(mpu, "fat32_readdir")
        self.assertFalse(ok)
        self.assertEqual(value, 0)
        self.assertEqual(memory[0x53], 0)

    def test_fat28_eoc_reserved_bad_and_lookalike_values(self):
        # Fill the root sector so the seventeenth read must follow its FAT link.
        entries = [self.entry(f"F{i:02d}       BIN".encode(), size=0) for i in range(16)]
        cases = (
            (0x0FFFFFF8, 0),     # proper FAT28 end-of-chain: F8 FF FF 0F
            (0x0FFFFFFF, 0),     # the whole $0FFFFFF8-$0FFFFFFF range is EOC
            (0x0FFFFFF0, 0x28),  # reserved
            (0x0FFFFFF7, 0x28),  # bad cluster
            (0x000FFFF8, 0x28),  # not EOC; out of this tiny image's FAT bounds
        )
        for marker, expected_error in cases:
            with self.subTest(marker=f"{marker:08X}"):
                image = self.minimal_image(entries)
                struct.pack_into("<I", image, 512 + 2 * 4, marker)
                mpu, memory = self.mount(image)
                self.call(mpu, "fat32_openrootdir")
                for expected_index in range(1, 17):
                    ok, index = self.call(mpu, "fat32_readdir")
                    self.assertTrue(ok)
                    self.assertEqual(index, expected_index)
                ok, _ = self.call(mpu, "fat32_readdir")
                self.assertFalse(ok)
                self.assertEqual(memory[0x53], expected_error)

    def test_sparse_large_root_and_file_clusters(self):
        # Byte 2, not byte 3, is $FF in a FAT28 EOC.  These clusters have byte 2
        # = $10 and exercise both BPB root validation and the chain walker.
        root_cluster = 0x00100000
        file_cluster = 0x00100001
        fat_size = (file_cluster >> 7) + 1
        cluster_begin = 1 + fat_size
        root_lba = cluster_begin + root_cluster - 2
        file_lba = cluster_begin + file_cluster - 2
        image = SparseImage(file_lba + 1)

        bpb = bytearray(512)
        struct.pack_into("<H", bpb, 11, 512)
        bpb[13] = 1
        struct.pack_into("<H", bpb, 14, 1)
        bpb[16] = 1
        struct.pack_into("<I", bpb, 36, fat_size)
        struct.pack_into("<I", bpb, 44, root_cluster)
        bpb[510:512] = b"\x55\xaa"
        image.write_sector(0, bpb)

        fat = bytearray(512)
        struct.pack_into("<I", fat, (root_cluster & 0x7F) * 4, 0x0FFFFFF8)
        struct.pack_into("<I", fat, (file_cluster & 0x7F) * 4, 0x0FFFFFF8)
        image.write_sector(1 + (root_cluster >> 7), fat)
        root = bytearray(512)
        root[:32] = self.entry(b"LARGE   BIN", cluster=file_cluster, size=1)
        image.write_sector(root_lba, root)
        contents = bytearray(512)
        contents[0] = 0x5A
        image.write_sector(file_lba, contents)

        mpu, memory = self.mount(image)
        ok, error = self.load(mpu, 1, 0x0301)
        self.assertTrue(ok, f"large-cluster load error ${error:02X}")
        self.assertEqual(memory.data[0x0301], 0x5A)
        self.assertEqual(memory[0x51] | memory[0x52] << 8, 0x0302)

    def test_index_zero_and_past_end_are_distinct_errors(self):
        image = self.minimal_image([self.entry(b"EMPTY   BIN", size=0)])
        mpu, memory = self.mount(image)
        ok, error = self.load(mpu, 0, 0x0300)
        self.assertFalse(ok)
        self.assertEqual(error, 0x29)
        ok, error = self.load(mpu, 2, 0x0300)
        self.assertFalse(ok)
        self.assertEqual(error, 0x24)

    def test_directory_is_rejected_before_loading(self):
        image = self.minimal_image([self.entry(b"SUBDIR     ", attr=0x10, cluster=3)])
        mpu, memory = self.mount(image)
        ok, error = self.load(mpu, 1, 0x0300)
        self.assertFalse(ok)
        self.assertEqual(error, 0x25)

    def test_64k_size_fails_without_touching_destination(self):
        image = self.minimal_image([self.entry(b"HUGE    BIN", cluster=3, size=0x10000)])
        mpu, memory = self.mount(image)
        memory.data[0x0300:0x0310] = b"sentinel bytes!!"
        before = memory.data[0x0300:0x0310]
        ok, error = self.load(mpu, 1, 0x0300)
        self.assertFalse(ok)
        self.assertEqual(error, 0x26)
        self.assertEqual(memory.data[0x0300:0x0310], before)

    def test_bad_mbr_and_missing_partition_errors(self):
        mpu, memory = self.machine(bytes(512))
        ok, error = self.call(mpu, "fat32_init")
        self.assertFalse(ok)
        self.assertEqual(error, 0x20)
        image = bytearray(512)
        image[510:512] = b"\x55\xaa"
        mpu, memory = self.machine(image)
        ok, error = self.call(mpu, "fat32_init")
        self.assertFalse(ok)
        self.assertEqual(error, 0x21)

    def test_sd_timeout_does_not_validate_cache_and_can_be_retried(self):
        image = self.minimal_image([self.entry(b"EMPTY   BIN", size=0)])
        mpu, memory = self.machine(image, ready=False, short_timeout=True)
        ok, error = self.call(mpu, "fat32_init")
        self.assertFalse(ok)
        self.assertEqual(error, 0x10)
        self.assertEqual(memory.data[0x63], 0)  # fat32_cache_valid
        memory.ready = True
        ok, error = self.call(mpu, "fat32_init")
        self.assertTrue(ok)
        self.assertEqual(memory.data[0x53], 0)

    @unittest.skipUnless(shutil.which("mkfs.fat") and shutil.which("mcopy"), "mkfs.fat/mcopy unavailable")
    def test_real_superfloppy_volume_label_does_not_consume_index(self):
        image = (self.fixture_dir / "super.img").read_bytes()
        mpu, memory = self.mount(image)
        self.call(mpu, "fat32_openrootdir")
        ok, index = self.call(mpu, "fat32_readdir")
        self.assertTrue(ok)
        self.assertEqual(index, 1)
        pointer = memory[0x30] | memory[0x31] << 8
        self.assertEqual(bytes(memory.data[pointer:pointer + 11]), b"PROG    BIN")

    @unittest.skipUnless(shutil.which("mkfs.fat") and shutil.which("mcopy"), "mkfs.fat/mcopy unavailable")
    def test_real_mbr_and_multicluster_load(self):
        image = (self.fixture_dir / "mbr.img").read_bytes()
        expected = (self.fixture_dir / "mbr.bin").read_bytes()
        mpu, memory = self.mount(image)
        ok, error = self.load(mpu, 1, 0x0300)
        self.assertTrue(ok, f"load error ${error:02X}")
        self.assertEqual(bytes(memory.data[0x0300:0x0300 + len(expected)]), expected)
        self.assertEqual(memory[0x51] | memory[0x52] << 8, 0x0300 + len(expected))
        self.assertEqual(struct.unpack_from("<I", memory.data, 0x54)[0], len(expected))

        # An unaligned destination exercises both indexed-copy page crossings.
        mpu, memory = self.mount(image)
        ok, error = self.load(mpu, 1, 0x0317)
        self.assertTrue(ok, f"unaligned load error ${error:02X}")
        self.assertEqual(bytes(memory.data[0x0317:0x0317 + len(expected)]), expected)
        self.assertEqual(memory[0x51] | memory[0x52] << 8, 0x0317 + len(expected))

    @unittest.skipUnless(shutil.which("mkfs.fat") and shutil.which("mcopy"), "mkfs.fat/mcopy unavailable")
    def test_real_empty_file_and_bounds_do_no_writes(self):
        image = (self.fixture_dir / "super.img").read_bytes()
        mpu, memory = self.mount(image)
        memory.data[0x0300] = 0xA5
        ok, _ = self.load(mpu, 3, 0x0300)  # PROG, TOOBIG, EMPTY
        self.assertTrue(ok)
        self.assertEqual(memory[0x51] | memory[0x52] << 8, 0x0300)
        self.assertEqual(memory.data[0x0300], 0xA5)

        for destination in (0x0200, 0x02AF, 0x7DFF):
            ok, error = self.load(mpu, 1, destination)
            self.assertFalse(ok)
            self.assertEqual(error, 0x27)
        ok, error = self.load(mpu, 2, 0x0300)  # 0x7E01-byte TOOBIG.BIN
        self.assertFalse(ok)
        self.assertEqual(error, 0x27)

    @staticmethod
    def find_dirent(image, name):
        offset = image.find(name)
        if offset < 0 or offset % 32:
            raise AssertionError("directory entry not found")
        return offset

    @unittest.skipUnless(shutil.which("mkfs.fat") and shutil.which("mcopy"), "mkfs.fat/mcopy unavailable")
    def test_fat28_ignores_reserved_bit31_and_rejects_bad_cluster(self):
        original = bytearray((self.fixture_dir / "super.img").read_bytes())
        dirent = self.find_dirent(original, b"PROG    BIN")
        cluster = struct.unpack_from("<H", original, dirent + 26)[0]
        reserved = struct.unpack_from("<H", original, 14)[0]
        fat_entry = reserved * 512 + cluster * 4
        following = struct.unpack_from("<I", original, fat_entry)[0] & 0x0FFFFFFF

        # Upstream kept bit 31 and tested it as EOC.  FAT28 requires clearing it.
        image = bytearray(original)
        struct.pack_into("<I", image, fat_entry, following | 0x80000000)
        expected = (self.fixture_dir / "super.bin").read_bytes()
        mpu, memory = self.mount(image)
        ok, error = self.load(mpu, 1, 0x0300)
        self.assertTrue(ok, f"FAT28 load error ${error:02X}")
        self.assertEqual(bytes(memory.data[0x0300:0x0300 + len(expected)]), expected)

        # $0FFFFFF7 is a bad cluster, not a normal end-of-chain.
        image = bytearray(original)
        struct.pack_into("<I", image, fat_entry, 0x0FFFFFF7)
        mpu, memory = self.mount(image)
        ok, error = self.load(mpu, 1, 0x0300)
        self.assertFalse(ok)
        self.assertEqual(error, 0x28)


if __name__ == "__main__":
    unittest.main(verbosity=2)
