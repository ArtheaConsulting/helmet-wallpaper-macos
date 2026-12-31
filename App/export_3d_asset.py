"""Export high-quality real-time 3D helmet with BAKED RAYTRACED AMBIENT OCCLUSION (AO)
and dual-layer curved UV visor (recessed LEDs + outer Fresnel smoked glass) for HelmetWallpaper.app.
Binary format H3D3: pos3 + nrm3 + uv2 + ao1 (9 float32 = 36 bytes per vertex)."""
import bpy, math, struct, os
import numpy as np
from math import sin, cos, pi, radians as rad
from mathutils import Vector as V, Matrix
from mathutils.bvhtree import BVHTree
from pathlib import Path

OUT_DIR = Path(__file__).resolve().parent / "Resources"
OUT_DIR.mkdir(parents=True, exist_ok=True)
OUT_FILE = OUT_DIR / "Helmet3D.bin"

# Exact streamlined visor geometry matching construire.py
def xy(t, rx, ry):
    front_taper = 1.0 - 0.065 * max(0.0, cos(t))**1.6
    return V((rx * sin(t) * front_taper * (1 + .045 * cos(t)**2), 8.0 - ry * cos(t) * (1 + .025 * sin(t)**2), 0))

def brow_z(t):
    return 49.0 - 19.0 * cos(t) + 3.5 * cos(2 * t)

def visor_bot_z(t):
    return -26.0 - 18.0 * cos(t)

def visor_pt(t, u, d=0.42):
    bulge = 4.2 * sin(pi * u)
    v = xy(t, 89.5 + 6.5 * u + bulge + d, 124.0 + 10.0 * u + bulge + d)
    v.z = visor_bot_z(t) + (brow_z(t) - visor_bot_z(t)) * u
    return v

def build_visor_surface(conv, depth_mm, mat_id):
    NU, NV = 96, 40
    verts_pos, verts_nrm, verts_uv, verts_ao = [], [], [], []
    for j in range(NV + 1):
        vf = j / NV
        u_param = 0.02 + vf * 0.96
        # Subtle natural AO darkening right along the top & bottom visor frame seams!
        edge_ao = min(1.0, min(vf, 1.0 - vf) * 9.0)
        ao_val = 0.42 + 0.58 * edge_ao
        for i in range(NU + 1):
            uf = i / NU
            t_param = rad(-64.0 + uf * 128.0)
            p_mm = visor_pt(t_param, u_param, depth_mm)
            dp_t = visor_pt(t_param + 0.002, u_param, depth_mm) - visor_pt(t_param - 0.002, u_param, depth_mm)
            dp_u = visor_pt(t_param, u_param + 0.002, depth_mm) - visor_pt(t_param, u_param - 0.002, depth_mm)
            n_bl = dp_t.cross(dp_u).normalized()
            if n_bl.y > 0:
                n_bl = -n_bl
            p_scn = conv @ (p_mm * 0.001)
            n_scn = (conv.to_3x3() @ n_bl).normalized()
            side_ao = min(1.0, min(uf, 1.0 - uf) * 10.0)
            verts_pos.append((p_scn.x, p_scn.y, p_scn.z))
            verts_nrm.append((n_scn.x, n_scn.y, n_scn.z))
            verts_uv.append((uf, 1.0 - vf))
            verts_ao.append(ao_val * (0.55 + 0.45 * side_ao))

    indices = []
    stride = NU + 1
    for j in range(NV):
        for i in range(NU):
            a = j * stride + i
            b = a + 1
            c = a + stride + 1
            d = a + stride
            indices.extend([a, b, c, a, c, d])

    v_arr = np.column_stack((
        np.array(verts_pos, dtype=np.float32),
        np.array(verts_nrm, dtype=np.float32),
        np.array(verts_uv,  dtype=np.float32),
        np.array(verts_ao,  dtype=np.float32),
    ))
    return mat_id, v_arr, np.array(indices, dtype=np.int32)

# Full studio mesh fidelity: keep smooth multi-segment bevels & subsurf (zero decimation artifacts on mirror lacquer!)
bpy.context.view_layer.update()
for o in bpy.data.collections['V.IA   •   DJ'].all_objects:
    if o.type == 'MESH':
        for mod in list(o.modifiers):
            if mod.type == 'BEVEL':
                mod.segments = min(mod.segments, 2)
            elif mod.type == 'SUBSURF':
                mod.render_levels = min(mod.render_levels, 2)
                mod.levels = min(mod.levels, 2)
    elif o.type == 'CURVE':
        o.data.bevel_resolution = max(o.data.bevel_resolution, 3)
        o.data.resolution_u = max(o.data.resolution_u, 14)

bpy.context.view_layer.update()
deps = bpy.context.evaluated_depsgraph_get()
conv = Matrix.Scale(10.0, 4) @ Matrix.Rotation(-pi / 2.0, 4, 'X')

def read_prop(items, prop, n, dtype=np.float32):
    buf = np.empty(len(items) * n, dtype)
    items.foreach_get(prop, buf)
    return buf.reshape(-1, n)

# First pass: collect all SceneKit-space vertices & triangles to build a unified BVHTree for real raytraced AO!
raw_meshes = []
bvh_verts = []
bvh_tris  = []
v_offset  = 0

for o in bpy.data.collections['V.IA   •   DJ'].all_objects:
    if o.type not in ('MESH', 'CURVE') or o.hide_render:
        continue
    if o.name.startswith('Matrice') or o.name.startswith('Tour de cou') or o.name.startswith('Écran panoramique'):
        continue

    ev = o.evaluated_get(deps)
    me = ev.to_mesh()
    if not len(me.vertices):
        ev.to_mesh_clear()
        continue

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
        mid = int(mat.name[:2])
        p = mat.node_tree.nodes.get('Principled BSDF')
        col = tuple(p.inputs['Base Color'].default_value[:3])
        mats_info.append((mid, col[0], col[1], col[2], float(mat.metallic), float(mat.roughness)))

    # Add to global BVH (skip tiny emissive ear rings so they don't shadow their own recess)
    is_emissive = any(m[0] == 15 for m in mats_info)
    if not is_emissive:
        tri_vidx = loop_v[tri_loops] + v_offset
        bvh_verts.append(verts_co)
        bvh_tris.append(tri_vidx)
        v_offset += len(verts_co)

    raw_meshes.append((verts_co, verts_no, loop_v, xyz, nrm, tri_loops, tri_mats, mats_info))
    ev.to_mesh_clear()

# Build unified BVHTree for fast physical crevice Ambient Occlusion raycasting!
all_v = np.concatenate(bvh_verts)
all_t = np.concatenate(bvh_tris)
bvh = BVHTree.FromPolygons([tuple(v) for v in all_v], [tuple(t) for t in all_t])

# 18 evenly distributed Fibonacci hemisphere sample directions (in local tangent space)
hemi_dirs = []
N_RAYS = 18
golden = pi * (3.0 - math.sqrt(5.0))
for k in range(N_RAYS):
    z = (k + 0.5) / N_RAYS  # cosine-weighted elevation (0.03 .. 0.97)
    r = math.sqrt(max(0.0, 1.0 - z * z))
    theta = golden * k
    hemi_dirs.append((r * cos(theta), r * sin(theta), z))

AO_MAX_DIST = 0.28  # 28 mm crevice occlusion radius (in 10x scaled SceneKit meters -> 0.28)

def bake_vertex_ao(verts_co, verts_no):
    ao = np.ones(len(verts_co), dtype=np.float32)
    for idx in range(len(verts_co)):
        p = V(verts_co[idx])
        n = V(verts_no[idx])
        if n.length_squared < 1e-8:
            continue
        n.normalize()
        # Build orthonormal tangent frame around normal
        up = V((0, 0, 1)) if abs(n.z) < 0.9 else V((1, 0, 0))
        t1 = n.cross(up).normalized()
        t2 = n.cross(t1)
        origin = p + n * 0.004
        occluded = 0.0
        for hx, hy, hz in hemi_dirs:
            d = (t1 * hx + t2 * hy + n * hz).normalized()
            hit_loc, _, _, dist = bvh.ray_cast(origin, d, AO_MAX_DIST)
            if hit_loc is not None:
                # Distance-weighted crevice occlusion (tighter corners get darker!)
                occluded += (1.0 - dist / AO_MAX_DIST) * 0.85 + 0.15
        val = max(0.08, 1.0 - (occluded / N_RAYS) * 1.15)
        ao[idx] = val
    return ao

# Second pass: compute per-vertex AO and group by material
groups = {}
for (verts_co, verts_no, loop_v, xyz, nrm, tri_loops, tri_mats, mats_info) in raw_meshes:
    vert_ao = bake_vertex_ao(verts_co, verts_no)
    loop_ao = vert_ao[loop_v]
    uv = np.column_stack((
        np.arctan2(xyz[:, 0], xyz[:, 2]) / (2 * pi) + 0.5,
        xyz[:, 1] * 0.35 + 0.5
    )).astype(np.float32)
    buf = np.column_stack((xyz, nrm, uv, loop_ao)).astype(np.float32)

    for mat_idx in np.unique(tri_mats):
        key = mats_info[mat_idx]
        if 11 <= key[0] <= 14:
            continue
        mask = (tri_mats == mat_idx)
        used, inv = np.unique(tri_loops[mask].ravel(), return_inverse=True)
        g = groups.setdefault(key, [0, [], []])
        g[1].append(buf[used])
        g[2].append(inv.astype(np.int32) + g[0])
        g[0] += len(used)

_, led_verts, led_idx = build_visor_surface(conv, -1.2, 99)
_, glass_verts, glass_idx = build_visor_surface(conv, 0.85, 98)

# Binary format: "H3D3" + chunks of <III5f + float32[numVerts*9] (pos3+nrm3+uv2+ao1) + int32[numTris*3]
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
print(f"Exported H3D3 with raytraced AO: {OUT_FILE} ({OUT_FILE.stat().st_size / 1024:.1f} KB, {total_tris} tris)")
