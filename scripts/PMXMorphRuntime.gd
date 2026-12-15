extends Node
class_name PMXMorphRuntime

## Both adapters consume the same mmdg-pmx-runtime-commands-v1 JSON file.
@export var bone_driver: PMXBoneMorphDriver
@export var material_driver: PMXMaterialMorphDriver
@export var ik_driver: PMXIKDriver

signal morphs_applied(command_path: String)
signal morph_application_failed(command_path: String, reason: String)

func apply_commands_file(path: String) -> bool:
    if not FileAccess.file_exists(path):
        var reason := "Morph command file does not exist: " + path
        push_error("PMXMorphRuntime: " + reason)
        morph_application_failed.emit(path, reason)
        return false

    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        var reason := "Cannot open morph command file: " + path
        push_error("PMXMorphRuntime: " + reason)
        morph_application_failed.emit(path, reason)
        return false
    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if typeof(parsed) != TYPE_DICTIONARY:
        var reason := "Morph command JSON root must be an object."
        push_error("PMXMorphRuntime: " + reason)
        morph_application_failed.emit(path, reason)
        return false
    if parsed.get("format", "") != "mmdg-pmx-runtime-commands-v1":
        var reason := "Unsupported PMX morph command format."
        push_error("PMXMorphRuntime: " + reason)
        morph_application_failed.emit(path, reason)
        return false

    var bone_ok := true
    var material_ok := true
    if bone_driver != null:
        bone_ok = bone_driver.apply_commands_file(path)
    if material_driver != null:
        material_ok = material_driver.apply_commands_file(path)

    if bone_ok and ik_driver != null:
        ik_driver.solve_all()

    if not bone_ok or not material_ok:
        var reason := "One or more morph adapters rejected the command file."
        morph_application_failed.emit(path, reason)
        return false

    morphs_applied.emit(path)
    return true

func reset_morphs() -> void:
    if bone_driver != null:
        bone_driver.restore_base_pose()
    if material_driver != null:
        material_driver.reset_morphs()
