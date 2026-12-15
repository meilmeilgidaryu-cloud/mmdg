extends SceneTree

func _initialize() -> void:
    call_deferred("_run")

func _run() -> void:
    var files := _collect_glb_files("res://characters/animation_source")
    if files.is_empty():
        push_error("No CC0 animation GLB files were imported.")
        quit(2)
        return
    var found_clip := false
    var found_rig := false
    for file_path in files:
        var packed := ResourceLoader.load(file_path) as PackedScene
        if packed == null:
            push_error("Could not load animation GLB scene: " + file_path)
            quit(3)
            return
        var instance := packed.instantiate()
        root.add_child(instance)
        var report := _inspect_tree(instance)
        print("ANIMATION_SCENE: %s %s" % [file_path, JSON.stringify(report)])
        if int(report.get("animation_count", 0)) > 0:
            found_clip = true
        if int(report.get("skeleton_count", 0)) > 0:
            found_rig = true
        instance.queue_free()
        await process_frame
    if not found_clip or not found_rig:
        push_error("Imported assets lack either animation clips or a usable source skeleton.")
        quit(4)
        return
    var merged_path := "res://characters/animation_source/retarget_source.glb"
    var merged_packed := ResourceLoader.load(merged_path) as PackedScene
    if merged_packed == null:
        push_error("Merged retarget source GLB did not import as a PackedScene.")
        quit(5)
        return
    var merged_instance := merged_packed.instantiate()
    root.add_child(merged_instance)
    var merged_report := _inspect_tree(merged_instance)
    var merged_names: Array = merged_report["animation_names"]
    var required := ["Idle_relaxed", "Walk_forwards", "Run_jog_forwards", "Run_sprint", "Jump_take_off", "Jump_in_the_air", "Jump_landing"]
    for required_name in required:
        if not merged_names.has(required_name):
            push_error("Merged animation library is missing required clip: " + required_name)
            quit(6)
            return
    if int(merged_report["skeleton_count"]) != 1 or int(merged_report["animation_count"]) < 20:
        push_error("Merged source rig is incomplete: " + JSON.stringify(merged_report))
        quit(7)
        return
    print("RETARGET_SOURCE_READY: skeletons=%d clips=%d required=%s" % [merged_report["skeleton_count"], merged_report["animation_count"], JSON.stringify(required)])
    print("ANIMATION_IMPORT_INSPECTION_PASS")
    quit(0)

func _collect_glb_files(directory: String) -> Array[String]:
    var result: Array[String] = []
    var dir := DirAccess.open(directory)
    if dir == null:
        return result
    dir.list_dir_begin()
    var entry := dir.get_next()
    while not entry.is_empty():
        if dir.current_is_dir():
            if not entry.begins_with("."):
                result.append_array(_collect_glb_files(directory.path_join(entry)))
        elif entry.to_lower().ends_with(".glb"):
            result.append(directory.path_join(entry))
        entry = dir.get_next()
    dir.list_dir_end()
    return result

func _inspect_tree(node: Node) -> Dictionary:
    var result := {"skeleton_count": 0, "animation_count": 0, "animation_names": [], "skeletons": []}
    if node is Skeleton3D:
        result["skeleton_count"] = 1
        result["skeletons"].append({"path": str(node.get_path()), "bone_count": node.get_bone_count(), "first_bones": _first_bones(node)})
    if node is AnimationPlayer:
        var names: PackedStringArray = node.get_animation_list()
        result["animation_count"] = names.size()
        for animation_name in names:
            result["animation_names"].append(String(animation_name))
    for child in node.get_children():
        var child_report := _inspect_tree(child)
        result["skeleton_count"] = int(result["skeleton_count"]) + int(child_report["skeleton_count"])
        result["animation_count"] = int(result["animation_count"]) + int(child_report["animation_count"])
        result["animation_names"].append_array(child_report["animation_names"])
        result["skeletons"].append_array(child_report["skeletons"])
    return result

func _first_bones(skeleton: Skeleton3D) -> Array[String]:
    var result: Array[String] = []
    for i in range(mini(skeleton.get_bone_count(), 16)):
        result.append(String(skeleton.get_bone_name(i)))
    return result
