extends RefCounted
class_name PMXMaterialFactory

## Builds Godot materials from the "materials" and "textures" sections of
## tools/pmx_mesh_export.py sidecars. PMX lighting is approximated with
## StandardMaterial3D; this is a conversion helper, not an MMD shader clone.

static func create_from_sidecar(sidecar_path: String, texture_root: String = "") -> Array[Material]:
    var file := FileAccess.open(sidecar_path, FileAccess.READ)
    if file == null:
        push_error("PMXMaterialFactory: Cannot open sidecar: " + sidecar_path)
        return []

    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if typeof(parsed) != TYPE_DICTIONARY:
        push_error("PMXMaterialFactory: Sidecar root must be a JSON object.")
        return []
    var data: Dictionary = parsed
    if data.get("format", "") != "mmdg-pmx-mesh-sidecar-v1":
        push_error("PMXMaterialFactory: Unsupported PMX sidecar format.")
        return []
    if not data.has("materials") or typeof(data["materials"]) != TYPE_ARRAY:
        push_error("PMXMaterialFactory: Sidecar has no material array.")
        return []

    var root := texture_root
    if root.is_empty():
        root = sidecar_path.get_base_dir()
    var texture_table: Array = data.get("textures", [])
    var result: Array[Material] = []
    for material_data in data["materials"]:
        if typeof(material_data) != TYPE_DICTIONARY:
            result.append(null)
            continue
        result.append(_create_material(material_data, texture_table, root))
    return result


static func _create_material(data: Dictionary, textures: Array, texture_root: String) -> Material:
    var material := StandardMaterial3D.new()
    var diffuse: Array = data.get("diffuse", [1.0, 1.0, 1.0, 1.0])
    if diffuse.size() >= 4:
        material.albedo_color = Color(
            float(diffuse[0]), float(diffuse[1]),
            float(diffuse[2]), float(diffuse[3])
        )

    var specular: Array = data.get("specular", [0.0, 0.0, 0.0])
    if specular.size() >= 3:
        var average_specular := (
            float(specular[0]) + float(specular[1]) + float(specular[2])
        ) / 3.0
        material.metallic_specular = clampf(average_specular, 0.0, 1.0)

    var power := maxf(float(data.get("specular_power", 0.0)), 0.0)
    material.roughness = _power_to_roughness(power)
    material.set_meta("pmx_specular_power", power)

    var ambient: Array = data.get("ambient", [0.0, 0.0, 0.0])
    if ambient.size() >= 3:
        var ambient_color := Color(
            float(ambient[0]), float(ambient[1]), float(ambient[2]), 1.0
        )
        if ambient_color.r > 0.0 or ambient_color.g > 0.0 or ambient_color.b > 0.0:
            material.emission_enabled = true
            material.emission = ambient_color
            material.emission_energy_multiplier = 0.25

    var flags := int(data.get("drawing_flags", 0))
    material.cull_mode = BaseMaterial3D.CULL_DISABLED if (flags & 0x01) != 0 else BaseMaterial3D.CULL_BACK
    material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if material.albedo_color.a < 0.999 else BaseMaterial3D.TRANSPARENCY_DISABLED

    var texture_index := int(data.get("texture_index", -1))
    if texture_index >= 0:
        if texture_index >= textures.size():
            push_warning("PMXMaterialFactory: Texture index %d is outside the sidecar texture table." % texture_index)
        else:
            var texture_name := String(textures[texture_index])
            var texture := _load_texture(texture_root, texture_name)
            if texture != null:
                material.albedo_texture = texture
            else:
                push_warning("PMXMaterialFactory: Texture not found: " + texture_name)

    return material

static func _power_to_roughness(power: float) -> float:
    return clampf(1.0 - sqrt(power / (power + 100.0)), 0.08, 1.0)

static func _load_texture(texture_root: String, texture_name: String) -> Texture2D:
    if texture_name.is_empty():
        return null
    var normalized_root := texture_root.simplify_path()
    var normalized_texture_name := texture_name.replace("\\", "/")
    var candidate := (normalized_root.path_join(normalized_texture_name)).simplify_path()
    if candidate != normalized_root and not candidate.begins_with(normalized_root + "/"):
        push_warning("PMXMaterialFactory: Rejected texture path outside texture root: " + texture_name)
        return null

    if candidate.begins_with("res://") and ResourceLoader.exists(candidate):
        var imported_texture := ResourceLoader.load(candidate) as Texture2D
        if imported_texture != null:
            return imported_texture

    if not FileAccess.file_exists(candidate):
        var root := DirAccess.open(normalized_root)
        if root == null:
            return null
        var resolved := _find_case_insensitive(root, normalized_root, normalized_texture_name.split("/"))
        if resolved.is_empty():
            return null
        candidate = resolved

    var image := Image.new()
    var error := image.load(candidate)
    if error != OK:
        push_warning("PMXMaterialFactory: Cannot decode texture %s (error %d)." % [candidate, error])
        return null
    return ImageTexture.create_from_image(image)


static func _find_case_insensitive(directory: DirAccess, absolute_root: String, parts: PackedStringArray) -> String:
    if parts.is_empty():
        return ""
    var wanted := parts[0].to_lower()
    var entries := directory.get_files()
    var directories := directory.get_directories()
    for entry in entries:
        if entry.to_lower() == wanted and parts.size() == 1:
            return absolute_root.path_join(entry)
    for entry in directories:
        if entry.to_lower() != wanted:
            continue
        if parts.size() == 1:
            return ""
        var child_path := absolute_root.path_join(entry)
        var child := DirAccess.open(child_path)
        if child != null:
            return _find_case_insensitive(child, child_path, parts.slice(1))
    return ""
