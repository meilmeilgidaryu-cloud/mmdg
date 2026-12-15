#!/usr/bin/env python3
"""Inspect GLB animation clips and skeleton tracks without requiring Blender."""
from __future__ import annotations
import json, struct, sys, zipfile
from pathlib import Path

def inspect_glb(path: Path) -> dict:
    data = path.read_bytes()
    if data[:4] != b"glTF":
        raise ValueError(f"{path}: not a GLB")
    version, total = struct.unpack_from("<II", data, 4)
    if version != 2 or total != len(data):
        raise ValueError(f"{path}: invalid GLB header")
    offset = 12
    doc = None
    while offset < len(data):
        size, kind = struct.unpack_from("<I4s", data, offset)
        offset += 8
        chunk = data[offset:offset + size]
        offset += size
        if kind == b"JSON":
            doc = json.loads(chunk.decode("utf-8").rstrip(" \t\r\n\0"))
            break
    if doc is None:
        raise ValueError(f"{path}: no JSON chunk")
    nodes = doc.get("nodes", [])
    skins = []
    for skin in doc.get("skins", []):
        joints = skin.get("joints", [])
        skins.append({
            "name": skin.get("name", ""),
            "skeleton": nodes[skin["skeleton"]].get("name", "") if "skeleton" in skin else "",
            "joints": [nodes[i].get("name", f"node_{i}") for i in joints],
        })
    animations = []
    for anim in doc.get("animations", []):
        tracks = []
        for channel in anim.get("channels", []):
            target = channel.get("target", {})
            node = target.get("node")
            tracks.append({
                "node": nodes[node].get("name", f"node_{node}") if node is not None else "",
                "path": target.get("path", ""),
            })
        animations.append({"name": anim.get("name", ""), "track_count": len(tracks), "tracks": tracks})
    return {"file": str(path), "nodes": len(nodes), "skins": skins, "animations": animations}

def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="backslashreplace")
    root = Path(sys.argv[1])
    glbs = [root] if root.is_file() and root.suffix.lower() == ".glb" else sorted(root.rglob("*.glb"))
    if not glbs:
        print("ANIMATION_ASSET_ERROR: archive contains no GLB files")
        return 2
    reports = [inspect_glb(p) for p in glbs]
    print(json.dumps(reports, ensure_ascii=False, indent=2))
    animated = [r for r in reports if r["animations"]]
    skinned = [r for r in reports if r["skins"]]
    if not animated:
        raise SystemExit("Animation archive contains no animated GLB files.")
    if not skinned:
        raise SystemExit("Animation archive contains no skinned source rig.")
    print(f"ANIMATION_ASSET_INSPECTION_PASS: {len(reports)} GLB files, {sum(len(r['animations']) for r in reports)} animation clips, {len(skinned)} skinned rig file(s)")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
