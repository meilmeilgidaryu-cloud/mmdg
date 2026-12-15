#!/usr/bin/env python3
"""Merge separate humanoid animation GLBs onto the CC0 mannequin skeleton."""
from __future__ import annotations
import argparse
import copy
import json
import struct
from pathlib import Path

def read_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    if len(data) < 20 or data[:4] != b"glTF":
        raise ValueError(f"Not a GLB file: {path}")
    version, total = struct.unpack_from("<II", data, 4)
    if version != 2 or total != len(data):
        raise ValueError(f"Invalid GLB header: {path}")
    offset = 12
    document = None
    binary = b""
    while offset < len(data):
        size, kind = struct.unpack_from("<I4s", data, offset)
        offset += 8
        chunk = data[offset:offset + size]
        offset += size
        if kind == b"JSON":
            document = json.loads(chunk.decode("utf-8").rstrip(" \t\r\n\0"))
        elif kind == b"BIN\0":
            binary = chunk
    if document is None or not document.get("buffers"):
        raise ValueError(f"GLB has no JSON/buffer: {path}")
    return document, binary

def write_glb(path: Path, document: dict, binary: bytes) -> None:
    document["buffers"][0]["byteLength"] = len(binary)
    json_chunk = json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    json_chunk += b" " * ((-len(json_chunk)) % 4)
    binary += b"\0" * ((-len(binary)) % 4)
    total = 12 + 8 + len(json_chunk) + 8 + len(binary)
    payload = b"glTF" + struct.pack("<II", 2, total)
    payload += struct.pack("<I4s", len(json_chunk), b"JSON") + json_chunk
    payload += struct.pack("<I4s", len(binary), b"BIN\0") + binary
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(payload)

SOURCE_TO_PMX_BONES = {
    "root": "全ての親",
    "pelvis": "下半身",
    "spine_01": "上半身",
    "spine_02": "上半身2",
    "neck_01": "首",
    "Head": "頭",
    "clavicle_l": "左肩",
    "upperarm_l": "左腕",
    "lowerarm_l": "左ひじ",
    "hand_l": "左手首",
    "clavicle_r": "右肩",
    "upperarm_r": "右腕",
    "lowerarm_r": "右ひじ",
    "hand_r": "右手首",
    "thigh_l": "左足",
    "calf_l": "左ひざ",
    "foot_l": "左足首",
    "ball_l": "左つま先",
    "thigh_r": "右足",
    "calf_r": "右ひざ",
    "foot_r": "右足首",
    "ball_r": "右つま先",
}

def merge(base_path: Path, clips_dir: Path, output_path: Path) -> dict:
    base, binary = read_glb(base_path)
    base_nodes = base.get("nodes", [])
    base_name_to_index: dict[str, int] = {}
    for index, node in enumerate(base_nodes):
        name = node.get("name")
        if name:
            if name in base_name_to_index:
                raise ValueError(f"Duplicate node name in mannequin GLB: {name}")
            base_name_to_index[name] = index
    if not base.get("skins"):
        raise ValueError("Base mannequin GLB has no skinned skeleton.")
    if not base.get("animations"):
        raise ValueError("Base mannequin GLB has no animation library.")

    clip_files = sorted(p for p in clips_dir.rglob("*.glb") if p.resolve() != base_path.resolve())
    merged_names = {a.get("name", "") for a in base.get("animations", [])}
    merged_count = 0
    total_tracks = 0
    for clip_path in clip_files:
        clip, clip_binary = read_glb(clip_path)
        animations = clip.get("animations", [])
        if not animations:
            continue
        clip_nodes = clip.get("nodes", [])
        node_remap: dict[int, int] = {}
        for old_index, node in enumerate(clip_nodes):
            name = node.get("name")
            if name and name in base_name_to_index:
                node_remap[old_index] = base_name_to_index[name]
        clip_buffer_views = clip.get("bufferViews", [])
        clip_accessors = clip.get("accessors", [])
        if not clip_buffer_views or not clip_accessors:
            raise ValueError(f"Animation has no buffer views/accessors: {clip_path}")
        binary += b"\0" * ((-len(binary)) % 4)
        binary_offset = len(binary)
        binary += clip_binary
        view_offset = len(base.setdefault("bufferViews", []))
        accessor_offset = len(base.setdefault("accessors", []))
        for view in clip_buffer_views:
            cloned = copy.deepcopy(view)
            if int(cloned.get("buffer", 0)) != 0:
                raise ValueError(f"Unexpected external buffer in {clip_path}")
            cloned["buffer"] = 0
            cloned["byteOffset"] = int(cloned.get("byteOffset", 0)) + binary_offset
            base["bufferViews"].append(cloned)
        for accessor in clip_accessors:
            cloned = copy.deepcopy(accessor)
            if "bufferView" in cloned:
                cloned["bufferView"] = int(cloned["bufferView"]) + view_offset
            sparse = cloned.get("sparse")
            if sparse:
                if "bufferView" in sparse.get("indices", {}):
                    sparse["indices"]["bufferView"] += view_offset
                if "bufferView" in sparse.get("values", {}):
                    sparse["values"]["bufferView"] += view_offset
            base["accessors"].append(cloned)
        for animation in animations:
            cloned = copy.deepcopy(animation)
            name = cloned.get("name") or clip_path.stem
            if name in merged_names:
                raise ValueError(f"Duplicate animation name: {name}")
            merged_names.add(name)
            for sampler in cloned.get("samplers", []):
                sampler["input"] = int(sampler["input"]) + accessor_offset
                sampler["output"] = int(sampler["output"]) + accessor_offset
            for channel in cloned.get("channels", []):
                target = channel.get("target", {})
                old_node = target.get("node")
                if old_node is None or int(old_node) not in node_remap:
                    missing_name = clip_nodes[int(old_node)].get("name", "") if old_node is not None else "<none>"
                    raise ValueError(f"Animation target node not present on mannequin rig: {missing_name} ({clip_path.name})")
                target["node"] = node_remap[int(old_node)]
            total_tracks += len(cloned.get("channels", []))
            base["animations"].append(cloned)
            merged_count += 1

    if merged_count < 20:
        raise ValueError(f"Only {merged_count} external clips were merged; expected at least 20.")
    renamed = 0
    for node in base_nodes:
        original_name = node.get("name")
        if original_name in SOURCE_TO_PMX_BONES:
            node["name"] = SOURCE_TO_PMX_BONES[original_name]
            renamed += 1
    if renamed != len(SOURCE_TO_PMX_BONES):
        raise ValueError(f"Expected to rename {len(SOURCE_TO_PMX_BONES)} humanoid bones, renamed {renamed}.")
    base.setdefault("extras", {})["mmdg_animation_sources"] = {
        "license": "CC0-1.0",
        "source": "KinemIQ Free Game Animations CC0 GLB pack",
        "merged_clip_count": merged_count,
        "track_count": total_tracks,
    }
    write_glb(output_path, base, binary)
    return {
        "output": str(output_path),
        "source_clip_files": len(clip_files),
        "merged_clips": merged_count,
        "total_animation_count": len(base["animations"]),
        "merged_track_count": total_tracks,
        "skeleton_bones": len(base["skins"][0].get("joints", [])),
    }

def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--clips", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    result = merge(args.base, args.clips, args.output)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    print("ANIMATION_GLB_MERGE_PASS")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
