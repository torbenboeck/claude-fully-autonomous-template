#!/usr/bin/env python
# viking_lord.py — procedural 3D asset built from a text prompt by an LLM-written Blender
# script. This is the "blender-script provider" approach from docs/asset-pipeline.md:
# the model writes geometry-building code, Blender runs it headless, you get a .glb.
#
# Prompt this realises:
#   "A fiercely brave viking lord, who's wielding a battle axe. He has bionic tubes
#    sticking out of him and he is carrying a banner depicting a dripping head."
#
# Run headless (Blender must be installed / on PATH):
#   blender --background --python viking_lord.py
# Outputs next to this file: viking_lord.glb  +  viking_lord_preview.png
#
# Note: code-built geometry is intentionally blocky/low-poly — great for hard-surface and
# props, stylised for organic forms. Version-guarded for Blender 3.x / 4.x.

import bpy, math, os

OUT_DIR = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.getcwd()
GLB_PATH = os.path.join(OUT_DIR, "viking_lord.glb")
PNG_PATH = os.path.join(OUT_DIR, "viking_lord_preview.png")


# ── scene reset ──────────────────────────────────────────────────────────────
def reset_scene():
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    # Purge only orphan meshes. Do NOT purge materials here — this runs before we create
    # ours, and purging 0-user datablocks would delete freshly-made materials (Blender 5.x
    # raises "Material has been removed" when you then try to use them).
    for block in list(bpy.data.meshes):
        if block.users == 0:
            bpy.data.meshes.remove(block)


# ── materials ────────────────────────────────────────────────────────────────
def mat(name, color, metallic=0.0, roughness=0.6, emission=None, e_strength=0.0):
    m = bpy.data.materials.new(name)
    if not m.node_tree:                      # 5.x always has a node_tree; 4.x may need this
        try:
            m.use_nodes = True               # deprecated in 5.x — only call when needed
        except Exception:
            pass
    b = m.node_tree.nodes.get("Principled BSDF") if m.node_tree else None
    if b:
        b.inputs["Base Color"].default_value = (*color, 1.0)
        if "Metallic" in b.inputs:
            b.inputs["Metallic"].default_value = metallic
        if "Roughness" in b.inputs:
            b.inputs["Roughness"].default_value = roughness
        if emission:
            ec = b.inputs.get("Emission Color") or b.inputs.get("Emission")  # renamed in 4.x
            if ec:
                ec.default_value = (*emission, 1.0)
            es = b.inputs.get("Emission Strength")
            if es:
                es.default_value = e_strength
    m.diffuse_color = (*color, 1.0)  # Workbench/viewport fallback
    return m


# Clear the default cube/camera/light BEFORE creating materials, so the orphan purge in
# reset_scene() can never touch the materials we are about to make.
reset_scene()

SKIN   = mat("Skin",   (0.80, 0.58, 0.46), roughness=0.7)
ARMOR  = mat("Armor",  (0.22, 0.24, 0.28), metallic=0.9, roughness=0.45)
LEATHER= mat("Leather",(0.28, 0.17, 0.10), roughness=0.8)
HORN   = mat("Horn",   (0.90, 0.88, 0.80), roughness=0.5)
BEARD  = mat("Beard",  (0.42, 0.27, 0.13), roughness=0.85)
STEEL  = mat("Steel",  (0.72, 0.74, 0.78), metallic=1.0, roughness=0.22)
WOOD   = mat("Wood",   (0.33, 0.20, 0.11), roughness=0.85)
TUBE   = mat("Tube",   (0.13, 0.14, 0.16), metallic=0.85, roughness=0.3)
GLOW   = mat("Glow",   (0.00, 0.75, 1.00), emission=(0.0, 0.75, 1.0), e_strength=4.0)
CLOTH  = mat("Cloth",  (0.52, 0.06, 0.06), roughness=0.9)
SKULL  = mat("Skull",  (0.86, 0.82, 0.72), roughness=0.6)
BLOOD  = mat("Blood",  (0.55, 0.00, 0.00), roughness=0.3, emission=(0.4, 0.0, 0.0), e_strength=0.6)
DARK   = mat("Dark",   (0.03, 0.03, 0.03), roughness=0.5)


# ── primitive helpers ────────────────────────────────────────────────────────
def _finish(o, material, parent):
    if material:
        o.data.materials.append(material)
    if parent:
        o.parent = parent
    return o

def box(name, loc, scale, material=None, rot=(0, 0, 0), parent=None):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=loc)
    o = bpy.context.active_object
    o.name, o.scale, o.rotation_euler = name, scale, rot
    return _finish(o, material, parent)

def cyl(name, loc, radius, depth, material=None, rot=(0, 0, 0), parent=None, verts=24):
    bpy.ops.mesh.primitive_cylinder_add(radius=radius, depth=depth, location=loc, vertices=verts)
    o = bpy.context.active_object
    o.name, o.rotation_euler = name, rot
    return _finish(o, material, parent)

def cone(name, loc, r1, r2, depth, material=None, rot=(0, 0, 0), parent=None, verts=20):
    bpy.ops.mesh.primitive_cone_add(radius1=r1, radius2=r2, depth=depth, location=loc, vertices=verts)
    o = bpy.context.active_object
    o.name, o.rotation_euler = name, rot
    return _finish(o, material, parent)

def sphere(name, loc, radius, material=None, scale=(1, 1, 1), parent=None):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=radius, location=loc, segments=24, ring_count=12)
    o = bpy.context.active_object
    o.name, o.scale = name, scale
    return _finish(o, material, parent)


# ── build ────────────────────────────────────────────────────────────────────
bpy.ops.object.empty_add(type="PLAIN_AXES", location=(0, 0, 0))
ROOT = bpy.context.active_object
ROOT.name = "VikingLord"
D = math.radians

# Legs + boots
box("Leg.L", (-0.22, 0, 0.55), (0.30, 0.32, 1.05), LEATHER, parent=ROOT)
box("Leg.R", ( 0.22, 0, 0.55), (0.30, 0.32, 1.05), LEATHER, parent=ROOT)
box("Boot.L", (-0.22, 0.08, 0.08), (0.32, 0.5, 0.18), DARK, parent=ROOT)
box("Boot.R", ( 0.22, 0.08, 0.08), (0.32, 0.5, 0.18), DARK, parent=ROOT)

# Torso + belt + chest trim
box("Torso", (0, 0, 1.55), (0.82, 0.46, 1.05), ARMOR, parent=ROOT)
box("Belt",  (0, 0, 1.08), (0.88, 0.52, 0.14), LEATHER, parent=ROOT)
sphere("Pauldron.L", (-0.52, 0, 2.02), 0.23, ARMOR, parent=ROOT)
sphere("Pauldron.R", ( 0.52, 0, 2.02), 0.23, ARMOR, parent=ROOT)

# Arms
cyl("Arm.R", (0.56, 0.14, 1.52), 0.13, 0.98, SKIN, rot=(D(22), 0, D(-8)), parent=ROOT)
sphere("Hand.R", (0.64, 0.30, 1.12), 0.13, SKIN, parent=ROOT)
cyl("Arm.L", (-0.58, 0.02, 1.52), 0.13, 0.98, SKIN, rot=(0, 0, D(9)), parent=ROOT)
sphere("Hand.L", (-0.66, 0.04, 1.10), 0.13, SKIN, parent=ROOT)

# Head, beard, helmet, horns — fierce
sphere("Head", (0, 0.06, 2.42), 0.27, SKIN, parent=ROOT)
box("Beard", (0, 0.22, 2.16), (0.32, 0.14, 0.34), BEARD, parent=ROOT)
sphere("Helmet", (0, 0.02, 2.54), 0.30, ARMOR, scale=(1, 1, 0.82), parent=ROOT)
box("NoseGuard", (0, 0.30, 2.40), (0.06, 0.10, 0.26), ARMOR, parent=ROOT)
cone("Horn.L", (-0.30, 0.0, 2.72), 0.075, 0.0, 0.55, HORN, rot=(0, D(-38), 0), parent=ROOT)
cone("Horn.R", ( 0.30, 0.0, 2.72), 0.075, 0.0, 0.55, HORN, rot=(0, D(38), 0), parent=ROOT)

# Battle axe in the right hand
cyl("Axe.Haft", (0.78, 0.30, 1.55), 0.045, 1.9, WOOD, rot=(D(10), 0, D(-6)), parent=ROOT)
box("Axe.Blade", (0.86, 0.52, 2.18), (0.07, 0.55, 0.42), STEEL, rot=(D(10), 0, D(-6)), parent=ROOT)
box("Axe.Poll",  (0.86, 0.10, 2.14), (0.10, 0.20, 0.24), STEEL, rot=(D(10), 0, D(-6)), parent=ROOT)
cone("Axe.Spike", (0.92, 0.30, 2.55), 0.05, 0.0, 0.30, STEEL, rot=(D(10), 0, D(-6)), parent=ROOT)

# Bionic tubes sticking out of his back + glowing ports
cyl("Tube.1", (-0.20, -0.48, 2.02), 0.05, 0.62, TUBE, rot=(D(38), 0, D(6)), parent=ROOT)
cyl("Tube.2", ( 0.22, -0.50, 1.92), 0.05, 0.72, TUBE, rot=(D(46), 0, D(-10)), parent=ROOT)
cyl("Tube.3", ( 0.00, -0.40, 2.28), 0.04, 0.44, TUBE, rot=(D(22), 0, 0), parent=ROOT)
sphere("Port.1", (-0.26, -0.30, 1.78), 0.07, GLOW, parent=ROOT)
sphere("Port.2", ( 0.30, -0.30, 1.72), 0.07, GLOW, parent=ROOT)
sphere("Port.3", (-0.05, -0.42, 2.45), 0.05, GLOW, parent=ROOT)
sphere("Port.Chest", (0.18, 0.46, 1.70), 0.06, GLOW, parent=ROOT)

# Banner in the left hand — depicting a dripping severed head
cyl("Banner.Pole", (-0.72, 0.0, 1.60), 0.045, 3.2, WOOD, parent=ROOT)
sphere("Banner.Finial", (-0.72, 0.0, 3.22), 0.08, STEEL, parent=ROOT)
cyl("Banner.Bar", (-1.05, 0.0, 3.05), 0.03, 0.78, WOOD, rot=(0, D(90), 0), parent=ROOT)
box("Banner.Cloth", (-1.10, 0.0, 2.55), (0.72, 0.03, 1.05), CLOTH, parent=ROOT)
# the dripping head motif on the cloth
sphere("Motif.Head", (-1.12, -0.04, 2.78), 0.17, SKULL, parent=ROOT)
sphere("Motif.Eye.L", (-1.05, -0.18, 2.82), 0.03, DARK, parent=ROOT)
sphere("Motif.Eye.R", (-1.19, -0.18, 2.82), 0.03, DARK, parent=ROOT)
box("Motif.Mouth", (-1.12, -0.17, 2.70), (0.10, 0.02, 0.03), DARK, parent=ROOT)
for i, dx in enumerate((-0.12, 0.0, 0.12)):
    cone(f"Drip.{i}", (-1.12 + dx, -0.05, 2.52 - (i % 2) * 0.06), 0.045, 0.0, 0.26, BLOOD,
         rot=(D(180), 0, 0), parent=ROOT)
box("Blood.Pool", (-1.12, -0.04, 2.32), (0.34, 0.02, 0.06), BLOOD, parent=ROOT)


# ── camera, lights, world ────────────────────────────────────────────────────
scene = bpy.context.scene

bpy.ops.object.empty_add(location=(-0.1, 0.0, 1.7))
target = bpy.context.active_object

bpy.ops.object.camera_add(location=(5.2, -5.6, 2.6))
cam = bpy.context.active_object
scene.camera = cam
trk = cam.constraints.new("TRACK_TO")
trk.target = target

bpy.ops.object.light_add(type="AREA", location=(3.5, -4.0, 5.5))
key = bpy.context.active_object
key.data.energy = 2200
key.data.size = 7.0
bpy.ops.object.light_add(type="SUN", location=(-4, 3, 6))
bpy.context.active_object.data.energy = 1.6

world = scene.world or bpy.data.worlds.new("World")
scene.world = world
world.use_nodes = True
bg = world.node_tree.nodes.get("Background")
if bg:
    bg.inputs[0].default_value = (0.045, 0.055, 0.075, 1.0)
    bg.inputs[1].default_value = 1.0


# ── export the deliverable first, then attempt a preview render ───────────────
bpy.ops.export_scene.gltf(filepath=GLB_PATH, export_format="GLB")
print("Exported GLB ->", GLB_PATH)

for engine in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):  # name changed in Blender 4.2
    try:
        scene.render.engine = engine
        break
    except Exception:
        continue
scene.render.resolution_x = 900
scene.render.resolution_y = 1150
scene.render.filepath = PNG_PATH
try:
    bpy.ops.render.render(write_still=True)
    print("Preview PNG ->", PNG_PATH)
except Exception as e:
    print("Preview render skipped (GLB is still valid):", e)
