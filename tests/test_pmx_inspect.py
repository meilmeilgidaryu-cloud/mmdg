import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))

from pmx_inspect import PMXError, Reader


class ReaderTests(unittest.TestCase):
    def test_scalar_and_vector_unpack(self):
        import struct
        r = Reader(struct.pack("<B3f", 7, 1.0, 2.0, 3.0))
        self.assertEqual(r.u8(), 7)
        self.assertEqual(r.vec(3), [1.0, 2.0, 3.0])

    def test_signed_and_unsigned_indices(self):
        import struct
        r = Reader(struct.pack("<bB", -1, 255))
        self.assertEqual(r.index(1, signed=True), -1)
        self.assertEqual(r.index(1, signed=False), 255)

    def test_invalid_index_width_rejected(self):
        with self.assertRaises(PMXError):
            Reader(b"").index(3)

    def test_truncated_data_rejected(self):
        with self.assertRaises(PMXError):
            Reader(b"\x01").i32()

    def test_invalid_string_length_rejected(self):
        import struct
        r = Reader(struct.pack("<i", -1))
        with self.assertRaises(PMXError):
            r.string("utf-8")


if __name__ == "__main__":
    unittest.main()
