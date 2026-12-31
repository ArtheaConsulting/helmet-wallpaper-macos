"""Export the Poupou DJ figurine head (Poupou DJ v02.blend -> '01 • Tête') with BAKED RAYTRACED AMBIENT OCCLUSION (AO),
exact Glacier Blue vinyl gradient UV encoding (matID=21/22/23), warm peach skin (matID=20),
bass-reactive LED ear rings (matID=15), and dual-layer curved UV visor (matID=99 recessed LEDs + matID=98 Fresnel glass).
Binary format H3D3: pos3 + nrm3 + uv2 + ao1 (9 float32 = 36 bytes per vertex)."""
import bpy, math, struct, os
import numpy as np
from math import sin, cos, pi, atan2, radians as rad
from mathutils import Vector as V, Matrix
from mathutils.bvhtree import BVHTree
from pathlib import Path

OUT_DIR = Path(__file__).resolve().parent / "Resources"
OUT_DIR.mkdir(parents=True, exist_ok=True)
OUT_FILE = OUT_DIR / "PoupouHelmet3D.bin"

HEAD_EMPTY = bpy.data.objects.get('01 • Tête')
assert HEAD_EMPTY is not None, "Missing '01 • Tête' empty in Poupou DJ v02.blend!"

# Collect only visible geometry under '01 • Tête' (exclude static/hidden neon eye meshes; live LEDs replace Sourire.001!)
head_objs = []
def collect_head(o):
    for ch in o.children:
        if ch.type in ('MESH', 'CURVE') and not ch.hide_render and not ch.hide_viewport:
            if ch.name.startswith(('Sourire', 'Clin', 'Cœurs', 'Surprise')):
                continue
            head_objs.append(ch)
        collect_head(ch)
collect_head(HEAD_EMPTY)

# Center Z at 3.46 and scale by 0.68 so full glacier hair spikes + visor + headphones frame identically to DJ & Singer!
SCALE = 0.68
CENTER_Z = 3.46
conv = Matrix.Scale(SCALE, 4) @ Matrix.Rotation(-pi / 2.0, 4, 'X') @ Matrix.Translation((0.0, 0.0, -CENTER_Z))

MAT_MAP = {
    'Obsidienne':                 (1,  0.005, 0.004, 0.010, 0.42, 0.19),
    'Visière • verre fumé':       (2,  0.002, 0.002, 0.005, 0.10, 0.50),
    'Monture • graphite poli':    (4,  0.021, 0.019, 0.031, 0.85, 0.22),
    'Tranche • titane noir':      (6,  0.082, 0.067, 0.098, 0.92, 0.23),
    'Aluminium anodisé':          (6,  0.083, 0.138, 0.212, 0.92, 0.24),
    'Gomme • graphite':           (8,  0.014, 0.019, 0.034, 0.00, 0.86),
    'Néoprène':                   (8,  0.015, 0.012, 0.024, 0.00, 0.88),
    'Anneaux V.IA • bleu laser':  (15, 0.010, 0.020, 0.030, 0.00, 0.10),
    'Peau • pêche':               (20, 1.000, 0.440, 0.156, 0.00, 0.48),
    'Glacier • laque':            (21, 0.001, 0.520, 0.780, 0.14, 0.25),
    'Glacier • lumière':          (22, 0.001, 0.634, 0.952, 0.14, 0.25),
    'Glacier • ombre':            (23, 0.001, 0.302, 0.452, 0.14, 0.25),
}

def read_prop(items, prop, n, dtype=np.float32):
    buf = np.empty(len(items) * n, dtype)
    items.foreach_get(prop, buf)
    return buf.reshape(-1, n)

def build_ecran_dual_visor(ecran_obj):
    """Extract clean single-sided curved visor shell from Écran (SUBSURF only, no SOLIDIFY/BEVEL)
    and generate:
      - matID=99 (recessed curved LED matrix matching Sourire.001 position)
      - matID=98 (outer curved Fresnel smoked glass offset slightly forward for real glass reflection parallax!)"""
    saved_vis = []
    for mod in ecran_obj.modifiers:
        saved_vis.append((mod, mod.show_viewport, mod.show_render))
        if mod.type in ('SOLIDIFY', 'BEVEL'):
            mod.show_viewport = False
            mod.show_render = False
        elif mod.type == 'SUBSURF':
            mod.levels = min(mod.levels, 2)
            mod.render_levels = min(mod.render_levels, 2)
    bpy.context.view_layer.update()
    deps = bpy.context.evaluated_depsgraph_get()
    ev = ecran_obj.evaluated_get(deps)
    me = ev.to_mesh()
    me.transform(ev.matrix_world)
    me.calc_loop_triangles()

    n_v = len(me.vertices)
    pos_bl = read_prop(me.vertices, 'co', 3)
    nrm_bl = read_prop(me.vertices, 'normal', 3)
    tri_v  = read_prop(me.loop_triangles, 'vertices', 3, np.int32)

    # Ensure normals point OUTWARD toward camera (-Y in Blender world space!)
    avg_ny = float(np.mean(nrm_bl[:, 1]))
    flip_winding = False
    if avg_ny > 0.0:
        nrm_bl = -nrm_bl
        flip_winding = True

    z_min, z_max = float(pos_bl[:, 2].min()), float(pos_bl[:, 2].max())
    z_span = max(1e-4, z_max - z_min)

    def make_layer(offset_bl, mat_id):
        verts_pos = np.empty((n_v, 3), dtype=np.float32)
        verts_nrm = np.empty((n_v, 3), dtype=np.float32)
        verts_uv  = np.empty((n_v, 2), dtype=np.float32)
        verts_ao  = np.empty((n_v,),   dtype=np.float32)
        rot3 = conv.to_3x3()
        for k in range(n_v):
            p = V(pos_bl[k]) + V(nrm_bl[k]) * offset_bl
            n = V(nrm_bl[k]).normalized()
            # Cylindrical angular U across visor front (-60 deg .. +60 deg -> 0..1)
            ang = atan2(p.x, max(0.05, -p.y - 0.10))
            uf = max(0.0, min(1.0, (ang / rad(60.0)) * 0.5 + 0.5))
            # Vertical V calibrated so DJ eyes (vMid ~ 0.45..0.69) sit dead-on Sourire.001 (Z 2.655..3.038)!
            vf = max(0.0, min(1.0, (p.z - z_min) / z_span))
            edge_ao = min(1.0, min(vf, 1.0 - vf) * 9.0)
            side_ao = min(1.0, min(uf, 1.0 - uf) * 9.0)
            p_scn = conv @ p
            n_scn = (rot3 @ n).normalized()
            verts_pos[k] = (p_scn.x, p_scn.y, p_scn.z)
            verts_nrm[k] = (n_scn.x, n_scn.y, n_scn.z)
            verts_uv[k]  = (uf, 1.0 - vf)
            verts_ao[k]  = (0.45 + 0.55 * edge_ao) * (0.58 + 0.42 * side_ao)

        idx = tri_v[:, [0, 2, 1]].ravel() if flip_winding else tri_v.ravel()
        v_arr = np.column_stack((verts_pos, verts_nrm, verts_uv, verts_ao)).astype(np.float32)
        return mat_id, v_arr, idx.astype(np.int32)

    # Recessed LEDs just in front of dark visor backing, outer smoked glass slightly further forward!
    led_layer   = make_layer(0.012, 99)
    glass_layer = make_layer(0.028, 98)

    ev.to_mesh_clear()
    for mod, sv, sr in saved_vis:
        mod.show_viewport = sv
        mod.show_render = sr
    bpy.context.view_layer.update()
    return led_layer, glass_layer

# Build dual-layer visor from Écran first
ecran_obj = bpy.data.objects.get('Écran')
(_, led_verts, led_idx), (_, glass_verts, glass_idx) = build_ecran_dual_visor(ecran_obj)

# Full studio mesh fidelity: keep smooth Subsurf=2 & multi-segment bevels (only cap ultra-dense >= 6000 verts at 1)
for o in head_objs:
    base_v = len(o.data.vertices) if o.type == 'MESH' else 0
    max_lvl = 1 if base_v >= 6000 else 2
    for mod in o.modifiers:
        if mod.type == 'SUBSURF':
            mod.render_levels = min(mod.render_levels, max_lvl)
            mod.levels = min(mod.levels, max_lvl)
        elif mod.type == 'BEVEL':
            mod.segments = min(mod.segments, 2)
bpy.context.view_layer.update()
deps = bpy.context.evaluated_depsgraph_get()

raw_meshes = []
bvh_verts = []
bvh_tris  = []
v_offset  = 0

for o in head_objs:
    ev = o.evaluated_get(deps)
    me = ev.to_mesh()
    if not len(me.vertices):
        ev.to_mesh_clear()
        continue

    # Capture object-local Z BEFORE world transform for exact Glacier hair gradient ColorRamp (FromMin=0.23..FromMax=2.24)!
    local_z = read_prop(me.vertices, 'co', 3)[:, 2].copy()

    me.transform(conv @ ev.matrix_world)
    me.calc_loop_triangles()

    verts_co = read_prop(me.vertices, 'co', 3)
    verts_no = read_prop(me.vertices, 'normal', 3)
    loop_v   = read_prop(me.loops, 'vertex_index', 1, np.int32).ravel()
    xyz      = verts_co[loop_v]
    nrm      = read_prop(me.corner_normals, 'vector', 3)
    tri_loops = read_prop(me.loop_triangles, 'loops', 3, np.int32)
    tri_mats  = read_prop(me.loop_triangles, 'material_index', 1, np.int32).ravel()

    mats_info = []
    for mat in me.materials:
        key = MAT_MAP.get(mat.name, (1, 0.02, 0.02, 0.03, 0.3, 0.35))
        mats_info.append(key)
    if not mats_info:
        mats_info.append((1, 0.02, 0.02, 0.03, 0.3, 0.35))

    # Push dark backing of Écran slightly inward so it never z-fights with matID=99 LEDs!
    is_ecran = (o.name == 'Écran')
    if is_ecran:
        verts_co = verts_co - verts_no * 0.008
        xyz = verts_co[loop_v]

    is_emissive = any(m[0] == 15 for m in mats_info)
    if not is_emissive:
        tri_vidx = loop_v[tri_loops] + v_offset
        bvh_verts.append(verts_co)
        bvh_tris.append(tri_vidx)
        v_offset += len(verts_co)

    raw_meshes.append((o.name, verts_co, verts_no, local_z, loop_v, xyz, nrm, tri_loops, tri_mats, mats_info))
    ev.to_mesh_clear()

# Build unified BVHTree for real 18-ray raytraced crevice Ambient Occlusion!
all_v = np.concatenate(bvh_verts)
all_t = np.concatenate(bvh_tris)
bvh = BVHTree.FromPolygons([tuple(v) for v in all_v], [tuple(t) for t in all_t])

hemi_dirs = []
N_RAYS = 18
golden = pi * (3.0 - math.sqrt(5.0))
for k in range(N_RAYS):
    z = (k + 0.5) / N_RAYS
    r = math.sqrt(max(0.0, 1.0 - z * z))
    theta = golden * k
    hemi_dirs.append((r * cos(theta), r * sin(theta), z))

AO_MAX_DIST = 0.32

def bake_vertex_ao(verts_co, verts_no):
    ao = np.ones(len(verts_co), dtype=np.float32)
    for idx in range(len(verts_co)):
        p = V(verts_co[idx])
        n = V(verts_no[idx])
        if n.length_squared < 1e-8:
            continue
        n.normalize()
        up = V((0, 0, 1)) if abs(n.z) < 0.9 else V((1, 0, 0))
        t1 = n.cross(up).normalized()
        t2 = n.cross(t1)
        origin = p + n * 0.005
        occluded = 0.0
        for hx, hy, hz in hemi_dirs:
            d = (t1 * hx + t2 * hy + n * hz).normalized()
            hit_loc, _, _, dist = bvh.ray_cast(origin, d, AO_MAX_DIST)
            if hit_loc is not None:
                occluded += (1.0 - dist / AO_MAX_DIST) * 0.85 + 0.15
        ao[idx] = max(0.10, 1.0 - (occluded / N_RAYS) * 1.12)
    return ao

groups = {}
for (oname, verts_co, verts_no, local_z, loop_v, xyz, nrm, tri_loops, tri_mats, mats_info) in raw_meshes:
    vert_ao = bake_vertex_ao(verts_co, verts_no)
    loop_ao = vert_ao[loop_v]
    is_glacier = any(m[0] in (21, 22, 23) for m in mats_info)
    if is_glacier:
        # Store EXACT normalized Blender Object.Z Map Range (0.23 -> 2.24 => 0..1) in UV.y!
        grad_t = np.clip((local_z[loop_v] - 0.23) / (2.24 - 0.23), 0.0, 1.0)
        uv = np.column_stack((
            np.arctan2(xyz[:, 0], xyz[:, 2]) / (2 * pi) + 0.5,
            grad_t
        )).astype(np.float32)
    else:
        uv = np.column_stack((
            np.arctan2(xyz[:, 0], xyz[:, 2]) / (2 * pi) + 0.5,
            xyz[:, 1] * 0.35 + 0.5
        )).astype(np.float32)

    buf = np.column_stack((xyz, nrm, uv, loop_ao)).astype(np.float32)
    for mat_idx in np.unique(tri_mats):
        key = mats_info[min(mat_idx, len(mats_info) - 1)]
        mask = (tri_mats == mat_idx)
        used, inv = np.unique(tri_loops[mask].ravel(), return_inverse=True)
        g = groups.setdefault(key, [0, [], []])
        g[1].append(buf[used])
        g[2].append(inv.astype(np.int32) + g[0])
        g[0] += len(used)

tmp = OUT_FILE.with_suffix('.tmp')
total_tris = 0
with tmp.open('wb') as f:
    f.write(b'H3D3')
    for key, (_, v_list, i_list) in sorted(groups.items()):
        v_cat = np.concatenate(v_list)
        i_cat = np.concatenate(i_list)
        vert, inv = np.unique(v_cat, axis=0, return_inverse=True)
        idx = inv.ravel()[i_cat].astype(np.int32)
        ntris = len(idx) // 3
        total_tris += ntris
        f.write(struct.pack('<III5f', len(vert), ntris, *key))
        f.write(vert.astype(np.float32).tobytes())
        f.write(idx.tobytes())

    for mat_id, vv, ii in [(99, led_verts, led_idx), (98, glass_verts, glass_idx)]:
        ntris = len(ii) // 3
        total_tris += ntris
        f.write(struct.pack('<III5f', len(vv), ntris, mat_id, 0.0, 0.0, 0.0, 0.0, 0.04))
        f.write(vv.astype(np.float32).tobytes())
        f.write(ii.astype(np.int32).tobytes())

os.replace(tmp, OUT_FILE)
print(f"Exported Poupou DJ H3D3 with raytraced AO: {OUT_FILE} ({OUT_FILE.stat().st_size / 1024:.1f} KB, {total_tris} tris)")
