extends Node3D
class_name PMXPhysicsDriver

## First-pass PMX rigid-body importer. Source coordinates are used unchanged;
## validate axes, scale, bone attachment, and joint frames per model.
@export var maximum_accepted_mass: float = 100000.0
@export var default_collision_layer: int = 1

var _bodies: Array[PhysicsBody3D] = []
var _body_nodes_by_source_index: Dictionary = {}
var _skeleton: Skeleton3D
var _bone_follow_offsets: Array[Dictionary] = []
var _bone_modifier: PMXPhysicsBoneModifier

func configure_skeleton(target_skeleton: Skeleton3D, sidecar_path: String) -> void:
    _skeleton = target_skeleton
    _bone_follow_offsets.clear()
    if _skeleton == null:
        return
    if not _skeleton.skeleton_updated.is_connected(_sync_bone_follow_bodies):
        _skeleton.skeleton_updated.connect(_sync_bone_follow_bodies)
    var source_to_target: Dictionary = {}
    var sidecar_file := FileAccess.open(sidecar_path, FileAccess.READ)
    if sidecar_file == null:
        push_warning("PMXPhysicsDriver: Cannot reopen sidecar to map bone-follow bodies.")
        return
    var sidecar_data: Variant = JSON.parse_string(sidecar_file.get_as_text())
    if typeof(sidecar_data) != TYPE_DICTIONARY:
        return
    for source_bone in sidecar_data.get("bones", []):
        var source_index := int(source_bone.get("index", -1))
        var target_index := _skeleton.find_bone(String(source_bone.get("name", "")))
        if target_index < 0:
            target_index = _skeleton.find_bone(String(source_bone.get("name_en", "")))
        if source_index >= 0 and target_index >= 0:
            source_to_target[source_index] = target_index
    for body in _bodies:
        if int(body.get_meta("pmx_mode", -1)) != 0:
            continue
        var source_bone := int(body.get_meta("pmx_bone_index", -1))
        if source_bone < 0:
            continue
        var target_bone: int = int(source_to_target.get(source_bone, -1))
        if target_bone < 0:
            continue
        var skeleton_space_body := _skeleton.global_transform.affine_inverse() * body.global_transform
        var bone_pose := _skeleton.get_bone_global_pose(target_bone)
        _bone_follow_offsets.append({
            "body": body,
            "bone_index": target_bone,
            "offset": bone_pose.affine_inverse() * skeleton_space_body
        })
    _sync_bone_follow_bodies()
    if _bone_modifier != null and is_instance_valid(_bone_modifier):
        _bone_modifier.queue_free()
        _bone_modifier = null
    var physics_bodies: Array[RigidBody3D] = []
    var physics_bone_indices := PackedInt32Array()
    var physics_offsets: Array[Transform3D] = []
    for body in _bodies:
        if int(body.get_meta("pmx_mode", -1)) != 2 or not body is RigidBody3D:
            continue
        var source_bone := int(body.get_meta("pmx_bone_index", -1))
        var target_bone := int(source_to_target.get(source_bone, -1))
        if target_bone < 0:
            continue
        var bone_world := _skeleton.global_transform * _skeleton.get_bone_global_pose(target_bone)
        physics_bodies.append(body as RigidBody3D)
        physics_bone_indices.append(target_bone)
        physics_offsets.append(body.global_transform.affine_inverse() * bone_world)
    if not physics_bodies.is_empty():
        _bone_modifier = PMXPhysicsBoneModifier.new()
        _bone_modifier.name = "PMXPhysicsBoneModifier"
        _bone_modifier.configure(_skeleton, physics_bodies, physics_bone_indices, physics_offsets)
        _skeleton.add_child(_bone_modifier)

## Apply PMX 2.1 impulse-morph events once at the caller's trigger point.
## The command evaluator supplies weighted vectors in PMX source coordinates.
func apply_impulse_commands(commands: Array, source_to_godot_basis: Basis = Basis.IDENTITY) -> int:
    if is_zero_approx(source_to_godot_basis.determinant()):
        push_error("PMXPhysicsDriver: Impulse basis is singular.")
        return 0
    var applied := 0
    var basis_map := source_to_godot_basis.orthonormalized()
    for command in commands:
        if typeof(command) != TYPE_DICTIONARY:
            continue
        var body_index := int(command.get("rigid_body_index", -1))
        var body := _body_nodes_by_source_index.get(body_index) as RigidBody3D
        if body == null or not is_instance_valid(body):
            continue
        var velocity_values: Array = command.get("velocity", [])
        var torque_values: Array = command.get("torque", [])
        if velocity_values.size() != 3 or torque_values.size() != 3:
            push_warning("PMXPhysicsDriver: Ignoring malformed impulse command for body %d." % body_index)
            continue
        var velocity := basis_map * _vector3(velocity_values)
        var torque := basis_map * _vector3(torque_values)
        if bool(command.get("local_flag", false)):
            velocity = body.global_basis * velocity
            torque = body.global_basis * torque
        body.apply_central_impulse(velocity)
        body.apply_torque_impulse(torque)
        applied += 1
    return applied
func _sync_bone_follow_bodies() -> void:
    if _skeleton == null:
        return
    for follow in _bone_follow_offsets:
        var body: PhysicsBody3D = follow["body"]
        if not is_instance_valid(body):
            continue
        body.global_transform = _skeleton.global_transform * _skeleton.get_bone_global_pose(int(follow["bone_index"])) * follow["offset"]

func build_from_sidecar(sidecar_path: String) -> int:
    for body_node in _bodies:
        if is_instance_valid(body_node):
            body_node.queue_free()
    _bodies.clear()
    _body_nodes_by_source_index.clear()
    var file := FileAccess.open(sidecar_path, FileAccess.READ)
    if file == null:
        push_error("PMXPhysicsDriver: Cannot open sidecar: " + sidecar_path)
        return 0
    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if typeof(parsed) != TYPE_DICTIONARY:
        push_error("PMXPhysicsDriver: Sidecar root must be a JSON object.")
        return 0
    var data: Dictionary = parsed
    if data.get("format", "") != "mmdg-pmx-mesh-sidecar-v1":
        push_error("PMXPhysicsDriver: Unsupported PMX sidecar format.")
        return 0

    var rigid_bodies: Array = data.get("rigid_bodies", [])
    for source_body in rigid_bodies:
        var body := _create_body(source_body)
        if body == null:
            continue
        add_child(body)
        _bodies.append(body)
        _body_nodes_by_source_index[int(source_body.get("index", -1))] = body
    _create_joints(data.get("joints", []))
    return _bodies.size()

func _create_joints(source_joints: Array) -> void:
    for source_joint in source_joints:
        if int(source_joint.get("type", 0)) != 0:
            push_warning("PMXPhysicsDriver: Unsupported PMX joint type %d." % int(source_joint.get("type", -1)))
            continue
        var body_a := _body_nodes_by_source_index.get(int(source_joint.get("rigid_body_a", -1))) as PhysicsBody3D
        var body_b := _body_nodes_by_source_index.get(int(source_joint.get("rigid_body_b", -1))) as PhysicsBody3D
        if body_a == null or body_b == null:
            push_warning("PMXPhysicsDriver: Joint %d has an unresolved rigid-body reference." % int(source_joint.get("index", -1)))
            continue
        var joint := Generic6DOFJoint3D.new()
        joint.name = String(source_joint.get("name", "PMX_Joint_%d" % int(source_joint.get("index", -1)))).validate_node_name()
        joint.position = _vector3(source_joint.get("position", [0.0, 0.0, 0.0]))
        joint.rotation = _vector3(source_joint.get("rotation", [0.0, 0.0, 0.0]))
        add_child(joint)
        joint.node_a = joint.get_path_to(body_a)
        joint.node_b = joint.get_path_to(body_b)
        var linear_min: Vector3 = _vector3(source_joint.get("translation_limit_min", [0.0, 0.0, 0.0]))
        var linear_max: Vector3 = _vector3(source_joint.get("translation_limit_max", [0.0, 0.0, 0.0]))
        var angular_min: Vector3 = _vector3(source_joint.get("rotation_limit_min", [0.0, 0.0, 0.0]))
        var angular_max: Vector3 = _vector3(source_joint.get("rotation_limit_max", [0.0, 0.0, 0.0]))
        joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
        joint.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
        joint.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_LIMIT, true)
        joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
        joint.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
        joint.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
        joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, linear_min.x)
        joint.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, linear_min.y)
        joint.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_LOWER_LIMIT, linear_min.z)
        joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, linear_max.x)
        joint.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, linear_max.y)
        joint.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_UPPER_LIMIT, linear_max.z)
        joint.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, angular_min.x)
        joint.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, angular_min.y)
        joint.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, angular_min.z)
        joint.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, angular_max.x)
        joint.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, angular_max.y)
        joint.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, angular_max.z)
        var linear_spring: Vector3 = _vector3(source_joint.get("spring_translation", [0.0, 0.0, 0.0]))
        var angular_spring: Vector3 = _vector3(source_joint.get("spring_rotation", [0.0, 0.0, 0.0]))
        _configure_joint_spring(joint, linear_spring, angular_spring)

func _configure_joint_spring(joint: Generic6DOFJoint3D, linear: Vector3, angular: Vector3) -> void:
    var linear_values := [linear.x, linear.y, linear.z]
    var angular_values := [angular.x, angular.y, angular.z]
    var axes := [0, 1, 2]
    for axis in axes:
        var linear_stiffness := maxf(0.0, float(linear_values[axis]))
        var angular_stiffness := maxf(0.0, float(angular_values[axis]))
        if linear_stiffness > 0.0:
            if axis == 0:
                joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_SPRING, true)
                joint.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_STIFFNESS, linear_stiffness)
            elif axis == 1:
                joint.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_SPRING, true)
                joint.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_STIFFNESS, linear_stiffness)
            else:
                joint.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_SPRING, true)
                joint.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_STIFFNESS, linear_stiffness)
        if angular_stiffness > 0.0:
            if axis == 0:
                joint.set_flag_x(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_SPRING, true)
                joint.set_param_x(Generic6DOFJoint3D.PARAM_ANGULAR_SPRING_STIFFNESS, angular_stiffness)
            elif axis == 1:
                joint.set_flag_y(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_SPRING, true)
                joint.set_param_y(Generic6DOFJoint3D.PARAM_ANGULAR_SPRING_STIFFNESS, angular_stiffness)
            else:
                joint.set_flag_z(Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_SPRING, true)
                joint.set_param_z(Generic6DOFJoint3D.PARAM_ANGULAR_SPRING_STIFFNESS, angular_stiffness)

func _create_body(source: Dictionary) -> PhysicsBody3D:
    var shape_type := int(source.get("shape", -1))
    var dimensions: Array = source.get("size", [])
    if dimensions.size() != 3:
        push_warning("PMXPhysicsDriver: Rigid body has invalid dimensions.")
        return null
    var shape: Shape3D
    match shape_type:
        0:
            var sphere := SphereShape3D.new()
            sphere.radius = maxf(0.001, absf(float(dimensions[0])))
            shape = sphere
        1:
            var box := BoxShape3D.new()
            box.size = Vector3(
                maxf(0.002, absf(float(dimensions[0])) * 2.0),
                maxf(0.002, absf(float(dimensions[1])) * 2.0),
                maxf(0.002, absf(float(dimensions[2])) * 2.0)
            )
            shape = box
        2:
            var capsule := CapsuleShape3D.new()
            capsule.radius = maxf(0.001, absf(float(dimensions[0])))
            capsule.height = maxf(capsule.radius * 2.0, absf(float(dimensions[1])) + capsule.radius * 2.0)
            shape = capsule
        _:
            push_warning("PMXPhysicsDriver: Unsupported rigid body shape %d." % shape_type)
            return null

    var mode := int(source.get("mode", 0))
    var effective_mode := mode
    var body: PhysicsBody3D
    if mode == 0:
        body = AnimatableBody3D.new()
    else:
        var rigid := RigidBody3D.new()
        var mass := float(source.get("mass", 0.0))
        if not is_finite(mass) or mass <= 0.0 or mass > maximum_accepted_mass:
            push_warning("PMXPhysicsDriver: Invalid/anomalous mass on rigid body %d; using bone-follow kinematic body." % int(source.get("index", -1)))
            body = AnimatableBody3D.new()
            effective_mode = 0
        else:
            rigid.mass = mass
            rigid.linear_damp = maxf(0.0, float(source.get("linear_damping", 0.0)))
            rigid.angular_damp = maxf(0.0, float(source.get("angular_damping", 0.0)))
            body = rigid

    var body_name := String(source.get("name", "PMX_RigidBody_%d" % int(source.get("index", -1))))
    body.name = body_name.validate_node_name()
    body.set_meta("pmx_mode", effective_mode)
    body.set_meta("pmx_bone_index", int(source.get("bone_index", -1)))
    body.position = _vector3(source.get("position", [0.0, 0.0, 0.0]))
    body.rotation = _vector3(source.get("rotation", [0.0, 0.0, 0.0]))
    var group := clampi(int(source.get("collision_group", 0)), 0, 15)
    # Reserve Godot layer 1 for the world and layer 2 for the player.
    # Map the 16 PMX collision groups to Godot layers 3..18 so the
    # character controller is not shoved around by its own hit volumes.
    body.collision_layer = 1 << (group + 2)
    var pmx_mask := int(source.get("collision_mask", 0xFFFF)) & 0xFFFF
    body.collision_mask = 1 | (pmx_mask << 2)
    if body.collision_layer == 0:
        body.collision_layer = default_collision_layer

    var collision := CollisionShape3D.new()
    collision.name = "CollisionShape3D"
    collision.shape = shape
    body.add_child(collision)

    if body is RigidBody3D:
        var physics_material := PhysicsMaterial.new()
        physics_material.friction = maxf(0.0, float(source.get("friction", 0.5)))
        physics_material.bounce = clampf(float(source.get("restitution", 0.0)), 0.0, 1.0)
        (body as RigidBody3D).physics_material_override = physics_material
    return body

func _vector3(values: Array) -> Vector3:
    if values.size() != 3:
        return Vector3.ZERO
    return Vector3(float(values[0]), float(values[1]), float(values[2]))
