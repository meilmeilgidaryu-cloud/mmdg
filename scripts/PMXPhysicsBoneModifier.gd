extends SkeletonModifier3D
class_name PMXPhysicsBoneModifier

## Transfers PMX mode-2 rigid-body transforms back into the corresponding bones.
## The body-to-bone offset is captured from the initial imported pose.
var skeleton: Skeleton3D
var driven_bodies: Array[RigidBody3D] = []
var target_bone_indices: PackedInt32Array = PackedInt32Array()
var body_to_bone_offsets: Array[Transform3D] = []

func configure(
    target_skeleton: Skeleton3D,
    bodies: Array[RigidBody3D],
    bone_indices: PackedInt32Array,
    offsets: Array[Transform3D]
) -> void:
    skeleton = target_skeleton
    driven_bodies = bodies
    target_bone_indices = bone_indices
    body_to_bone_offsets = offsets

func _process_modification_with_delta(_delta: float) -> void:
    if skeleton == null:
        return
    var count := mini(driven_bodies.size(), mini(target_bone_indices.size(), body_to_bone_offsets.size()))
    var skeleton_inverse := skeleton.global_transform.affine_inverse()
    for index in range(count):
        var body := driven_bodies[index]
        if not is_instance_valid(body):
            continue
        var bone_index := int(target_bone_indices[index])
        var desired_skeleton_pose := skeleton_inverse * body.global_transform * body_to_bone_offsets[index]
        var parent_index := skeleton.get_bone_parent(bone_index)
        var parent_pose := Transform3D.IDENTITY
        if parent_index >= 0:
            parent_pose = skeleton.get_bone_global_pose(parent_index)
        var local_pose := skeleton.get_bone_rest(bone_index).affine_inverse() * parent_pose.affine_inverse() * desired_skeleton_pose
        skeleton.set_bone_pose_position(bone_index, local_pose.origin)
        skeleton.set_bone_pose_rotation(bone_index, local_pose.basis.orthonormalized().get_rotation_quaternion().normalized())
