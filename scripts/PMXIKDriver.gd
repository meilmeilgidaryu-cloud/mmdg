extends Node
class_name PMXIKDriver

## CCD-based first-pass PMX IK adapter. Axis limits are retained but only
## approximate Euler clamping is applied; validate each model before use.
@export var skeleton: Skeleton3D
@export_range(1, 256, 1) var maximum_iterations_per_chain: int = 64
@export var position_tolerance: float = 0.001
@export var apply_link_limits: bool = true

var _chains: Array[Dictionary] = []
var _source_to_target_bones: Dictionary = {}

func _ready() -> void:
    process_priority = 100

func _process(_delta: float) -> void:
    solve_all()

func configure_from_sidecar(sidecar_path: String, target_skeleton: Skeleton3D = null) -> bool:
    if target_skeleton != null:
        skeleton = target_skeleton
    if skeleton == null:
        push_error("PMXIKDriver: Skeleton3D is not assigned.")
        return false
    var file := FileAccess.open(sidecar_path, FileAccess.READ)
    if file == null:
        push_error("PMXIKDriver: Cannot open sidecar: " + sidecar_path)
        return false
    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if typeof(parsed) != TYPE_DICTIONARY:
        push_error("PMXIKDriver: Sidecar root must be a JSON object.")
        return false
    var data: Dictionary = parsed
    if data.get("format", "") != "mmdg-pmx-mesh-sidecar-v1":
        push_error("PMXIKDriver: Unsupported PMX sidecar format.")
        return false
    var bones: Array = data.get("bones", [])
    _source_to_target_bones.clear()
    _chains.clear()
    for source_bone in bones:
        var source_index := int(source_bone.get("index", -1))
        if source_index < 0:
            continue
        var target_index := skeleton.find_bone(String(source_bone.get("name", "")))
        if target_index < 0:
            target_index = skeleton.find_bone(String(source_bone.get("name_en", "")))
        if target_index >= 0:
            _source_to_target_bones[source_index] = target_index

    for source_bone in bones:
        if not source_bone.has("ik"):
            continue
        var controller_source := int(source_bone.get("index", -1))
        var ik_data: Dictionary = source_bone["ik"]
        var effector_source := int(ik_data.get("target_bone_index", -1))
        if not _source_to_target_bones.has(controller_source) or not _source_to_target_bones.has(effector_source):
            push_warning("PMXIKDriver: IK controller or effector is missing from Skeleton3D.")
            continue
        var links: Array[Dictionary] = []
        for source_link in ik_data.get("links", []):
            var link_source := int(source_link.get("bone_index", -1))
            if not _source_to_target_bones.has(link_source):
                continue
            links.append({
                "bone_index": int(_source_to_target_bones[link_source]),
                "limit_min": source_link.get("limit_min", []),
                "limit_max": source_link.get("limit_max", [])
            })
        if links.is_empty():
            continue
        _chains.append({
            "goal": int(_source_to_target_bones[controller_source]),
            "effector": int(_source_to_target_bones[effector_source]),
            "loop_count": clampi(int(ik_data.get("loop_count", 1)), 1, maximum_iterations_per_chain),
            "angle_limit": maxf(0.0, float(ik_data.get("angle_limit", PI))),
            "links": links
        })
    if _chains.is_empty():
        push_warning("PMXIKDriver: No complete IK chains matched the imported skeleton.")
        return false
    return true

func solve_all() -> void:
    if skeleton == null:
        return
    for chain in _chains:
        _solve_chain(chain)

func _solve_chain(chain: Dictionary) -> void:
    var goal_index := int(chain["goal"])
    var effector_index := int(chain["effector"])
    var goal_position := skeleton.get_bone_global_pose(goal_index).origin
    var links: Array = chain["links"]
    var iteration_limit := mini(int(chain["loop_count"]), maximum_iterations_per_chain)
    var max_angle := float(chain["angle_limit"])
    for iteration in range(iteration_limit):
        var effector_position := skeleton.get_bone_global_pose(effector_index).origin
        if effector_position.distance_to(goal_position) <= position_tolerance:
            break
        var changed := false
        for link in links:
            var link_index := int(link["bone_index"])
            var link_transform := skeleton.get_bone_global_pose(link_index)
            effector_position = skeleton.get_bone_global_pose(effector_index).origin
            var to_effector := effector_position - link_transform.origin
            var to_goal := goal_position - link_transform.origin
            if to_effector.length_squared() < 1.0e-10 or to_goal.length_squared() < 1.0e-10:
                continue
            var from_direction := to_effector.normalized()
            var to_direction := to_goal.normalized()
            var dot_value := clampf(from_direction.dot(to_direction), -1.0, 1.0)
            var angle := minf(acos(dot_value), max_angle)
            if angle < 1.0e-5:
                continue
            var axis := from_direction.cross(to_direction)
            if axis.length_squared() < 1.0e-10:
                axis = link_transform.basis.x.normalized()
                if absf(axis.dot(from_direction)) > 0.95:
                    axis = link_transform.basis.y.normalized()
            axis = axis.normalized()
            var delta_rotation := Basis(Quaternion(axis, angle))
            var desired_global_basis := delta_rotation * link_transform.basis.orthonormalized()
            _set_link_global_basis(link_index, desired_global_basis, link)
            changed = true
        if not changed:
            break

func _set_link_global_basis(link_index: int, desired_global_basis: Basis, link: Dictionary) -> void:
    var parent_index := skeleton.get_bone_parent(link_index)
    var parent_basis := Basis.IDENTITY
    if parent_index >= 0:
        parent_basis = skeleton.get_bone_global_pose(parent_index).basis.orthonormalized()
    var rest_basis := skeleton.get_bone_rest(link_index).basis.orthonormalized()
    var local_pose_basis := rest_basis.inverse() * parent_basis.inverse() * desired_global_basis
    if apply_link_limits and link["limit_min"].size() == 3 and link["limit_max"].size() == 3:
        var euler := local_pose_basis.get_euler()
        var minimum: Array = link["limit_min"]
        var maximum: Array = link["limit_max"]
        euler.x = clampf(euler.x, float(minimum[0]), float(maximum[0]))
        euler.y = clampf(euler.y, float(minimum[1]), float(maximum[1]))
        euler.z = clampf(euler.z, float(minimum[2]), float(maximum[2]))
        local_pose_basis = Basis.from_euler(euler)
    skeleton.set_bone_pose_rotation(link_index, local_pose_basis.get_rotation_quaternion().normalized())
