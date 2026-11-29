"""Generate original Staunton-style chess pieces as GLB files (geometry only).

Run headless:
  /Applications/Blender.app/Contents/MacOS/Blender -b -P tool/blender/make_pieces.py -- \
      --out assets/models/pieces [--preview /path/preview.png]

Pieces stand on z=0 (Blender) with the base centred on the origin; glTF export
converts to Y-up so the pieces match the Flutter board (1 unit = 1 square).
The knight faces +X. Every piece is exported as a single mesh with smooth
normals and a UVMap; materials are applied by the app (wood).

Everything here is procedural and original: no third-party model is used.
"""

import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

SEG = 72  # radial segments of turned parts
PIECE_SCALE = 1.1  # pieces fill ~80% of a square like the reference photo


# ---------------------------------------------------------------- helpers
def argv_after_dashes():
    return sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []


def chaikin(points, iterations=2):
    """Corner-cutting smoothing for an open polyline; keeps both end points."""
    pts = list(points)
    for _ in range(iterations):
        out = [pts[0]]
        for a, b in zip(pts, pts[1:]):
            out.append((a[0] * 0.75 + b[0] * 0.25, a[1] * 0.75 + b[1] * 0.25))
            out.append((a[0] * 0.25 + b[0] * 0.75, a[1] * 0.25 + b[1] * 0.75))
        out.append(pts[-1])
        pts = out
    return pts


def arc(cx, cz, radius, a0, a1, n=14):
    return [
        (
            cx + radius * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
            cz + radius * math.sin(math.radians(a0 + (a1 - a0) * i / n)),
        )
        for i in range(n + 1)
    ]


def new_object(name, bm):
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def lathe(name, profile, scale_base=1.0):
    """Spin a (radius, height) profile around Z. Profile runs bottom -> top."""
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    rings = []
    for r, z in profile:
        if r < 1e-6:
            rings.append([bm.verts.new((0, 0, z))] * (SEG + 1))
            continue
        ring = []
        for i in range(SEG):
            a = 2 * math.pi * i / SEG
            ring.append(bm.verts.new((r * math.cos(a), r * math.sin(a), z)))
        ring.append(ring[0])
        rings.append(ring)
    for row in range(len(profile) - 1):
        for i in range(SEG):
            quad = [rings[row][i], rings[row][i + 1], rings[row + 1][i + 1], rings[row + 1][i]]
            uniq = []
            for v in quad:
                if v not in uniq:
                    uniq.append(v)
            if len(uniq) < 3:
                continue
            try:
                face = bm.faces.new(uniq)
            except ValueError:
                continue
            for loop in face.loops:
                a = math.atan2(loop.vert.co.y, loop.vert.co.x) / (2 * math.pi) % 1.0
                loop[uv].uv = (a, loop.vert.co.z * 0.5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return new_object(name, bm)


def sector_block(name, r0, r1, z0, z1, a0, a1, segs=8):
    """A box-like wedge spanning angles a0..a1 (degrees)."""
    bm = bmesh.new()
    cols = []
    for i in range(segs + 1):
        a = math.radians(a0 + (a1 - a0) * i / segs)
        c, s = math.cos(a), math.sin(a)
        cols.append(
            [bm.verts.new((r0 * c, r0 * s, z0)), bm.verts.new((r1 * c, r1 * s, z0)),
             bm.verts.new((r1 * c, r1 * s, z1)), bm.verts.new((r0 * c, r0 * s, z1))]
        )
    for p, q in zip(cols, cols[1:]):
        bm.faces.new([p[1], q[1], q[2], p[2]])  # outer
        bm.faces.new([p[3], q[3], q[0], p[0]])  # inner
        bm.faces.new([p[2], q[2], q[3], p[3]])  # top
        bm.faces.new([p[0], q[0], q[1], p[1]])  # bottom
    bm.faces.new(list(reversed(cols[0])))
    bm.faces.new(cols[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return new_object(name, bm)


def box(name, size, location, rotation=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1, location=location, rotation=rotation)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return obj


def sphere(name, radius, location, scale=(1, 1, 1), rotation=(0, 0, 0)):
    bpy.ops.mesh.primitive_uv_sphere_add(
        radius=radius, location=location, rotation=rotation, segments=32, ring_count=18
    )
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = scale
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return obj


def bevel(obj, width, segments=2):
    mod = obj.modifiers.new("bevel", "BEVEL")
    mod.width = width
    mod.segments = segments
    mod.limit_method = "ANGLE"
    mod.angle_limit = math.radians(35)
    apply_modifiers(obj)


def apply_modifiers(obj):
    bpy.context.view_layer.objects.active = obj
    for mod in list(obj.modifiers):
        bpy.ops.object.modifier_apply(modifier=mod.name)


def boolean_difference(obj, cutter):
    mod = obj.modifiers.new("cut", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.object = cutter
    mod.solver = "EXACT"
    apply_modifiers(obj)
    bpy.data.objects.remove(cutter, do_unlink=True)


def join(name, objects):
    bpy.ops.object.select_all(action="DESELECT")
    for obj in objects:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.join()
    obj = bpy.context.active_object
    obj.name = name
    # Cube-project any faces that came from primitives without a good UV.
    return obj


def finish(obj, angle=50):
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    obj.scale = (PIECE_SCALE, PIECE_SCALE, PIECE_SCALE)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    bpy.ops.object.shade_smooth()
    try:
        bpy.ops.object.shade_smooth_by_angle(angle=math.radians(angle))
    except Exception:
        pass
    return obj


# ---------------------------------------------------------------- profiles
def base_profile(k=1.0):
    """Wide dome ("bun") base with a thin foot ring, as on the reference set."""
    pts = [
        (0, 0), (.30, 0), (.352, .003), (.372, .018), (.372, .042), (.352, .056),
        (.335, .060), (.352, .082), (.36, .108), (.345, .14), (.31, .17),
        (.268, .192), (.25, .205), (.262, .218), (.248, .232), (.20, .245),
        (.172, .27), (.165, .30),
    ]
    return [(r * k if r > 0 else 0, z) for r, z in pts]


def pawn():
    pts = base_profile(.92)
    pts += [(.14, .35), (.118, .44), (.108, .50), (.118, .535), (.175, .552),
            (.19, .575), (.17, .598), (.115, .612), (.095, .63)]
    pts += arc(0, .745, .150, -128, 90, 18)
    return chaikin(pts, 1)


def rook():
    pts = base_profile(1.0)
    pts += [(.18, .33), (.19, .42), (.188, .52), (.195, .62), (.208, .69),
            (.232, .722), (.246, .738), (.236, .75), (.246, .772), (.268, .795),
            (.270, .83), (.270, .945), (.260, .955), (.21, .955), (.205, .90),
            (0, .90)]
    return chaikin(pts, 1)


def bishop():
    pts = base_profile(.95)
    pts += [(.145, .34), (.12, .44), (.115, .52), (.125, .56),
            (.18, .575), (.195, .60), (.175, .625), (.13, .64), (.12, .70),
            (.13, .80), (.17, .835), (.19, .86), (.17, .885), (.128, .90),
            (.15, .94), (.195, 1.00), (.21, 1.06), (.195, 1.13), (.16, 1.20),
            (.115, 1.255), (.075, 1.285), (.07, 1.31)]
    pts += arc(0, 1.355, .068, -90, 90, 10)[1:]
    return chaikin(pts, 1)


def queen():
    pts = base_profile(1.04)
    pts += [(.162, .34), (.135, .46), (.125, .58), (.14, .62),
            (.195, .64), (.215, .665), (.195, .69), (.145, .708), (.14, .78),
            (.16, .86), (.205, .96), (.25, 1.07), (.275, 1.17), (.292, 1.245),
            (.31, 1.30), (.285, 1.322), (.22, 1.31), (.16, 1.285), (.115, 1.30),
            (.09, 1.35), (.085, 1.39)]
    pts += arc(0, 1.435, .075, -100, 90, 12)[1:]
    return chaikin(pts, 1)


def king():
    pts = base_profile(1.06)
    pts += [(.165, .34), (.138, .46), (.128, .60), (.145, .64),
            (.205, .66), (.228, .685), (.205, .71), (.152, .73), (.148, .80),
            (.17, .90), (.215, 1.01), (.262, 1.12), (.292, 1.22), (.305, 1.285),
            (.29, 1.325), (.225, 1.345), (.17, 1.37), (.16, 1.40), (.185, 1.43),
            (.15, 1.455), (0, 1.465)]
    return chaikin(pts, 1)


def knight_collar():
    """Dome base that carries the neck directly (no column), top at z=.36."""
    pts = base_profile(1.0)[:13]
    pts += [(.255, .222), (.25, .27), (.24, .33), (.2, .355), (0, .36)]
    return chaikin(pts, 1)


# ---------------------------------------------------------------- pieces
def build_pawn():
    return finish(lathe("pawn", pawn()))


def build_rook():
    body = lathe("rook_body", rook())
    merlons = [
        sector_block("m%d" % i, .21, .270, .945, 1.03, a + 8, a + 38, 5)
        for i, a in enumerate(range(0, 360, 45))
    ]
    for m in merlons:
        bevel(m, .007)
    return finish(join("rook", [body] + merlons), 40)


def build_bishop():
    body = lathe("bishop_body", bishop())
    cutter = box("slit", (.26, .30, .016), (0.02, -.20, 1.115), (0, math.radians(-38), 0))
    boolean_difference(body, cutter)
    return finish(body, 45)


def build_queen():
    body = lathe("queen_body", queen())
    parts = [body]
    for i in range(8):
        a = 2 * math.pi * i / 8
        c, sn = math.cos(a), math.sin(a)
        tilt = math.atan2(.055, .12)
        bpy.ops.mesh.primitive_cone_add(
            vertices=16, radius1=.034, radius2=.012, depth=.13,
            location=(.285 * c, .285 * sn, 1.37),
            rotation=(0, tilt, a),
        )
        spike = bpy.context.active_object
        spike.name = "spike%d" % i
        parts.append(spike)
        parts.append(sphere("tip%d" % i, .04, (.315 * c, .315 * sn, 1.445)))
    return finish(join("queen", parts), 50)


def build_king():
    body = lathe("king_body", king())
    stem = box("cross_stem", (.082, .082, .30), (0, 0, 1.585))
    bar = box("cross_bar", (.25, .082, .082), (0, 0, 1.64))
    for part in (stem, bar):
        bevel(part, .014, 3)
    return finish(join("king", [body, stem, bar]), 50)


# ---- knight ----------------------------------------------------------------
def catmull(points, samples=200):
    """Uniform Catmull-Rom through 2D points, returned as a dense polyline."""
    p = [points[0]] + list(points) + [points[-1]]
    out = []
    for i in range(1, len(p) - 2):
        for s in range(samples // (len(points) - 1)):
            t = s / (samples // (len(points) - 1))
            t2, t3 = t * t, t * t * t
            out.append(tuple(
                .5 * ((2 * p[i][k]) + (-p[i - 1][k] + p[i + 1][k]) * t
                      + (2 * p[i - 1][k] - 5 * p[i][k] + 4 * p[i + 1][k] - p[i + 2][k]) * t2
                      + (-p[i - 1][k] + 3 * p[i][k] - 3 * p[i + 1][k] + p[i + 2][k]) * t3)
                for k in range(2)))
    out.append(tuple(points[-1]))
    return out


def resample(poly, n):
    lengths = [0.0]
    for a, b in zip(poly, poly[1:]):
        lengths.append(lengths[-1] + math.hypot(b[0] - a[0], b[1] - a[1]))
    total = lengths[-1]
    out, j = [], 0
    for i in range(n):
        target = total * i / (n - 1)
        while j < len(lengths) - 2 and lengths[j + 1] < target:
            j += 1
        span = lengths[j + 1] - lengths[j] or 1
        t = (target - lengths[j]) / span
        out.append((poly[j][0] + (poly[j + 1][0] - poly[j][0]) * t,
                    poly[j][1] + (poly[j + 1][1] - poly[j][1]) * t))
    return out


def lerp_table(table, s):
    for (s0, v0), (s1, v1) in zip(table, table[1:]):
        if s <= s1:
            t = (s - s0) / (s1 - s0)
            t = t * t * (3 - 2 * t)
            return v0 + (v1 - v0) * t
    return table[-1][1]


def loft(a_chain, b_chain, thick, n, m, exponent=0.85, ripple=(0, 0),
         name="loft", cap_start=True, cap_end=False):
    """Loft elliptical sections between two chains (lists of (x, z)).

    Section i spans a_chain[i] -> b_chain[i] in the XZ plane with half
    thickness thick(s) along Y. ripple=(amplitude, frequency) cuts grooves
    that run along the loft.
    """
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    rings = []
    for i in range(n):
        s = i / (n - 1)
        ax, az = a_chain[i]
        bx, bz = b_chain[i]
        cx, cz = (ax + bx) / 2, (az + bz) / 2
        ux, uz = (bx - ax) / 2, (bz - az) / 2
        b = lerp_table(thick, s)
        ring = []
        for j in range(m):
            th = 2 * math.pi * j / m
            c, sn = math.cos(th), math.sin(th)
            cc = math.copysign(abs(c) ** exponent, c)
            ss = math.copysign(abs(sn) ** exponent, sn)
            k = 1 + ripple[0] * math.sin(ripple[1] * th)
            ring.append(bm.verts.new((cx + cc * ux * k, ss * b * k, cz + cc * uz * k)))
        rings.append(ring)
    for i in range(n - 1):
        for j in range(m):
            k = (j + 1) % m
            bm.faces.new([rings[i][j], rings[i][k], rings[i + 1][k], rings[i + 1][j]])
    for ring, reverse, wanted in ((rings[0], True, cap_start), (rings[-1], False, cap_end)):
        if wanted:
            face = bm.faces.new(list(reversed(ring)) if reverse else ring)
            bmesh.ops.poke(bm, faces=[face])  # triangle fan: no warped n-gon
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.normal_update()
    for face in bm.faces:
        for loop in face.loops:
            loop[uv].uv = (loop.vert.co.x * .6 + .5, loop.vert.co.z * .6)
    return bm


def dent_bm(bm, center, sigma, depth, side):
    """Push vertices on one flank (side = +-1) in/out along their normals."""
    for v in bm.verts:
        if v.co.y * side <= 0:
            continue
        d2 = (v.co.x - center[0]) ** 2 + (v.co.z - center[1]) ** 2
        v.co += v.normal * (-depth * math.exp(-d2 / (2 * sigma * sigma)))
    bm.normal_update()


def bump_bm(bm, center, sx, sz, angle_deg, height, side):
    """Anisotropic gaussian push along vertex normals on one flank.

    height > 0 raises the surface, height < 0 carves it. The ellipse has
    half-widths sx (along `angle_deg` in the XZ plane) and sz (across).
    """
    ca, sa = math.cos(math.radians(angle_deg)), math.sin(math.radians(angle_deg))
    for v in bm.verts:
        if v.co.y * side <= 0:
            continue
        dx, dz = v.co.x - center[0], v.co.z - center[1]
        u = (dx * ca + dz * sa) / sx
        w = (-dx * sa + dz * ca) / sz
        v.co += v.normal * (height * math.exp(-(u * u + w * w) / 2))
    bm.normal_update()


def knight_head():
    back = [(-.20, .30), (-.25, .50), (-.22, .66), (-.17, .82), (-.10, .95),
            (-.02, 1.04), (.06, 1.075), (.15, 1.03), (.26, .95), (.37, .85),
            (.47, .75), (.535, .69)]
    front = [(.235, .30), (.30, .45), (.265, .54), (.18, .60), (.13, .625),
             (.22, .585), (.34, .563), (.45, .56), (.52, .575), (.548, .62)]
    n, m = 96, 56
    a_chain = resample(catmull(back), n)
    b_chain = resample(catmull(front), n)
    thick = [(0, .215), (.18, .185), (.36, .16), (.52, .165), (.7, .14),
             (.86, .11), (.96, .095), (1, .07)]
    bm = loft(a_chain, b_chain, thick, n, m, exponent=0.85, name="knight_head",
              cap_end=True)
    for side in (-1, 1):
        bump_bm(bm, (.08, .79), .15, .16, 0, .045, side)         # jowl / cheek disc
        bump_bm(bm, (.215, .90), .068, .042, -38, .022, side)    # eyelid swell
        bump_bm(bm, (.215, .89), .042, .02, -38, -.07, side)     # almond eye
        bump_bm(bm, (.40, .775), .11, .055, -42, -.016, side)    # nasal plane
        bump_bm(bm, (.52, .665), .055, .05, 0, .032, side)       # nose flare
        bump_bm(bm, (.535, .652), .017, .017, 0, -.055, side)    # nostril
        bump_bm(bm, (.455, .592), .07, .013, -3, -.024, side)    # mouth line
        bump_bm(bm, (.48, .568), .042, .022, 0, .016, side)      # lower lip
    return new_object("knight_head", bm)


def knight_mane():
    """Thick crescent crest flowing down the back of the neck, with grooves."""
    inner = [(-.17, .50), (-.20, .66), (-.15, .82), (-.08, .96), (-.01, 1.04),
             (.06, 1.07)]
    outer = [(-.35, .47), (-.46, .60), (-.465, .76), (-.41, .93), (-.30, 1.07),
             (-.15, 1.16), (.03, 1.19)]
    n, m = 60, 56
    a_chain = resample(catmull(inner), n)
    b_chain = resample(catmull(outer), n)
    thick = [(0, .02), (.08, .09), (.4, .17), (.75, .15), (.95, .08), (1, .03)]
    bm = loft(a_chain, b_chain, thick, n, m, exponent=0.9, ripple=(.06, 12),
              name="knight_mane", cap_start=True, cap_end=True)
    return new_object("knight_mane", bm)


def build_knight():
    collar = lathe("knight_collar", knight_collar())
    head = knight_head()
    mane = knight_mane()
    parts = [collar, head, mane]
    for side in (-1, 1):
        bpy.ops.mesh.primitive_cone_add(
            vertices=20, radius1=.058, radius2=.004, depth=.13,
            location=(.05, side * .068, 1.14),
            rotation=(math.radians(side * -10), math.radians(-16), 0),
        )
        ear = bpy.context.active_object
        ear.name = "ear%d" % side
        ear.scale = (1.0, .6, 1.0)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        parts.append(ear)
    return finish(join("knight", parts), 55)


# ---------------------------------------------------------------- export
BUILDERS = {"p": build_pawn, "r": build_rook, "b": build_bishop,
            "q": build_queen, "k": build_king, "n": build_knight}


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def export(obj, path):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=path, export_format="GLB", use_selection=True, export_apply=True,
        export_materials="NONE", export_normals=True, export_texcoords=True, export_yup=True,
    )


def preview(objs, path):
    scene = bpy.context.scene
    for engine in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT", "BLENDER_WORKBENCH"):
        try:
            scene.render.engine = engine
            break
        except TypeError:
            continue
    mat = bpy.data.materials.new("wood")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (.82, .6, .33, 1)
    bsdf.inputs["Roughness"].default_value = .42
    for i, obj in enumerate(objs):
        obj.location = (0, 0, 0) if len(objs) == 1 else (i * 1.05 - 2.6, 0, 0)
        obj.data.materials.clear()
        obj.data.materials.append(mat)
    bpy.ops.mesh.primitive_plane_add(size=30, location=(0, 0, -.001))
    floor = bpy.context.active_object
    fm = bpy.data.materials.new("floor")
    fm.use_nodes = True
    fm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (.25, .13, .07, 1)
    floor.data.materials.append(fm)
    bpy.ops.object.light_add(type="SUN", location=(3, -4, 6))
    sun = bpy.context.active_object
    sun.rotation_euler = (math.radians(50), 0, math.radians(35))
    sun.data.energy = 3.5
    bpy.ops.object.light_add(type="AREA", location=(-3, -3, 3))
    bpy.context.active_object.data.energy = 150
    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (.55, .5, .45, 1)
    scene.world = world
    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = 50
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    cam.location = (0, -10.5, 3.4) if len(objs) > 1 else (1.5, -3.0, 1.3)
    direction = Vector((0, 0, .62 if len(objs) > 1 else .8)) - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    if os.environ.get("CAM"):  # "x,y,z,target_z,lens"
        cx, cy, cz, tz, lens = [float(v) for v in os.environ["CAM"].split(",")]
        cam.location = (cx, cy, cz)
        cam_data.lens = lens
        cam.rotation_euler = (Vector((0, 0, tz)) - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam
    scene.render.resolution_x, scene.render.resolution_y = (2000, 800) if len(objs) > 1 else (1200, 1200)
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def main():
    args = argv_after_dashes()
    out = args[args.index("--out") + 1] if "--out" in args else "pieces_out"
    prev = args[args.index("--preview") + 1] if "--preview" in args else None
    only = args[args.index("--only") + 1] if "--only" in args else None
    os.makedirs(out, exist_ok=True)
    clear_scene()
    built = []
    for key, builder in BUILDERS.items():
        if only and key not in only:
            continue
        obj = builder()
        export(obj, os.path.join(out, "%s.glb" % key))
        built.append(obj)
        print("exported", key, len(obj.data.polygons), "faces")
    if prev:
        preview(built, prev)


main()
