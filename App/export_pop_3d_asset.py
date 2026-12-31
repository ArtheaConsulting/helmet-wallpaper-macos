"""Export the Pop 11 figurine head (Pop 11.blend -> '01 • Tête') with BAKED RAYTRACED AMBIENT OCCLUSION (AO),
exact raspberry/cherry/grenade/cassis glossy vinyl materials (matID=24 static crown/elastic, matID=25 dynamic ponytail curls
with root-to-tip UV.y for silky Metal GPU spring-whip physics!), warm peach skin (matID=20),
bass-reactive hot-pink LED ear rings (matID=15), and dual-layer curved UV visor (matID=99 recessed pink LEDs + matID=98 Fresnel glass).
Binary format H3D3: pos3 + nrm3 + uv2 + ao1 (9 float32 = 36 bytes per vertex)."""
import bpy, math, struct, os
import numpy as np
from math import sin, cos, pi, atan2, radians as rad
from mathutils import Vector as V, Matrix
from mathutils.bvhtree import BVHTree
from pathlib import Path

OUT_DIR = Path(__file__).resolve().parent / "Resources"
OUT_DIR.mkdir(parents=True, exist_ok=True)
OUT_FILE = OUT_DIR / "PopHelmet3D.bin"

HEAD_EMPTY = bpy.data.objects.get('01 • Tête')
assert HEAD_EMPTY is not None, "Missing '01 • Tête' empty in Pop 11.blend!"
PONY_PIVOT_OBJ = bpy.data.objects.get('Queue haute • balancier')
PONY_PIVOT_BL = PONY_PIVOT_OBJ.matrix_world.translation.copy() if PONY_PIVOT_OBJ else V((0.170, 0.878, 4.108))

# Collect visible geometry under '01 • Tête' (excluding static/hidden neon eye meshes; live pink LEDs replace Sourire.001!)
head_objs = []
def collect_head(o):
    for ch in o.children:
        if ch.type in ('MESH', 'CURVE') and not ch.hide_render and not ch.hide_viewport:
            if ch.name.startswith(('Sourire', 'Clin', 'Cœurs', 'Surprise')):
                continue
            head_objs.append(ch)
        collect_head(ch)
collect_head(HEAD_EMPTY)

SCALE = 0.68
CENTER_Z = 3.18
conv = Matrix.Scale(SCALE, 4) @ Matrix.Rotation(-pi / 2.0, 4, 'X') @ Matrix.Translation((0.0, 0.0, -CENTER_Z))
pony_pivot_scn = conv @ PONY_PIVOT_BL
print(f"Pop ponytail pivot (SceneKit): ({pony_pivot_scn.x:.4f}, {pony_pivot_scn.y:.4f}, {pony_pivot_scn.z:.4f})")

def mat_key_for(mat, is_dynamic_ponytail):
    name = mat.name if mat else ""
    if name == 'Obsidienne':
        return (1, 0.005, 0.004, 0.010, 0.42, 0.19)
    if name == 'Visière • verre fumé':
        return (2, 0.002, 0.002, 0.005, 0.10, 0.50)
    if name in ('Monture • graphite poli', 'Basket • encre'):
        return (4, 0.021, 0.019, 0.031, 0.85, 0.22)
    if name == 'Tranche • titane noir':
        return (6, 0.082, 0.067, 0.098, 0.92, 0.23)
    if name in ('Néoprène', 'Gomme • graphite'):
        return (8, 0.015, 0.012, 0.024, 0.00, 0.88)
    if name == 'Anneaux V.IA • magenta':
        return (15, 0.020, 0.000, 0.010, 0.00, 0.10)
    if name == 'Peau • pêche':
        return (20, 1.000, 0.440, 0.156, 0.00, 0.48)
    # All berry/raspberry/cherry/grenade/cassis/candy-rose glossy vinyl shades:
    # Read exact Principled BSDF Base Color & roughness so every sculpted shade is preserved 1:1!
    r, g, b, met, rgh = 0.46, 0.005, 0.089, 0.09, 0.29
    if mat and mat.node_tree:
        p = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
        if p:
            bc = p.inputs['Base Color'].default_value
            r, g, b = float(bc[0]), float(bc[1]), float(bc[2])
            met = float(p.inputs['Metallic'].default_value)
            rgh = float(p.inputs['Roughness'].default_value)
    mid = 25 if is_dynamic_ponytail else 24
    return (mid, round(r, 4), round(g, 4), round(b, 4), round(met, 3), round(rgh, 3))

def read_prop(items, prop, n, dtype=np.float32):
    buf = np.empty(len(items) * n, dtype)
    items.foreach_get(prop, buf)
    return buf.reshape(-1, n)

def build_ecran_dual_visor(ecran_obj):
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
            # Slightly wider angular span (-64..+64 deg) matching Singer panoramic visor so 11x6 pink ∩ ∩ eyes fit identically!
            ang = atan2(p.x, max(0.05, -p.y - 0.08))
            uf = max(0.0, min(1.0, (ang / rad(64.0)) * 0.5 + 0.5))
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

    led_layer   = make_layer(0.012, 99)
    glass_layer = make_layer(0.028, 98)

    ev.to_mesh_clear()
    for mod, sv, sr in saved_vis:
        mod.show_viewport = sv
        mod.show_render = sr
    bpy.context.view_layer.update()
    return led_layer, glass_layer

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

    is_dynamic_pony = o.name.startswith('Boucle')

    # Compute world Blender positions BEFORE conv so we can calculate exact root-to-tip distance from elastic band!
    me.transform(ev.matrix_world)
    world_bl = read_prop(me.vertices, 'co', 3).copy()
    # Now transform into SceneKit coordinates
    me.transform(conv)
    me.calc_loop_triangles()

    verts_co = read_prop(me.vertices, 'co', 3)
    verts_no = read_prop(me.vertices, 'normal', 3)
    loop_v   = read_prop(me.loops, 'vertex_index', 1, np.int32).ravel()
    xyz      = verts_co[loop_v]
    nrm      = read_prop(me.corner_normals, 'vector', 3)
    tri_loops = read_prop(me.loop_triangles, 'loops', 3, np.int32)
    tri_mats  = read_prop(me.loop_triangles, 'material_index', 1, np.int32).ravel()

    mats_info = [mat_key_for(mat, is_dynamic_pony) for mat in me.materials]
    if not mats_info:
        mats_info.append((1, 0.02, 0.02, 0.03, 0.3, 0.35))

    if o.name == 'Écran':
        verts_co = verts_co - verts_no * 0.008
        xyz = verts_co[loop_v]

    # Root-to-tip factor s in [0..1] for dynamic ponytail curls (0.0 locked inside elastic band -> 1.0 free lower tips!)
    if is_dynamic_pony:
        d_vec = world_bl - np.array([PONY_PIVOT_BL.x, PONY_PIVOT_BL.y, PONY_PIVOT_BL.z], dtype=np.float32)
        dist_bl = np.linalg.norm(d_vec, axis=1)
        # Keep first 0.45 units inside/around the elastic band rigidly locked (s=0), then smoothly ramp to 1.0 at dist=3.4!
        pony_s = np.clip((dist_bl - 0.42) / 3.05, 0.0, 1.0).astype(np.float32)
    else:
        pony_s = None

    is_emissive = any(m[0] == 15 for m in mats_info)
    if not is_emissive:
        tri_vidx = loop_v[tri_loops] + v_offset
        bvh_verts.append(verts_co)
        bvh_tris.append(tri_vidx)
        v_offset += len(verts_co)

    raw_meshes.append((o.name, verts_co, verts_no, pony_s, loop_v, xyz, nrm, tri_loops, tri_mats, mats_info))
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

AO_MAX_DIST = 0.34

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
        ao[idx] = max(0.10, 1.0 - (occluded / N_RAYS) * 1.14)
    return ao

groups = {}
for (oname, verts_co, verts_no, pony_s, loop_v, xyz, nrm, tri_loops, tri_mats, mats_info) in raw_meshes:
    vert_ao = bake_vertex_ao(verts_co, verts_no)
    loop_ao = vert_ao[loop_v]
    if pony_s is not None:
        uv = np.column_stack((
            np.arctan2(xyz[:, 0], xyz[:, 2]) / (2 * pi) + 0.5,
            pony_s[loop_v]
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
print(f"Exported Pop 11 H3D3 with raytraced AO: {OUT_FILE} ({OUT_FILE.stat().st_size / 1024:.1f} KB, {total_tris} tris)")
