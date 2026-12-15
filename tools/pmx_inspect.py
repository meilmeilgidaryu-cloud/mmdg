#!/usr/bin/env python3
"""Read-only PMX 2.0 structural inspector. Does not modify or export model assets."""
from __future__ import annotations
import argparse
import json
import struct
from collections import Counter
from pathlib import Path

class PMXError(ValueError):
    pass

class Reader:
    def __init__(self, data: bytes):
        self.data = data
        self.pos = 0
    def take(self, n: int) -> bytes:
        if n < 0 or self.pos + n > len(self.data):
            raise PMXError(f"Unexpected EOF at byte {self.pos}, need {n} bytes")
        out = self.data[self.pos:self.pos+n]
        self.pos += n
        return out
    def unpack(self, fmt: str):
        values = struct.unpack("<" + fmt, self.take(struct.calcsize("<" + fmt)))
        return values[0] if len(values) == 1 else values
    def u8(self): return self.unpack("B")
    def i8(self): return self.unpack("b")
    def u16(self): return self.unpack("H")
    def i32(self): return self.unpack("i")
    def f32(self): return self.unpack("f")
    def vec(self, n): return [self.f32() for _ in range(n)]
    def index(self, size, signed=True):
        fmts = {1: "b" if signed else "B", 2: "h" if signed else "H", 4: "i" if signed else "I"}
        if size not in fmts: raise PMXError(f"Invalid index width: {size}")
        return self.unpack(fmts[size])
    def string(self, encoding):
        n = self.i32()
        if n < 0 or n > 64 * 1024 * 1024: raise PMXError(f"Invalid string length: {n}")
        try: return self.take(n).decode(encoding)
        except UnicodeDecodeError as e: raise PMXError(f"Invalid {encoding} string at {self.pos-n}") from e
    def skip_string_pair(self, encoding):
        return self.string(encoding), self.string(encoding)

def parse(path: Path) -> dict:
    r = Reader(path.read_bytes())
    if r.take(4) != b"PMX ": raise PMXError("Not a PMX file")
    version = r.f32()
    if not (2.0 <= version <= 2.1): raise PMXError(f"Unsupported PMX version {version}")
    n = r.u8()
    if n < 8: raise PMXError(f"PMX global header too short: {n}")
    g = list(r.take(n))
    encoding = "utf-16-le" if g[0] == 0 else "utf-8"
    extra_uv = g[1]
    vi, ti, mi, bi, mfi, ri = g[2:8]
    if extra_uv > 4: raise PMXError(f"Invalid additional UV count: {extra_uv}")
    names = [r.string(encoding) for _ in range(4)]
    vertices = r.i32()
    if not 0 <= vertices <= 20_000_000: raise PMXError(f"Invalid vertex count: {vertices}")
    deform = Counter()
    for _ in range(vertices):
        r.vec(3); r.vec(3); r.vec(2)
        for __ in range(extra_uv): r.vec(4)
        kind = r.u8(); deform[kind] += 1
        if kind == 0: r.index(bi)
        elif kind == 1: r.index(bi); r.index(bi); r.f32()
        elif kind == 2:
            for __ in range(4): r.index(bi)
            r.vec(4)
        elif kind == 3:
            r.index(bi); r.index(bi); r.f32(); r.vec(3); r.vec(3); r.f32()
        elif kind == 4:
            r.index(bi); r.index(bi); r.f32(); r.vec(3); r.vec(3); r.f32()
        else: raise PMXError(f"Unknown vertex deform type {kind}")
        r.f32()
    index_count = r.i32()
    if index_count < 0 or index_count % 3: raise PMXError(f"Invalid face index count: {index_count}")
    for _ in range(index_count): r.index(vi, signed=False)
    texture_count = r.i32()
    if not 0 <= texture_count <= 1_000_000: raise PMXError("Invalid texture count")
    textures = [r.string(encoding) for _ in range(texture_count)]
    materials = r.i32()
    if not 0 <= materials <= 100_000: raise PMXError("Invalid material count")
    material_names = []
    for _ in range(materials):
        name, name_en = r.skip_string_pair(encoding); material_names.append(name)
        r.vec(4); r.vec(3); r.f32(); r.vec(3); r.f32()
        r.u8(); r.u8(); r.vec(4); r.f32(); r.u8(); r.vec(4); r.vec(4)
        r.index(ti); r.index(ti); r.u8()
        toon_shared = r.u8()
        if toon_shared == 0: r.index(ti)
        else: r.u8()
        r.string(encoding); r.i32()
    bones = r.i32()
    if not 0 <= bones <= 1_000_000: raise PMXError("Invalid bone count")
    bone_names = []
    for _ in range(bones):
        name, name_en = r.skip_string_pair(encoding); bone_names.append(name)
        r.vec(3); r.index(bi); r.i32(); flags = r.u16()
        if flags & 0x0001: r.index(bi)
        else: r.vec(3)
        if flags & 0x0300: r.index(bi); r.f32()
        if flags & 0x0400: r.vec(3)
        if flags & 0x0800: r.vec(3); r.vec(3)
        if flags & 0x2000: r.i32()
        if flags & 0x0020:
            r.index(bi); r.i32(); r.f32(); links = r.i32()
            for __ in range(links):
                r.index(bi)
                if r.u8(): r.vec(3); r.vec(3)
    morphs = r.i32()
    morph_types = Counter()
    morph_names = []
    for _ in range(morphs):
        name, name_en = r.skip_string_pair(encoding); morph_names.append(name)
        r.u8(); typ = r.u8(); morph_types[typ] += 1; count = r.i32()
        if not 0 <= count <= 20_000_000: raise PMXError("Invalid morph offset count")
        for __ in range(count):
            if typ == 0: r.index(mfi); r.f32()
            elif typ == 1: r.index(vi); r.vec(3)
            elif typ == 2: r.index(bi); r.vec(3); r.vec(4)
            elif 3 <= typ <= 7: r.index(vi); r.vec(4)
            elif typ == 8:
                r.index(mi); r.u8(); r.vec(4); r.vec(3); r.f32(); r.vec(3); r.vec(4); r.f32(); r.vec(4); r.vec(4); r.vec(4)
            elif typ == 9: r.index(mfi); r.f32()
            elif typ == 10: r.index(ri); r.u8(); r.vec(3); r.vec(3)
            else: raise PMXError(f"Unknown morph type {typ}")
    frames = r.i32()
    if not 0 <= frames <= 100_000: raise PMXError("Invalid display frame count")
    for _ in range(frames):
        r.skip_string_pair(encoding); r.u8(); count = r.i32()
        for __ in range(count):
            kind = r.u8()
            if kind == 0: r.index(bi)
            elif kind == 1: r.index(mfi)
            else: raise PMXError(f"Unknown display frame element type {kind}")
    rigid_count = r.i32()
    if not 0 <= rigid_count <= 1_000_000: raise PMXError("Invalid rigid body count")
    rigid_shapes, rigid_modes = Counter(), Counter()
    for _ in range(rigid_count):
        r.skip_string_pair(encoding); r.index(bi); r.u8(); r.u16()
        shape = r.u8(); rigid_shapes[shape] += 1
        r.vec(3); r.vec(3); r.vec(3); r.f32(); r.f32(); r.f32(); r.f32(); r.f32()
        mode = r.u8(); rigid_modes[mode] += 1
    joints = r.i32()
    if not 0 <= joints <= 1_000_000: raise PMXError("Invalid joint count")
    joint_types = Counter()
    for _ in range(joints):
        r.skip_string_pair(encoding); typ = r.u8(); joint_types[typ] += 1
        r.index(ri); r.index(ri); r.vec(3); r.vec(3)
        for __ in range(6): r.vec(3)
    if r.pos != len(r.data):
        # PMX 2.1 may append soft-body records; report rather than silently parse them.
        trailing = len(r.data) - r.pos
    else: trailing = 0
    return {
        "file": path.name, "size_bytes": len(r.data), "pmx_version": version,
        "encoding": encoding, "additional_uv_channels": extra_uv,
        "vertices": vertices, "triangles": index_count // 3,
        "vertex_deform_types": dict(sorted(deform.items())),
        "textures_referenced": texture_count, "materials": materials,
        "material_names": material_names, "bones": bones, "bone_names": bone_names,
        "morphs": morphs, "morph_types": dict(sorted(morph_types.items())),
        "morph_names": morph_names, "rigid_bodies": rigid_count,
        "rigid_shape_types": dict(sorted(rigid_shapes.items())),
        "rigid_modes": dict(sorted(rigid_modes.items())),
        "joints": joints, "joint_types": dict(sorted(joint_types.items())),
        "parsed_bytes": r.pos, "trailing_bytes": trailing,
    }

def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("pmx", type=Path)
    ap.add_argument("--output", type=Path)
    args = ap.parse_args()
    result = parse(args.pmx)
    encoded = json.dumps(result, ensure_ascii=False, indent=2)
    if args.output: args.output.write_text(encoded + "\n", encoding="utf-8")
    else: print(encoded)

if __name__ == "__main__":
    main()
