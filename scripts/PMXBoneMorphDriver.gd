extends Node
class_name PMXBoneMorphDriver

## Assign the imported character's Skeleton3D in the Inspector.
@export var skeleton: Skeleton3D

## Configure this basis only after checking the source PMX axes and units.
@export var source_to_godot_basis: Basis = Basis.IDENTITY

var _base_pose: Dictionary = {}
var _source_to_target_bones: Dictionary = {}
var _source_bone_names: Dictionary = {}
var _active_command_data: Dictionary = {}

func _ready() -> void:
    process_priority = 90

func _process(_delta: float) -> void:
    if not _active_command_data.is_empty():
        _apply_command_data(_active_command_data)

## Build a stable PMX-index -> Godot Skeleton3D bone map from the mesh sidecar.
## Exact PMX Japanese names are preferred; English names are fallback aliases.
func configure_from_sidecar(sidecar_path: String, target_skeleton: Skeleton3D = null) -> bool:
    if target_skeleton != null:
        skeleton = target_skeleton
    if skeleton == null:
        push_error("PMXBoneMorphDriver: Skeleton3D is not assigned.")
        return false
    var file := FileAccess.open(sidecar_path, FileAccess.READ)
    if file == null:
        push_error("PMXBoneMorphDriver: Cannot open sidecar: " + sidecar_path)
        return false
    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if typeof(parsed) != TYPE_DICTIONARY:
        push_error("PMXBoneMorphDriver: Sidecar root must be a JSON object.")
        return false
    var data: Dictionary = parsed
    if data.get("format", "") != "mmdg-pmx-mesh-sidecar-v1":
        push_error("PMXBoneMorphDriver: Unsupported PMX sidecar format.")
        return false
    var source_bones: Array = data.get("bones", [])
    if source_bones.is_empty():
        push_error("PMXBoneMorphDriver: Sidecar has no bone table.")
        return false
    _source_to_target_bones.clear()
    _source_bone_names.clear()
    var missing_names: Array[String] = []
    for source_bone in source_bones:
        var source_index := int(source_bone.get("index", -1))
        if source_index < 0:
            continue
        var japanese_name := String(source_bone.get("name", ""))
        var english_name := String(source_bone.get("name_en", ""))
        var target_index := -1
        if not japanese_name.is_empty():
            target_index = skeleton.find_bone(japanese_name)
        if target_index < 0 and not english_name.is_empty():
            target_index = skeleton.find_bone(english_name)
        if target_index < 0:
            missing_names.append(japanese_name if not japanese_name.is_empty() else english_name)
            continue
        _source_to_target_bones[source_index] = target_index
        _source_bone_names[source_index] = japanese_name
    if _source_to_target_bones.is_empty():
        push_error("PMXBoneMorphDriver: No PMX bones matched the imported Skeleton3D.")
        return false
    if not missing_names.is_empty():
        push_warning("PMXBoneMorphDriver: %d of %d PMX bones were not found in Skeleton3D." % [missing_names.size(), source_bones.size()])
    capture_base_pose()
    return not _base_pose.is_empty()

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

    _active_command_data = data
    _apply_command_data(data)
    return true

func _apply_command_data(data: Dictionary) -> void:
    restore_base_pose()

    var bone_commands: Dictionary = data.get("bone_commands", {})
    if _source_to_target_bones.is_empty():
        var source_bones: Array = data.get("bones", [])
        for source_bone in source_bones:
            var source_index := int(source_bone.get("index", -1))
            var source_name := String(source_bone.get("name", ""))
            var target_index := skeleton.find_bone(source_name)
            if source_index >= 0 and target_index >= 0:
                _source_to_target_bones[source_index] = target_index
    if is_zero_approx(source_to_godot_basis.determinant()):
        push_error("PMXBoneMorphDriver: Source-to-Godot basis is singular.")
        return false
    var basis_map := source_to_godot_basis.orthonormalized()
    var inverse_basis := basis_map.inverse()

    for source_index_key in bone_commands:
        var source_index := int(source_index_key)
        if not _source_to_target_bones.has(source_index):
            push_warning("PMXBoneMorphDriver: PMX bone index %d has no Skeleton3D mapping." % source_index)
            continue
        var target_index := int(_source_to_target_bones[source_index])
        var source_name := String(_source_bone_names.get(source_index, str(source_index)))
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


