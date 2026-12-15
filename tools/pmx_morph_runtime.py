#!/usr/bin/env python3
"""Evaluate engine-neutral PMX morph weights into bone/material runtime commands.

This is a deterministic reference evaluator, not an Unreal runtime plugin. It
expands group morphs, accumulates bone offsets, and evaluates PMX material
multiply/add operations. Flip morph selection and physics impulses are kept
explicitly unsupported until their exact runtime policy is implemented.
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path


class RuntimeMorphError(ValueError):
    pass


def _quat_normalize(q):
    length = math.sqrt(sum(float(v) * float(v) for v in q))
    if length < 1e-12:
        raise RuntimeMorphError("Encountered a zero-length morph quaternion")
    return [float(v) / length for v in q]


def _quat_multiply(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return [
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    ]


def _quat_slerp_identity(q, weight):
    """Return identity-to-q interpolation; weights outside [0,1] are rejected."""
    if not 0.0 <= weight <= 1.0:
        raise RuntimeMorphError(f"Bone morph weight must be in [0, 1], got {weight}")
    q = _quat_normalize(q)
    if q[3] < 0.0:
        q = [-v for v in q]
    dot = max(-1.0, min(1.0, q[3]))
    angle = math.acos(dot)
    if angle < 1e-8:
        return _quat_normalize([weight * v for v in q[:3]] + [1.0 + weight * (q[3] - 1.0)])
    scale = math.sin(weight * angle) / math.sin(angle)
    return _quat_normalize([v * scale for v in q[:3]] + [math.cos(weight * angle)])


def evaluate_manifest(manifest, input_weights):
    """Return resolved bone and material commands for named/indexed morph inputs.

    input_weights accepts morph index keys (int or decimal string) and values
    in [0,1]. Group links multiply the parent weight and accumulate into child
    weights. Material morphs are evaluated in source order, per material.
    """
    morphs = manifest.get("morphs", [])
    by_index = {int(m["index"]): m for m in morphs}
    if len(by_index) != len(morphs):
        raise RuntimeMorphError("Duplicate morph indices in manifest")

    weights = {}
    for key, value in input_weights.items():
        index = int(key)
        value = float(value)
        if index not in by_index:
            raise RuntimeMorphError(f"Input references unknown morph {index}")
        if not math.isfinite(value) or not 0.0 <= value <= 1.0:
            raise RuntimeMorphError(f"Morph {index} weight must be finite and in [0,1]")
        weights[index] = value

    # A node can receive contributions from several group paths. Propagate
    # deltas through the acyclic graph, retaining direct input as a contribution.
    expanded = dict(weights)
    pending = [(index, value) for index, value in weights.items() if value > 0.0]
    steps = 0
    max_steps = max(1, len(morphs) * (sum(len(m.get("group_links", [])) for m in morphs) + 1))
    while pending:
        parent, parent_weight = pending.pop()
        steps += 1
        if steps > max_steps:
            raise RuntimeMorphError("Group morph expansion exceeded safety bound")
        morph = by_index[parent]
        if morph.get("flip_links"):
            raise RuntimeMorphError(
                f"Flip morph {parent} is active; flip selection is not implemented"
            )
        for link in morph.get("group_links", []):
            child = int(link["morph_index"])
            contribution = parent_weight * float(link["weight"])
            if not math.isfinite(contribution) or contribution < 0.0:
                raise RuntimeMorphError("Group morph produced an invalid contribution")
            if contribution:
                expanded[child] = expanded.get(child, 0.0) + contribution
                pending.append((child, contribution))

    bone_commands = {}
    material_commands = {}
    vertex_morph_commands = {}
    uv_morph_commands = {}
    impulse_commands = []
    for index in sorted(expanded):
        weight = expanded[index]
        if weight <= 0.0:
            continue
        morph = by_index[index]
        for channel in morph.get("bone_channels", []):
            bone = int(channel["bone_index"])
            command = bone_commands.setdefault(
                bone, {"translation": [0.0, 0.0, 0.0], "rotation_xyzw": [0.0, 0.0, 0.0, 1.0]}
            )
            for axis, value in enumerate(channel["translation"]):
                command["translation"][axis] += float(value) * weight
            weighted_rotation = _quat_slerp_identity(channel["rotation_xyzw"], min(weight, 1.0))
            command["rotation_xyzw"] = _quat_normalize(
                _quat_multiply(command["rotation_xyzw"], weighted_rotation)
            )

        if int(morph.get("type", -1)) == 1 and morph.get("vertex_offsets"):
            # Unreal applies a pre-imported Morph Target; geometry deltas are
            # authored by the asset conversion/import pipeline, not at runtime.
            morph_name = morph.get("name") or f"PMX_Morph_{index}"
            vertex_morph_commands[morph_name] = min(
                1.0, vertex_morph_commands.get(morph_name, 0.0) + weight
            )

        morph_type = int(morph.get("type", -1))
        if morph_type == 1:
            for item in morph.get("vertex_offsets", morph.get("items", [])):
                vertex = str(int(item["vertex_index"]))
                offset = item.get("offset", [0.0, 0.0, 0.0])
                if len(offset) != 3 or not all(math.isfinite(float(v)) for v in offset):
                    raise RuntimeMorphError("Invalid vertex offset in morph " + str(index))
                target = vertex_morph_commands.setdefault(vertex, [0.0, 0.0, 0.0])
                for axis in range(3):
                    target[axis] += float(offset[axis]) * weight

        if 3 <= morph_type <= 7:
            channel = uv_morph_commands.setdefault(str(morph_type - 3), {})
            for item in morph.get("uv_offsets", morph.get("items", [])):
                vertex = str(int(item["vertex_index"]))
                offset = item.get("offset", [0.0, 0.0, 0.0, 0.0])
                if len(offset) != 4 or not all(math.isfinite(float(v)) for v in offset):
                    raise RuntimeMorphError("Invalid UV offset in morph " + str(index))
                target = channel.setdefault(vertex, [0.0, 0.0, 0.0, 0.0])
                for axis in range(4):
                    target[axis] += float(offset[axis]) * weight

        if morph_type == 10:
            for item in morph.get("impulses", morph.get("items", [])):
                velocity = item.get("velocity", [0.0, 0.0, 0.0])
                torque = item.get("torque", [0.0, 0.0, 0.0])
                if len(velocity) != 3 or len(torque) != 3:
                    raise RuntimeMorphError("Invalid impulse vector in morph " + str(index))
                if not all(math.isfinite(float(v)) for v in velocity + torque):
                    raise RuntimeMorphError("Non-finite impulse in morph " + str(index))
                impulse_commands.append({
                    "morph_index": index,
                    "rigid_body_index": int(item["rigid_body_index"]),
                    "local_flag": bool(item.get("local_flag", 0)),
                    "weight": weight,
                    "velocity": [float(v) * weight for v in velocity],
                    "torque": [float(v) * weight for v in torque],
                })
        for channel in morph.get("material_channels", []):
            targets = (range(manifest.get("material_count", 0))
                       if int(channel["material_index"]) == -1
                       else [int(channel["material_index"])])
            operation = int(channel["operation"])
            if operation not in (0, 1):
                raise RuntimeMorphError(f"Unknown material morph operation {operation}")
            for material in targets:
                state = material_commands.setdefault(material, {
                    "scale": {
                        "diffuse": [1.0, 1.0, 1.0, 1.0],
                        "specular": [1.0, 1.0, 1.0],
                        "specular_power": 1.0,
                        "ambient": [1.0, 1.0, 1.0],
                        "edge_color": [1.0, 1.0, 1.0, 1.0],
                        "edge_size": 1.0,
                        "texture_tint": [1.0, 1.0, 1.0, 1.0],
                        "sphere_tint": [1.0, 1.0, 1.0, 1.0],
                        "toon_tint": [1.0, 1.0, 1.0, 1.0],
                    },
                    "offset": {
                        "diffuse": [0.0, 0.0, 0.0, 0.0],
                        "specular": [0.0, 0.0, 0.0],
                        "specular_power": 0.0,
                        "ambient": [0.0, 0.0, 0.0],
                        "edge_color": [0.0, 0.0, 0.0, 0.0],
                        "edge_size": 0.0,
                        "texture_tint": [0.0, 0.0, 0.0, 0.0],
                        "sphere_tint": [0.0, 0.0, 0.0, 0.0],
                        "toon_tint": [0.0, 0.0, 0.0, 0.0],
                    },
                })
                for key in state["scale"]:
                    source = channel[key]
                    if isinstance(source, list):
                        if operation == 0:
                            factor = [1.0 + (float(value) - 1.0) * weight for value in source]
                            state["scale"][key] = [a * b for a, b in zip(state["scale"][key], factor)]
                            state["offset"][key] = [a * b for a, b in zip(state["offset"][key], factor)]
                        else:
                            state["offset"][key] = [a + float(value) * weight for a, value in zip(state["offset"][key], source)]
                    elif operation == 0:
                        factor = 1.0 + (float(source) - 1.0) * weight
                        state["scale"][key] *= factor
                        state["offset"][key] *= factor
                    else:
                        state["offset"][key] += float(source) * weight

    return {
        "format": "mmdg-pmx-runtime-commands-v1",
        "bones": manifest.get("bones", []),
        "material_count": int(manifest.get("material_count", 0)),
        "expanded_morph_weights": {str(k): v for k, v in sorted(expanded.items()) if v > 0.0},
        "bone_commands": {str(k): v for k, v in sorted(bone_commands.items())},
        "material_commands": {str(k): v for k, v in sorted(material_commands.items())},
        "vertex_morph_commands": {k: v for k, v in sorted(vertex_morph_commands.items())},
        "uv_morph_commands": uv_morph_commands,
        "impulse_commands": impulse_commands,
        "limitations": [
            "Flip morph selection is not implemented.",
            "Vertex morph weights are emitted by source morph name; matching Unreal Morph Target geometry must already be imported. Vertex offsets are not generated by this evaluator.",
            "UV morph offsets and physics impulses are not emitted by this evaluator.",
            "Bone rotations are accumulated as ordered identity-to-offset quaternion interpolations; verify against the target MMD runtime.",
            "Material commands encode ordered affine transforms (base * scale + offset), preserving PMX multiply/add order; the engine adapter applies them to the source material baseline."
        ]
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--weights", required=True,
                        help='JSON object, e.g. {"2": 1.0, "5": 0.25}')
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    result = evaluate_manifest(manifest, json.loads(args.weights))
    result["material_count"] = manifest.get("material_count", 0)
    rendered = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding="utf-8")
    else:
        print(rendered, end="")


if __name__ == "__main__":
    main()
