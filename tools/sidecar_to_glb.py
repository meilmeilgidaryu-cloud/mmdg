#!/usr/bin/env python3
"""Build a provisional glTF 2.0 binary skeletal mesh from PMX sidecar JSON.

This converter intentionally refuses ambiguous skinning and bind-pose data.
It writes a GLB with geometry, BDEF weights, a bone hierarchy, inverse-bind
matrices, and one primitive per PMX material. It does not convert MMD shaders,
Morph animation, IK evaluation, or Chaos physics.
"""
from __future__ import annotations

import argparse
import json
import math
import struct
from pathlib import Path


class ExportError(ValueError):
    pass


class BinaryBuilder:
    def __init__(self):
        self.data = bytearray()
        self.buffer_views = []
        self.accessors = []

    def add(self, values: bytes, component_type: int, count: int,
            type_name: str, target: int | None = None, minimum=None, maximum=None):
        while len(self.data) % 4:
            self.data.append(0)
        offset = len(self.data)
        self.data.extend(values)
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(values)}
        if target is not None:
            view["target"] = target
        view_id = len(self.buffer_views)
        self.buffer_views.append(view)
        accessor = {"bufferView": view_id, "byteOffset": 0,
                    "componentType": component_type, "count": count,
                    "type": type_name}
        if minimum is not None:
            accessor["min"] = minimum
        if maximum is not None:
            accessor["max"] = maximum
        accessor_id = len(self.accessors)
        self.accessors.append(accessor)
        return accessor_id


def pack_floats(rows):
    return b"".join(struct.pack("<" + "f" * len(row), *row) for row in rows)


def bounds(rows):
    if not rows:
        return None, None
    return ([min(row[i] for row in rows) for i in range(len(rows[0]))],
            [max(row[i] for row in rows) for i in range(len(rows[0]))])


def build_vertex_morph_targets(morphs, vertex_count):
    """Expand PMX vertex and group morphs into glTF POSITION targets."""
    def expand(index, weight, output, stack):
        if index in stack or not 0 <= index < len(morphs):
            return
        morph = morphs[index]
        kind = morph.get("type")
        if kind == 1:
            for item in morph.get("items", []):
                vertex = int(item["vertex_index"])
                if 0 <= vertex < vertex_count:
                    offset = item["offset"]
                    for axis in range(3):
                        output[vertex][axis] += float(offset[axis]) * weight
        elif kind in (0, 9):
            next_stack = stack | {index}
            for item in morph.get("items", []):
                expand(int(item["morph_index"]), weight * float(item["weight"]), output, next_stack)

    targets = []
    for index, morph in enumerate(morphs):
        deltas = [[0.0, 0.0, 0.0] for _ in range(vertex_count)]
        expand(index, 1.0, deltas, set())
        if any(abs(component) > 1.0e-10 for row in deltas for component in row):
            targets.append({"name": morph.get("name") or f"Morph_{index}", "deltas": deltas})
    return targets


def build_glb(sidecar_path: Path, output_path: Path, approximate_deform: bool = False):
    data = json.loads(sidecar_path.read_text(encoding="utf-8"))
    positions = data["positions"]
    normals = data["normals"]
    uvs = data["uv0"]
    skin = data["skinning"]
    bones = data["bones"]
    bind_pose = data["bind_pose"]
    materials = data["materials"]
    morphs = data.get("morphs", [])
    vertex_count = len(positions)
    bone_count = len(bones)

    if not vertex_count or not bone_count:
        raise ExportError("A skeletal GLB requires at least one vertex and one bone")
    if not (len(normals) == len(uvs) == len(skin) == vertex_count):
        raise ExportError("Vertex attribute arrays have inconsistent lengths")
    if len(bind_pose) != bone_count:
        raise ExportError("Bind-pose entry count does not match bone count")
    if data.get("trailing_bytes", 0):
        raise ExportError("PMX contains undecoded trailing data; GLB export is blocked")
    if bone_count > 65536:
        raise ExportError("glTF JOINTS_0 supports at most 65536 joints with UNSIGNED_SHORT")
    parents = [b.get("parent_index", -1) for b in bones]
    for bone_id, parent in enumerate(parents):
        if parent < -1 or parent >= bone_count or parent == bone_id:
            raise ExportError(f"Bone {bone_id} has invalid parent index {parent}")
    for start in range(bone_count):
        seen = set()
        current = start
        while current != -1:
            if current in seen:
                raise ExportError(f"Bone hierarchy contains a cycle at bone {current}")
            seen.add(current)
            current = parents[current]

    joints, weights = [], []
    approximated_types = set()
    for vertex_id, item in enumerate(skin):
        deform_type = item["type"]
        if deform_type in (3, 4):
            if not approximate_deform:
                label = "SDEF" if deform_type == 3 else "QDEF"
                raise ExportError(
                    f"Vertex {vertex_id} uses {label}; pass --approximate-deform "
                    "to export its influences as linear-blend skinning"
                )
            approximated_types.add(deform_type)
        ids = list(item["bone_indices"])
        ws = list(item["weights"])
        if len(ids) != len(ws) or not ids or len(ids) > 4:
            raise ExportError(f"Vertex {vertex_id} has invalid influence count")
        if any(not isinstance(i, int) or i < 0 or i >= bone_count for i in ids):
            raise ExportError(f"Vertex {vertex_id} references an invalid bone")
        if any(not math.isfinite(float(w)) or w < 0 for w in ws):
            raise ExportError(f"Vertex {vertex_id} has invalid skin weights")
        total = sum(ws)
        if total <= 1e-12:
            raise ExportError(f"Vertex {vertex_id} has zero total skin weight")
        ids = ids + [0] * (4 - len(ids))
        ws = [float(w) / total for w in ws] + [0.0] * (4 - len(ws))
        joints.append(ids)
        weights.append(ws)

    binary = BinaryBuilder()
    pos_min, pos_max = bounds(positions)
    pos_accessor = binary.add(pack_floats(positions), 5126, vertex_count, "VEC3",
                              34962, pos_min, pos_max)
    normal_accessor = binary.add(pack_floats(normals), 5126, vertex_count, "VEC3", 34962)
    uv_accessor = binary.add(pack_floats(uvs), 5126, vertex_count, "VEC2", 34962)
    joints_blob = b"".join(struct.pack("<4H", *row) for row in joints)
    joints_accessor = binary.add(joints_blob, 5123, vertex_count, "VEC4", 34962)
    weights_accessor = binary.add(pack_floats(weights), 5126, vertex_count, "VEC4", 34962)

    morph_targets = build_vertex_morph_targets(morphs, vertex_count)
    morph_accessors = []
    for morph_target in morph_targets:
        morph_accessors.append(binary.add(
            pack_floats(morph_target["deltas"]), 5126, vertex_count, "VEC3", 34962
        ))

    primitives = []
    for material in materials:
        start = material["first_index"]
        end = start + material["index_count"]
        # PMX face winding is retained; validate and preserve the source indices.
        source_indices = data.get("indices")
        if source_indices is None:
            raise ExportError("Sidecar does not contain source face indices")
        part = source_indices[start:end]
        if not part:
            continue
        if any(not isinstance(i, int) or i < 0 or i >= vertex_count for i in part):
            raise ExportError(f"Material {material['index']} has invalid face indices")
        index_blob = struct.pack("<" + "I" * len(part), *part)
        index_accessor = binary.add(index_blob, 5125, len(part), "SCALAR", 34963,
                                    [min(part)], [max(part)])
        primitives.append({
            "attributes": {"POSITION": pos_accessor, "NORMAL": normal_accessor,
                           "TEXCOORD_0": uv_accessor, "JOINTS_0": joints_accessor,
                           "WEIGHTS_0": weights_accessor},
            "indices": index_accessor, "material": material["index"], "mode": 4,
            "targets": [{"POSITION": accessor} for accessor in morph_accessors]
        })

    gltf_materials = []
    for material in materials:
        gltf_materials.append({
            "name": material.get("name") or f"Material_{material['index']}",
            "pbrMetallicRoughness": {
                "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                "metallicFactor": 0.0, "roughnessFactor": 1.0
            },
            "doubleSided": True
        })

    nodes = []
    for bone in bones:
        node = {"name": bone.get("name") or f"Bone_{bone['index']}",
                "translation": bind_pose[bone["index"]]["local_translation"]}
        nodes.append(node)
    mesh_node_index = len(nodes)
    nodes.append({"name": data.get("model_name") or "PMX_Model",
                  "mesh": 0, "skin": 0})
    for bone in bones:
        parent = bone["parent_index"]
        if parent >= 0:
            nodes[parent].setdefault("children", []).append(bone["index"])

    matrix_rows = [bind_pose[i]["inverse_bind_matrix_column_major"] for i in range(bone_count)]
    if any(len(row) != 16 or not all(math.isfinite(float(v)) for v in row)
           for row in matrix_rows):
        raise ExportError("Invalid inverse bind matrix data")
    inverse_accessor = binary.add(pack_floats(matrix_rows), 5126, bone_count, "MAT4")

    roots = [b["index"] for b in bones if b["parent_index"] == -1]
    scene_roots = roots + [mesh_node_index]
    gltf = {
        "asset": {"version": "2.0", "generator": "mmdg sidecar_to_glb"},
        "scene": 0, "scenes": [{"nodes": scene_roots}],
        "nodes": nodes,
        "meshes": [{"name": data.get("model_name") or "PMX_Mesh",
                    "primitives": primitives,
                    "weights": [0.0] * len(morph_targets),
                    "extras": {"targetNames": [target["name"] for target in morph_targets]}}],
        "materials": gltf_materials,
        "extras": {
            "sourceFormat": "PMX",
            "pmxMorphs": data.get("morphs", []),
            "pmxDisplayFrames": data.get("display_frames", []),
            "pmxRigidBodies": data.get("rigid_bodies", []),
            "pmxJoints": data.get("joints", []),
            "deformApproximation": sorted(approximated_types),
            "limitations": [
                "PMX bone morphs and physics are retained as extras, not native glTF animation or physics.",
                "SDEF/QDEF are linear-blend approximations when explicitly enabled."
            ]
        },
        "skins": [{"name": "PMX_Skeleton", "joints": list(range(bone_count)),
                   "skeleton": roots[0] if len(roots) == 1 else None,
                   "inverseBindMatrices": inverse_accessor}],
        "buffers": [{"byteLength": len(binary.data)}],
        "bufferViews": binary.buffer_views,
        "accessors": binary.accessors
    }
    if gltf["skins"][0]["skeleton"] is None:
        del gltf["skins"][0]["skeleton"]
    json_chunk = json.dumps(gltf, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    while len(json_chunk) % 4:
        json_chunk += b" "
    bin_chunk = bytes(binary.data)
    while len(bin_chunk) % 4:
        bin_chunk += b"\x00"
    total_length = 12 + 8 + len(json_chunk) + 8 + len(bin_chunk)
    glb = (struct.pack("<4sII", b"glTF", 2, total_length) +
           struct.pack("<I4s", len(json_chunk), b"JSON") + json_chunk +
           struct.pack("<I4s", len(bin_chunk), b"BIN\x00") + bin_chunk)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(glb)
    return {"glb": str(output_path), "vertices": vertex_count,
            "bones": bone_count, "primitives": len(primitives),
            "approximated_deform_types": sorted(approximated_types),
            "vertex_morph_targets": len(morph_targets)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sidecar", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument(
        "--approximate-deform", action="store_true",
        help="Explicitly approximate SDEF/QDEF influences as glTF linear-blend skinning"
    )
    args = parser.parse_args()
    output = args.output or args.sidecar.with_suffix(".glb")
    print(json.dumps(build_glb(args.sidecar, output, args.approximate_deform),
                     ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
