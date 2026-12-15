import struct
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))

from pmx_inspect import PMXError, Reader, parse


def minimal_pmx(trailing=b""):
    """Build a valid empty PMX 2.0 file for parser integration tests."""
    data = bytearray(b"PMX ")
    data += struct.pack("<fB", 2.0, 8)
    # UTF-8, no extra UVs, then 1-byte vertex/texture/material/bone/morph/rigid indices.
    data += bytes((1, 0, 1, 1, 1, 1, 1, 1))
    data += struct.pack("<i", 0) * 4  # four model name/comment strings
    data += struct.pack("<i", 0) * 9  # vertices through joints
    return bytes(data) + trailing


class ReaderTests(unittest.TestCase):
    def test_scalar_and_vector_unpack(self):
        r = Reader(struct.pack("<B3f", 7, 1.0, 2.0, 3.0))
        self.assertEqual(r.u8(), 7)
        self.assertEqual(r.vec(3), [1.0, 2.0, 3.0])

    def test_signed_and_unsigned_indices(self):
        r = Reader(struct.pack("<bB", -1, 255))
        self.assertEqual(r.index(1, signed=True), -1)
        self.assertEqual(r.index(1, signed=False), 255)

    def test_invalid_index_width_rejected(self):
        with self.assertRaises(PMXError):
            Reader(b"").index(3)

    def test_truncated_data_rejected(self):
        with self.assertRaises(PMXError):
            Reader(bytes([1])).i32()

    def test_invalid_string_length_rejected(self):
        r = Reader(struct.pack("<i", -1))
        with self.assertRaises(PMXError):
            r.string("utf-8")


class PMXParserIntegrationTests(unittest.TestCase):
    def parse_bytes(self, payload):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "fixture.pmx"
            path.write_bytes(payload)
            return parse(path)

    def test_minimal_valid_pmx(self):
        result = self.parse_bytes(minimal_pmx())
        self.assertEqual(result["pmx_version"], 2.0)
        self.assertEqual(result["encoding"], "utf-8")
        self.assertEqual(result["vertices"], 0)
        self.assertEqual(result["triangles"], 0)
        self.assertEqual(result["materials"], 0)
        self.assertEqual(result["bones"], 0)
        self.assertEqual(result["rigid_bodies"], 0)
        self.assertEqual(result["joints"], 0)
        self.assertEqual(result["trailing_bytes"], 0)

    def test_trailing_data_is_reported_not_silently_consumed(self):
        result = self.parse_bytes(minimal_pmx(b"extra"))
        self.assertEqual(result["trailing_bytes"], 5)

    def test_invalid_signature_rejected(self):
        with self.assertRaises(PMXError):
            self.parse_bytes(b"NOPE" + minimal_pmx()[4:])

    def test_truncated_file_rejected(self):
        with self.assertRaises(PMXError):
            self.parse_bytes(minimal_pmx()[:-1])


if __name__ == "__main__":
    unittest.main()
