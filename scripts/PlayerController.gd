extends CharacterBody3D
class_name MMDGPlayerController

@export var walk_speed: float = 3.8
@export var run_speed: float = 6.2
@export var ground_acceleration: float = 22.0
@export var air_acceleration: float = 7.0
@export var jump_velocity: float = 5.2
@export var mouse_sensitivity: float = 0.0024
@export var pitch_limit_degrees: float = 68.0
@export var camera_distance: float = 4.2
@export var camera_min_distance: float = 2.2
@export var camera_max_distance: float = 7.0
@export_file("*.json") var pmx_material_sidecar: String = "res://characters/player.skin.json"
@export_file("*.json") var vmd_motion_json: String = "res://characters/motion/default.json"
@export_dir var pmx_texture_directory: String = "res://characters/source"

@onready var camera_pivot: Node3D = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D
@onready var placeholder_visual: MeshInstance3D = $PlaceholderVisual

var _gravity: float = float(ProjectSettings.get_setting("physics/3d/default_gravity"))
var _character_model: Node3D
var _animator: PMXProceduralAnimator
var _motion_retargeter: PMXMotionRetargeter
var _camera_yaw: float = 0.0
var _camera_pitch: float = deg_to_rad(-10.0)
var _camera_distance: float = 4.2
var _model_ready: bool = false

func _ready() -> void:
    _install_default_input_map()
    _camera_distance = camera_distance
    # The orbit rig must not inherit the character's facing rotation.
    camera_pivot.top_level = true
    camera_pivot.global_position = global_position + Vector3.UP * 1.48
    camera_pivot.rotation = Vector3(_camera_pitch, _camera_yaw, 0.0)
    spring_arm.spring_length = _camera_distance
    spring_arm.add_excluded_object(get_rid())
    camera.current = true
    Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
    _try_attach_imported_character()

func _process(_delta: float) -> void:
    camera_pivot.global_position = global_position + Vector3.UP * 1.48
    camera_pivot.rotation = Vector3(_camera_pitch, _camera_yaw, 0.0)

func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
        _camera_yaw -= event.relative.x * mouse_sensitivity
        _camera_pitch = clampf(
            _camera_pitch - event.relative.y * mouse_sensitivity,
            deg_to_rad(-pitch_limit_degrees),
            deg_to_rad(35.0)
        )
    elif event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_ESCAPE:
            Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
        elif event.keycode == KEY_R:
            _camera_yaw = 0.0
            _camera_pitch = deg_to_rad(-10.0)
            _camera_distance = camera_distance
            spring_arm.spring_length = _camera_distance
    elif event is InputEventMouseButton and event.pressed:
        if event.button_index == MOUSE_BUTTON_LEFT:
            Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
        elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
            _camera_distance = maxf(camera_min_distance, _camera_distance - 0.35)
            spring_arm.spring_length = _camera_distance
        elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
            _camera_distance = minf(camera_max_distance, _camera_distance + 0.35)
            spring_arm.spring_length = _camera_distance

func _physics_process(delta: float) -> void:
    var was_on_floor := is_on_floor()
    var just_jumped := was_on_floor and Input.is_action_just_pressed("jump")
    if not was_on_floor:
        velocity.y -= _gravity * delta
    elif just_jumped:
        velocity.y = jump_velocity

    var input_axis := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
    var camera_basis := Basis(Vector3.UP, _camera_yaw)
    var forward := -camera_basis.z
    var right := camera_basis.x
    var wish_direction := (right * input_axis.x + forward * -input_axis.y).normalized()

    var moving := wish_direction.length_squared() > 0.001
    var running := moving and Input.is_action_pressed("sprint")
    var target_speed := run_speed if running else walk_speed
    var acceleration := ground_acceleration if is_on_floor() else air_acceleration
    var target_velocity := wish_direction * target_speed
    velocity.x = move_toward(velocity.x, target_velocity.x, acceleration * delta)
    velocity.z = move_toward(velocity.z, target_velocity.z, acceleration * delta)

    if moving:
        var target_yaw := atan2(-wish_direction.x, -wish_direction.z)
        rotation.y = lerp_angle(rotation.y, target_yaw, minf(1.0, delta * 14.0))

    move_and_slide()

    var landed := not was_on_floor and is_on_floor()
    var horizontal_speed := Vector2(velocity.x, velocity.z).length()
    if _motion_retargeter != null and _motion_retargeter.is_ready():
        _motion_retargeter.update_motion(horizontal_speed, running, not is_on_floor(), just_jumped, landed)
    elif _animator != null:
        _animator.motion_speed = horizontal_speed
        _animator.is_airborne = not is_on_floor()
        _animator.is_running = running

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
    var model_path := "res://characters/player.glb"
    if not ResourceLoader.exists(model_path):
        push_error("PLAYER MODEL MISSING: " + model_path)
        return
    var packed_model := load(model_path) as PackedScene
    if packed_model == null:
        push_error("PLAYER MODEL IMPORT FAILED: player.glb is not a PackedScene.")
        return

    var model_instance := packed_model.instantiate() as Node3D
    if model_instance == null:
        push_error("PLAYER MODEL ROOT IS NOT Node3D.")
        return
    model_instance.name = "CammyCharacter"
    add_child(model_instance)
    _character_model = model_instance

    var mesh_nodes: Array[MeshInstance3D] = []
    _collect_mesh_instances(model_instance, mesh_nodes)
    var skeleton := _find_skeleton(model_instance)
    if mesh_nodes.is_empty() or skeleton == null:
        push_error("PLAYER MODEL INVALID: meshes=%d skeleton=%s" % [mesh_nodes.size(), str(skeleton != null)])
        model_instance.queue_free()
        _character_model = null
        return

    if not _fit_model_to_player_capsule(model_instance, mesh_nodes):
        model_instance.queue_free()
        _character_model = null
        return
    # PMX/MMD models conventionally face +Z; Godot character forward is -Z.
    model_instance.rotation.y = PI
    var material_driver := _install_pmx_materials(model_instance, mesh_nodes)
    _install_pmx_bone_driver(model_instance, skeleton)
    _install_pmx_ik_driver(model_instance, skeleton)
    _install_pmx_physics(model_instance, skeleton)
    _motion_retargeter = PMXMotionRetargeter.new()
    _motion_retargeter.name = "PMXMotionRetargeter"
    add_child(_motion_retargeter)
    if not _motion_retargeter.configure(model_instance, skeleton):
        _motion_retargeter.queue_free()
        _motion_retargeter = null
        _animator = PMXProceduralAnimator.new()
        _animator.name = "PMXProceduralAnimatorFallback"
        _animator.configure(skeleton, pmx_material_sidecar, vmd_motion_json, mesh_nodes)
        add_child(_animator)

    placeholder_visual.visible = false
    _model_ready = true
    print("PLAYER MODEL READY: meshes=%d bones=%d materials=%d" % [
        mesh_nodes.size(), skeleton.get_bone_count(), material_driver.pmx_materials.size() if material_driver != null else 0
    ])

func _fit_model_to_player_capsule(model_root: Node3D, meshes: Array[MeshInstance3D]) -> bool:
    var combined := AABB()
    var has_bounds := false
    var root_inverse := model_root.global_transform.affine_inverse()
    for mesh_instance in meshes:
        if mesh_instance.mesh == null:
            continue
        var local_transform := root_inverse * mesh_instance.global_transform
        var mesh_bounds: AABB = mesh_instance.mesh.get_aabb() * local_transform
        if not has_bounds:
            combined = mesh_bounds
            has_bounds = true
        else:
            combined = combined.merge(mesh_bounds)
    if not has_bounds or combined.size.y <= 0.001:
        push_error("PLAYER MODEL HAS INVALID BOUNDS; refusing to hide fallback visual.")
        return false
    var target_height := 1.72
    var scale_factor := target_height / combined.size.y
    model_root.scale = Vector3.ONE * scale_factor
    model_root.position.y = -combined.position.y * scale_factor
    print("PLAYER MODEL FIT: source_height=%.4f scale=%.5f" % [combined.size.y, scale_factor])
    return true

func _install_pmx_materials(model_root: Node, meshes: Array[MeshInstance3D]) -> PMXMaterialMorphDriver:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        push_warning("PMX material sidecar missing; using imported GLB materials.")
        return null
    var material_driver := PMXMaterialMorphDriver.new()
    material_driver.name = "PMXMaterialMorphDriver"
    material_driver.target_mesh_instances = meshes
    if not material_driver.load_materials_from_sidecar(pmx_material_sidecar, pmx_texture_directory):
        push_warning("PMX material sidecar could not be applied.")
        material_driver.free()
        return null
    add_child(material_driver)
    return material_driver

func _install_pmx_bone_driver(_model_root: Node, skeleton: Skeleton3D) -> void:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        return
    var bone_driver := PMXBoneMorphDriver.new()
    bone_driver.name = "PMXBoneMorphDriver"
    if not bone_driver.configure_from_sidecar(pmx_material_sidecar, skeleton):
        bone_driver.free()
        return
    skeleton.add_child(bone_driver)

func _install_pmx_ik_driver(_model_root: Node, skeleton: Skeleton3D) -> void:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        return
    var ik_driver := PMXIKDriver.new()
    ik_driver.name = "PMXIKDriver"
    if not ik_driver.configure_from_sidecar(pmx_material_sidecar, skeleton):
        ik_driver.free()
        return
    skeleton.add_child(ik_driver)

func _install_pmx_physics(model_root: Node, skeleton: Skeleton3D) -> void:
    if pmx_material_sidecar.is_empty() or not FileAccess.file_exists(pmx_material_sidecar):
        return
    var physics_driver := PMXPhysicsDriver.new()
    physics_driver.name = "PMXPhysicsDriver"
    model_root.add_child(physics_driver)
    if physics_driver.build_from_sidecar(pmx_material_sidecar) == 0:
        physics_driver.queue_free()
        return
    physics_driver.configure_skeleton(skeleton, pmx_material_sidecar)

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
