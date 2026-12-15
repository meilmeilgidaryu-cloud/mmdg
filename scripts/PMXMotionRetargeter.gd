extends Node
class_name PMXMotionRetargeter

## Drives the PMX character from real keyframed humanoid clips.
## The source rig is hidden; Godot's RetargetModifier3D transfers its pose
## to the visible PMX skeleton using a shared custom SkeletonProfile.

const SOURCE_SCENE := "res://characters/animation_source/retarget_source.glb"
const HUMANOID_BONES: Array[String] = [
    "全ての親", "下半身", "上半身", "上半身2", "首", "頭",
    "左肩", "左腕", "左ひじ", "左手首",
    "右肩", "右腕", "右ひじ", "右手首",
    "左足", "左ひざ", "左足首", "左つま先",
    "右足", "右ひざ", "右足首", "右つま先"
]

var _source_root: Node3D
var _source_skeleton: Skeleton3D
var _target_skeleton: Skeleton3D
var _animation_player: AnimationPlayer
var _retarget_modifier: RetargetModifier3D
var _ready_for_motion := false
var _current_animation := ""
var _jump_state := ""

func configure(target_model: Node3D, target_skeleton: Skeleton3D) -> bool:
    if target_model == null or target_skeleton == null:
        push_error("Motion retargeting requires a visible target model and Skeleton3D.")
        return false
    if not ResourceLoader.exists(SOURCE_SCENE):
        push_warning("CC0 retarget source is missing: " + SOURCE_SCENE)
        return false

    var packed := ResourceLoader.load(SOURCE_SCENE) as PackedScene
    if packed == null:
        push_error("Could not load merged CC0 animation rig.")
        return false
    _source_root = packed.instantiate() as Node3D
    if _source_root == null:
        push_error("Merged CC0 animation scene root is not Node3D.")
        return false

    var host := get_parent()
    if host == null:
        push_error("Motion retargeter must be added to the player before configure().")
        _source_root.queue_free()
        _source_root = null
        return false
    host.add_child(_source_root)
    _source_root.name = "HiddenCC0MotionSource"

    _source_skeleton = _find_skeleton(_source_root)
    _animation_player = _find_animation_player(_source_root)
    if _source_skeleton == null or _animation_player == null:
        push_error("Merged animation rig is missing its Skeleton3D or AnimationPlayer.")
        _source_root.queue_free()
        _source_root = null
        return false

    var required := ["Idle_relaxed", "Walk_forwards", "Run_sprint", "Jump_take_off", "Jump_in_the_air", "Jump_landing"]
    for clip_name in required:
        if not _animation_player.has_animation(clip_name):
            push_error("Merged animation rig is missing clip: " + clip_name)
            _source_root.queue_free()
            _source_root = null
            return false

    _hide_source_meshes(_source_root)
    if not _validate_humanoid_bones(target_skeleton, _source_skeleton):
        push_error("Source/target humanoid skeletons do not share the required PMX bone names.")
        _source_root.queue_free()
        _source_root = null
        return false

    # A custom SkeletonProfile needs the virtual parent hierarchy as well as
    # names. Without it, RetargetModifier3D can match bones but transfer an
    # incorrect local pose, leaving the PMX arms close to a rigid T-pose.
    var profile := SkeletonProfile.new()
    profile.bone_size = HUMANOID_BONES.size()
    profile.root_bone = &"全ての親"
    profile.scale_base_bone = &"下半身"
    var profile_parents := {
        "全ての親": "",
        "下半身": "全ての親",
        "上半身": "下半身",
        "上半身2": "上半身",
        "首": "上半身2",
        "頭": "首",
        "左肩": "上半身2",
        "左腕": "左肩",
        "左ひじ": "左腕",
        "左手首": "左ひじ",
        "右肩": "上半身2",
        "右腕": "右肩",
        "右ひじ": "右腕",
        "右手首": "右ひじ",
        "左足": "下半身",
        "左ひざ": "左足",
        "左足首": "左ひざ",
        "左つま先": "左足首",
        "右足": "下半身",
        "右ひざ": "右足",
        "右足首": "右ひざ",
        "右つま先": "右足首"
    }
    for profile_index in range(HUMANOID_BONES.size()):
        var bone_name := HUMANOID_BONES[profile_index]
        profile.set_bone_name(profile_index, bone_name)
        profile.set_bone_parent(profile_index, StringName(profile_parents[bone_name]))

    # Godot's RetargetModifier3D registers direct Skeleton3D children only.
    # Keep the PMX model root as a sibling and move its skeleton into that slot.
    var target_meshes: Array[MeshInstance3D] = []
    _collect_meshes(target_model, target_meshes)
    if target_meshes.is_empty():
        push_error("Cammy model has no mesh instances to skin.")
        _source_root.queue_free()
        _source_root = null
        return false

    _source_root.global_transform = target_model.global_transform
    target_model.reparent(_source_skeleton, true)
    _target_skeleton = target_skeleton

    _retarget_modifier = RetargetModifier3D.new()
    _retarget_modifier.name = "CammyMotionRetarget"
    _retarget_modifier.profile = profile
    _retarget_modifier.use_global_pose = false
    _retarget_modifier.set_position_enabled(false)
    _retarget_modifier.set_rotation_enabled(true)
    _retarget_modifier.set_scale_enabled(false)
    _source_skeleton.add_child(_retarget_modifier)
    target_skeleton.reparent(_retarget_modifier, true)
    for mesh in target_meshes:
        mesh.skeleton = mesh.get_path_to(target_skeleton)
        if mesh.get_node_or_null(mesh.skeleton) != target_skeleton:
            push_error("Mesh skeleton path did not resolve to Cammy's retargeted skeleton: " + str(mesh.get_path()))
            return false
    print("MOTION_SKIN_BIND_PASS: meshes=%d target_skeleton=%s" % [target_meshes.size(), str(target_skeleton.get_path())])

    _set_looping(["Idle_relaxed", "Walk_forwards", "Run_jog_forwards", "Run_sprint", "Jump_in_the_air"])
    _animation_player.play("Idle_relaxed", 0.18)
    _current_animation = "Idle_relaxed"
    _ready_for_motion = true

    print("MOTION_RETARGET_READY: source_bones=%d target_bones=%d clips=%d mapped=%d" % [
        _source_skeleton.get_bone_count(),
        _target_skeleton.get_bone_count(),
        _animation_player.get_animation_list().size(),
        HUMANOID_BONES.size()
    ])
    return true

func update_motion(speed: float, running: bool, airborne: bool, just_jumped: bool, landed: bool) -> void:
    if not _ready_for_motion or _animation_player == null:
        return

    if just_jumped:
        _jump_state = "takeoff"
        _play("Jump_take_off")
        return

    if not _jump_state.is_empty():
        if landed and _jump_state != "landing":
            _jump_state = "landing"
            _play("Jump_landing")
            return
        # Enter the airborne loop as soon as physics reports lift-off.
        # Waiting for the take-off clip to finish can miss the whole airborne
        # window on a short jump, leaving the character stuck in take-off.
        if _jump_state == "takeoff" and airborne:
            _jump_state = "air"
            _play("Jump_in_the_air")
            return
        if _jump_state == "air" and not airborne:
            _jump_state = "landing"
            _play("Jump_landing")
            return
        if _jump_state == "landing" and not _animation_player.is_playing():
            _jump_state = ""
        else:
            return

    if airborne:
        _play("Jump_in_the_air")
    elif speed < 0.18:
        _play("Idle_relaxed")
    elif running:
        _play("Run_sprint")
    else:
        _play("Walk_forwards")

func play_action(clip_name: String) -> bool:
    if not _ready_for_motion or not _animation_player.has_animation(clip_name):
        return false
    _jump_state = ""
    _play(clip_name)
    return true

func is_ready() -> bool:
    return _ready_for_motion

func get_current_animation() -> String:
    return _current_animation

func get_animation_count() -> int:
    return _animation_player.get_animation_list().size() if _animation_player != null else 0

func _play(clip_name: String) -> void:
    if _current_animation == clip_name or not _animation_player.has_animation(clip_name):
        return
    _animation_player.play(clip_name, 0.16)
    _current_animation = clip_name

func _set_looping(names: Array[String]) -> void:
    for clip_name in names:
        var animation := _animation_player.get_animation(clip_name)
        if animation != null:
            animation.loop_mode = Animation.LOOP_LINEAR

func _validate_humanoid_bones(target: Skeleton3D, source: Skeleton3D) -> bool:
    var missing: Array[String] = []
    for bone_name in HUMANOID_BONES:
        if target.find_bone(bone_name) < 0:
            missing.append("target:" + bone_name)
        if source.find_bone(bone_name) < 0:
            missing.append("source:" + bone_name)
    if not missing.is_empty():
        push_error("Missing retarget profile bones: " + str(missing))
        return false
    return true

func _collect_meshes(node: Node, output: Array[MeshInstance3D]) -> void:
    if node is MeshInstance3D:
        output.append(node as MeshInstance3D)
    for child in node.get_children():
        _collect_meshes(child, output)

func get_target_skeleton() -> Skeleton3D:
    return _target_skeleton

func _hide_source_meshes(node: Node) -> void:
    if node is MeshInstance3D:
        node.visible = false
    for child in node.get_children():
        _hide_source_meshes(child)

func _find_skeleton(node: Node) -> Skeleton3D:
    if node is Skeleton3D:
        return node
    for child in node.get_children():
        var found := _find_skeleton(child)
        if found != null:
            return found
    return null

func _find_animation_player(node: Node) -> AnimationPlayer:
    if node is AnimationPlayer:
        return node
    for child in node.get_children():
        var found := _find_animation_player(child)
        if found != null:
            return found
    return null
