"""Monta a Marota no Blender a partir de interface/mascote.json e renderiza as camadas do overlay.

Pelo MCP do Blender ou sem ele:
    blender -b --factory-startup --python mascote/blender/montar.py -- [--render] [--salvar]

O que monta:
- corpo: superelipsoide (o squircle do desenho com volume de almofada), plástico/vidro fosco grafite;
- olhos, sobrancelha e boca: peças separadas, levemente em relevo sobre a superfície, emissivas em âmbar,
  com uma shape key por expressão (mesma contagem de pontos do desenho), para animar à mão;
- luz suave (área grande em cima à esquerda, preenchimento, recorte frio atrás) e uma parede atrás que
  só recebe a sombra (fundo transparente);
- o anel âmbar do pedido (coleção "pedindo"), um tubo emissivo em volta do corpo.

Renders (mascote/render/), 640×640, câmera ortográfica de frente; pixel = coordenada do desenho + 64:
- corpo.png: só o corpo, com sombra (a camada do overlay; o anel do pedido o overlay desenha ao vivo);
- marota-<expressão>.png: as 6 expressões completas;
- marota-3d.png: três quartos, para ver o volume.
"""
import math
import os
import sys

import bpy
import bmesh
from mathutils import Vector

AQUI = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.environ.get("MAROTA_BLENDER", "")
RAIZ = os.path.dirname(AQUI)
sys.path.insert(0, RAIZ)
import marota as M  # noqa: E402  (mascote/marota.py)

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
m = M.carregar()
COR = m["cores"]
C = m["corpo"]
A, B = C["largura"] / 200, C["altura"] / 200          # semi-eixos em unidades (100 px = 1)
PROF = 0.95                                            # semi-profundidade do corpo
N_FRENTE, N_PROF = C["expoente"], 2.6                  # squircle de frente; perfil de almofada


def hexcor(h, a=1.0):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)) + (a,)


def lin(c):  # sRGB → linear (o Blender trabalha em linear)
    return tuple(((x + 0.055) / 1.055) ** 2.4 if x > 0.04045 else x / 12.92 for x in c[:3]) + c[3:]


def g(t, p):
    return math.copysign(abs(t) ** p, t)


def para3d(x, y):
    """Coordenada do desenho (px, y para baixo) → plano da frente (X, Z) do Blender."""
    return (x - C["cx"]) / 100, -(y - C["cy"]) / 100


def frente(X, Z):
    """Y da superfície da frente do corpo nesse ponto (a câmera olha de -Y)."""
    s = (abs(X / A) ** N_FRENTE + abs(Z / B) ** N_FRENTE) ** (1 / N_FRENTE)
    s = min(s, 0.999)
    cos_e = s ** (N_PROF / 2)
    sin_e = math.sqrt(max(0.0, 1 - cos_e * cos_e))
    return -PROF * sin_e ** (2 / N_PROF)


# ------------------------------------------------------------------ cena limpa
def limpar():
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    for col in list(bpy.data.collections):
        bpy.data.collections.remove(col)
    for blocos in (bpy.data.meshes, bpy.data.materials, bpy.data.lights, bpy.data.cameras):
        for b in list(blocos):
            blocos.remove(b)


def colecao(nome):
    col = bpy.data.collections.new(nome)
    bpy.context.scene.collection.children.link(col)
    return col


def material_corpo():
    mat = bpy.data.materials.new("corpo grafite")
    mat.use_nodes = True
    p = mat.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = lin(hexcor(COR["corpo"]))
    p.inputs["Roughness"].default_value = 0.42
    p.inputs["Coat Weight"].default_value = 0.65
    p.inputs["Coat Roughness"].default_value = 0.18
    p.inputs["Specular IOR Level"].default_value = 0.5
    return mat


def material_ambar():
    """Emissão pura na cor exata (com a vista Standard, sai #f2a93b no PNG)."""
    mat = bpy.data.materials.new("traço âmbar")
    mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        if n.type != "OUTPUT_MATERIAL":
            nt.nodes.remove(n)
    saida = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = lin(hexcor(COR["ambar"]))
    em.inputs["Strength"].default_value = 1.0
    nt.links.new(em.outputs[0], saida.inputs["Surface"])
    return mat


# ------------------------------------------------------------------ corpo
def corpo(col):
    nu, nv = 128, 48                                   # volta (squircle) × profundidade
    bm = bmesh.new()
    anel = []
    for j in range(1, nv):                             # sem os polos; tampas fechadas depois
        eta = -math.pi / 2 + math.pi * j / nv
        k, Y = g(math.cos(eta), 2 / N_PROF), PROF * g(math.sin(eta), 2 / N_PROF)
        linha = []
        for i in range(nu):
            w = 2 * math.pi * i / nu
            X, Z = A * g(math.cos(w), 2 / N_FRENTE) * k, B * g(math.sin(w), 2 / N_FRENTE) * k
            linha.append(bm.verts.new((X, Y, Z)))
        anel.append(linha)
    for j in range(len(anel) - 1):
        for i in range(nu):
            a, b = anel[j][i], anel[j][(i + 1) % nu]
            c, d = anel[j + 1][(i + 1) % nu], anel[j + 1][i]
            bm.faces.new((a, b, c, d))
    for linha, y in ((anel[0], -PROF), (anel[-1], PROF)):
        centro = bm.verts.new((0, y, 0))
        for i in range(nu):
            bm.faces.new((linha[i], linha[(i + 1) % nu], centro) if y > 0 else (centro, linha[(i + 1) % nu], linha[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new("corpo")
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    ob = bpy.data.objects.new("corpo", me)
    col.objects.link(ob)
    ob.data.materials.append(material_corpo())
    mod = ob.modifiers.new("suave", "SUBSURF")
    mod.levels = mod.render_levels = 1
    return ob


# ------------------------------------------------------------------ traços com shape keys
ESPESSURA = 0.035   # relevo do traço sobre a superfície


def plano(contorno):
    """Y da frente da peça: um plano à frente do ponto mais saliente do corpo sob ela (borda e centro).

    No corpo redondo a superfície abaula no meio da peça; com a frente plana assim, o corpo não a atravessa."""
    X = [para3d(x, y)[0] for x, y in contorno]
    Z = [para3d(x, y)[1] for x, y in contorno]
    amostras = [frente(a, b) for a, b in zip(X, Z)] + [frente(sum(X) / len(X), sum(Z) / len(Z))]
    return min(amostras) - ESPESSURA


def malha_traco(nome, contorno, col, mat):
    """Uma peça plana (frente + verso + lados) a partir de um contorno fechado, colada na frente do corpo."""
    bm = bmesh.new()
    frente_v, verso_v = [], []
    y0 = plano(contorno)
    for x, y in contorno:
        X, Z = para3d(x, y)
        frente_v.append(bm.verts.new((X, y0, Z)))
        verso_v.append(bm.verts.new((X, frente(X, Z) + 0.02, Z)))
    n = len(contorno)
    bm.faces.new(frente_v)
    bm.faces.new(list(reversed(verso_v)))
    for i in range(n):
        bm.faces.new((frente_v[i], verso_v[i], verso_v[(i + 1) % n], frente_v[(i + 1) % n]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    me = bpy.data.meshes.new(nome)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(nome, me)
    col.objects.link(ob)
    ob.data.materials.append(mat)
    return ob


def posicoes(contorno):
    out = []
    y0 = plano(contorno)
    for x, y in contorno:
        X, Z = para3d(x, y)
        out.append((X, y0, Z))
    for x, y in contorno:
        X, Z = para3d(x, y)
        out.append((X, frente(X, Z) + 0.02, Z))
    return out


NOMES = ["olho esquerdo", "olho direito", "sobrancelha", "boca"]


def tracos(col):
    mat = material_ambar()
    base = M.tracos(m, "repouso", piscar=(1.0, 1.0))
    obs = [malha_traco(n, c, col, mat) for n, c in zip(NOMES, base)]
    for ob in obs:
        ob.shape_key_add(name="Basis", from_mix=False)
    for nome in m["expressoes"]:
        formas = M.tracos(m, nome)
        for ob, contorno in zip(obs, formas):
            sk = ob.shape_key_add(name=nome, from_mix=False)
            for v, p in zip(sk.data, posicoes(contorno)):
                v.co = p
    # extra para animar a fala: a boca aberta no máximo a partir de "falando"
    sk = obs[3].shape_key_add(name="falando · boca aberta", from_mix=False)
    for v, p in zip(sk.data, posicoes(M.tracos(m, "falando", nivel=0.6)[3])):
        v.co = p
    return obs


def expressao(obs, nome):
    for ob in obs:
        for kb in ob.data.shape_keys.key_blocks[1:]:
            kb.value = 1.0 if kb.name == nome else 0.0


# ------------------------------------------------------------------ luz, sombra, câmera
def luz(col, nome, loc, rot, energia, tamanho, cor=(1, 1, 1)):
    ld = bpy.data.lights.new(nome, "AREA")
    ld.energy, ld.size, ld.color = energia, tamanho, cor
    ob = bpy.data.objects.new(nome, ld)
    ob.location, ob.rotation_euler = loc, [math.radians(a) for a in rot]
    col.objects.link(ob)
    return ob


def apontar(ob, alvo=(0, 0, 0)):
    d = Vector(alvo) - ob.location
    ob.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


def anel(col):
    """pedindo: um anel âmbar em volta do corpo (tubo emissivo na linha da silhueta), sem sombra."""
    a = m["anel"]
    d = (a["folga"] + a["espessura"] / 2) / 100
    cu = bpy.data.curves.new("anel", "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = a["espessura"] / 200
    cu.bevel_resolution = 4
    sp = cu.splines.new("POLY")
    pts = M.superelipse(0, 0, A + d, B + d, N_FRENTE, 192)
    sp.points.add(len(pts) - 1)
    for p, (x, z) in zip(sp.points, pts):
        p.co = (x, 0, -z, 1)
    sp.use_cyclic_u = True
    ob = bpy.data.objects.new("anel", cu)
    ob.data.materials.append(bpy.data.materials["traço âmbar"])
    ob.visible_shadow = False
    col.objects.link(ob)
    return ob


def palco(col, col_pedindo):
    k = luz(col, "chave", (-2.8, -5.0, 4.0), (0, 0, 0), 1000, 8.0)
    apontar(k)
    # preenchimento fraco e largo: um reflexo grande e duro aqui lavava a borda direita
    f = luz(col, "preenchimento", (4.5, -3.0, -0.5), (0, 0, 0), 60, 10.0, (0.85, 0.9, 1.0))
    apontar(f)
    r = luz(col, "recorte", (2.5, 3.5, 3.0), (0, 0, 0), 110, 4.0, (0.75, 0.82, 1.0))
    apontar(r)
    anel(col_pedindo)
    # parede logo atrás: só recebe sombra (fundo transparente); perto, a sombra fica curta e cabe no quadro
    bpy.ops.mesh.primitive_plane_add(size=20, location=(0, PROF + 0.06, 0), rotation=(math.radians(90), 0, 0))
    parede = bpy.context.active_object
    parede.name = "sombra (parede)"
    parede.is_shadow_catcher = True
    for c in parede.users_collection:
        c.objects.unlink(parede)
    col.objects.link(parede)
    cam_d = bpy.data.cameras.new("frente")
    cam_d.type = "ORTHO"
    cam_d.ortho_scale = 6.4
    cam = bpy.data.objects.new("câmera de frente", cam_d)
    cam.location = (0, -10, para3d(256, 256)[1])
    cam.rotation_euler = (math.radians(90), 0, 0)
    col.objects.link(cam)
    cam3 = bpy.data.cameras.new("três quartos")
    cam3.lens = 70
    c3 = bpy.data.objects.new("câmera três quartos", cam3)
    c3.location = (-6.5, -8.5, 3.2)
    col.objects.link(c3)
    apontar(c3, (0, 0, -0.1))
    return cam, c3


def render_cfg(cena):
    cena.render.engine = "CYCLES"
    cena.cycles.samples = int(os.environ.get("MAROTA_AMOSTRAS", "96"))
    cena.cycles.use_denoising = True
    cena.render.film_transparent = True
    cena.render.resolution_x = cena.render.resolution_y = 640
    cena.render.image_settings.file_format = "PNG"
    cena.render.image_settings.color_mode = "RGBA"
    cena.view_settings.view_transform = "Standard"   # cores exatas do marota.json
    cena.view_settings.look = "None"
    try:
        cena.cycles.device = "GPU"
    except Exception:
        pass


def montar():
    limpar()
    cena = bpy.context.scene
    cena.name = "Marota"
    cena.world = cena.world or bpy.data.worlds.new("mundo")
    cena.world.use_nodes = True
    bg = cena.world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.02, 0.022, 0.03, 1)
        bg.inputs["Strength"].default_value = 0.6
    col_m = colecao("Marota")
    col_t = colecao("traços")
    col_p = colecao("palco")
    col_ped = colecao("pedindo")
    ob_corpo = corpo(col_m)
    obs = tracos(col_t)
    cam, cam3 = palco(col_p, col_ped)
    cena.camera = cam
    render_cfg(cena)
    expressao(obs, "repouso")
    return cena, ob_corpo, obs, cam, cam3, col_t, col_ped


def esconder(col, sim):
    col.hide_render = sim
    col.hide_viewport = sim


def aparar(caminho):
    """Some com a sombra antes da borda do quadro: alfa vai a zero suavemente fora do squircle do corpo.

    Sem isso a sombra (e o pouco que o shadow catcher pega do ambiente) faz uma caixa visível no overlay."""
    import numpy as np
    img = bpy.data.images.load(caminho, check_existing=False)
    w, h = img.size
    px = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(px)
    px = px.reshape(h, w, 4)
    ys, xs = np.mgrid[0:h, 0:w]
    dx = (xs + 0.5 - (C["cx"] + 64)) / (C["largura"] / 2)
    dy = ((h - 1 - ys) + 0.5 - (C["cy"] + 64)) / (C["altura"] / 2)        # as linhas do Blender vêm de baixo
    s = (np.abs(dx) ** N_FRENTE + np.abs(dy) ** N_FRENTE) ** (1 / N_FRENTE)
    t = np.clip((s - 1.14) / (1.55 - 1.14), 0, 1)   # depois do anel do pedido, antes da borda do quadro
    px[..., 3] *= 1 - t * t * (3 - 2 * t)
    img.pixels.foreach_set(px.ravel())
    img.filepath_raw = caminho
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def renderizar(cena, obs, cam, cam3, col_t, col_ped):
    pasta = os.path.join(RAIZ, "render")
    os.makedirs(pasta, exist_ok=True)

    def foto(nome):
        cena.render.filepath = os.path.join(pasta, nome)
        bpy.ops.render.render(write_still=True)
        if cena.camera == cam:
            aparar(cena.render.filepath)


    cena.camera = cam
    esconder(col_ped, True)
    esconder(col_t, True)
    foto("corpo.png")
    esconder(col_ped, True)
    esconder(col_t, False)
    for nome in m["expressoes"]:
        expressao(obs, nome)
        esconder(col_ped, nome != "pedindo")
        foto(f"marota-{nome}.png")
    esconder(col_ped, True)
    expressao(obs, "repouso")
    cena.camera = cam3
    foto("marota-3d.png")
    cena.camera = cam


cena, ob_corpo, obs, cam, cam3, col_t, col_ped = montar()
if "--render" in ARGS:
    renderizar(cena, obs, cam, cam3, col_t, col_ped)
if "--salvar" in ARGS:
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(AQUI, "marota.blend"))
print("marota montada:", [o.name for o in obs], "shape keys:", [k.name for k in obs[3].data.shape_keys.key_blocks])
