extends CharacterBody3D
class_name MMDGPlayerController

@export var walk_speed: float = 5.2
@export var run_speed: float = 8.2
@export var ground_acceleration: float = 24.0
@export var air_acceleration: float = 8.0
@export var jump_velocity: float = 5.2
@export var mouse_sensitivity: float = 0.0022
@export var pitch_limit_degrees: float = 72.0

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
    placeholder_visual.visible = false
