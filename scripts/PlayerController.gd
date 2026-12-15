extends CharacterBody3D
class_name MMDGPlayerController

@export var walk_speed: float = 5.2
@export var run_speed: float = 8.2
@export var ground_acceleration: float = 24.0
@export var air_acceleration: float = 8.0
@export var jump_velocity: float = 5.2
@export var mouse_sensitivity: float = 0.0022
@export var pitch_limit_degrees: float = 72.0
@export_file("*.json") var pmx_material_sidecar: String = "res://characters/player.skin.json"
@export_dir var pmx_texture_directory: String = "res://characters"
@export_file("*.json") var pmx_morph_commands: String = ""

@onready var camera_pivot: Node3D = $CameraPivot
@onready var placeholder_visual: MeshInstance3D = $PlaceholderVisual

var _gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity"))

func _ready() -> void:
    _install_default_input_map()
    Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
    _try_attach_imported_character()

func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
        camera_pivot.rotate_y(-event.relative.x * mouse_sensitivity)
        camera_pivot.rotation.x = clampf(
            camera_pivot.rotation.x - event.relative.y * mouse_sensitivity,
            deg_to_rad(-pitch_limit_degrees),
            deg_to_rad(pitch_limit_degrees)
        )
    elif event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_ESCAPE:
            Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    elif event is InputEventMouseButton and event.pressed:
        if event.button_index == MOUSE_BUTTON_LEFT:
            Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(delta: float) -> void:
    if not is_on_floor():
        velocity.y -= _gravity * delta
    elif Input.is_action_just_pressed("jump"):
        velocity.y = jump_velocity

    var input_axis := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
    var forward := -camera_pivot.global_basis.z
    var right := camera_pivot.global_basis.x
    forward.y = 0.0
    right.y = 0.0
    forward = forward.normalized()
    right = right.normalized()
    var wish_direction := (right * input_axis.x - forward * input_axis.y).normalized()

    var target_speed := run_speed if Input.is_action_pressed("sprint") else walk_speed
    var acceleration := ground_acceleration if is_on_floor() else air_acceleration
    var target_velocity := wish_direction * target_speed
    velocity.x = move_toward(velocity.x, target_velocity.x, acceleration * delta)
    velocity.z = move_toward(velocity.z, target_velocity.z, acceleration * delta)

    if wish_direction.length_squared() > 0.001:
        var target_yaw := atan2(-wish_direction.x, -wish_direction.z)
        rotation.y = lerp_angle(rotation.y, target_yaw, minf(1.0, delta * 12.0))

    move_and_slide()

func _install_default_input_map() -> void:
    var bindings := {
        "move_forward": KEY_W,
        "move_back": KEY_S,
        "move_left": KEY_A,
        "move_right": KEY_D,
        "jump": KEY_SPACE,
        "sprint": KEY_SHIFT
    }
    for action_name in bindings:
        if not InputMap.has_action(action_name):
            InputMap.add_action(action_name)
        var key_event := InputEventKey.new()
        key_event.physical_keycode = bindings[action_name]
        if not InputMap.action_has_event(action_name, key_event):
            InputMap.action_add_event(action_name, key_event)

func _try_attach_imported_character() -> void:
    # Drop a legally usable, game-ready GLB at this path to replace the capsule.
    var model_path := "res://characters/player.glb"
    if not ResourceLoader.exists(model_path):
        return
    var packed_model := load(model_path) as PackedScene
    if packed_model == null:
        push_warning("Character GLB exists but did not import as a PackedScene.")
        return
    var model_instance := packed_model.instantiate()
    add_child(model_instance)
    var material_driver := _install_pmx_materials(model_instance)
    var bone_driver := _install_pmx_bone_driver(model_instance)
    var ik_driver := _install_pmx_ik_driver(model_instance)
    _install_pmx_physics(model_instance)
    if not pmx_morph_commands.is_empty() and FileAccess.file_exists(pmx_morph_commands):
        var morph_runtime := PMXMorphRuntime.new()
        morph_runtime.name = "PMXMorphRuntime"
        morph_runtime.material_driver = material_driver
        morph_runtime.bone_driver = bone_driver
        morph_runtime.ik_driver = ik_driver
        add_child(morph_runtime)
        morph_runtime.apply_commands_file(pmx_morph_commands)
    placeholder_visual.visible = false

func _install_pmx_materials(model_root: Node) -> PMXMaterialMorphDriver:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        return null
    var meshes: Array[MeshInstance3D] = []
    _collect_mesh_instances(model_root, meshes)
    if meshes.is_empty():
        push_warning("Player: Imported character contains no MeshInstance3D nodes.")
        return null
    var material_driver := PMXMaterialMorphDriver.new()
    material_driver.name = "PMXMaterialMorphDriver"
    material_driver.target_mesh_instances = meshes
    add_child(material_driver)
    if not material_driver.load_materials_from_sidecar(pmx_material_sidecar, pmx_texture_directory):
        push_warning("Player: PMX material sidecar could not be applied: " + pmx_material_sidecar)
        material_driver.queue_free()
        return null
    return material_driver

func _install_pmx_bone_driver(model_root: Node) -> PMXBoneMorphDriver:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        return null
    var skeleton := _find_skeleton(model_root)
    if skeleton == null:
        push_warning("Player: Imported character contains no Skeleton3D node.")
        return null
    var bone_driver := PMXBoneMorphDriver.new()
    bone_driver.name = "PMXBoneMorphDriver"
    if not bone_driver.configure_from_sidecar(pmx_material_sidecar, skeleton):
        push_warning("Player: PMX bone mapping could not be configured.")
        bone_driver.free()
        return null
    skeleton.add_child(bone_driver)
    return bone_driver

func _install_pmx_ik_driver(model_root: Node) -> PMXIKDriver:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        return null
    var skeleton := _find_skeleton(model_root)
    if skeleton == null:
        return null
    var ik_driver := PMXIKDriver.new()
    ik_driver.name = "PMXIKDriver"
    if not ik_driver.configure_from_sidecar(pmx_material_sidecar, skeleton):
        ik_driver.free()
        return null
    skeleton.add_child(ik_driver)
    return ik_driver

func _install_pmx_physics(model_root: Node) -> void:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        return
    var physics_driver := PMXPhysicsDriver.new()
    physics_driver.name = "PMXPhysicsDriver"
    model_root.add_child(physics_driver)
    if physics_driver.build_from_sidecar(pmx_material_sidecar) == 0:
        physics_driver.queue_free()
        return
    physics_driver.configure_skeleton(_find_skeleton(model_root), pmx_material_sidecar)

func _find_skeleton(node: Node) -> Skeleton3D:
    if node is Skeleton3D:
        return node as Skeleton3D
    for child in node.get_children():
        var found := _find_skeleton(child)
        if found != null:
            return found
    return null

func _collect_mesh_instances(node: Node, output: Array[MeshInstance3D]) -> void:
    if node is MeshInstance3D:
        output.append(node as MeshInstance3D)
    for child in node.get_children():
        _collect_mesh_instances(child, output)
