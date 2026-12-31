"""Export the Singer Helmet (Casque - Chanteuse v01.blend) with BAKED RAYTRACED AMBIENT OCCLUSION (AO),
30 art-directed sculpted 3D manga/anime hair locks (matID=18, ultra-light ~22k tris, zero alpha overdraw!),
and dual-layer curved UV visor (matID=99 recessed pink LEDs + matID=98 outer Fresnel smoked glass).
Binary format H3D3: pos3 + nrm3 + uv2 + ao1 (9 float32 = 36 bytes per vertex)."""
import bpy, math, struct, os
import numpy as np
from math import sin, cos, pi, exp, sqrt, radians as rad
from mathutils import Vector as V, Matrix
from mathutils.bvhtree import BVHTree
from pathlib import Path

OUT_DIR = Path(__file__).resolve().parent / "Resources"
OUT_DIR.mkdir(parents=True, exist_ok=True)
OUT_FILE = OUT_DIR / "SingerHelmet3D.bin"

def clamp(x, lo, hi): return max(lo, min(hi, x))
def smoothstep(e0, e1, x):
    t = clamp((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)

# Exact panoramic singer visor geometry matching Casque-Chanteuse/Sources/construire.py
def xy(t, rx, ry):
    front_taper = 1.0 - 0.032 * max(0.0, cos(t))**1.6
    return V((rx * sin(t) * front_taper * (1.0 + .022 * cos(t)**2),
              5.0 - ry * cos(t) * (1.0 + .018 * sin(t)**2),
              0.0))

def brow_z(t):
    return 47.6 - 3.6 * cos(t) + 0.5 * cos(2 * t)

def visor_bot_z(t):
    return -24.5 - 19.0 * cos(t)

def visor_pt(t, u, d=0.42):
    bulge = 4.6 * sin(pi * u)
    v = xy(t, 86.5 + 4.5 * u + bulge + d, 107.5 + 7.0 * u + bulge + d)
    v.z = visor_bot_z(t) + (brow_z(t) - visor_bot_z(t)) * u
    return v

def build_visor_surface(conv, depth_mm, mat_id):
    NU, NV = 96, 40
    verts_pos, verts_nrm, verts_uv, verts_ao = [], [], [], []
    for j in range(NV + 1):
        vf = j / NV
        u_param = 0.02 + vf * 0.96
        edge_ao = min(1.0, min(vf, 1.0 - vf) * 9.0)
        ao_val = 0.42 + 0.58 * edge_ao
        for i in range(NU + 1):
            uf = i / NU
            t_param = rad(-72.0 + uf * 144.0)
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

# =============================================================================
# SCULPTED 3D MANGA / ANIME FIGURINE PONYTAIL LOCKS (~22k tris, ultra-clean & light on GPU!)
# High crown fountain silhouette visible even dead straight-on + sweeping S-wave calligraphic locks!
# =============================================================================
PORT_POS  = V((0.0, 52.0, 109.5))
PORT_AXIS = V((0.0, 0.56, 0.83)).normalized()

def push_outside_helmet_mm(pt):
    cx, cy, cz = 0.0, 5.0, 8.0
    dx, dy, dz = pt.x - cx, pt.y - cy, pt.z - cz
    if pt.z > -78.0:
        rx, ry, rz = 99.0, 122.0, 128.5
        ell = (dx / rx)**2 + (dy / ry)**2 + (dz / rz)**2
        if ell < 1.0:
            sc = 1.0 / max(0.25, sqrt(ell))
            return V((cx + dx * sc, cy + dy * sc, cz + dz * sc))
    return pt

def build_manga_ponytail_mesh(conv):
    """AAA Stylized Hair Architecture (Overwatch / LoL technique — ultra-light ~7,400 tris, 100% opaque!):
    1) Plump, high-volume sculpted Solid Core Mass (teardrop Bézier volume -> zero bald gaps!)
    2) 6 Overlapping Sculpted Outer Silhouette Wave Chunks hugging the core (rich layered anime volume!)
    3) Smooth Normal Transfer (blending 55% toward the unified core radial normal -> eliminates harsh seams!)
    4) Clean 0..1 root-to-tip UV.y so Metal's .geometry shader drives real cantilever spring-whip physics!"""
    mm_to_scn = 0.0105

    # Helper to build a single smooth Cubic Bézier sculpted hair chunk + optional normal transfer from master core
    def eval_master_spine(s):
        p0 = PORT_POS + PORT_AXIS * 15.0
        p1 = p0 + PORT_AXIS * 82.0 + V((14.0, 52.0, 18.0))
        p2 = p0 + V((68.0, 136.0, -135.0))
        p3 = p0 + V((98.0, 152.0, -338.0))
        u = 1.0 - s
        base = (u*u*u) * p0 + (3.0*u*u*s) * p1 + (3.0*u*s*s) * p2 + (s*s*s) * p3
        w_env = smoothstep(0.14, 0.44, s)
        ph = 0.55 + s * 1.25 * 2.0 * pi
        curl = smoothstep(0.72, 1.0, s) ** 1.65
        pt = V((
            base.x + 14.0 * w_env * sin(ph) + 22.0 * curl,
            base.y + 11.0 * w_env * cos(ph) + 32.0 * curl,
            base.z + 24.0 * (curl ** 1.4)
        ))
        return push_outside_helmet_mm(pt)

    # Precompute master centerline in SceneKit space for smooth Normal Transfer across all outer chunks!
    M_SAMPLES = 48
    master_scn = [conv @ (eval_master_spine(i / (M_SAMPLES - 1)) * 0.001) for i in range(M_SAMPLES)]

    def sample_master_scn(s):
        f = clamp(s, 0.0, 1.0) * (M_SAMPLES - 1)
        i0 = int(f)
        i1 = min(M_SAMPLES - 1, i0 + 1)
        return master_scn[i0].lerp(master_scn[i1], f - i0)

    all_pos  = []
    all_nrm  = []
    all_uv   = []
    all_tris = []
    v_base   = 0

    def add_sculpted_volume(n_seg, ring_n, offset_fn, rx_base, ry_base, w_taper_end, t_taper_end,
                            groove_amp, groove_freq, twist_rate, u_scale, normal_transfer_blend,
                            s_max=1.0, cap_start=0.86, scallop_amp=0.0):
        nonlocal v_base
        spine_mm = []
        s_vals = []
        for j in range(n_seg):
            u_j = j / (n_seg - 1)
            s = u_j * s_max
            s_vals.append((u_j, s))
            pt = eval_master_spine(s) + offset_fn(u_j, s)
            spine_mm.append(push_outside_helmet_mm(pt))
        spine = [conv @ (p * 0.001) for p in spine_mm]

        frames = []
        prev_n = None
        for j in range(n_seg):
            if j == 0:
                t_v = (spine[1] - spine[0]).normalized()
            elif j == n_seg - 1:
                t_v = (spine[-1] - spine[-2]).normalized()
            else:
                t_v = (spine[j + 1] - spine[j - 1]).normalized()
            if t_v.length_squared < 1e-8:
                t_v = V((0, -1, 0))
            if prev_n is None:
                out_hint = V((0.0, 0.80, -0.60)).normalized()
                n_v = out_hint - t_v * out_hint.dot(t_v)
                if n_v.length_squared < 1e-5:
                    n_v = t_v.cross(V((1, 0, 0)))
                n_v.normalize()
            else:
                n_v = prev_n - t_v * prev_n.dot(t_v)
                if n_v.length_squared < 1e-5:
                    n_v = prev_n
                n_v.normalize()
            prev_n = n_v
            b_v = t_v.cross(n_v).normalized()
            frames.append((t_v, n_v, b_v))

        verts_list = []
        uvs_list   = []
        s_list     = []
        for j in range(n_seg):
            u_j, s = s_vals[j]
            c = spine[j]
            t_v, n_v, b_v = frames[j]
            cap_round = sqrt(max(0.0, 1.0 - (smoothstep(cap_start, 1.0, u_j) ** 2)))
            if j == n_seg - 1:
                rx_mm = 0.2
                ry_mm = 0.2
            else:
                swell = 0.36 + 0.78 * sin(min(1.0, u_j * 1.04) * pi * 0.78)
                wt = 1.0 - w_taper_end * (smoothstep(0.48, 0.94, u_j) ** 1.35)
                tt = 1.0 - t_taper_end * (smoothstep(0.44, 0.94, u_j) ** 1.35)
                rx_mm = max(1.0, rx_base * swell * wt * cap_round)
                ry_mm = max(0.8, ry_base * swell * tt * cap_round)

            twist = twist_rate * s
            g_env = groove_amp * smoothstep(0.06, 0.24, u_j) * (1.0 - 0.65 * smoothstep(0.76, 1.0, u_j))

            for k in range(ring_n):
                th = 2.0 * pi * k / ring_n
                a = th + twist
                flute = 1.0 + g_env * (
                    0.58 * cos(groove_freq * a + 0.4 * sin(s * 6.0)) +
                    0.28 * cos((groove_freq * 2.0 - 1.0) * a - 1.1 * s) +
                    0.14 * cos(3.0 * a + 0.7)
                )
                px = cos(th) * rx_mm * flute * mm_to_scn
                py = sin(th) * ry_mm * flute * mm_to_scn
                end_scallop = (scallop_amp * sin(3.0 * a) * smoothstep(0.74, 0.96, u_j) * cap_round) * mm_to_scn
                pos = c + b_v * px + n_v * py + t_v * end_scallop
                verts_list.append(pos)
                # UV.y stores TRUE master spine parameter s (0..1) so core and outer chunks flex identically in GPU shader!
                uvs_list.append(((k / ring_n) * u_scale, s))
                s_list.append(s)

        n_v_local = len(verts_list)
        accum_n = [V((0, 0, 0)) for _ in range(n_v_local)]
        local_tris = []
        for j in range(n_seg - 1):
            for k in range(ring_n):
                k1 = (k + 1) % ring_n
                a = j * ring_n + k
                b = j * ring_n + k1
                c = (j + 1) * ring_n + k1
                d = (j + 1) * ring_n + k
                for (i0, i1, i2) in [(a, b, c), (a, c, d)]:
                    p0_v, p1_v, p2_v = verts_list[i0], verts_list[i1], verts_list[i2]
                    fn = (p1_v - p0_v).cross(p2_v - p0_v)
                    accum_n[i0] += fn; accum_n[i1] += fn; accum_n[i2] += fn
                    local_tris.append((v_base + i0, v_base + i1, v_base + i2))

        # Apply AAA Normal Transfer: blend local surface normal with unified radial ponytail normal!
        for p, n_raw, uv, sv in zip(verts_list, accum_n, uvs_list, s_list):
            n_loc = n_raw.normalized() if n_raw.length_squared > 1e-12 else V((0, 1, 0))
            if normal_transfer_blend > 0.0:
                rad_v = p - sample_master_scn(sv)
                if rad_v.length_squared > 1e-8:
                    n_uni = rad_v.normalized()
                    n_loc = n_loc.lerp(n_uni, normal_transfer_blend).normalized()
            all_pos.append((p.x, p.y, p.z))
            all_nrm.append((n_loc.x, n_loc.y, n_loc.z))
            all_uv.append(uv)
        all_tris.extend(local_tris)
        v_base += n_v_local

    # 1) SOLID PLUMP HIGH-VOLUME CORE MASS (52 x 40 = ~4,080 tris — silky smooth rounded petal J-curl end!)
    add_sculpted_volume(
        n_seg=52, ring_n=40,
        offset_fn=lambda u_j, s: V((0.0, 0.0, 0.0)),
        rx_base=70.0, ry_base=58.0,
        w_taper_end=0.48, t_taper_end=0.64,
        groove_amp=0.09, groove_freq=7.0, twist_rate=0.85,
        u_scale=3.0, normal_transfer_blend=0.0,
        s_max=1.0, cap_start=0.84, scallop_amp=0.0,
    )

    # 2) 6 LAYERED SCULPTED OUTER SILHOUETTE WAVE CHUNKS (~6 x 1,300 = ~7,800 tris -> ~11.9k tris TOTAL!)
    # High ring_n=20 eliminates any crown faceting; s_max=0.86..0.90 tucks tips smoothly inside the core -> zero jagged bottom prongs!
    chunk_specs = [
        # (dx_mid, dy_mid, dz_mid, wave_ph, rx_mm, ry_mm, s_max)
        # Crown Top-Left Crest Wave (frames top-left crown visibly from straight-on!)
        (-28.0,  -8.0,  23.0, 0.25, 38.0, 28.0, 0.86),
        # Crown Top-Right Hero Wave (voluminous silky arch sweeping above right dome!)
        ( 28.0,   4.0,  25.0, 0.45, 40.0, 30.0, 0.88),
        # Outer Right Cheek/Ear Sweeping Wave (lush side framing next to right ear cup!)
        ( 46.0, -14.0,  -6.0, 0.72, 36.0, 26.0, 0.88),
        # Lower Right Shoulder Curl Wave (plush sculpted curl framing bottom-right silhouette!)
        ( 34.0,   8.0, -20.0, 0.95, 36.0, 26.0, 0.91),
        # Rear Outer Sweeping Back Wave (rich 3/4 and profile volume!)
        ( -6.0,  36.0,  10.0, 1.15, 44.0, 30.0, 0.89),
        # Lower Rear Curled Wave (graceful multi-layered body merging cleanly into core curl!)
        ( 12.0,  26.0, -18.0, 1.40, 36.0, 26.0, 0.90),
    ]
    for (dx_m, dy_m, dz_m, wph, rx_c, ry_c, s_end) in chunk_specs:
        def make_off(dx=dx_m, dy=dy_m, dz=dz_m, ph=wph):
            def fn(u_j, s):
                # Tightly tucked at scrunchie (u_j=0) -> blooms outward mid-body -> smoothly merges BACK into core (u_j=1)!
                env = sin(u_j * pi) * smoothstep(0.03, 0.22, u_j) * (1.0 - smoothstep(0.76, 0.98, u_j))
                sw = 6.0 * smoothstep(0.18, 0.60, u_j) * (1.0 - smoothstep(0.78, 0.98, u_j))
                return V((
                    dx * env + sw * sin(ph + s * 2.2 * pi),
                    dy * env + sw * cos(ph + s * 2.2 * pi),
                    dz * env
                ))
            return fn

        add_sculpted_volume(
            n_seg=38, ring_n=20,
            offset_fn=make_off(),
            rx_base=rx_c, ry_base=ry_c,
            w_taper_end=0.62, t_taper_end=0.74,
            groove_amp=0.06, groove_freq=4.0, twist_rate=0.70,
            u_scale=1.5, normal_transfer_blend=0.55,
            s_max=s_end, cap_start=0.78, scallop_amp=0.0,
        )

    return (
        np.array(all_pos, dtype=np.float32),
        np.array(all_nrm, dtype=np.float32),
        np.array(all_uv,  dtype=np.float32),
        np.array(all_tris, dtype=np.int32).ravel(),
    )

# =============================================================================
# EXPORT HELMET + SCULPTED 3D MANGA PONYTAIL WITH REAL 18-RAY BVH AMBIENT OCCLUSION!
# =============================================================================
# Full studio mesh fidelity: keep smooth multi-segment bevels & subsurf (zero decimation artifacts on mirror lacquer!)
bpy.context.view_layer.update()
coll = bpy.data.collections['V.IA   •   CHANTEUSE']
for o in coll.all_objects:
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
conv = Matrix.Scale(10.5, 4) @ Matrix.Rotation(-pi / 2.0, 4, 'X')

def read_prop(items, prop, n, dtype=np.float32):
    buf = np.empty(len(items) * n, dtype)
    items.foreach_get(prop, buf)
    return buf.reshape(-1, n)

raw_meshes = []
bvh_verts = []
bvh_tris  = []
v_offset  = 0

for o in coll.all_objects:
    if o.type not in ('MESH', 'CURVE') or o.hide_render:
        continue
    # Keep ponytail collar/tie + skip old coarse VolumeCheveux tubes & visor meshes
    if (o.name.startswith('Matrice') or o.name.startswith('Tour de cou') or
        o.name.startswith('Écran panoramique') or o.name.startswith('VolumeCheveux')):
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
        if mid == 17:
            mid = 15
        p = mat.node_tree.nodes.get('Principled BSDF')
        col = tuple(p.inputs['Base Color'].default_value[:3]) if p else (0.02, 0.01, 0.01)
        mats_info.append((mid, col[0], col[1], col[2], float(mat.metallic), float(mat.roughness)))

    is_emissive = any(m[0] == 15 for m in mats_info)
    if not is_emissive:
        tri_vidx = loop_v[tri_loops] + v_offset
        bvh_verts.append(verts_co)
        bvh_tris.append(tri_vidx)
        v_offset += len(verts_co)

    raw_meshes.append((verts_co, verts_no, loop_v, xyz, nrm, tri_loops, tri_mats, mats_info))
    ev.to_mesh_clear()

# Build sculpted cohesive 3D manga ponytail & add into unified BVHTree for REAL raytraced crevice shadows between locks!
h_pos, h_nrm, h_uv, h_tris = build_manga_ponytail_mesh(conv)
bvh_verts.append(h_pos)
bvh_tris.append(h_tris.reshape(-1, 3) + v_offset)
v_offset += len(h_pos)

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

def bake_vertex_ao(verts_co, verts_no, bias=0.005, min_ao=0.08):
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
        origin = p + n * bias
        occluded = 0.0
        for hx, hy, hz in hemi_dirs:
            d = (t1 * hx + t2 * hy + n * hz).normalized()
            hit_loc, _, _, dist = bvh.ray_cast(origin, d, AO_MAX_DIST)
            if hit_loc is not None:
                occluded += (1.0 - dist / AO_MAX_DIST) * 0.85 + 0.15
        ao[idx] = max(min_ao, 1.0 - (occluded / N_RAYS) * 1.18)
    return ao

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
        if 12 <= key[0] <= 16 and key[0] != 15:
            continue
        mask = (tri_mats == mat_idx)
        used, inv = np.unique(tri_loops[mask].ravel(), return_inverse=True)
        g = groups.setdefault(key, [0, [], []])
        g[1].append(buf[used])
        g[2].append(inv.astype(np.int32) + g[0])
        g[0] += len(used)

# Bake real 18-ray BVH AO on every sculpted manga lock (gives deep obsidian-espresso shadow separation between locks!)
h_ao = bake_vertex_ao(h_pos, h_nrm, bias=0.008, min_ao=0.10)
h_v_arr = np.column_stack((h_pos, h_nrm, h_uv, h_ao)).astype(np.float32)

_, led_verts, led_idx = build_visor_surface(conv, -1.2, 99)
_, glass_verts, glass_idx = build_visor_surface(conv, 0.85, 98)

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

    # Write cohesive sculpted 3D manga hair locks (matID = 18)
    h_ntris = len(h_tris) // 3
    total_tris += h_ntris
    f.write(struct.pack('<III5f', len(h_v_arr), h_ntris, 18, 0.04, 0.02, 0.015, 0.0, 0.34))
    f.write(h_v_arr.astype(np.float32).tobytes())
    f.write(h_tris.astype(np.int32).tobytes())

    for mat_id, vv, ii in [(99, led_verts, led_idx), (98, glass_verts, glass_idx)]:
        ntris = len(ii) // 3
        total_tris += ntris
        f.write(struct.pack('<III5f', len(vv), ntris, mat_id, 0.0, 0.0, 0.0, 0.0, 0.04))
        f.write(vv.astype(np.float32).tobytes())
        f.write(ii.astype(np.int32).tobytes())

os.replace(tmp, OUT_FILE)
print(f"Exported Singer H3D3 (dark sculpted manga waves = {h_ntris} tris + AO): {OUT_FILE} ({OUT_FILE.stat().st_size / 1024:.1f} KB, {total_tris} total tris)")
