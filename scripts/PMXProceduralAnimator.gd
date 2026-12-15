extends SkeletonModifier3D
class_name PMXProceduralAnimator

## Runtime fallback locomotion for PMX models that do not include VMD motion.
## This is a procedural preview rig, not a replacement for authored MMD motion.
var skeleton: Skeleton3D
var motion_speed: float = 0.0
var is_airborne: bool = false
var is_running: bool = false
var _clock: float = 0.0
var _bones: Array[Dictionary] = []

func configure(target: Skeleton3D, sidecar_path: String) -> void:
    skeleton = target
    active = true
    if skeleton == null:
        return
    var source_names: Dictionary = {}
    if FileAccess.file_exists(sidecar_path):
        var file := FileAccess.open(sidecar_path, FileAccess.READ)
        if file != null:
            var parsed: Variant = JSON.parse_string(file.get_as_text())
            if typeof(parsed) == TYPE_DICTIONARY:
                for bone in parsed.get("bones", []):
                    source_names[String(bone.get("name", ""))] = true
                    source_names[String(bone.get("name_en", ""))] = true

    for index in range(skeleton.get_bone_count()):
        var bone_name := skeleton.get_bone_name(index)
        var lower := bone_name.to_lower()
        var side := 0.0
        if lower.contains("left") or bone_name.contains("左"):
            side = -1.0
        elif lower.contains("right") or bone_name.contains("右"):
            side = 1.0
        if is_zero_approx(side):
            continue
        var kind := ""
        if lower.contains("knee") or bone_name.contains("ひざ") or bone_name.contains("膝"):
            kind = "knee"
        elif lower.contains("leg") or lower.contains("thigh") or bone_name.contains("足"):
            kind = "leg"
        elif lower.contains("elbow") or bone_name.contains("ひじ") or bone_name.contains("肘"):
            kind = "elbow"
        elif lower.contains("arm") or bone_name.contains("腕"):
            kind = "arm"
        if not kind.is_empty():
            _bones.append({
                "index": index,
                "side": side,
                "kind": kind,
                "base": skeleton.get_bone_pose_rotation(index)
            })
    print("PROCEDURAL LOCOMOTION: mapped %d limb bones (sidecar names=%d)" % [_bones.size(), source_names.size()])

func _process_modification_with_delta(delta: float) -> void:
    if skeleton == null or not is_instance_valid(skeleton):
        return
    _clock += delta
    var speed_ratio := clampf(motion_speed / 6.2, 0.0, 1.0)
    var amplitude := lerpf(0.0, 0.62 if is_running else 0.42, speed_ratio)
    var frequency := 8.8 if is_running else 6.2
    for entry in _bones:
        var index: int = int(entry["index"])
        var side: float = float(entry["side"])
        var kind: String = String(entry["kind"])
        var angle := 0.0
        match kind:
            "leg":
                angle = sin(_clock * frequency) * amplitude * side
            "knee":
                angle = maxf(0.0, -sin(_clock * frequency) * amplitude) * 0.9
            "arm":
                angle = -sin(_clock * frequency) * amplitude * side * 0.72
            "elbow":
                angle = 0.08 + maxf(0.0, sin(_clock * frequency) * amplitude) * 0.22
        if is_airborne and (kind == "leg" or kind == "knee"):
            angle = 0.16 * side if kind == "leg" else 0.35
        var base: Quaternion = entry["base"]
        skeleton.set_bone_pose_rotation(index, base * Quaternion(Vector3.RIGHT, angle))

func get_mapped_bone_count() -> int:
    return _bones.size()
