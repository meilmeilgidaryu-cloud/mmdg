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
    if not pmx_materials.is_empty() and _runtime_materials.is_empty():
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
        if surface_count != expected_surfaces:
            push_warning(
                "PMXMaterialMorphDriver: Mesh surface count (%d) differs from sidecar surface count (%d); skipping this mesh to avoid incorrect material indices."
                % [surface_count, expected_surfaces]
            )
            continue
        for surface_index in range(surface_count):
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
    var scale: Dictionary = command.get("scale", {})
    var offset: Dictionary = command.get("offset", {})
    if scale.is_empty() and offset.is_empty():
        scale = command
    if material is StandardMaterial3D:
        var standard := material as StandardMaterial3D
        if scale.has("diffuse") or offset.has("diffuse"):
            var diffuse_scale: Variant = scale.get("diffuse", [1.0, 1.0, 1.0, 1.0])
            var diffuse_offset: Variant = offset.get("diffuse", [0.0, 0.0, 0.0, 0.0])
            standard.albedo_color = _affine_color(standard.albedo_color, diffuse_scale, diffuse_offset)
            if standard.albedo_color.a < 0.999:
                standard.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
        if scale.has("specular") or offset.has("specular"):
            var specular_scale := _average_components(scale.get("specular", [1.0, 1.0, 1.0]))
            var specular_offset := _average_components(offset.get("specular", [0.0, 0.0, 0.0]))
            standard.metallic_specular = clampf(standard.metallic_specular * specular_scale + specular_offset, 0.0, 1.0)
        if scale.has("specular_power") or offset.has("specular_power"):
            var base_power := float(material.get_meta("pmx_specular_power", 0.0))
            var power_scale := float(scale.get("specular_power", 1.0))
            var power_offset := float(offset.get("specular_power", 0.0))
            standard.roughness = _power_to_roughness(maxf(0.0, base_power * power_scale + power_offset))
        if scale.has("ambient") or offset.has("ambient"):
            standard.emission = _affine_color(
                standard.emission,
                scale.get("ambient", [1.0, 1.0, 1.0]),
                offset.get("ambient", [0.0, 0.0, 0.0]),
                false
            )
            standard.emission_enabled = true
    elif material is ShaderMaterial:
        var shader := material as ShaderMaterial
        for key in scale.keys():
            var parameter_name := String(shader_parameter_names.get(key, key))
            var current: Variant = shader.get_shader_parameter(parameter_name)
            if current == null:
                continue
            var scale_value: Variant = scale[key]
            var default_offset: Variant = 0.0
            if scale_value is Array:
                var zero_values: Array = []
                for _component in scale_value:
                    zero_values.append(0.0)
                default_offset = zero_values
            var offset_value: Variant = offset.get(key, default_offset)
            shader.set_shader_parameter(parameter_name, _affine_variant(current, scale_value, offset_value))

func _affine_variant(base: Variant, scale_value: Variant, offset_value: Variant) -> Variant:
    if base is Color and scale_value is Array and offset_value is Array:
        return _affine_color(base, scale_value, offset_value)
    if base is Vector4 and scale_value is Array and offset_value is Array and scale_value.size() >= 4 and offset_value.size() >= 4:
        return Vector4(
            base.x * float(scale_value[0]) + float(offset_value[0]),
            base.y * float(scale_value[1]) + float(offset_value[1]),
            base.z * float(scale_value[2]) + float(offset_value[2]),
            base.w * float(scale_value[3]) + float(offset_value[3])
        )
    if base is Vector3 and scale_value is Array and offset_value is Array and scale_value.size() >= 3 and offset_value.size() >= 3:
        return Vector3(
            base.x * float(scale_value[0]) + float(offset_value[0]),
            base.y * float(scale_value[1]) + float(offset_value[1]),
            base.z * float(scale_value[2]) + float(offset_value[2])
        )
    if base is float or base is int:
        return float(base) * float(scale_value) + float(offset_value)
    return base

func _affine_color(base: Color, scale_values: Variant, offset_values: Variant, include_alpha: bool = true) -> Color:
    if not scale_values is Array or not offset_values is Array:
        return base
    if scale_values.size() < 3 or offset_values.size() < 3:
        return base
    var alpha_scale := float(scale_values[3]) if include_alpha and scale_values.size() >= 4 else 1.0
    var alpha_offset := float(offset_values[3]) if include_alpha and offset_values.size() >= 4 else 0.0
    return Color(
        base.r * float(scale_values[0]) + float(offset_values[0]),
        base.g * float(scale_values[1]) + float(offset_values[1]),
        base.b * float(scale_values[2]) + float(offset_values[2]),
        base.a * alpha_scale + alpha_offset
    )

func _average_components(values: Variant) -> float:
    if values is Array and values.size() >= 3:
        return (float(values[0]) + float(values[1]) + float(values[2])) / 3.0
    return float(values) if values is float or values is int else 1.0

func _power_to_roughness(power: float) -> float:
    return clampf(1.0 - sqrt(power / (power + 100.0)), 0.08, 1.0)

func _multiply_color(base: Color, values: Array) -> Color:
    if values.size() < 4:
        return base
    return Color(
        base.r * float(values[0]), base.g * float(values[1]),
        base.b * float(values[2]), base.a * float(values[3])
    )
