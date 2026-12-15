extends Node
class_name PMXProceduralAnimator

## Full-body procedural fallback plus VMD bone-track playback.
## VMD binary is converted to UTF-8 JSON by tools/vmd_to_json.py at build time.
var skeleton: Skeleton3D
var motion_speed: float = 0.0
var is_airborne: bool = false
var is_running: bool = false
var _clock := 0.0
var _bones: Array[Dictionary] = []
var _vmd_tracks: Array[Dictionary] = []
var _vmd_morph_tracks: Array[Dictionary] = []
var _morph_targets_by_name: Dictionary = {}
var _vmd_duration := 0.0
var _vmd_time := 0.0
var _vmd_loop := true
var _vmd_playing := false

func configure(target: Skeleton3D, sidecar_path: String, vmd_json_path: String = "", mesh_instances: Array[MeshInstance3D] = []) -> void:
    skeleton = target
    if skeleton == null:
        return
    _bones.clear()
    var sidecar: Dictionary = {}
    if FileAccess.file_exists(sidecar_path):
        var sidecar_file := FileAccess.open(sidecar_path, FileAccess.READ)
        if sidecar_file != null:
            var parsed: Variant = JSON.parse_string(sidecar_file.get_as_text())
            if parsed is Dictionary:
                sidecar = parsed
    var source_names: Dictionary = {}
    for source_bone in sidecar.get("bones", []):
        var jp := String(source_bone.get("name", ""))
        var en := String(source_bone.get("name_en", ""))
        if not jp.is_empty():
            source_names[jp] = true
        if not en.is_empty():
            source_names[en] = true
    for index in range(skeleton.get_bone_count()):
        var bone_name := skeleton.get_bone_name(index)
        var lower := bone_name.to_lower()
        var kind := _classify_bone(bone_name, lower)
        if kind.is_empty():
            continue
        var side := _bone_side(bone_name, lower)
        _bones.append({
            "index": index,
            "name": bone_name,
            "kind": kind,
            "side": side,
            "base_rotation": skeleton.get_bone_pose_rotation(index),
            "base_position": skeleton.get_bone_pose_position(index)
        })
    _morph_targets_by_name.clear()
    for mesh_instance in mesh_instances:
        if mesh_instance == null or mesh_instance.mesh == null:
            continue
        for blend_index in range(mesh_instance.mesh.get_blend_shape_count()):
            var blend_name: String = String(mesh_instance.mesh.get_blend_shape_name(blend_index))
            if not _morph_targets_by_name.has(blend_name):
                _morph_targets_by_name[blend_name] = []
            _morph_targets_by_name[blend_name].append({"mesh": mesh_instance, "index": blend_index})
    print("FULL BODY ANIMATOR: mapped %d body bones, %d blend shapes (PMX names=%d)" % [_bones.size(), _morph_targets_by_name.size(), source_names.size()])
    if not vmd_json_path.is_empty():
        load_vmd_json(vmd_json_path)

func _classify_bone(name: String, lower: String) -> String:
    if lower.contains("センター") or lower.contains("center") or lower.contains("pelvis") or name.contains("腰"):
        return "pelvis"
    if lower.contains("上半身") or lower.contains("上半身2") or lower.contains("spine") or lower.contains("胸"):
        return "torso"
    if lower.contains("下半身") or lower.contains("lowerbody"):
        return "hips"
    if lower.contains("首") or lower.contains("neck"):
        return "neck"
    if lower.contains("頭") or lower.contains("head"):
        return "head"
    if lower.contains("肩") or lower.contains("shoulder"):
        return "shoulder"
    if lower.contains("ひじ") or lower.contains("肘") or lower.contains("elbow"):
        return "elbow"
    if lower.contains("腕") or lower.contains("arm"):
        return "arm"
    if lower.contains("手首") or lower.contains("wrist"):
        return "wrist"
    if lower.contains("ひざ") or lower.contains("膝") or lower.contains("knee"):
        return "knee"
    if lower.contains("つま先") or lower.contains("toe"):
        return "toe"
    if lower.contains("足") or lower.contains("leg") or lower.contains("thigh") or lower.contains("ankle"):
        return "leg"
    return ""

func _bone_side(name: String, lower: String) -> float:
    if lower.contains("left") or name.contains("左"):
        return -1.0
    if lower.contains("right") or name.contains("右"):
        return 1.0
    return 0.0

func _process(delta: float) -> void:
    advance_motion(delta)

func advance_motion(delta: float) -> void:
    if skeleton == null or not is_instance_valid(skeleton):
        return
    _clock += delta
    if _vmd_playing and not _vmd_tracks.is_empty():
        _vmd_time += delta * 30.0
        if _vmd_loop and _vmd_duration > 0.0:
            _vmd_time = fposmod(_vmd_time, _vmd_duration)
        elif _vmd_time >= _vmd_duration:
            _vmd_time = _vmd_duration
            _vmd_playing = false
        _apply_vmd_pose()
        return
    _apply_procedural_pose()

func _apply_procedural_pose() -> void:
    var speed_ratio := clampf(motion_speed / 6.2, 0.0, 1.0)
    var moving := speed_ratio > 0.035
    var frequency := 8.8 if is_running else 6.2
    var phase := _clock * frequency
    var gait := sin(phase)
    var opposite := sin(phase + PI)
    var stride := speed_ratio * (0.62 if is_running else 0.43)
    var breath := sin(_clock * 1.7) * 0.025
    for entry in _bones:
        var index: int = entry["index"]
        var side: float = entry["side"]
        var kind: String = entry["kind"]
        var angle := 0.0
        var position_offset := Vector3.ZERO
        match kind:
            "pelvis":
                angle = sin(phase * 2.0) * stride * 0.08 if moving else sin(_clock * 0.8) * 0.012
                position_offset.y = absf(gait) * stride * 0.035 if moving else breath * 0.35
            "hips":
                angle = gait * stride * 0.12 if moving else sin(_clock * 0.8) * 0.008
            "torso":
                angle = -gait * stride * 0.10 if moving else breath
                position_offset.y = breath
            "neck":
                angle = -gait * stride * 0.035 if moving else sin(_clock * 0.65) * 0.012
            "head":
                angle = sin(_clock * 0.9 + 0.4) * 0.018 + (-gait * stride * 0.025 if moving else 0.0)
            "shoulder":
                angle = -0.08 - stride * 0.08 if moving else -0.035
            "arm":
                angle = -gait * stride * side * 0.88 if moving else sin(_clock * 1.15 + side) * 0.035
                if is_airborne:
                    angle = -0.48 * side
            "elbow":
                angle = 0.12 + maxf(0.0, gait * stride) * 0.30
                if is_airborne:
                    angle = 0.72
            "wrist":
                angle = sin(phase + side) * stride * 0.12 if moving else 0.025
            "leg":
                angle = gait * stride * side
                if is_airborne:
                    angle = 0.28 * side
            "knee":
                angle = maxf(0.0, -gait * stride) * 0.95
                if is_airborne:
                    angle = 0.52
            "toe":
                angle = maxf(0.0, gait * stride) * 0.18
        var base_rotation: Quaternion = entry["base_rotation"]
        var base_position: Vector3 = entry["base_position"]
        skeleton.set_bone_pose_position(index, base_position + position_offset)
        skeleton.set_bone_pose_rotation(index, (base_rotation * Quaternion(Vector3.RIGHT, angle)).normalized())

func load_vmd_json(path: String) -> bool:
    if not FileAccess.file_exists(path):
        push_warning("VMD motion not found at %s; full-body procedural animation remains active." % path)
        return false
    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        push_error("Cannot open VMD JSON: " + path)
        return false
    var parsed: Variant = JSON.parse_string(file.get_as_text())
    if not (parsed is Dictionary) or parsed.get("format", "") != "mmdg-vmd-motion-v1":
        push_error("Unsupported VMD JSON format: " + path)
        return false
    var name_to_index: Dictionary = {}
    var base_poses: Dictionary = {}
    for bone_index in range(skeleton.get_bone_count()):
        var bone_name := skeleton.get_bone_name(bone_index)
        name_to_index[bone_name] = bone_index
        base_poses[bone_index] = {
            "rotation": skeleton.get_bone_pose_rotation(bone_index),
            "position": skeleton.get_bone_pose_position(bone_index)
        }
    _vmd_tracks.clear()
    _vmd_morph_tracks.clear()
    for track in parsed.get("bone_tracks", []):
        var target_index := int(name_to_index.get(String(track.get("name", "")), -1))
        if target_index < 0:
            continue
        var keys: Array = track.get("keys", [])
        if keys.is_empty():
            continue
        _vmd_tracks.append({"bone_index": target_index, "keys": keys, "base_pose": base_poses[target_index]})
    for morph_track in parsed.get("morph_tracks", []):
        var morph_name := String(morph_track.get("name", ""))
        var targets: Array = _morph_targets_by_name.get(morph_name, [])
        var morph_keys: Array = morph_track.get("keys", [])
        if not targets.is_empty() and not morph_keys.is_empty():
            _vmd_morph_tracks.append({"targets": targets, "keys": morph_keys})
    _vmd_duration = float(parsed.get("duration_frames", 0))
    _vmd_time = 0.0
    _vmd_playing = not _vmd_tracks.is_empty() or not _vmd_morph_tracks.is_empty()
    _vmd_loop = bool(parsed.get("loop", true))
    print("VMD LOADED: bone_tracks=%d morph_tracks=%d duration=%.1f frames" % [_vmd_tracks.size(), _vmd_morph_tracks.size(), _vmd_duration])
    return _vmd_playing

func play_vmd(loop: bool = true) -> void:
    if _vmd_tracks.is_empty() and _vmd_morph_tracks.is_empty():
        return
    _vmd_loop = loop
    _vmd_time = 0.0
    _vmd_playing = true

func stop_vmd() -> void:
    _vmd_playing = false

func _apply_vmd_pose() -> void:
    for entry in _bones:
        var bone_index: int = entry["index"]
        var base_position: Vector3 = entry["base_position"]
        var base_rotation: Quaternion = entry["base_rotation"]
        skeleton.set_bone_pose_position(bone_index, base_position)
        skeleton.set_bone_pose_rotation(bone_index, base_rotation)
    for targets in _morph_targets_by_name.values():
        for target in targets:
            var mesh_instance: MeshInstance3D = target["mesh"]
            if is_instance_valid(mesh_instance):
                mesh_instance.set_blend_shape_value(int(target["index"]), 0.0)
    for track in _vmd_tracks:
        var keys: Array = track["keys"]
        var sample := _sample_track(keys, _vmd_time)
        var index: int = track["bone_index"]
        var base_pose: Dictionary = track["base_pose"]
        var base_rotation: Quaternion = base_pose["rotation"]
        var base_position: Vector3 = base_pose["position"]
        var translation: Array = sample.get("translation", [0.0, 0.0, 0.0])
        var rotation: Array = sample.get("rotation_xyzw", [0.0, 0.0, 0.0, 1.0])
        var offset := Vector3(float(translation[0]), float(translation[1]), float(translation[2]))
        var q := Quaternion(float(rotation[0]), float(rotation[1]), float(rotation[2]), float(rotation[3])).normalized()
        skeleton.set_bone_pose_position(index, base_position + offset)
        skeleton.set_bone_pose_rotation(index, (base_rotation * q).normalized())
    for morph_track in _vmd_morph_tracks:
        var weight := _sample_morph_track(morph_track["keys"], _vmd_time)
        for target in morph_track["targets"]:
            var mesh_instance: MeshInstance3D = target["mesh"]
            if is_instance_valid(mesh_instance):
                mesh_instance.set_blend_shape_value(int(target["index"]), weight)

func _sample_morph_track(keys: Array, frame: float) -> float:
    if frame <= float(keys[0].get("frame", 0)):
        return float(keys[0].get("weight", 0.0))
    for i in range(keys.size() - 1):
        var a: Dictionary = keys[i]
        var b: Dictionary = keys[i + 1]
        var start := float(a.get("frame", 0))
        var finish := float(b.get("frame", 0))
        if frame <= finish:
            var t := clampf((frame - start) / maxf(0.0001, finish - start), 0.0, 1.0)
            return lerpf(float(a.get("weight", 0.0)), float(b.get("weight", 0.0)), t)
    return float(keys[keys.size() - 1].get("weight", 0.0))

func _sample_track(keys: Array, frame: float) -> Dictionary:
    if frame <= float(keys[0].get("frame", 0)):
        return keys[0]
    for i in range(keys.size() - 1):
        var a: Dictionary = keys[i]
        var b: Dictionary = keys[i + 1]
        var start := float(a.get("frame", 0))
        var finish := float(b.get("frame", 0))
        if frame <= finish:
            var t := clampf((frame - start) / maxf(0.0001, finish - start), 0.0, 1.0)
            var curves: Array = a.get("interpolation", [])
            var tx := _bezier(t, curves[0]) if curves.size() > 0 else t
            var ty := _bezier(t, curves[1]) if curves.size() > 1 else t
            var tz := _bezier(t, curves[2]) if curves.size() > 2 else t
            var tr := _bezier(t, curves[3]) if curves.size() > 3 else t
            var pa: Array = a.get("translation", [0.0, 0.0, 0.0])
            var pb: Array = b.get("translation", [0.0, 0.0, 0.0])
            var qa: Array = a.get("rotation_xyzw", [0.0, 0.0, 0.0, 1.0])
            var qb: Array = b.get("rotation_xyzw", [0.0, 0.0, 0.0, 1.0])
            var p := [
                lerpf(float(pa[0]), float(pb[0]), tx),
                lerpf(float(pa[1]), float(pb[1]), ty),
                lerpf(float(pa[2]), float(pb[2]), tz)
            ]
            var q0 := Quaternion(float(qa[0]), float(qa[1]), float(qa[2]), float(qa[3]))
            var q1 := Quaternion(float(qb[0]), float(qb[1]), float(qb[2]), float(qb[3]))
            var q := q0.slerp(q1, tr).normalized()
            return {"translation": p, "rotation_xyzw": [q.x, q.y, q.z, q.w]}
    return keys[keys.size() - 1]

func _bezier(t: float, curve: Array) -> float:
    if curve.size() != 4:
        return t
    var x1 := clampf(float(curve[0]), 0.0, 1.0)
    var y1 := clampf(float(curve[1]), 0.0, 1.0)
    var x2 := clampf(float(curve[2]), 0.0, 1.0)
    var y2 := clampf(float(curve[3]), 0.0, 1.0)
    var low := 0.0
    var high := 1.0
    var u := t
    for _i in range(8):
        var x := 3.0 * (1.0-u)*(1.0-u)*u*x1 + 3.0*(1.0-u)*u*u*x2 + u*u*u
        if x < t:
            low = u
        else:
            high = u
        u = (low + high) * 0.5
    return clampf(3.0*(1.0-u)*(1.0-u)*u*y1 + 3.0*(1.0-u)*u*u*y2 + u*u*u, 0.0, 1.0)

func get_mapped_bone_count() -> int:
    return _bones.size()

func get_vmd_track_count() -> int:
    return _vmd_tracks.size()

func get_vmd_morph_track_count() -> int:
    return _vmd_morph_tracks.size()
