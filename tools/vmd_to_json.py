#!/usr/bin/env python3
"""Convert a binary MMD VMD motion file to UTF-8 JSON for the Godot runtime."""
from __future__ import annotations
import argparse
import json
import math
import struct
from pathlib import Path

class VMDReader:
    def __init__(self, data: bytes):
        self.data = data
        self.pos = 0
    def take(self, size: int) -> bytes:
        if size < 0 or self.pos + size > len(self.data):
            raise ValueError(f"Unexpected end of VMD at byte {self.pos}, requested {size}")
        value = self.data[self.pos:self.pos + size]
        self.pos += size
        return value
    def unpack(self, fmt: str):
        values = struct.unpack("<" + fmt, self.take(struct.calcsize("<" + fmt)))
        return values[0] if len(values) == 1 else values
    def fixed_string(self, size: int) -> str:
        raw = self.take(size).split(b"\0", 1)[0]
        return raw.decode("cp932", errors="replace").strip()

def convert_vmd(source: Path, output: Path) -> dict:
    r = VMDReader(source.read_bytes())
    header = r.take(30)
    if not header.startswith(b"Vocaloid Motion Data"):
        raise ValueError("Not a supported MMD VMD file (missing VMD header)")
    model_name = r.fixed_string(20)
    bone_count = r.unpack("I")
    if bone_count > 5_000_000:
        raise ValueError(f"Unreasonable VMD bone frame count: {bone_count}")
    tracks: dict[str, list] = {}
    duration = 0
    for _ in range(bone_count):
        name = r.fixed_string(15)
        frame = r.unpack("I")
        values = r.unpack("3f4f")
        interpolation = list(r.take(64))
        if not name:
            continue
        curves = []
        for channel in range(4):
            curves.append([
                interpolation[channel] / 127.0,
                interpolation[4 + channel] / 127.0,
                interpolation[8 + channel] / 127.0,
                interpolation[12 + channel] / 127.0
            ])
        tracks.setdefault(name, []).append({
            "frame": frame,
            "translation": [float(v) for v in values[:3]],
            "rotation_xyzw": [float(v) for v in values[3:7]],
            "interpolation": curves
        })
        duration = max(duration, frame)
    morph_count = r.unpack("I")
    if morph_count > 5_000_000:
        raise ValueError(f"Unreasonable VMD morph frame count: {morph_count}")
    morph_tracks: dict[str, list] = {}
    for _ in range(morph_count):
        name = r.fixed_string(15)
        frame, weight = r.unpack("If")
        morph_tracks.setdefault(name, []).append({"frame": frame, "weight": float(weight)})
        duration = max(duration, frame)
    for frames in tracks.values():
        frames.sort(key=lambda item: item["frame"])
    for frames in morph_tracks.values():
        frames.sort(key=lambda item: item["frame"])
    result = {
        "format": "mmdg-vmd-motion-v1",
        "source_file": source.name,
        "model_name": model_name,
        "fps": 30,
        "duration_frames": duration,
        "loop": True,
        "bone_tracks": [{"name": name, "keys": keys} for name, keys in sorted(tracks.items())],
        "morph_tracks": [{"name": name, "keys": keys} for name, keys in sorted(morph_tracks.items())],
        "limitations": [
            "Bone and morph keyframes are decoded; camera, light, shadow and display/IK switch tracks are not yet imported.",
            "VMD bone transforms are applied against the imported PMX skeleton rest pose.",
            "The runtime currently plays bone tracks; morph tracks are preserved for the morph runtime integration."
        ]
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    return {"bone_tracks": len(tracks), "bone_keyframes": bone_count,
            "morph_tracks": len(morph_tracks), "duration_frames": duration,
            "output": str(output)}

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vmd", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = convert_vmd(args.vmd, args.output or args.vmd.with_suffix(".json"))
    print(json.dumps(result, ensure_ascii=False, indent=2))

if __name__ == "__main__":
    main()
