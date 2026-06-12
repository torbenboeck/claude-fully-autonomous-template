import math
import os
from pathlib import Path

import bpy
from mathutils import Vector


def script_dir():
    try:
        return Path(__file__).resolve().parent
    except NameError:
        return Path(os.getcwd()).resolve()


OUT_DIR = script_dir()
GLB_PATH = OUT_DIR / "viking_lord_codex.glb"
PREVIEW_PATH = OUT_DIR / "viking_lord_codex_preview.png"


def clear_scene():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()
    try:
        bpy.ops.outliner.orphans_purge(
            do_local_ids=True,
            do_linked_ids=True,
            do_recursive=True,
        )
    except TypeError:
        bpy.ops.outliner.orphans_purge()
    except RuntimeError:
        pass


clear_scene()


def make_mat(name, color, metallic=0.0, roughness=0.6, emission=None, strength=0.0):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = color
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        if "Base Color" in bsdf.inputs:
            bsdf.inputs["Base Color"].default_value = color
        if "Metallic" in bsdf.inputs:
            bsdf.inputs["Metallic"].default_value = metallic
        if "Roughness" in bsdf.inputs:
            bsdf.inputs["Roughness"].default_value = roughness
        if emission is not None:
            if "Emission Color" in bsdf.inputs:
                bsdf.inputs["Emission Color"].default_value = emission
            elif "Emission" in bsdf.inputs:
                bsdf.inputs["Emission"].default_value = emission
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = strength
    return mat


MAT_SKIN = make_mat("Skin", (0.86, 0.58, 0.42, 1.0), roughness=0.75)
MAT_ARMOR = make_mat("Dark Steel Armor", (0.08, 0.09, 0.10, 1.0), metallic=0.75, roughness=0.38)
MAT_LEATHER = make_mat("Leather", (0.27, 0.12, 0.055, 1.0), roughness=0.82)
MAT_HORN = make_mat("Horn", (0.86, 0.79, 0.58, 1.0), roughness=0.7)
MAT_WOOD = make_mat("Wood", (0.36, 0.20, 0.08, 1.0), roughness=0.86)
MAT_AXE = make_mat("Metallic Axe Steel", (0.62, 0.66, 0.66, 1.0), metallic=0.9, roughness=0.24)
MAT_TUBE = make_mat("Dark Metallic Tubes", (0.015, 0.018, 0.02, 1.0), metallic=0.85, roughness=0.32)
MAT_GLOW = make_mat(
    "Emissive Cyan Glow",
    (0.0, 0.95, 1.0, 1.0),
    roughness=0.15,
    emission=(0.0, 0.95, 1.0, 1.0),
    strength=4.0,
)
MAT_CLOTH = make_mat("Dark Red Cloth", (0.35, 0.02, 0.025, 1.0), roughness=0.9)
MAT_BONE = make_mat("Bone", (0.92, 0.86, 0.68, 1.0), roughness=0.72)
MAT_BLOOD = make_mat(
    "Emissive Tinted Blood",
    (0.68, 0.0, 0.015, 1.0),
    roughness=0.45,
    emission=(0.75, 0.0, 0.02, 1.0),
    strength=1.15,
)
MAT_BEARD = make_mat("Iron Grey Beard", (0.18, 0.17, 0.15, 1.0), roughness=0.85)


def set_origin_parent(obj, parent):
    obj.parent = parent
    return obj


def assign(obj, mat):
    obj.data.materials.append(mat)
    return obj


def flat(obj):
    if hasattr(obj.data, "polygons"):
        for poly in obj.data.polygons:
            poly.use_smooth = False
    return obj


def cube(name, loc, scale, mat, parent, rot=(0.0, 0.0, 0.0)):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc, rotation=rot)
    obj = bpy.context.object
    obj.name = name
    obj.dimensions = scale
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return set_origin_parent(flat(assign(obj, mat)), parent)


def cyl(name, loc, radius, depth, mat, parent, vertices=8, rot=(0.0, 0.0, 0.0)):
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=vertices,
        radius=radius,
        depth=depth,
        end_fill_type="TRIFAN",
        location=loc,
        rotation=rot,
    )
    obj = bpy.context.object
    obj.name = name
    return set_origin_parent(flat(assign(obj, mat)), parent)


def cone(name, loc, radius1, radius2, depth, mat, parent, vertices=8, rot=(0.0, 0.0, 0.0)):
    bpy.ops.mesh.primitive_cone_add(
        vertices=vertices,
        radius1=radius1,
        radius2=radius2,
        depth=depth,
        location=loc,
        rotation=rot,
    )
    obj = bpy.context.object
    obj.name = name
    return set_origin_parent(flat(assign(obj, mat)), parent)


def sphere(name, loc, scale, mat, parent, segments=8, rings=4, rot=(0.0, 0.0, 0.0)):
    bpy.ops.mesh.primitive_uv_sphere_add(
        segments=segments,
        ring_count=rings,
        radius=1.0,
        location=loc,
        rotation=rot,
    )
    obj = bpy.context.object
    obj.name = name
    obj.scale = scale
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return set_origin_parent(flat(assign(obj, mat)), parent)


def cylinder_between(name, start, end, radius, mat, parent, vertices=8):
    start_v = Vector(start)
    end_v = Vector(end)
    mid = (start_v + end_v) * 0.5
    direction = end_v - start_v
    depth = direction.length
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=vertices,
        radius=radius,
        depth=depth,
        end_fill_type="TRIFAN",
        location=mid,
    )
    obj = bpy.context.object
    obj.name = name
    quat = direction.to_track_quat("Z", "Y")
    obj.rotation_euler = quat.to_euler()
    return set_origin_parent(flat(assign(obj, mat)), parent)


root = bpy.data.objects.new("VikingLord", None)
bpy.context.collection.objects.link(root)

# Body and armor
torso = cube("Torso_DarkSteelBreastplate", (0.0, 0.0, 2.25), (1.15, 0.52, 1.25), MAT_ARMOR, root)
cube("Leather_Belt", (0.0, -0.01, 1.69), (1.25, 0.58, 0.18), MAT_LEATHER, root)
cube("Fur_Shoulder_Mantle", (0.0, 0.0, 2.9), (1.45, 0.62, 0.28), MAT_BONE, root)
cube("Left_Boot", (-0.33, 0.0, 0.23), (0.32, 0.36, 0.46), MAT_LEATHER, root)
cube("Right_Boot", (0.33, 0.0, 0.23), (0.32, 0.36, 0.46), MAT_LEATHER, root)
cyl("Left_Leg", (-0.33, 0.0, 0.86), 0.16, 0.95, MAT_ARMOR, root, vertices=6)
cyl("Right_Leg", (0.33, 0.0, 0.86), 0.16, 0.95, MAT_ARMOR, root, vertices=6)

# Head, beard, helmet, horns
cyl("Neck", (0.0, 0.0, 3.02), 0.16, 0.25, MAT_SKIN, root, vertices=8)
head = sphere("Head", (0.0, 0.0, 3.42), (0.38, 0.34, 0.44), MAT_SKIN, root, segments=10, rings=5)
cone("Beard_Main_Wedge", (0.0, -0.05, 3.02), 0.34, 0.16, 0.75, MAT_BEARD, root, vertices=7)
cone("Beard_Left_Braid", (-0.20, -0.07, 2.88), 0.12, 0.04, 0.55, MAT_BEARD, root, vertices=6, rot=(0.12, 0.0, 0.13))
cone("Beard_Right_Braid", (0.20, -0.07, 2.88), 0.12, 0.04, 0.55, MAT_BEARD, root, vertices=6, rot=(0.12, 0.0, -0.13))
cyl("Helmet_Band", (0.0, 0.0, 3.72), 0.42, 0.28, MAT_ARMOR, root, vertices=10, rot=(math.pi / 2, 0.0, 0.0))
cone("Helmet_Crown", (0.0, 0.0, 3.88), 0.42, 0.12, 0.38, MAT_ARMOR, root, vertices=10)
cone("Left_Horn", (-0.53, 0.0, 3.82), 0.11, 0.035, 0.68, MAT_HORN, root, vertices=8, rot=(0.0, math.radians(-78), 0.0))
cone("Right_Horn", (0.53, 0.0, 3.82), 0.11, 0.035, 0.68, MAT_HORN, root, vertices=8, rot=(0.0, math.radians(78), 0.0))

# Arms
cylinder_between("Left_UpperArm_BannerSide", (-0.68, 0.0, 2.72), (-1.02, 0.0, 2.27), 0.12, MAT_SKIN, root, vertices=7)
cylinder_between("Left_Forearm_BannerGrip", (-1.02, 0.0, 2.27), (-1.17, 0.0, 1.82), 0.115, MAT_SKIN, root, vertices=7)
sphere("Left_Hand_OnBanner", (-1.17, 0.0, 1.82), (0.14, 0.13, 0.13), MAT_SKIN, root, segments=8, rings=4)
cylinder_between("Right_UpperArm_AxeSide", (0.68, 0.0, 2.72), (1.04, 0.0, 2.55), 0.12, MAT_SKIN, root, vertices=7)
cylinder_between("Right_Forearm_AxeGrip", (1.04, 0.0, 2.55), (1.32, 0.0, 2.22), 0.115, MAT_SKIN, root, vertices=7)
sphere("Right_Hand_OnAxe", (1.32, 0.0, 2.22), (0.14, 0.13, 0.13), MAT_SKIN, root, segments=8, rings=4)

# Battle axe
cylinder_between("BattleAxe_WoodenHaft", (1.42, 0.0, 1.28), (1.42, 0.0, 3.24), 0.055, MAT_WOOD, root, vertices=8)
cyl("Axe_Grip_Wrap", (1.42, 0.0, 2.15), 0.07, 0.34, MAT_LEATHER, root, vertices=8)
cube("Axe_Steel_Socket", (1.42, 0.0, 3.16), (0.22, 0.22, 0.24), MAT_AXE, root)
cone("Axe_Left_Blade", (1.18, 0.0, 3.20), 0.34, 0.08, 0.52, MAT_AXE, root, vertices=3, rot=(0.0, math.radians(90), 0.0))
cone("Axe_Right_Blade", (1.66, 0.0, 3.20), 0.34, 0.08, 0.52, MAT_AXE, root, vertices=3, rot=(0.0, math.radians(-90), 0.0))
cone("Axe_Top_Spike", (1.42, 0.0, 3.55), 0.11, 0.015, 0.42, MAT_AXE, root, vertices=6)

# Banner pole, cloth, and primitive emblem.
cylinder_between("Banner_WoodenPole", (-1.34, 0.0, 0.82), (-1.34, 0.0, 3.72), 0.055, MAT_WOOD, root, vertices=8)
cone("Banner_Pole_Spike", (-1.34, 0.0, 3.95), 0.12, 0.02, 0.42, MAT_AXE, root, vertices=6)
cloth = cube("Banner_DarkRed_Cloth", (-1.78, -0.035, 3.03), (0.82, 0.045, 0.94), MAT_CLOTH, root)
cube("Banner_Top_Sleeve", (-1.78, -0.07, 3.53), (0.9, 0.08, 0.08), MAT_LEATHER, root)
sphere("Banner_SeveredHead_Emblem", (-1.78, -0.087, 3.13), (0.20, 0.025, 0.23), MAT_BONE, root, segments=8, rings=4)
cone("Banner_Head_Beard_Emblem", (-1.78, -0.096, 2.86), 0.16, 0.04, 0.24, MAT_BEARD, root, vertices=6, rot=(math.pi, 0.0, 0.0))
cyl("Banner_Left_Eye_Mark", (-1.86, -0.117, 3.18), 0.022, 0.012, MAT_BLOOD, root, vertices=6, rot=(math.pi / 2, 0.0, 0.0))
cyl("Banner_Right_Eye_Mark", (-1.70, -0.117, 3.18), 0.022, 0.012, MAT_BLOOD, root, vertices=6, rot=(math.pi / 2, 0.0, 0.0))
cyl("Blood_Drip_Long_OnBanner", (-1.79, -0.115, 2.57), 0.027, 0.36, MAT_BLOOD, root, vertices=6)
cyl("Blood_Drip_Left_OnBanner", (-1.94, -0.115, 2.66), 0.021, 0.22, MAT_BLOOD, root, vertices=6)
cyl("Blood_Drip_Right_OnBanner", (-1.62, -0.115, 2.64), 0.021, 0.26, MAT_BLOOD, root, vertices=6)
sphere("Blood_Drop_Long", (-1.79, -0.116, 2.37), (0.045, 0.012, 0.045), MAT_BLOOD, root, segments=8, rings=4)
sphere("Blood_Drop_Left", (-1.94, -0.116, 2.52), (0.035, 0.011, 0.035), MAT_BLOOD, root, segments=8, rings=4)
sphere("Blood_Drop_Right", (-1.62, -0.116, 2.48), (0.035, 0.011, 0.035), MAT_BLOOD, root, segments=8, rings=4)

# Bionic tubes and glowing ports protruding from the back.
tube_paths = [
    [(-0.42, 0.28, 2.55), (-0.78, 0.72, 2.85), (-0.62, 1.02, 3.10)],
    [(-0.18, 0.30, 2.70), (-0.34, 0.88, 3.18), (-0.15, 1.18, 3.38)],
    [(0.15, 0.30, 2.72), (0.34, 0.90, 3.22), (0.12, 1.20, 3.55)],
    [(0.42, 0.28, 2.55), (0.80, 0.74, 2.90), (0.63, 1.04, 3.12)],
    [(0.0, 0.31, 2.30), (0.0, 0.96, 2.44), (0.34, 1.22, 2.54)],
]
for i, path in enumerate(tube_paths, 1):
    for j in range(len(path) - 1):
        cylinder_between(f"BionicTube_{i}_Segment_{j + 1}", path[j], path[j + 1], 0.055, MAT_TUBE, root, vertices=8)
    for j, point in enumerate(path[1:], 1):
        sphere(f"BionicTube_{i}_Joint_{j}", point, (0.078, 0.078, 0.078), MAT_TUBE, root, segments=8, rings=4)
    port = path[-1]
    sphere(f"BionicTube_{i}_CyanGlowPort", port, (0.052, 0.052, 0.052), MAT_GLOW, root, segments=8, rings=4)

# Small cyan sockets where tubes leave the back.
for i, x in enumerate([-0.42, -0.18, 0.15, 0.42, 0.0], 1):
    z = [2.55, 2.70, 2.72, 2.55, 2.30][i - 1]
    cyl(f"Back_CyanSocket_{i}", (x, 0.291, z), 0.075, 0.035, MAT_GLOW, root, vertices=8, rot=(math.pi / 2, 0.0, 0.0))

# Ground marker keeps the feet visually anchored at z=0 without becoming a full scene base.
cyl("Small_Shadow_Platform", (0.0, 0.0, 0.015), 1.35, 0.03, make_mat("Charcoal Ground Shadow", (0.03, 0.03, 0.035, 1.0), roughness=0.9), root, vertices=18)

# Camera, lighting, and world.
bpy.ops.object.camera_add(location=(3.8, -5.6, 3.4), rotation=(math.radians(63), 0.0, math.radians(37)))
camera = bpy.context.object
camera.name = "Camera"
camera.data.lens = 42
bpy.context.scene.camera = camera
track = camera.constraints.new(type="TRACK_TO")
track.target = torso
track.track_axis = "TRACK_NEGATIVE_Z"
track.up_axis = "UP_Y"

bpy.ops.object.light_add(type="AREA", location=(-3.2, -4.0, 6.2))
key_light = bpy.context.object
key_light.name = "Key_Area_Light"
key_light.data.energy = 520
key_light.data.size = 4.0

bpy.ops.object.light_add(type="SUN", location=(3.0, 4.0, 5.0), rotation=(math.radians(35), 0.0, math.radians(140)))
fill_sun = bpy.context.object
fill_sun.name = "Fill_Sun"
fill_sun.data.energy = 1.1

world = bpy.context.scene.world or bpy.data.worlds.new("World")
bpy.context.scene.world = world
world.color = (0.015, 0.016, 0.022)

# Export the binary glTF before attempting any preview render.
bpy.ops.export_scene.gltf(
    filepath=str(GLB_PATH),
    export_format="GLB",
    use_selection=False,
    export_apply=True,
)

try:
    bpy.context.scene.render.engine = "BLENDER_EEVEE_NEXT"
except TypeError:
    bpy.context.scene.render.engine = "BLENDER_EEVEE"
except Exception:
    pass

try:
    bpy.context.scene.render.resolution_x = 1400
    bpy.context.scene.render.resolution_y = 1400
    bpy.context.scene.eevee.taa_render_samples = 64
except Exception:
    pass

try:
    bpy.context.scene.render.filepath = str(PREVIEW_PATH)
    bpy.ops.render.render(write_still=True)
except Exception as exc:
    print(f"Preview render failed after GLB export: {exc}")

print(f"Wrote GLB: {GLB_PATH}")
print(f"Preview target: {PREVIEW_PATH}")
