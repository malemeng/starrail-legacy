"""Render one hull from data/fleet/fleet.json into layered sprite passes.

Run from the repository root with Blender 4.2 or newer:

    blender -b --factory-startup -P tools/blender/render_hull.py -- --hull beacon_ff --out art/hulls

Outputs, at canvas * supersample:

    <id>_base.png   hull with the three-band toon shading, transparent background
    <id>_paint.png  white where the livery may repaint, black on trim parts
    <id>_glow.png   engine nozzles and other emissive parts only
    <id>.json       pivot, mount and engine coordinates in sprite pixels

Then shrink and quantise with tools/blender/postprocess.py.

The hull silhouette comes straight from the fleet's hit polygon, so art and
collision stay in sync by construction. Artists are expected to replace the
flat extrusion with real plating: keep the object name "hull" for the body
(that object is the paintable surface) and add decoration as separate objects
named "trim_*", which the mask pass renders black.
"""

import argparse
import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

ROOT = Path(__file__).resolve().parents[2]

# Light direction for the toon ramp, in world space: upper-left and in front.
LIGHT_DIR = Vector((0.32, -0.42, 0.85)).normalized()


def parse_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    parser = argparse.ArgumentParser()
    parser.add_argument("--hull", action="append", required=True, help="hull id from fleet.json, repeatable")
    parser.add_argument("--out", default=str(ROOT / "art" / "hulls"))
    parser.add_argument("--supersample", type=int, default=4)
    parser.add_argument("--thickness", type=float, default=0.0,
                        help="extrusion depth in world units; 0 uses 10%% of the canvas height")
    return parser.parse_args(argv)


def rgb(hex_text: str) -> tuple:
    """sRGB hex to linear RGB, so Standard view transform round-trips the colour."""
    out = []
    for i in (0, 2, 4):
        channel = int(hex_text[i:i + 2], 16) / 255.0
        out.append(channel / 12.92 if channel <= 0.04045 else pow((channel + 0.055) / 1.055, 2.4))
    return (out[0], out[1], out[2], 1.0)


def shade(hex_text: str, factor: float) -> tuple:
    base = rgb(hex_text)
    return tuple(min(1.0, max(0.0, c * factor)) for c in base[:3]) + (1.0,)


def reset_scene() -> bpy.types.Scene:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    engines = {item.identifier for item in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items}
    for name in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
        if name in engines:
            scene.render.engine = name
            break
    view = scene.view_settings
    view.view_transform = "Standard"
    view.look = "None"
    view.exposure = 0.0
    view.gamma = 1.0
    eevee = getattr(scene, "eevee", None)
    if eevee is not None:
        for attribute in ("taa_render_samples", "taa_samples"):
            if hasattr(eevee, attribute):
                setattr(eevee, attribute, 32)
    return scene


def emission_material(name: str, colour: tuple) -> bpy.types.Material:
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    nodes = material.node_tree.nodes
    nodes.clear()
    output = nodes.new("ShaderNodeOutputMaterial")
    emit = nodes.new("ShaderNodeEmission")
    emit.inputs["Color"].default_value = colour
    emit.inputs["Strength"].default_value = 1.0
    material.node_tree.links.new(emit.outputs[0], output.inputs["Surface"])
    material.diffuse_color = colour
    return material


def toon_material(name: str, paint_hex: str) -> bpy.types.Material:
    """Normal-dot-light into a constant ramp: deterministic across every hull."""
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    nodes = material.node_tree.nodes
    links = material.node_tree.links
    nodes.clear()

    geometry = nodes.new("ShaderNodeNewGeometry")
    light = nodes.new("ShaderNodeCombineXYZ")
    light.inputs[0].default_value = LIGHT_DIR.x
    light.inputs[1].default_value = LIGHT_DIR.y
    light.inputs[2].default_value = LIGHT_DIR.z
    dot = nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    remap = nodes.new("ShaderNodeMath")
    remap.operation = "MULTIPLY_ADD"
    remap.inputs[1].default_value = 0.5
    remap.inputs[2].default_value = 0.5
    ramp = nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.interpolation = "CONSTANT"
    emit = nodes.new("ShaderNodeEmission")
    output = nodes.new("ShaderNodeOutputMaterial")

    # Four constant bands: shadow, body, lit plate, highlight edge.
    bands = [(0.0, 0.60), (0.42, 0.86), (0.62, 1.0), (0.80, 1.22)]
    elements = ramp.color_ramp.elements
    while len(elements) > 1:
        elements.remove(elements[-1])
    elements[0].position = bands[0][0]
    elements[0].color = shade(paint_hex, bands[0][1])
    for position, factor in bands[1:]:
        element = elements.new(position)
        element.color = shade(paint_hex, factor)

    links.new(geometry.outputs["Normal"], dot.inputs[0])
    links.new(light.outputs[0], dot.inputs[1])
    links.new(dot.outputs["Value"], remap.inputs[0])
    links.new(remap.outputs[0], ramp.inputs["Fac"])
    links.new(ramp.outputs["Color"], emit.inputs["Color"])
    links.new(emit.outputs[0], output.inputs["Surface"])
    return material


def cylinder(name: str, centre: Vector, radius: float, depth: float, axis: str = "Z",
             material: bpy.types.Material = None) -> bpy.types.Object:
    mesh = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=8,
                          radius1=radius, radius2=radius, depth=depth)
    if axis == "X":
        bmesh.ops.rotate(bm, verts=bm.verts, cent=(0, 0, 0),
                         matrix=Vector((0, 90, 0)).to_track_quat("X", "Z").to_matrix())
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    obj.location = centre
    bpy.context.scene.collection.objects.link(obj)
    if material is not None:
        obj.data.materials.append(material)
    return obj


def build_hull(bounds: list, thickness: float, material: bpy.types.Material) -> bpy.types.Object:
    bm = bmesh.new()
    vertices = [bm.verts.new((float(x), float(y), 0.0)) for x, y in bounds]
    face = bm.faces.new(vertices)
    extruded = bmesh.ops.extrude_face_region(bm, geom=[face])
    lifted = [element for element in extruded["geom"] if isinstance(element, bmesh.types.BMVert)]
    bmesh.ops.translate(bm, verts=lifted, vec=(0.0, 0.0, thickness))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("hull")
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("hull", mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.data.materials.append(material)
    bevel = obj.modifiers.new("bevel", "BEVEL")
    bevel.width = max(0.05, thickness * 0.18)
    bevel.segments = 1
    bevel.limit_method = "ANGLE"
    return obj


def setup_camera(scene: bpy.types.Scene, canvas: tuple, units_per_pixel: float) -> None:
    camera_data = bpy.data.cameras.new("camera")
    camera_data.type = "ORTHO"
    camera_data.ortho_scale = canvas[0] * units_per_pixel
    camera = bpy.data.objects.new("camera", camera_data)
    camera.location = (0.0, 0.0, max(canvas) * units_per_pixel * 4.0)
    scene.collection.objects.link(camera)
    scene.camera = camera


def configure_render(scene: bpy.types.Scene, canvas: tuple, supersample: int) -> None:
    render = scene.render
    render.resolution_x = int(canvas[0] * supersample)
    render.resolution_y = int(canvas[1] * supersample)
    render.resolution_percentage = 100
    render.film_transparent = True
    render.image_settings.file_format = "PNG"
    render.image_settings.color_mode = "RGBA"
    render.image_settings.color_depth = "8"
    if hasattr(render, "filter_size"):
        render.filter_size = 1.0


def pixel_offset(offset: list, units_per_pixel: float, canvas: tuple) -> list:
    """World-space offset in the fleet's local frame to sprite pixels."""
    return [round(float(offset[0]) / units_per_pixel + canvas[0] / 2.0, 2),
            round(canvas[1] / 2.0 - float(offset[1]) / units_per_pixel, 2)]


def render_pass(scene: bpy.types.Scene, path: Path) -> None:
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)


def render_hull(model: dict, tier: dict, out_dir: Path, supersample: int, thickness: float) -> None:
    canvas = tuple(tier["canvas"])
    units_per_pixel = float(tier["world_units_per_pixel"])
    paint = str(model.get("paint", "bc795f"))
    depth = thickness if thickness > 0.0 else canvas[1] * units_per_pixel * 0.10

    scene = reset_scene()
    setup_camera(scene, canvas, units_per_pixel)
    configure_render(scene, canvas, supersample)

    body_material = toon_material("body_toon", paint)
    hull = build_hull(model["bounds"], depth, body_material)

    pad_material = emission_material("pad_trim", shade(paint, 0.72))
    pads = []
    for mount in model.get("mounts", []):
        offset = mount["offset"]
        radius = max(depth * 0.55, units_per_pixel * 2.0)
        pads.append(cylinder("pad_%s" % mount["id"], Vector((offset[0], offset[1], depth * 1.05)),
                             radius, depth * 0.5, "Z", pad_material))

    glow_material = emission_material("glow", (1.0, 0.86, 0.62, 1.0))
    nozzles = []
    for index, slot in enumerate(model.get("engine_slots", [])):
        nozzles.append(cylinder("nozzle_%d" % index,
                                Vector((slot[0], slot[1], depth * 0.5)),
                                units_per_pixel * 2.0, units_per_pixel * 4.0, "X", glow_material))
    for nozzle in nozzles:
        nozzle.hide_render = True

    # Pass 1: shaded hull.
    render_pass(scene, out_dir / ("%s_base.png" % model["id"]))

    # Pass 2: livery mask. White body, black trim, nothing else.
    white = emission_material("mask_body", (1.0, 1.0, 1.0, 1.0))
    black = emission_material("mask_trim", (0.0, 0.0, 0.0, 1.0))
    hull.data.materials[0] = white
    for pad in pads:
        pad.data.materials[0] = black
    render_pass(scene, out_dir / ("%s_paint.png" % model["id"]))

    # Pass 3: glowing parts only.
    hull.hide_render = True
    for pad in pads:
        pad.hide_render = True
    for nozzle in nozzles:
        nozzle.hide_render = False
    render_pass(scene, out_dir / ("%s_glow.png" % model["id"]))

    manifest = {
        "id": model["id"],
        "canvas": list(canvas),
        "world_units_per_pixel": units_per_pixel,
        "supersample": supersample,
        "pivot": [round(canvas[0] / 2.0, 2), round(canvas[1] / 2.0, 2)],
        "mounts": [{
            "id": mount["id"],
            "pivot": pixel_offset(mount["offset"], units_per_pixel, canvas),
            "facing": float(mount.get("facing", 0.0)),
            "arc": float(mount.get("arc", 0.0)),
            "size": int(mount.get("size", 1)),
            "family": str(mount.get("family", "ballistic")),
        } for mount in model.get("mounts", [])],
        "engines": [pixel_offset(slot, units_per_pixel, canvas)
                    for slot in model.get("engine_slots", [])],
    }
    (out_dir / ("%s.json" % model["id"])).write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf8")
    print("rendered", model["id"], "into", out_dir)


def main() -> None:
    options = parse_args()
    out_dir = Path(options.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    fleet = json.loads((ROOT / "data" / "fleet" / "fleet.json").read_text(encoding="utf8"))
    tiers = json.loads((ROOT / "data" / "fleet" / "size_classes.json").read_text(encoding="utf8"))
    models = {entry["id"]: entry for entry in fleet["models"]}
    for hull_id in options.hull:
        if hull_id not in models:
            raise SystemExit("unknown hull id: %s" % hull_id)
        model = models[hull_id]
        render_hull(model, tiers[int(model["size"])], out_dir, options.supersample, options.thickness)


if __name__ == "__main__":
    main()
