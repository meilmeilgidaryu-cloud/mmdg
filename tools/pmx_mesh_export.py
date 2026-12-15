#!/usr/bin/env python3
"""Export PMX mesh geometry to Wavefront OBJ plus a skinning JSON sidecar.

The exporter intentionally preserves source coordinates and raw PMX bone indices.
It does not claim to produce a rigged FBX/GLB or Unreal-ready skeletal mesh.
"""
from __future__ import annotations

import argparse
import json
import struct
from pathlib import Path


class PMXError(ValueError):
    pass


class Reader:
    def __init__(self, data: bytes):
        self.data, self.pos = data, 0

    def take(self, n: int) -> bytes:
        if n < 0 or self.pos + n > len(self.data):
            raise PMXError(f"Unexpected EOF at byte {self.pos} (need {n})")
        out = self.data[self.pos:self.pos + n]
        self.pos += n
        return out

    def unpack(self, fmt: str):
        values = struct.unpack("<" + fmt, self.take(struct.calcsize("<" + fmt)))
        return values[0] if len(values) == 1 else values

    def u8(self): return self.unpack("B")
    def u16(self): return self.unpack("H")
    def i32(self): return self.unpack("i")
    def f32(self): return self.unpack("f")
    def vec(self, n): return [self.f32() for _ in range(n)]

    def index(self, width: int, signed: bool = True):
        formats = {1: "b" if signed else "B", 2: "h" if signed else "H",
                   4: "i" if signed else "I"}
        if width not in formats:
            raise PMXError(f"Invalid index width: {width}")
        return self.unpack(formats[width])

    def string(self, encoding: str):
        size = self.i32()
        if size < 0 or size > 64 * 1024 * 1024:
            raise PMXError(f"Invalid string length: {size}")
        try:
            return self.take(size).decode(encoding)
        except UnicodeDecodeError as exc:
            raise PMXError(f"Invalid {encoding} string at byte {self.pos-size}") from exc

    def pair(self, encoding: str):
        return self.string(encoding), self.string(encoding)


def export_mesh(source: Path, obj_path: Path, sidecar_path: Path):
    r = Reader(source.read_bytes())
    if r.take(4) != b"PMX ":
        raise PMXError("Not a PMX file")
    version = r.f32()
    if not 2.0 <= version <= 2.1:
        raise PMXError(f"Unsupported PMX version: {version}")
    header_size = r.u8()
    if header_size < 8:
        raise PMXError(f"Invalid PMX global header size: {header_size}")
    header = list(r.take(header_size))
    encoding = "utf-16-le" if header[0] == 0 else "utf-8"
    extra_uv = header[1]
    vertex_width, texture_width, material_width, bone_width, morph_width, rigid_width = header[2:8]
    if extra_uv > 4:
        raise PMXError(f"Invalid additional UV count: {extra_uv}")
    model_names = [r.string(encoding) for _ in range(4)]

    vertex_count = r.i32()
    if not 0 <= vertex_count <= 20_000_000:
        raise PMXError(f"Invalid vertex count: {vertex_count}")
    positions, normals, uvs, extras, skin = [], [], [], [], []
    for vertex_id in range(vertex_count):
        positions.append(r.vec(3))
        normals.append(r.vec(3))
        uvs.append(r.vec(2))
        extras.append([r.vec(4) for _ in range(extra_uv)])
        kind = r.u8()
        if kind == 0:  # BDEF1
            indices, weights = [r.index(bone_width)], [1.0]
        elif kind == 1:  # BDEF2
            indices = [r.index(bone_width), r.index(bone_width)]
            w = r.f32()
            weights = [w, 1.0 - w]
        elif kind == 2:  # BDEF4
            indices = [r.index(bone_width) for _ in range(4)]
            weights = r.vec(4)
        elif kind == 3:  # SDEF: preserve its corrective parameters
            indices = [r.index(bone_width), r.index(bone_width)]
            w = r.f32()
            weights = [w, 1.0 - w]
            sdef = {"C": r.vec(3), "R0": r.vec(3), "R1": r.vec(3)}
        elif kind == 4:  # QDEF
            indices = [r.index(bone_width) for _ in range(4)]
            weights = r.vec(4)
        else:
            raise PMXError(f"Vertex {vertex_id} uses unknown deform type {kind}")
        if any(not -1e-6 <= float(w) <= 1.000001 for w in weights):
            raise PMXError(f"Vertex {vertex_id} has a skin weight outside [0, 1]")
        edge_scale = r.f32()
        vertex_skin = {"type": kind, "bone_indices": indices,
                       "weights": weights, "edge_scale": edge_scale}
        if kind == 3:
            vertex_skin["sdef"] = sdef
        skin.append(vertex_skin)

    index_count = r.i32()
    if index_count < 0 or index_count % 3:
        raise PMXError(f"Invalid face index count: {index_count}")
    indices = [r.index(vertex_width, signed=False) for _ in range(index_count)]
    if any(i >= vertex_count for i in indices):
        raise PMXError("Face references a vertex outside the vertex array")

    texture_count = r.i32()
    if not 0 <= texture_count <= 1_000_000:
        raise PMXError("Invalid texture count")
    textures = [r.string(encoding) for _ in range(texture_count)]

    material_count = r.i32()
    if not 0 <= material_count <= 100_000:
        raise PMXError("Invalid material count")
    materials = []
    face_cursor = 0
    for material_id in range(material_count):
        name, name_en = r.pair(encoding)
        diffuse = r.vec(4)
        specular = r.vec(3)
        specular_power = r.f32()
        ambient = r.vec(3)
        drawing_flags = r.u8()
        edge_color = r.vec(4)
        edge_size = r.f32()
        texture_index = r.index(texture_width)
        sphere_index = r.index(texture_width)
        sphere_mode = r.u8()
        toon_shared = r.u8()
        toon_index = r.index(texture_width) if toon_shared == 0 else r.u8()
        memo = r.string(encoding)
        material_index_count = r.i32()
        if material_index_count < 0 or material_index_count % 3:
            raise PMXError(f"Material {material_id} has invalid surface index count")
        start, end = face_cursor, face_cursor + material_index_count
        if end > len(indices):
            raise PMXError("Material surface ranges exceed face index array")
        materials.append({
            "index": material_id, "name": name, "name_en": name_en,
            "diffuse": diffuse, "specular": specular,
            "specular_power": specular_power, "ambient": ambient,
            "drawing_flags": drawing_flags, "edge_color": edge_color,
            "edge_size": edge_size,
            "glb_surface_index": (
                sum(1 for existing in materials if existing["index_count"] > 0)
                if material_index_count > 0 else -1
            ),
            "texture_index": texture_index, "sphere_texture_index": sphere_index,
            "sphere_mode": sphere_mode, "toon_shared": toon_shared,
            "toon_index": toon_index, "memo": memo,
            "first_index": start, "index_count": material_index_count,
        })
        face_cursor = end
    if face_cursor != len(indices):
        raise PMXError(
            f"Material surface ranges cover {face_cursor} indices, expected {len(indices)}"
        )

    # Preserve PMX skeleton hierarchy and source-space bone positions.
    bone_count = r.i32()
    if not 0 <= bone_count <= 1_000_000:
        raise PMXError(f"Invalid bone count: {bone_count}")
    bones = []
    for bone_id in range(bone_count):
        name, name_en = r.pair(encoding)
        position = r.vec(3)
        parent_index = r.index(bone_width)
        transform_level = r.i32()
        flags = r.u16()
        bone = {"index": bone_id, "name": name, "name_en": name_en,
                "position": position, "parent_index": parent_index,
                "transform_level": transform_level, "flags": flags}
        if flags & 0x0001:
            bone["tail_bone_index"] = r.index(bone_width)
        else:
            bone["tail_offset"] = r.vec(3)
        if flags & 0x0300:
            bone["inherit_parent_index"] = r.index(bone_width)
            bone["inherit_rate"] = r.f32()
        if flags & 0x0400:
            bone["fixed_axis"] = r.vec(3)
        if flags & 0x0800:
            bone["local_axis_x"] = r.vec(3)
            bone["local_axis_z"] = r.vec(3)
        if flags & 0x2000:
            bone["external_parent_key"] = r.i32()
        if flags & 0x0020:
            ik = {"target_bone_index": r.index(bone_width),
                  "loop_count": r.i32(), "angle_limit": r.f32()}
            link_count = r.i32()
            if not 0 <= link_count <= bone_count + 10000:
                raise PMXError(f"Invalid IK link count on bone {bone_id}: {link_count}")
            links = []
            for _ in range(link_count):
                link = {"bone_index": r.index(bone_width)}
                if r.u8():
                    link["limit_min"] = r.vec(3)
                    link["limit_max"] = r.vec(3)
                links.append(link)
            ik["links"] = links
            bone["ik"] = ik
        bones.append(bone)
    for bone in bones:
        parent = bone["parent_index"]
        if parent < -1 or parent >= bone_count or parent == bone["index"]:
            raise PMXError(f"Bone {bone['index']} has invalid parent index {parent}")
    for vertex_id, influence in enumerate(skin):
        if any(index < 0 or index >= bone_count
               for index in influence["bone_indices"]):
            raise PMXError(f"Vertex {vertex_id} references an invalid bone")
        if not any(weight > 0 for weight in influence["weights"]):
            raise PMXError(f"Vertex {vertex_id} has zero total skin weight")
        if influence["type"] in (2, 4) and abs(sum(influence["weights"]) - 1.0) > 1e-3:
            raise PMXError(f"Vertex {vertex_id} has BDEF4/QDEF weights that do not sum to one")

    # Morph records retain PMX-native references and offsets.
    morph_count = r.i32()
    if not 0 <= morph_count <= 1_000_000:
        raise PMXError(f"Invalid morph count: {morph_count}")
    morphs = []
    for morph_id in range(morph_count):
        name, name_en = r.pair(encoding)
        panel, morph_type = r.u8(), r.u8()
        item_count = r.i32()
        if not 0 <= item_count <= 20_000_000:
            raise PMXError(f"Invalid item count on morph {morph_id}: {item_count}")
        morph = {"index": morph_id, "name": name, "name_en": name_en,
                 "panel": panel, "type": morph_type, "items": []}
        for _ in range(item_count):
            if morph_type in (0, 9):  # Group / Flip
                morph["items"].append({
                    "morph_index": r.index(morph_width), "weight": r.f32()
                })
            elif morph_type == 1:  # Vertex
                morph["items"].append({
                    "vertex_index": r.index(vertex_width, signed=False),
                    "offset": r.vec(3)
                })
            elif morph_type == 2:  # Bone
                morph["items"].append({
                    "bone_index": r.index(bone_width), "translation": r.vec(3),
                    "rotation_xyzw": r.vec(4)
                })
            elif 3 <= morph_type <= 7:  # UV / additional UV
                morph["items"].append({
                    "vertex_index": r.index(vertex_width, signed=False),
                    "offset": r.vec(4)
                })
            elif morph_type == 8:  # Material
                item = {"material_index": r.index(material_width),
                        "operation": r.u8(), "diffuse": r.vec(4),
                        "specular": r.vec(3), "specular_power": r.f32(),
                        "ambient": r.vec(3), "edge_color": r.vec(4),
                        "edge_size": r.f32(), "texture_tint": r.vec(4),
                        "sphere_tint": r.vec(4), "toon_tint": r.vec(4)}
                morph["items"].append(item)
            elif morph_type == 10:  # Impulse
                morph["items"].append({
                    "rigid_body_index": r.index(rigid_width),
                    "local_flag": r.u8(), "velocity": r.vec(3), "torque": r.vec(3)
                })
            else:
                raise PMXError(f"Unsupported morph type {morph_type} on morph {morph_id}")
        morphs.append(morph)

    # Display frames are parsed so the reader remains correctly aligned.
    display_frame_count = r.i32()
    if not 0 <= display_frame_count <= 1_000_000:
        raise PMXError(f"Invalid display frame count: {display_frame_count}")
    display_frames = []
    for frame_id in range(display_frame_count):
        name, name_en = r.pair(encoding)
        special = r.u8()
        element_count = r.i32()
        if not 0 <= element_count <= 10_000_000:
            raise PMXError(f"Invalid element count on display frame {frame_id}")
        elements = []
        for _ in range(element_count):
            kind = r.u8()
            if kind == 0:
                elements.append({"kind": "bone", "index": r.index(bone_width)})
            elif kind == 1:
                elements.append({"kind": "morph", "index": r.index(morph_width)})
            else:
                raise PMXError(f"Invalid display-frame element kind: {kind}")
        display_frames.append({"index": frame_id, "name": name,
                               "name_en": name_en, "special": special,
                               "elements": elements})

    rigid_count = r.i32()
    if not 0 <= rigid_count <= 1_000_000:
        raise PMXError(f"Invalid rigid body count: {rigid_count}")
    rigid_bodies = []
    for rigid_id in range(rigid_count):
        name, name_en = r.pair(encoding)
        body = {
            "index": rigid_id, "name": name, "name_en": name_en,
            "bone_index": r.index(bone_width), "collision_group": r.u8(),
            "collision_mask": r.u16(), "shape": r.u8(),
            "size": r.vec(3), "position": r.vec(3), "rotation": r.vec(3),
            "mass": r.f32(), "linear_damping": r.f32(),
            "angular_damping": r.f32(), "restitution": r.f32(),
            "friction": r.f32(), "mode": r.u8()
        }
        rigid_bodies.append(body)

    joint_count = r.i32()
    if not 0 <= joint_count <= 1_000_000:
        raise PMXError(f"Invalid joint count: {joint_count}")
    joints = []
    for joint_id in range(joint_count):
        name, name_en = r.pair(encoding)
        joint_type = r.u8()
        joint = {
            "index": joint_id, "name": name, "name_en": name_en,
            "type": joint_type, "rigid_body_a": r.index(rigid_width),
            "rigid_body_b": r.index(rigid_width), "position": r.vec(3),
            "rotation": r.vec(3), "translation_limit_min": r.vec(3),
            "translation_limit_max": r.vec(3), "rotation_limit_min": r.vec(3),
            "rotation_limit_max": r.vec(3), "spring_translation": r.vec(3),
            "spring_rotation": r.vec(3)
        }
        joints.append(joint)

    # Validate physics references before writing a sidecar that looks usable.
    for body in rigid_bodies:
        bone_ref = body["bone_index"]
        if bone_ref != -1 and not 0 <= bone_ref < bone_count:
            raise PMXError(f"Rigid body {body['index']} references invalid bone {bone_ref}")
        if body["shape"] not in (0, 1, 2):
            raise PMXError(f"Rigid body {body['index']} has unsupported shape {body['shape']}")
        if body["mode"] not in (0, 1, 2):
            raise PMXError(f"Rigid body {body['index']} has unsupported mode {body['mode']}")
    for joint in joints:
        for key in ("rigid_body_a", "rigid_body_b"):
            body_ref = joint[key]
            if body_ref != -1 and not 0 <= body_ref < rigid_count:
                raise PMXError(f"Joint {joint['index']} references invalid rigid body {body_ref}")

    # Validate cross-section references before writing a sidecar that looks usable.
    for morph in morphs:
        for item in morph["items"]:
            if "morph_index" in item and not 0 <= item["morph_index"] < morph_count:
                raise PMXError(f"Morph {morph['index']} references invalid morph {item['morph_index']}")
            if "vertex_index" in item and not 0 <= item["vertex_index"] < vertex_count:
                raise PMXError(f"Morph {morph['index']} references invalid vertex {item['vertex_index']}")
            if "bone_index" in item and not 0 <= item["bone_index"] < bone_count:
                raise PMXError(f"Morph {morph['index']} references invalid bone {item['bone_index']}")
            if "rigid_body_index" in item and not 0 <= item["rigid_body_index"] < rigid_count:
                raise PMXError(f"Morph {morph['index']} references invalid rigid body {item['rigid_body_index']}")
            if "material_index" in item:
                material_ref = item["material_index"]
                if material_ref != -1 and not 0 <= material_ref < material_count:
                    raise PMXError(f"Morph {morph['index']} references invalid material {material_ref}")
    for frame in display_frames:
        for element in frame["elements"]:
            limit = bone_count if element["kind"] == "bone" else morph_count
            if not 0 <= element["index"] < limit:
                raise PMXError(f"Display frame {frame['index']} has invalid {element['kind']} index")
    for body in rigid_bodies:
        bone_ref = body["bone_index"]
        if bone_ref != -1 and not 0 <= bone_ref < bone_count:
            raise PMXError(f"Rigid body {body['index']} references invalid bone {bone_ref}")
    for joint in joints:
        for key in ("rigid_body_a", "rigid_body_b"):
            body_ref = joint[key]
            if body_ref != -1 and not 0 <= body_ref < rigid_count:
                raise PMXError(f"Joint {joint['index']} references invalid rigid body {body_ref}")

    trailing_bytes = len(r.data) - r.pos
    if trailing_bytes < 0:
        raise PMXError("Parser advanced beyond end of PMX data")
    # PMX stores bone bind positions in model space. With the PMX bind
    # orientation represented as identity, derive parent-relative translations
    # and column-major inverse bind matrices without changing axes or units.
    bind_pose = []
    for bone in bones:
        parent_index = bone["parent_index"]
        parent_position = ([0.0, 0.0, 0.0] if parent_index == -1
                           else bones[parent_index]["position"])
        local_translation = [
            bone["position"][axis] - parent_position[axis] for axis in range(3)
        ]
        x, y, z = bone["position"]
        inverse_bind = [
            1.0, 0.0, 0.0, 0.0,
            0.0, 1.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0,
            -x, -y, -z, 1.0
        ]
        bind_pose.append({
            "bone_index": bone["index"],
            "local_translation": local_translation,
            "global_bind_translation": bone["position"],
            "inverse_bind_matrix_column_major": inverse_bind
        })

    obj_path.parent.mkdir(parents=True, exist_ok=True)
    with obj_path.open("w", encoding="utf-8", newline="\n") as out:
        out.write("# Generated from PMX; source coordinates are preserved.\n")
        out.write(f"o {source.stem}\n")
        for p in positions: out.write("v %.9g %.9g %.9g\n" % tuple(p))
        for uv in uvs: out.write("vt %.9g %.9g\n" % (uv[0], 1.0 - uv[1]))
        for n in normals: out.write("vn %.9g %.9g %.9g\n" % tuple(n))
        for material in materials:
            out.write(f"g material_{material['index']}\n")
            out.write(f"# material_name: {material['name']}\n")
            first = material["first_index"]
            stop = first + material["index_count"]
            for i in range(first, stop, 3):
                tri = indices[i:i+3]
                refs = [f"{v+1}/{v+1}/{v+1}" for v in tri]
                out.write("f " + " ".join(refs) + "\n")

    sidecar = {
        "format": "mmdg-pmx-mesh-sidecar-v1",
        "source_file": source.name,
        "pmx_version": version,
        "model_name": model_names[0],
        "coordinate_system": "Original PMX coordinates; no axis conversion or unit scaling applied",
        "vertex_count": vertex_count,
        "triangle_count": index_count // 3,
        "additional_uv_channels": extra_uv,
        "positions": positions,
        "indices": indices,
        "normals": normals,
        "uv0": uvs,
        "additional_uv": extras,
        "skinning": skin,
        "bones": bones,
        "bind_pose": bind_pose,
        "morphs": morphs,
        "display_frames": display_frames,
        "rigid_bodies": rigid_bodies,
        "joints": joints,
        "trailing_bytes": trailing_bytes,
        "materials": materials,
        "textures": textures,
        "limitations": [
            "OBJ carries static geometry only; skinning data is in this JSON sidecar.",
            "Bind-pose matrices assume identity bone orientation and translation-only PMX bind transforms; validate against the source model before skeletal export.",
            "SDEF corrective parameters are preserved; QDEF influences are preserved. GLB conversion may use an explicitly requested linear-blend approximation.",
            "PMX material shaders are not converted; material morph parameters are preserved in the sidecar.",
            "PMX rigid bodies and joints are preserved as source parameters, not converted into Chaos assets.",
            "PMX 2.1 soft-body data, if present, remains in trailing_bytes and is not decoded.",
            "Coordinate axes and scale are deliberately left unchanged."
        ]
    }
    sidecar_path.parent.mkdir(parents=True, exist_ok=True)
    sidecar_path.write_text(json.dumps(sidecar, ensure_ascii=False, indent=2) + "\n",
                            encoding="utf-8")
    return {"vertices": vertex_count, "triangles": index_count // 3,
            "materials": material_count, "bones": bone_count,
            "morphs": morph_count, "rigid_bodies": rigid_count,
            "joints": joint_count, "trailing_bytes": trailing_bytes,
            "obj": str(obj_path),
            "sidecar": str(sidecar_path)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pmx", type=Path)
    parser.add_argument("--obj", type=Path)
    parser.add_argument("--sidecar", type=Path)
    args = parser.parse_args()
    obj = args.obj or args.pmx.with_suffix(".obj")
    sidecar = args.sidecar or args.pmx.with_suffix(".skin.json")
    result = export_mesh(args.pmx, obj, sidecar)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
