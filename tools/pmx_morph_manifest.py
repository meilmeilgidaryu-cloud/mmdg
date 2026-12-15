#!/usr/bin/env python3
"""Create an engine-neutral runtime manifest from PMX morph sidecar records.

The manifest keeps PMX morph semantics explicit instead of pretending that
bone/material morphs are ordinary glTF vertex morph targets.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path


class MorphError(ValueError):
    pass


def build_manifest(sidecar_path: Path, output_path: Path):
    data = json.loads(sidecar_path.read_text(encoding="utf-8"))
    morphs = data.get("morphs", [])
    bones = data.get("bones", [])
    bone_count = len(bones)
    material_count = len(data.get("materials", []))
    vertex_count = len(data.get("positions", []))
    rigid_count = len(data.get("rigid_bodies", []))
    result = []
    for morph in morphs:
        record = {
            "index": morph["index"], "name": morph.get("name", ""),
            "name_en": morph.get("name_en", ""), "panel": morph["panel"],
            "type": morph["type"], "group_links": [], "bone_channels": [],
            "material_channels": [], "vertex_offsets": [], "uv_offsets": [],
            "impulses": [], "flip_links": []
        }
        for item in morph.get("items", []):
            kind = morph["type"]
            if kind == 0:
                target = item["morph_index"]
                if not 0 <= target < len(morphs):
                    raise MorphError(f"Morph {morph['index']} references missing morph {target}")
                record["group_links"].append({
                    "morph_index": target, "weight": item["weight"]
                })
            elif kind == 9:
                target = item["morph_index"]
                if not 0 <= target < len(morphs):
                    raise MorphError(f"Flip morph {morph['index']} references missing morph {target}")
                record["flip_links"].append({
                    "morph_index": target, "threshold": item["weight"]
                })
            elif kind == 2:
                bone = item["bone_index"]
                if not 0 <= bone < bone_count:
                    raise MorphError(f"Morph {morph['index']} references missing bone {bone}")
                record["bone_channels"].append({
                    "bone_index": bone,
                    "translation": item["translation"],
                    "rotation_xyzw": item["rotation_xyzw"]
                })
            elif kind == 8:
                material = item["material_index"]
                if material != -1 and not 0 <= material < material_count:
                    raise MorphError(f"Morph {morph['index']} references missing material {material}")
                record["material_channels"].append(dict(item))
            elif kind == 1:
                vertex = item["vertex_index"]
                if not 0 <= vertex < vertex_count:
                    raise MorphError(f"Morph {morph['index']} references missing vertex {vertex}")
                record["vertex_offsets"].append(dict(item))
            elif 3 <= kind <= 7:
                vertex = item["vertex_index"]
                if not 0 <= vertex < vertex_count:
                    raise MorphError(f"Morph {morph['index']} references missing vertex {vertex}")
                record["uv_offsets"].append(dict(item))
            elif kind == 10:
                rigid = item["rigid_body_index"]
                if not 0 <= rigid < rigid_count:
                    raise MorphError(f"Morph {morph['index']} references missing rigid body {rigid}")
                record["impulses"].append(dict(item))
            else:
                raise MorphError(f"Unsupported PMX morph type {kind}")
        result.append(record)

    # Detect recursive group-morph cycles before a runtime attempts expansion.
    graph = {m["index"]: [x["morph_index"] for x in m["group_links"]]
             for m in result}
    visiting, visited = set(), set()

    def visit(index):
        if index in visiting:
            raise MorphError(f"Group morph cycle detected at morph {index}")
        if index in visited:
            return
        visiting.add(index)
        for child in graph[index]:
            if child in graph:
                visit(child)
        visiting.remove(index)
        visited.add(index)

    for morph_index in graph:
        visit(morph_index)

    manifest = {
        "format": "mmdg-pmx-morph-manifest-v1",
        "source_model": data.get("model_name", ""),
        "morph_count": len(result),
        "material_count": material_count,
        "bones": [{"index": b["index"], "name": b.get("name", ""),
                   "name_en": b.get("name_en", "")} for b in bones],
        "semantics": {
            "bone": "Apply translation and quaternion rotation as PMX bone-morph offsets.",
            "material": "Apply PMX operation and parameter multipliers/additions per material.",
            "group": "Recursively propagate input weight through group links.",
            "flip": "Resolve the selected linked morph using the PMX flip threshold rules.",
            "vertex_uv": "Apply offsets to source vertex attributes.",
            "impulse": "Dispatch rigid-body impulse using the PMX local/global flag."
        },
        "morphs": result
    }
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
                           encoding="utf-8")
    return {"output": str(output_path), "morphs": len(result),
            "bone_channels": sum(len(m["bone_channels"]) for m in result),
            "material_channels": sum(len(m["material_channels"]) for m in result)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sidecar", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    output = args.output or args.sidecar.with_suffix(".morph.json")
    print(json.dumps(build_manifest(args.sidecar, output),
                     ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
