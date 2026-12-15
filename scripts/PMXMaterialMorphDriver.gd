extends Node
class_name PMXMaterialMorphDriver

## Materials are indexed in the same order as the PMX material table.
## Assign one material resource per PMX material; null entries are ignored.
@export var pmx_materials: Array[Material] = []

## Optional imported mesh nodes. Surface index must match the PMX material index.
## Assign only meshes that contain the complete PMX material surface list.
@export var target_mesh_instances: Array[MeshInstance3D] = []

## StandardMaterial3D resources are duplicated on first use so morphs do not
## mutate shared imported resources. ShaderMaterial parameters are optional.
@export var shader_parameter_names := {
    "diffuse": "albedo_color",
    "specular": "specular_color",
    "specular_power": "specular_power",
    "ambient": "ambient_color",
    "texture_tint": "texture_tint",
    "sphere_tint": "sphere_tint",
    "toon_tint": "toon_tint",
    "edge_color": "edge_color",
    "edge_size": "edge_size"
}

var _runtime_materials: Array[Material] = []
var _base_values: Array[Dictionary] = []
var _surface_to_material_indices: Array[int] = []

func _ready() -> void:
    _prepare_materials()

## Populate the PMX-indexed material list directly from an exporter sidecar.
## Call before adding this node to the scene tree, or call again to rebuild.
func load_materials_from_sidecar(sidecar_path: String, texture_root: String = "") -> bool:
    var generated := PMXMaterialFactory.create_from_sidecar(sidecar_path, texture_root)
    if generated.is_empty():
        return false
    var sidecar_file := FileAccess.open(sidecar_path, FileAccess.READ)
    if sidecar_file == null:
        return false
    var sidecar_data: Variant = JSON.parse_string(sidecar_file.get_as_text())
    if typeof(sidecar_data) != TYPE_DICTIONARY:
        return false
    var material_entries: Array = sidecar_data.get("materials", [])
    _surface_to_material_indices.clear()
    for material_index in range(material_entries.size()):
        var entry: Dictionary = material_entries[material_index]
        var surface_index := int(entry.get("glb_surface_index", material_index))
        if surface_index < 0:
            continue
        while _surface_to_material_indices.size() <= surface_index:
            _surface_to_material_indices.append(-1)
        _surface_to_material_indices[surface_index] = material_index
    pmx_materials = generated
    _prepare_materials()
    return true

func _prepare_materials() -> void:
    _runtime_materials.clear()
    _base_values.clear()
    for source_material in pmx_materials:
        if source_material == null:
            _runtime_materials.append(null)
            _base_values.append({})
            continue
        var runtime_material := source_material.duplicate(true) as Material
        if source_material.has_meta("pmx_specular_power"):
            runtime_material.set_meta("pmx_specular_power", source_material.get_meta("pmx_specular_power"))
        _runtime_materials.append(runtime_material)
        _base_values.append(_capture_material_values(runtime_material))

    _bind_runtime_materials_to_meshes()

func _bind_runtime_materials_to_meshes() -> void:
    for mesh_instance in target_mesh_instances:
        if mesh_instance == null or mesh_instance.mesh == null:
            continue
        var surface_count := mesh_instance.mesh.get_surface_count()
        var expected_surfaces := _surface_to_material_indices.size() if not _surface_to_material_indices.is_empty() else _runtime_materials.size()
        var bind_count := mini(surface_count, expected_surfaces)
        if surface_count != expected_surfaces:
            push_warning(
                "PMXMaterialMorphDriver: Mesh surface count (%d) differs from sidecar surface count (%d); binding the overlapping range only."
                % [surface_count, expected_surfaces]
            )
        for surface_index in range(bind_count):
            var material_index := _surface_to_material_indices[surface_index] if not _surface_to_material_indices.is_empty() else surface_index
            if material_index < 0 or material_index >= _runtime_materials.size():
                continue
            var runtime_material := _runtime_materials[material_index]
            if runtime_material != null:
                mesh_instance.set_surface_override_material(surface_index, runtime_material)

func get_runtime_material(pmx_material_index: int) -> Material:
    if pmx_material_index < 0 or pmx_material_index >= _runtime_materials.size():
        return null
    return _runtime_materials[pmx_material_index]

func apply_commands_file(path: String) -> bool:
    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        push_error("PMXMaterialMorphDriver: Cannot open command file: " + path)
        return false
    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if typeof(parsed) != TYPE_DICTIONARY:
        push_error("PMXMaterialMorphDriver: Runtime command JSON must be an object.")
        return false
    var data: Dictionary = parsed
    if data.get("format", "") != "mmdg-pmx-runtime-commands-v1":
        push_error("PMXMaterialMorphDriver: Unsupported runtime command format.")
        return false

    if _runtime_materials.size() != pmx_materials.size():
        _prepare_materials()
    _restore_materials()

    var commands: Dictionary = data.get("material_commands", {})
    for material_key in commands:
        var material_index := int(material_key)
        if material_index < 0 or material_index >= _runtime_materials.size():
            push_warning("PMXMaterialMorphDriver: Material index %d is out of range." % material_index)
            continue
        var material := _runtime_materials[material_index]
        if material == null:
            continue
        var command: Dictionary = commands[material_key]
        _apply_material_command(material, command)
    return true

func reset_morphs() -> void:
    if _runtime_materials.size() != pmx_materials.size():
        _prepare_materials()
    _restore_materials()

func _restore_materials() -> void:
    for index in range(_runtime_materials.size()):
        var material := _runtime_materials[index]
        if material != null:
            _write_material_values(material, _base_values[index])

func _capture_material_values(material: Material) -> Dictionary:
    var values := {}
    if material is StandardMaterial3D:
        var standard := material as StandardMaterial3D
        values["diffuse"] = standard.albedo_color
        values["specular"] = standard.metallic_specular
        values["roughness"] = standard.roughness
        values["transparency"] = standard.transparency
        values["specular_power"] = float(material.get_meta("pmx_specular_power", 0.0))
        values["ambient"] = standard.emission
    elif material is ShaderMaterial:
        var shader := material as ShaderMaterial
        for key in shader_parameter_names:
            var parameter_name := String(shader_parameter_names[key])
            values[key] = shader.get_shader_parameter(parameter_name)
    return values

func _write_material_values(material: Material, values: Dictionary) -> void:
    if material is StandardMaterial3D:
        var standard := material as StandardMaterial3D
        if values.has("diffuse"): standard.albedo_color = values["diffuse"]
        if values.has("specular"): standard.metallic_specular = float(values["specular"])
        if values.has("roughness"): standard.roughness = float(values["roughness"])
        if values.has("transparency"): standard.transparency = values["transparency"]
        if values.has("ambient"): standard.emission = values["ambient"]
    elif material is ShaderMaterial:
        var shader := material as ShaderMaterial
        for key in values:
            var parameter_name := String(shader_parameter_names.get(key, key))
            shader.set_shader_parameter(parameter_name, values[key])

func _apply_material_command(material: Material, command: Dictionary) -> void:
    if material is StandardMaterial3D:
        var standard := material as StandardMaterial3D
        if command.has("diffuse"):
            standard.albedo_color = _multiply_color(standard.albedo_color, command["diffuse"])
            if standard.albedo_color.a < 0.999:
                standard.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
        if command.has("specular"):
            var specular: Array = command["specular"]
            if specular.size() >= 3:
                var specular_factor := (float(specular[0]) + float(specular[1]) + float(specular[2])) / 3.0
                standard.metallic_specular = clampf(standard.metallic_specular * specular_factor, 0.0, 1.0)
        if command.has("specular_power"):
            var base_power := float(material.get_meta("pmx_specular_power", 0.0))
            var morphed_power := maxf(0.0, base_power * float(command["specular_power"]))
            standard.roughness = _power_to_roughness(morphed_power)
        if command.has("ambient"):
            var ambient: Array = command["ambient"]
            if ambient.size() >= 3:
                standard.emission = Color(
                    standard.emission.r * float(ambient[0]),
                    standard.emission.g * float(ambient[1]),
                    standard.emission.b * float(ambient[2]),
                    standard.emission.a
                )
                standard.emission_enabled = true
    elif material is ShaderMaterial:
        var shader := material as ShaderMaterial
        for key in command:
            var parameter_name := String(shader_parameter_names.get(key, key))
            var current: Variant = shader.get_shader_parameter(parameter_name)
            var incoming: Variant = command[key]
            if current is Color and incoming is Array and incoming.size() >= 4:
                shader.set_shader_parameter(parameter_name, _multiply_color(current, incoming))
            elif current is Vector4 and incoming is Array and incoming.size() >= 4:
                shader.set_shader_parameter(parameter_name, Vector4(
                    current.x * float(incoming[0]), current.y * float(incoming[1]),
                    current.z * float(incoming[2]), current.w * float(incoming[3])
                ))
            elif current is Vector3 and incoming is Array and incoming.size() >= 3:
                shader.set_shader_parameter(parameter_name, Vector3(
                    current.x * float(incoming[0]), current.y * float(incoming[1]),
                    current.z * float(incoming[2])
                ))
            elif current is float or current is int:
                shader.set_shader_parameter(parameter_name, float(current) * float(incoming))

func _power_to_roughness(power: float) -> float:
    return clampf(1.0 - sqrt(power / (power + 100.0)), 0.08, 1.0)

func _multiply_color(base: Color, values: Array) -> Color:
    if values.size() < 4:
        return base
    return Color(
        base.r * float(values[0]), base.g * float(values[1]),
        base.b * float(values[2]), base.a * float(values[3])
    )
