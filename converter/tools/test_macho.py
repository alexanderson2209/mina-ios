import argparse
import struct
import tempfile
import unittest
from pathlib import Path

from convert_app import crop_image
from macho import align_string_pool, as_library, find_variable, patch_instruction, retarget, sign_ad_hoc


class StringPoolAlignmentTests(unittest.TestCase):
    def binary(self, stroff=164, gap=4):
        pool = b"\0hello\0\0"
        signature = stroff + len(pool) + gap
        data = bytearray(signature + 16)
        struct.pack_into("<8I", data, 0, 0xfeedfacf, 0x100000c, 0, 6, 3, 112, 0, 0)
        struct.pack_into("<II16sQQQQIIII", data, 32,
                         0x19, 72, b"__LINKEDIT", 0, 4096, 144, len(data) - 144, 1, 1, 0, 0)
        struct.pack_into("<6I", data, 104, 2, 24, 144, 0, stroff, len(pool))
        struct.pack_into("<4I", data, 128, 0x1d, 16, signature, 16)
        data[stroff:stroff + len(pool)] = pool
        data[signature:] = b"S" * 16
        return data, stroff, pool, signature

    def repair(self, data):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        path = Path(directory.name) / "test.dylib"
        path.write_bytes(data)
        return path

    def test_misaligned_linkedit_string_pool_preserves_contents_and_signature(self):
        data, stroff, pool, signature = self.binary()
        path = self.repair(data)
        self.assertTrue(align_string_pool(path))
        result = path.read_bytes()
        self.assertEqual(struct.unpack_from("<I", result, 120)[0], stroff + 4)
        self.assertEqual(result[stroff + 4:stroff + 4 + len(pool)], pool)
        self.assertEqual(result[signature:], data[signature:])
        expected = bytearray(data)
        struct.pack_into("<I", expected, 120, stroff + 4)
        expected[stroff:signature] = bytes(4) + pool
        self.assertEqual(result, expected)
        self.assertFalse(align_string_pool(path))

    def test_aligned_pool_is_unchanged(self):
        data, *_ = self.binary(stroff=168, gap=0)
        path = self.repair(data)
        self.assertFalse(align_string_pool(path))
        self.assertEqual(path.read_bytes(), data)

    def test_insufficient_padding_is_rejected_without_writing(self):
        data, *_ = self.binary(gap=0)
        path = self.repair(data)
        with self.assertRaises(ValueError):
            align_string_pool(path)
        self.assertEqual(path.read_bytes(), data)

    def test_nonzero_padding_is_rejected_without_writing(self):
        data, _, _, signature = self.binary()
        data[signature - 1] = 1
        path = self.repair(data)
        with self.assertRaises(ValueError):
            align_string_pool(path)
        self.assertEqual(path.read_bytes(), data)

    def test_truncated_commands_are_rejected(self):
        data, *_ = self.binary()
        path = self.repair(data[:100])
        with self.assertRaises(ValueError):
            align_string_pool(path)



class PatchInstructionTests(unittest.TestCase):
    OLD, NEW = 0x370800e8, 0xd503201f

    def binary(self, words):
        """Functions _first and _second, three instructions each."""
        strings = b"\0_first\0_second\0"
        code, syms = 256, 256 + 4 * len(words)
        data = bytearray(struct.pack("<8I", 0xfeedfacf, 0x100000c, 0, 2, 2, 176, 0, 0))
        data += struct.pack("<II16sQQQQIIII", 0x19, 152, b"__TEXT", 0x1000, 4096, 0, 4096, 5, 5, 1, 0)
        data += struct.pack("<16s16sQQIIIIIIII", b"__text", b"__TEXT", 0x1100, 4 * len(words), code, 2, 0, 0, 0, 0, 0, 0)
        data += struct.pack("<6I", 2, 24, syms, 2, syms + 32, len(strings))
        data += bytes(code - len(data)) + struct.pack(f"<{len(words)}I", *words)
        data += struct.pack("<IBBHQ", 1, 0x0e, 1, 0, 0x1100) + struct.pack("<IBBHQ", 8, 0x0f, 1, 0, 0x110c)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        path = Path(directory.name) / "test"
        path.write_bytes(data + strings)
        return path

    def words(self, path):
        return list(struct.unpack_from("<6I", path.read_bytes(), 256))

    def test_changes_only_the_named_function(self):
        path = self.binary([1, self.OLD, 2, 3, self.OLD, 4])
        self.assertEqual(patch_instruction(path, "_second", self.OLD, self.NEW), 0x1110)
        self.assertEqual(self.words(path), [1, self.OLD, 2, 3, self.NEW, 4])

    def test_refuses_without_exactly_one_match(self):
        for words in ([1, 2, 3, self.OLD, 5, 6], [self.OLD, self.OLD, 3, 4, 5, 6]):
            path = self.binary(words)
            before = path.read_bytes()
            with self.assertRaises(ValueError):
                patch_instruction(path, "_first", self.OLD, self.NEW)
            self.assertEqual(path.read_bytes(), before)

    def test_changes_a_sequence(self):
        path = self.binary([1, 2, 3, 1, 1, 2])
        self.assertEqual(patch_instruction(path, "_second", [1, 2], [7, 8]), 0x1110)
        self.assertEqual(self.words(path), [1, 2, 3, 1, 7, 8])

    def test_sequence_must_fit_in_the_function(self):
        for symbol, old, new in (("_first", [3, 1], [7, 8]), ("_first", [1, 2], [7])):
            with self.assertRaises(ValueError):
                patch_instruction(self.binary([1, 2, 3, 1, 5, 6]), symbol, old, new)

    def test_refuses_an_unknown_function(self):
        with self.assertRaises(ValueError):
            patch_instruction(self.binary([1, 2, 3, 4, 5, 6]), "_third", 1, self.NEW)


class AsLibraryTests(unittest.TestCase):
    def binary(self, kind=2, zero=b"__PAGEZERO"):
        segment = lambda name, addr, size: struct.pack("<II16sQQQQIIII", 0x19, 72, name, addr, size, 0, 0, 0, 0, 0, 0)
        head = struct.pack("<8I", 0xfeedfacf, 0x100000c, 0, kind, 3, 168, 0x200085, 0)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        path = Path(directory.name) / "program"
        path.write_bytes(head + segment(zero, 0, 1 << 32) + segment(b"__TEXT", 1 << 32, 0x4000) + struct.pack("<IIQQ", 0x80000028, 24, 0x460, 0))
        return path

    def test_changes_only_the_kind_the_flag_and_pagezero(self):
        path = self.binary()
        expected = bytearray(path.read_bytes())
        as_library(path)
        struct.pack_into("<I", expected, 12, 8)
        struct.pack_into("<I", expected, 24, 0x85)
        struct.pack_into("<QQ", expected, 32 + 24, (1 << 32) - 0x4000, 0x4000)
        self.assertEqual(path.read_bytes(), expected)

    def test_refuses_what_is_not_a_program(self):
        for path in (self.binary(kind=6), self.binary(zero=b"__OTHER")):
            before = path.read_bytes()
            with self.assertRaises(ValueError):
                as_library(path)
            self.assertEqual(path.read_bytes(), before)



class RetargetTests(unittest.TestCase):
    """The rest is covered by ipa/test_make_ipa.py, and against Apple's tools by ipa/compare.py."""
    LIBRARY = "/usr/lib/libA.dylib"

    def binary(self, first=0x400):
        commands = [struct.pack("<II16s4Q4I", 0x19, 152, b"__TEXT", 0, 0x4000, 0, 0x4000, 5, 5, 1, 0)
                    + struct.pack("<16s16sQQ8I", b"__text", b"__TEXT", first, 4, first, 2, 0, 0, 0, 0, 0, 0),
                    struct.pack("<II16s4Q4I", 0x19, 72, b"__LINKEDIT", 0x4000, 0x4000, 0x4000, 32, 1, 1, 0, 0),
                    struct.pack("<6I", 0x32, 24, 1, 0, 0, 0),
                    struct.pack("<6I", 0xc, 48, 24, 2, 3, 4) + self.LIBRARY.encode().ljust(24, b"\0"),
                    struct.pack("<4I", 0x1d, 16, 0x4010, 16)]
        body = b"".join(commands)
        data = struct.pack("<8I", 0xfeedfacf, 0x100000c, 0, 6, len(commands), len(body), 0, 0) + body
        return data.ljust(first, b"\0") + b"code".ljust(0x4010 - first, b"\1") + b"S" * 16

    def path(self, data):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        path = Path(directory.name) / "test.dylib"
        path.write_bytes(data)
        return path

    def test_changes_the_commands_and_nothing_else(self):
        data = self.binary()
        path = self.path(data)
        retarget(path, 17 << 16, 27 << 16, {self.LIBRARY: "@rpath/a.dylib"})
        result = path.read_bytes()
        self.assertEqual(result[0x400:], data[0x400:0x4010])
        self.assertIn(struct.pack("<6I", 0x32, 24, 2, 17 << 16, 27 << 16, 0), result)
        self.assertIn(struct.pack("<6I", 0xc, 40, 24, 2, 3, 4) + b"@rpath/a.dylib\0\0", result)
        self.assertIn(b"@executable_path/Frameworks\0", result)

    def test_takes_the_arm64_part_of_a_file_for_two_kinds_of_mac(self):
        data = self.binary()
        fat = struct.pack(">2I10I", 0xcafebabe, 2, 0x1000007, 3, 0x4000, 16, 14, 0x100000c, 0, 0x8000, len(data), 14)
        both, alone = self.path(fat.ljust(0x4000, b"\0") + b"i" * 0x4000 + data), self.path(data)
        for path in (both, alone):
            retarget(path, 1, 2, {})
        self.assertEqual(both.read_bytes(), alone.read_bytes())

    def test_refuses_without_writing(self):
        good = self.binary()
        for data, libraries, words in ((good, {"/usr/lib/other.dylib": "x"}, "doesn't link"), (self.binary(0x160), {}, "no room"),
                                       (good + b"more", {}, "signature"), (good[:100], {}, "load commands"), (b"text", {}, "arm64")):
            path = self.path(data)
            with self.assertRaisesRegex(ValueError, words):
                retarget(path, 1, 2, libraries)
            self.assertEqual(path.read_bytes(), data)

    def test_signs_only_once(self):
        path = self.path(self.binary())
        with self.assertRaises(ValueError):
            sign_ad_hoc(path, "test")  # still has the Mac signature
        retarget(path, 1, 2, {})
        sign_ad_hoc(path, "test")
        with self.assertRaises(ValueError):
            sign_ad_hoc(path, "test")


class FindVariableTests(unittest.TestCase):
    """One read-only and one writable segment at 0x100000000; the variable _rows, and free space after it."""

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = Path(self.dir.name) / "program"
        segments = b""
        for name, addr, prot, last in ((b"__TEXT", 0x100000000, 5, 0x100000100), (b"__DATA", 0x100004000, 3, 0x100004010)):
            section = struct.pack("<16s16sQQIIIIIIII", b"__x", name, addr, last - addr, 0, 0, 0, 0, 0, 0, 0, 0)
            segments += struct.pack("<II16sQQQQiiII", 0x19, 152, name, addr, 0x4000, 0, 0, prot, prot, 1, 0) + section
        strings = b"\0_rows\0_code\0"
        start = 32 + len(segments) + 24
        symbols = struct.pack("<IBBHQ", 1, 0x0e, 2, 0, 0x100004008) + struct.pack("<IBBHQ", 7, 0x0e, 1, 0, 0x100000010)
        symtab = struct.pack("<IIIIII", 2, 24, start, 2, start + 32, len(strings))
        header = struct.pack("<IIIIIIII", 0xfeedfacf, 0x100000c, 0, 2, 3, len(segments) + 24, 0, 0)
        self.path.write_bytes(header + segments + symtab + symbols + strings)

    def tearDown(self):
        self.dir.cleanup()

    def test_finds_a_variable_by_name(self):
        self.assertEqual(find_variable(self.path, "_rows"), 0x4008)

    def test_finds_a_function_by_name(self):
        self.assertEqual(find_variable(self.path, "_code", code=True), 0x10)
        with self.assertRaises(ValueError):
            find_variable(self.path, "_rows", code=True)

    def test_accepts_free_space_after_the_variables(self):
        self.assertEqual(find_variable(self.path, 0x100004010), 0x4010)

    def test_refuses_what_is_not_free_or_not_a_variable(self):
        for where in ("_missing", "_code", 0x100004008, 0x100004014, 0x100007ffc, 0x100008000, 0x100000200):
            with self.subTest(where=where), self.assertRaises(ValueError):
                find_variable(self.path, where)


class CropImageTests(unittest.TestCase):
    def test_reads_columns_and_rows(self):
        self.assertEqual(crop_image("256x16:0-49,100-156x8"), {"width": 256, "height": 16, "keep": [[0, 49, 16], [100, 156, 8]]})

    def test_refuses_pieces_outside_the_image(self):
        for spec in ("256x16", "256x16:5-5", "256x16:0-257", "256x16:0-9x17", "256x16:0-9x0"):
            with self.subTest(spec=spec), self.assertRaises(argparse.ArgumentTypeError):
                crop_image(spec)


if __name__ == "__main__":
    unittest.main()
