import struct
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from vmd_to_json import convert_vmd
from sidecar_to_glb import build_vertex_morph_targets


def make_vmd():
    data = bytearray(b"Vocaloid Motion Data 0002".ljust(30, b"\0"))
    data += "Cammy".encode("cp932").ljust(20, b"\0")
    data += struct.pack("<I", 2)
    for frame, x in ((0, 0.0), (30, 1.5)):
        data += "センター".encode("cp932").ljust(15, b"\0")
        data += struct.pack("<I3f4f", frame, x, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0)
        data += bytes([20, 20, 107, 107] * 16)
    data += struct.pack("<I", 1)
    data += "笑い".encode("cp932").ljust(15, b"\0")
    data += struct.pack("<If", 15, 0.75)
    return bytes(data)


class VMDConverterTests(unittest.TestCase):
    def test_bone_and_morph_tracks_are_decoded(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "motion.vmd"
            output = Path(tmp) / "motion.json"
            source.write_bytes(make_vmd())
            result = convert_vmd(source, output)
            self.assertEqual(result["bone_tracks"], 1)
            self.assertEqual(result["bone_keyframes"], 2)
            self.assertEqual(result["morph_tracks"], 1)
            self.assertEqual(result["duration_frames"], 30)
            import json
            payload = json.loads(output.read_text(encoding="utf-8"))
            self.assertEqual(payload["bone_tracks"][0]["name"], "センター")
            self.assertEqual(payload["bone_tracks"][0]["keys"][1]["translation"][0], 1.5)
            self.assertEqual(payload["morph_tracks"][0]["name"], "笑い")

    def test_invalid_header_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "bad.vmd"
            source.write_bytes(b"not a vmd")
            with self.assertRaises(ValueError):
                convert_vmd(source, Path(tmp) / "bad.json")

    def test_vertex_and_group_morphs_expand_to_blend_shapes(self):
        morphs = [
            {"name": "smile", "type": 1, "items": [
                {"vertex_index": 0, "offset": [1.0, 0.0, 0.0]}
            ]},
            {"name": "smile_group", "type": 0, "items": [
                {"morph_index": 0, "weight": 0.5}
            ]}
        ]
        targets = build_vertex_morph_targets(morphs, 2)
        self.assertEqual([item["name"] for item in targets], ["smile", "smile_group"])
        self.assertEqual(targets[0]["deltas"][0], [1.0, 0.0, 0.0])
        self.assertEqual(targets[1]["deltas"][0], [0.5, 0.0, 0.0])


if __name__ == "__main__":
    unittest.main()
