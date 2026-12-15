extends SceneTree

var failures: Array[String] = []
var _scene_under_test: Node

func _initialize() -> void:
    call_deferred("_run")

func _run() -> void:
    var packed := load("res://scenes/Main.tscn") as PackedScene
    if packed == null:
        _fail("Main scene failed to load.")
        await _finish()
        return

    var scene := packed.instantiate()
    root.add_child(scene)
    _scene_under_test = scene
    await process_frame
    await physics_frame

    var player := scene.get_node_or_null("Player") as CharacterBody3D
    if player == null:
        _fail("Player CharacterBody3D is missing.")
        _finish()
        return

    var animator: PMXProceduralAnimator = null
    if not player.has_node("CammyCharacter"):
        _fail("Converted Cammy model was not attached; refusing capsule-only build.")
    if player.has_node("CammyCharacter"):
        var model := player.get_node("CammyCharacter")
        if _find_mesh(model) == null:
            _fail("Converted character has no MeshInstance3D.")
        if _find_skeleton(model) == null:
            _fail("Converted character has no Skeleton3D.")
        animator = _find_animator(player) as PMXProceduralAnimator
        if animator == null:
            _fail("Procedural locomotion controller was not created.")
        elif animator.get_mapped_bone_count() < 10:
            _fail("Full-body animator mapped too few body bones: %d" % animator.get_mapped_bone_count())

    var camera := player.get_node_or_null("CameraPivot/SpringArm3D/Camera3D") as Camera3D
    if camera == null or not camera.current:
        _fail("Third-person camera is not active.")

    var skeleton_before: Array[Quaternion] = []
    var test_skeleton: Skeleton3D = null
    if player.has_node("CammyCharacter"):
        test_skeleton = _find_skeleton(player.get_node("CammyCharacter"))
    if test_skeleton != null:
        for bone_index in range(test_skeleton.get_bone_count()):
            skeleton_before.append(test_skeleton.get_bone_pose_rotation(bone_index))

    Input.action_press("move_forward")
    for _frame in range(48):
        await physics_frame
    Input.action_release("move_forward")
    await process_frame
    var travel := Vector2(player.global_position.x, player.global_position.z).length()
    if test_skeleton != null:
        var maximum_pose_delta := 0.0
        for bone_index in range(mini(test_skeleton.get_bone_count(), skeleton_before.size())):
            var current_rotation := test_skeleton.get_bone_pose_rotation(bone_index)
            maximum_pose_delta = maxf(maximum_pose_delta, skeleton_before[bone_index].angle_to(current_rotation))
        if maximum_pose_delta < 0.08:
            _fail("Visible locomotion pose was not applied; maximum bone rotation delta %.4f rad." % maximum_pose_delta)
        else:
            print("FULL_BODY_MOTION_PASS: maximum bone rotation delta=%.3f rad" % maximum_pose_delta)
        if animator != null:
            print("VMD_RUNTIME_READY: bone_tracks=%d morph_tracks=%d (zero means no VMD asset was supplied)" % [animator.get_vmd_track_count(), animator.get_vmd_morph_track_count()])
    if travel < 0.15 or travel > 6.0:
        _fail("WASD movement speed is outside the expected range; measured travel %.3f m in 48 physics frames." % travel)

    if failures.is_empty():
        print("PLAYABLE_SMOKE_TEST_PASS: model, skeleton, camera and WASD movement verified; travel=%.3fm" % travel)
        if is_instance_valid(_scene_under_test):
            _scene_under_test.queue_free()
            await process_frame
            await physics_frame
        quit(0)
    else:
        await _finish()

func _find_animator(node: Node) -> PMXProceduralAnimator:
    if node is PMXProceduralAnimator:
        return node as PMXProceduralAnimator
    for child in node.get_children():
        var found := _find_animator(child)
        if found != null:
            return found
    return null

func _find_mesh(node: Node) -> MeshInstance3D:
    if node is MeshInstance3D:
        return node as MeshInstance3D
    for child in node.get_children():
        var found := _find_mesh(child)
        if found != null:
            return found
    return null

func _find_skeleton(node: Node) -> Skeleton3D:
    if node is Skeleton3D:
        return node as Skeleton3D
    for child in node.get_children():
        var found := _find_skeleton(child)
        if found != null:
            return found
    return null

func _fail(message: String) -> void:
    failures.append(message)

func _finish() -> void:
    for failure in failures:
        push_error("PLAYABLE_SMOKE_TEST_FAIL: " + failure)
    if is_instance_valid(_scene_under_test):
        _scene_under_test.queue_free()
        await process_frame
        await physics_frame
    quit(1)
