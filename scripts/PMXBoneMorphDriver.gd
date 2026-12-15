extends Node
class_name PMXBoneMorphDriver

## Assign the imported character's Skeleton3D in the Inspector.
@export var skeleton: Skeleton3D

## Configure this basis only after checking the source PMX axes and units.
@export var source_to_godot_basis: Basis = Basis.IDENTITY

var _base_pose: Dictionary = {}

func capture_base_pose() -> void:
    _base_pose.clear()
    if skeleton == null:
        push_error("PMXBoneMorphDriver: Skeleton3D is not assigned.")
        return
    for bone_index in range(skeleton.get_bone_count()):
        _base_pose[bone_index] = {
            "position": skeleton.get_bone_pose_position(bone_index),
            "rotation": skeleton.get_bone_pose_rotation(bone_index)
        }

func restore_base_pose() -> void:
    if skeleton == null:
        return
    for bone_index in _base_pose:
        var pose: Dictionary = _base_pose[bone_index]
        skeleton.set_bone_pose_position(bone_index, pose["position"])
        skeleton.set_bone_pose_rotation(bone_index, pose["rotation"])

func apply_commands_file(path: String) -> bool:
    if skeleton == null:
        push_error("PMXBoneMorphDriver: Skeleton3D is not assigned.")
        return false
    if _base_pose.is_empty():
        capture_base_pose()
    if _base_pose.is_empty():
        return false

    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        push_error("PMXBoneMorphDriver: Cannot open command file: " + path)
        return false

    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if typeof(parsed) != TYPE_DICTIONARY:
        push_error("PMXBoneMorphDriver: Runtime command JSON must be an object.")
        return false
    var data: Dictionary = parsed
    if data.get("format", "") != "mmdg-pmx-runtime-commands-v1":
        push_error("PMXBoneMorphDriver: Unsupported runtime command format.")
        return false

    # Reapply from the captured animation/base pose so inactive morphs do not stick.
    restore_base_pose()

    var source_bones: Array = data.get("bones", [])
    var bone_commands: Dictionary = data.get("bone_commands", {})
    var basis_map := source_to_godot_basis.orthonormalized()
    if is_zero_approx(basis_map.determinant()):
        push_error("PMXBoneMorphDriver: Source-to-Godot basis is singular.")
        return false
    var inverse_basis := basis_map.inverse()

    for source_index_key in bone_commands:
        var source_index := int(source_index_key)
        var source_name := ""
        for source_bone in source_bones:
            if int(source_bone.get("index", -1)) == source_index:
                source_name = String(source_bone.get("name", ""))
                break
        if source_name.is_empty():
            push_warning("PMXBoneMorphDriver: Missing source bone index %d." % source_index)
            continue

        var target_index := skeleton.find_bone(source_name)
        if target_index < 0:
            push_warning("PMXBoneMorphDriver: Skeleton has no bone named '%s'." % source_name)
            continue
        if not _base_pose.has(target_index):
            continue

        var command: Dictionary = bone_commands[source_index_key]
        var translation_values: Array = command.get("translation", [0.0, 0.0, 0.0])
        var rotation_values: Array = command.get("rotation_xyzw", [0.0, 0.0, 0.0, 1.0])
        if translation_values.size() != 3 or rotation_values.size() != 4:
            push_warning("PMXBoneMorphDriver: Malformed command for bone '%s'." % source_name)
            continue

        var source_translation := Vector3(
            float(translation_values[0]),
            float(translation_values[1]),
            float(translation_values[2])
        )
        var source_rotation := Quaternion(
            float(rotation_values[0]),
            float(rotation_values[1]),
            float(rotation_values[2]),
            float(rotation_values[3])
        ).normalized()
        var converted_translation := basis_map * source_translation
        var converted_rotation_basis := basis_map * Basis(source_rotation) * inverse_basis
        var converted_rotation := converted_rotation_basis.get_rotation_quaternion().normalized()

        var base: Dictionary = _base_pose[target_index]
        skeleton.set_bone_pose_position(
            target_index,
            base["position"] + converted_translation
        )
        skeleton.set_bone_pose_rotation(
            target_index,
            (base["rotation"] * converted_rotation).normalized()
        )

    return true
