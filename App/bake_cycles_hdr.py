"""Bake a 2K (2048x1024) automotive-photography obsidian Studio.hdr directly in Blender Cycles.
Long, razor-sharp vertical studio softboxes (cyan-left, violet-magenta-right) with soft natural
gradient falloff wrap smoothly from crown to jaw — zero short plastic blobs, zero center bars!"""
import bpy, math
from math import radians as rad
from mathutils import Vector as V
from pathlib import Path

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene

# Pure pitch-black obsidian studio room
world = bpy.data.worlds.new('AutomotiveStudio')
sc.world = world
world.use_nodes = True
bg = world.node_tree.nodes['Background']
bg.inputs[0].default_value = (0.0005, 0.0008, 0.0016, 1.0)

def add_softbox(name, pos, target, w, h, energy, col):
    # Use a real glowing plane with soft edge falloff (gradient texture) for true luxury photography softboxes!
    mesh = bpy.data.meshes.new(name)
    hw, hh = w * 0.5, h * 0.5
    mesh.from_pydata([(-hw, -hh, 0), (hw, -hh, 0), (hw, hh, 0), (-hw, hh, 0)], [], [(0, 1, 2, 3)])
    uv_layer = mesh.uv_layers.new(name='UVMap')
    for loop, uv in zip(mesh.loops, [(0, 0), (1, 0), (1, 1), (0, 1)]):
        uv_layer.data[loop.index].uv = uv
    obj = bpy.data.objects.new(name, mesh)
    sc.collection.objects.link(obj)
    obj.location = V(pos)
    obj.rotation_euler = (V(target) - V(pos)).to_track_quat('-Z', 'Y').to_euler()

    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    em  = nt.nodes.new('ShaderNodeEmission')
    em.inputs['Color'].default_value = (*col, 1.0)

    # Smooth photographic softbox feathering: crisp bright center core tapering gracefully at edges!
    tc  = nt.nodes.new('ShaderNodeTexCoord')
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    nt.links.new(tc.outputs['UV'], sep.inputs['Vector'])

    # Horizontal & vertical distance from center (0..0.5)
    def axis_mask(sock, power):
        sub = nt.nodes.new('ShaderNodeMath'); sub.operation = 'SUBTRACT'; sub.inputs[1].default_value = 0.5
        ab  = nt.nodes.new('ShaderNodeMath'); ab.operation = 'ABSOLUTE'
        mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'; mul.inputs[1].default_value = 2.0
        inv = nt.nodes.new('ShaderNodeMath'); inv.operation = 'SUBTRACT'; inv.inputs[0].default_value = 1.0
        clm = nt.nodes.new('ShaderNodeMath'); clm.operation = 'MAXIMUM'; clm.inputs[1].default_value = 0.0
        pw  = nt.nodes.new('ShaderNodeMath'); pw.operation = 'POWER'; pw.inputs[1].default_value = power
        nt.links.new(sock, sub.inputs[0])
        nt.links.new(sub.outputs[0], ab.inputs[0])
        nt.links.new(ab.outputs[0], mul.inputs[0])
        nt.links.new(mul.outputs[0], inv.inputs[1])
        nt.links.new(inv.outputs[0], clm.inputs[0])
        nt.links.new(clm.outputs[0], pw.inputs[0])
        return pw.outputs[0]

    mx = axis_mask(sep.outputs['X'], 0.65)  # Sharp architectural side edge
    my = axis_mask(sep.outputs['Y'], 1.45)  # Silky long vertical taper top-to-bottom!
    prod = nt.nodes.new('ShaderNodeMath'); prod.operation = 'MULTIPLY'
    gain = nt.nodes.new('ShaderNodeMath'); gain.operation = 'MULTIPLY'; gain.inputs[1].default_value = energy
    nt.links.new(mx, prod.inputs[0])
    nt.links.new(my, prod.inputs[1])
    nt.links.new(prod.outputs[0], gain.inputs[0])
    nt.links.new(gain.outputs[0], em.inputs['Strength'])
    nt.links.new(em.outputs['Emission'], out.inputs['Surface'])
    mesh.materials.append(mat)

def add_curved_rim_arch(name, theta_min_deg, theta_max_deg, alpha_min_deg, alpha_max_deg, radius, energy):
    """Build a smooth curved photographic rim-light cyclorama behind the helmet (+Y hemisphere)
    so grazing Fresnel reflections trace the ENTIRE top crown silhouette cleanly against pure black!
    theta: angle around the +Y axis (-90° = Left/-X, 0° = Top/+Z, +90° = Right/+X)
    alpha: angular distance from straight-back +Y axis (small alpha = razor outer silhouette rim!)"""
    n_u = 48
    n_v = 12
    verts = []
    faces = []
    uvs = []
    for iv in range(n_v + 1):
        v = iv / n_v
        a = rad(alpha_min_deg + (alpha_max_deg - alpha_min_deg) * v)
        y = radius * math.cos(a)
        r_xz = radius * math.sin(a)
        for iu in range(n_u + 1):
            u = iu / n_u
            th = rad(theta_min_deg + (theta_max_deg - theta_min_deg) * u)
            x = r_xz * math.sin(th)
            z = r_xz * math.cos(th)
            verts.append((x, y, z))
            uvs.append((u, v))
    stride = n_u + 1
    for iv in range(n_v):
        for iu in range(n_u):
            a0 = iv * stride + iu
            a1 = a0 + 1
            b0 = (iv + 1) * stride + iu
            b1 = b0 + 1
            faces.append((a0, b0, b1, a1))

    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    uv_layer = mesh.uv_layers.new(name='UVMap')
    for poly in mesh.polygons:
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            uv_layer.data[li].uv = uvs[vi]
    obj = bpy.data.objects.new(name, mesh)
    sc.collection.objects.link(obj)

    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    em  = nt.nodes.new('ShaderNodeEmission')
    tc  = nt.nodes.new('ShaderNodeTexCoord')
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    nt.links.new(tc.outputs['UV'], sep.inputs['Vector'])

    # Color gradient along the arch: Electric Cyan (left) -> Cool Platinum Ice (crown apex) -> Violet Magenta (right)
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    elts = ramp.color_ramp.elements
    elts[0].position = 0.05; elts[0].color = (0.14, 0.66, 1.00, 1.0)
    elts[1].position = 0.95; elts[1].color = (0.86, 0.25, 1.00, 1.0)
    e_mid = elts.new(0.50); e_mid.color = (0.58, 0.76, 1.00, 1.0)
    e_l   = elts.new(0.28); e_l.color   = (0.28, 0.72, 1.00, 1.0)
    e_r   = elts.new(0.72); e_r.color   = (0.76, 0.44, 1.00, 1.0)
    nt.links.new(sep.outputs['X'], ramp.inputs['Fac'])
    nt.links.new(ramp.outputs['Color'], em.inputs['Color'])

    # Smooth photographic feathering across both U (ends) and V (thickness)
    def axis_mask(sock, power):
        sub = nt.nodes.new('ShaderNodeMath'); sub.operation = 'SUBTRACT'; sub.inputs[1].default_value = 0.5
        ab  = nt.nodes.new('ShaderNodeMath'); ab.operation = 'ABSOLUTE'
        mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'; mul.inputs[1].default_value = 2.0
        inv = nt.nodes.new('ShaderNodeMath'); inv.operation = 'SUBTRACT'; inv.inputs[0].default_value = 1.0
        clm = nt.nodes.new('ShaderNodeMath'); clm.operation = 'MAXIMUM'; clm.inputs[1].default_value = 0.0
        pw  = nt.nodes.new('ShaderNodeMath'); pw.operation = 'POWER'; pw.inputs[1].default_value = power
        nt.links.new(sock, sub.inputs[0])
        nt.links.new(sub.outputs[0], ab.inputs[0])
        nt.links.new(ab.outputs[0], mul.inputs[0])
        nt.links.new(mul.outputs[0], inv.inputs[1])
        nt.links.new(inv.outputs[0], clm.inputs[0])
        nt.links.new(clm.outputs[0], pw.inputs[0])
        return pw.outputs[0]

    mu = axis_mask(sep.outputs['X'], 0.45)  # Strong all the way across the top arch, gentle fade at temples
    mv = axis_mask(sep.outputs['Y'], 1.35)  # Silky gradient across rim thickness
    prod = nt.nodes.new('ShaderNodeMath'); prod.operation = 'MULTIPLY'
    gain = nt.nodes.new('ShaderNodeMath'); gain.operation = 'MULTIPLY'; gain.inputs[1].default_value = energy
    nt.links.new(mu, prod.inputs[0])
    nt.links.new(mv, prod.inputs[1])
    nt.links.new(prod.outputs[0], gain.inputs[0])
    nt.links.new(gain.outputs[0], em.inputs['Strength'])
    nt.links.new(em.outputs['Emission'], out.inputs['Surface'])
    mesh.materials.append(mat)

# Long architectural car-studio light ribbons (wrapping gracefully from crown down to chin!)
# Blender coords: -X = Left (Cyan), +X = Right (Magenta), -Y = Front, +Y = Back
add_softbox('Cyan_Main',      (-0.62,  0.18,  0.12), (0, 0, 0), 0.14, 1.55, 11.0, (0.14, 0.62, 1.00))
add_softbox('Cyan_Crown',     (-0.48,  0.22,  0.62), (0, 0, 0), 0.16, 0.72,  5.4, (0.20, 0.68, 1.00))
add_softbox('Cyan_LowJaw',    (-0.55,  0.10, -0.52), (0, 0, 0), 0.22, 0.55,  4.2, (0.16, 0.58, 1.00))

add_softbox('Magenta_Main',   ( 0.62,  0.18,  0.12), (0, 0, 0), 0.14, 1.55, 10.2, (0.84, 0.24, 1.00))
add_softbox('Magenta_Crown',  ( 0.48,  0.22,  0.62), (0, 0, 0), 0.16, 0.72,  5.0, (0.80, 0.30, 1.00))
add_softbox('Magenta_LowJaw', ( 0.55,  0.10, -0.52), (0, 0, 0), 0.22, 0.55,  3.8, (0.82, 0.26, 1.00))

# Curved studio roofline rim arch behind the crown (+Y): razor-crisp, zero-bloom Fresnel contour separating the top skull cleanly from pure black!
add_curved_rim_arch('Crown_Rim_Silhouette', -80.0, 80.0,  5.0, 24.0, 1.15, 1.75)
# Whisper-subtle overhead sculpting scrim: reveals dome curvature and twin machined panel seams without washing out obsidian black
add_curved_rim_arch('Crown_Sculpt_Halo',    -56.0, 56.0, 26.0, 54.0, 1.15, 0.80)

# 2K Equirectangular Panoramic Camera aligned 1:1 with SceneKit IBL (Z = +90°)
cam_data = bpy.data.cameras.new('PanoHDR')
cam_data.type = 'PANO'
cam_data.panorama_type = 'EQUIRECTANGULAR'
cam_obj = bpy.data.objects.new('PanoHDR', cam_data)
sc.collection.objects.link(cam_obj)
cam_obj.location = (0, 0, 0)
cam_obj.rotation_euler = (rad(90.0), 0.0, rad(90.0))
sc.camera = cam_obj

sc.render.engine = 'CYCLES'
sc.cycles.samples = 16
sc.cycles.use_denoising = False
sc.render.resolution_x = 2048
sc.render.resolution_y = 1024
sc.render.resolution_percentage = 100
sc.render.image_settings.file_format = 'HDR'
sc.render.image_settings.color_mode = 'RGB'

out_hdr = Path(__file__).resolve().parent / "Resources" / "Studio.hdr"
sc.render.filepath = str(out_hdr)
bpy.ops.render.render(write_still=True)
print("Baked 2K Automotive Studio HDR:", out_hdr)
