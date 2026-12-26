"""Samar's celebrations, drawn as Lottie: a full-screen show (5 s) and a light loop over the room (4 s).

    python tools/make_party_art.py backend/src/art/parties

Every shape here is original. The team can replace any of them from the dashboard (Catalog → الاحتفالات)
with another Lottie, an SVG or a moving picture.
"""
import json, math, os, random, sys
sys.path.insert(0, os.path.dirname(__file__))
import lottie_help as lh
from lottie_help import S, A, hexc, tr, el, rc, poly, curve, star, fl, gf, st, gr

W, H = 360, 640
CX, CY = 180, 300


def G(items, t=None):
    """Groups bottom-first (reversed: Lottie draws the first on top); plain shapes then strokes then fills."""
    if any(i.get('ty') == 'gr' for i in items):
        return gr(list(reversed(items)), t)
    shapes = [i for i in items if i.get('ty') not in ('fl', 'gf', 'st', 'gs')]
    strokes = [i for i in items if i.get('ty') in ('st', 'gs')]
    fills = [i for i in items if i.get('ty') in ('fl', 'gf')]
    return gr(shapes + strokes + fills, t)


def smooth(pts, k=0.33, closed=True):
    n = len(pts); v, i, o = [], [], []
    for j in range(n):
        p0 = pts[j - 1] if closed or j > 0 else pts[j]
        p2 = pts[(j + 1) % n] if closed or j < n - 1 else pts[j]
        tx, ty = (p2[0] - p0[0]) * k / 2, (p2[1] - p0[1]) * k / 2
        v.append(list(pts[j])); i.append([-tx, -ty]); o.append([tx, ty])
    return curve(v, i, o, closed)


def rgf(c1, c2, r, a1=1.0, a2=0.0, center=(0, 0)):
    """A radial gradient that can fade to transparent."""
    a, b = hexc(c1), hexc(c2)
    return {"ty": "gf", "o": S(100), "r": 1, "t": 2, "s": S(list(center)), "e": S([center[0] + r, center[1]]), "h": S(0), "a": S(0),
            "g": {"p": 2, "k": S([0, a[0], a[1], a[2], 1, b[0], b[1], b[2], 0, a1, 1, a2])}}


def lin(frames, dims=3):
    """Linear keyframes [(t, value)]: steady motion with no easing."""
    ks = []
    for j, (t, v) in enumerate(frames):
        k = {"t": t, "s": v if isinstance(v, list) else [v]}
        if j < len(frames) - 1:
            n = len(k["s"])
            k["i"] = {"x": [1] * n, "y": [1] * n}; k["o"] = {"x": [0] * n, "y": [0] * n}
        ks.append(k)
    return {"a": 1, "k": ks}


def lay(name, items, p=(CX, CY), s=None, r=None, o=None, ip=0, op=None, pos=None):
    L = lh.layer(name, [G(items)], p, s=s, r=r, o=o)
    if pos is not None: L["ks"]["p"] = pos
    L["ip"] = ip; L["op"] = op if op is not None else lh.END
    return L


def doc(name, layers):
    return {"v": "5.7.4", "fr": 30, "ip": 0, "op": lh.END, "w": W, "h": H, "nm": name, "ddd": 0, "assets": [], "layers": list(reversed(layers))}


def show_fade(t_in=0, hold_to=None, t_out=None):
    end = lh.END
    t_out = t_out or end
    hold_to = hold_to or end - 18
    return A([(t_in, 0), (t_in + 8, 100), (hold_to, 100), (t_out, 0)])


def pop(t0=6, peak=114, rest=100, end_scale=None):
    frames = [(0, [0, 0, 100]), (t0, [0, 0, 100]), (t0 + 10, [peak, peak, 100]), (t0 + 17, [rest, rest, 100])]
    if end_scale:
        frames.append((lh.END, [end_scale, end_scale, 100]))
    return A(frames)


def breathe(lo=100, hi=106, period=30, start=24):
    frames = [(0, [lo, lo, 100])]
    t = start; up = True
    while t < lh.END:
        v = hi if up else lo
        frames.append((t, [v, v, 100])); t += period // 2; up = not up
    return A(frames)


def swing(deg=8, period=40, start=0):
    frames = []; t = start; s = 1
    while t <= lh.END:
        frames.append((t, s * deg)); t += period // 2; s = -s
    return A(frames)


def flicker(period=6):
    frames = []; t = 0; k = 0
    while t <= lh.END:
        v = [100, 100, 100] if k % 2 == 0 else [86, 112, 100]
        frames.append((t, v)); t += period; k += 1
    return A(frames)


# ---------------------------------------------------------------- background pieces
def glow(c, r=260, a=.75, p=(CX, CY)):
    return lay('glow', [el(r * 2), rgf(c, c, r, a, 0)], p, s=breathe(96, 108, 60, 10), o=show_fade())


def rays(c, n=18, length=520, p=(CX, CY), op=24):
    shapes = []
    for k in range(n):
        a = k * 2 * math.pi / n
        a1, a2 = a - .055, a + .055
        shapes.append(G([poly([(0, 0), (length * math.cos(a1), length * math.sin(a1)), (length * math.cos(a2), length * math.sin(a2))]), fl(c, 100)]))
    return lay('rays', shapes, p, r=lin([(0, 0), (lh.END, 40)]), o=A([(0, 0), (10, op), (lh.END - 18, op), (lh.END, 0)]))


def twinkles(colors, n=16, seed=3, area=(20, 40, 340, 600), size=(4, 9)):
    rnd = random.Random(seed); out = []
    for k in range(n):
        x, y = rnd.uniform(area[0], area[2]), rnd.uniform(area[1], area[3])
        t0 = rnd.randint(0, 40); s = rnd.uniform(*size)
        frames = [(0, [0, 0, 100])]
        t = t0
        while t < lh.END:
            frames += [(t, [0, 0, 100]), (t + 8, [100, 100, 100]), (t + 16, [0, 0, 100])]
            t += rnd.randint(30, 50)
        out.append(lay(f'tw{k}', [star(4, s, s * .28), fl(rnd.choice(colors))], (x, y), s=A(frames), r=lin([(0, 0), (lh.END, 90)])))
    return out


def burst(colors, t0=10, n=44, seed=7, origin=(CX, CY), spread=(110, 230), fall=300):
    """Confetti that flies out of the middle, then falls, turning."""
    rnd = random.Random(seed); out = []
    for k in range(n):
        ang = rnd.uniform(0, 2 * math.pi); d = rnd.uniform(*spread)
        x1, y1 = origin[0] + math.cos(ang) * d, origin[1] + math.sin(ang) * d * .8 - 40
        x2, y2 = x1 + rnd.uniform(-40, 40), y1 + fall + rnd.uniform(-60, 80)
        shape = rc(9, 4.5, 1) if k % 3 else el(6)
        if k % 7 == 0: shape = star(5, 6, 2.6)
        pos = A([(t0, [origin[0], origin[1], 0]), (t0 + 14, [x1, y1, 0]), (lh.END, [x2, y2, 0])])
        out.append(lay(f'cf{k}', [shape, fl(rnd.choice(colors))], origin, pos=pos,
                       r=lin([(t0, 0), (lh.END, rnd.choice([-1, 1]) * rnd.randint(360, 900))]),
                       o=A([(0, 0), (t0, 0), (t0 + 2, 100), (lh.END - 25, 100), (lh.END, 0)])))
    return out


def falling(kind, colors, n=18, seed=11, top=-30, bottom=H + 30, loop=True):
    """Pieces falling all the time. In a loop the last frame meets the first: no jump."""
    rnd = random.Random(seed); out = []
    for k in range(n):
        x = rnd.uniform(10, W - 10); phase = rnd.random(); size = rnd.uniform(.7, 1.3)
        c = rnd.choice(colors)
        body = {
            'confetti': lambda: [rc(10 * size, 5 * size, 1), fl(c)],
            'petal': lambda: [smooth([(0, -9 * size), (6 * size, 0), (0, 9 * size), (-6 * size, 0)], .6), gf(c, '#FFFFFF', -9, 9)],
            'star': lambda: [star(4, 6 * size, 1.8 * size), fl(c)],
            'heart': lambda: [heart_path(8 * size), fl(c)],
            'snow': lambda: [el(6 * size), fl(c, 85)],
            'gold': lambda: [el(5 * size), gf('#FFF6CF', '#C9912E', -3, 3)],
        }[kind]()
        y0 = top + (bottom - top) * phase
        tb = max(1, round(lh.END * (1 - phase)))
        sway = rnd.uniform(10, 26)
        for (ip, op, ya, yb) in ((0, tb, y0, bottom), (tb, lh.END, top, y0)):
            if op <= ip: continue
            L = lay('fall', body, (x, ya), r=lin([(0, rnd.choice([-1, 1]) * 20), (lh.END, rnd.choice([-1, 1]) * 340)]), ip=ip, op=op,
                    pos=lin([(ip, [x, ya, 0]), ((ip + op) / 2, [x + sway, (ya + yb) / 2, 0]), (op, [x, yb, 0])]))
            out.append(L)
    return out


# ---------------------------------------------------------------- drawings
def heart_path(r):
    return curve([[0, r * .95], [-r, -r * .2], [0, -r * .5], [r, -r * .2]],
                 [[r * .45, -r * .35], [0, r * .5], [-r * .1, -r * .45], [0, -r * .55]],
                 [[-r * .45, -r * .35], [0, -r * .55], [r * .1, -r * .45], [0, r * .5]])


def balloon(c, x, start_y, speed, sway, t0=0, size=1.0):
    body = [G([el(46 * size, 56 * size), gf('#FFFFFF', c, -34 * size, 20 * size, -16 * size, 12 * size)]),
            G([el(10 * size, 16 * size, (-11 * size, -12 * size)), fl('#FFFFFF', 55)]),
            G([poly([(-5 * size, 27 * size), (5 * size, 27 * size), (0, 21 * size)]), fl(c)]),
            G([smooth([(0, 28 * size), (6, 52 * size), (-5, 78 * size), (3, 104 * size)], .5, False), st('#FFFFFF', 1.2, 70)])]
    end_y = start_y - speed * (lh.END - t0)
    return lay('balloon', body, (x, start_y), pos=lin([(t0, [x, start_y, 0]), (lh.END, [x, end_y, 0])]), r=swing(sway, 44))


def cake():
    tiers = [(150, 56, 52, '#FFB3C7', '#E0567E'), (112, 48, 6, '#FFF1E0', '#E8C79E'), (76, 42, -40, '#FFB3C7', '#E0567E')]
    parts = [G([el(190, 22, (0, 82)), fl('#000000', 25)]),
             G([rc(196, 10, 5, (0, 80)), gf('#FFF6CF', '#B07A1E', -98, 98, 0, 0)])]
    for w, h, y, c1, c2 in tiers:
        parts.append(G([rc(w, h, 10, (0, y)), gf(c1, c2, y - h / 2, y + h / 2)]))
        n = 7; drips = [(-w / 2, y - h / 2)]
        for k in range(n + 1):
            x = -w / 2 + k * w / n
            drips.append((x, y - h / 2 + (14 if k % 2 else 6)))
        drips.append((w / 2, y - h / 2 - 4)); drips.append((-w / 2, y - h / 2 - 4))
        parts.append(G([smooth(drips, .35), fl('#FFFFFF')]))
        rnd = random.Random(int(w))
        for k in range(6):
            parts.append(G([rc(5, 2, 1, (rnd.uniform(-w / 2 + 8, w / 2 - 8), y + rnd.uniform(-4, h / 2 - 6))), fl(rnd.choice(['#FFD25A', '#3FD0FF', '#7CE38B', '#B57BFF']))],
                           tr(r=rnd.uniform(-50, 50))))
    return parts


def candle(x, c):
    body = [G([rc(9, 34, 2, (0, 0)), gf('#FFFFFF', c, -4, 4, -4, 4)]),
            G([poly([(-4.5, -8), (4.5, -14), (4.5, -9), (-4.5, -3)]), fl(c)]),
            G([poly([(-4.5, 6), (4.5, 0), (4.5, 5), (-4.5, 11)]), fl(c)])]
    return lay('candle', body, (CX + x, CY - 78))


def flame(x):
    body = [G([el(34, 34, (0, -2)), rgf('#FFE58A', '#FFB020', 17, .8, 0)]),
            G([smooth([(0, -16), (6, -2), (0, 6), (-6, -2)], .7), gf('#FFF8D0', '#FF8A1F', -14, 6)])]
    return lay('flame', body, (CX + x, CY - 103), s=flicker(5), o=A([(0, 0), (20, 0), (26, 100)]))


def ring(r=44, w=10, gem=False):
    out = [G([el(r * 2 + w, r * 2 + w), st('#7A4C0E', w + 3)]),
           G([el(r * 2, r * 2), st('#F3C75A', w)]),
           G([el(r * 2 - w * .3, r * 2 - w * .3), st('#FFF6CF', w * .28, 85)])]
    if gem:
        y = -r - w / 2 - 14
        out += [G([poly([(-10, y + 10), (10, y + 10), (0, y + 16)]), fl('#B07A1E')]),
                G([poly([(-16, y - 4), (16, y - 4), (0, y + 20)]), gf('#E8FBFF', '#7FD3FF', y - 4, y + 20)]),
                G([poly([(-16, y - 4), (-9, y - 14), (9, y - 14), (16, y - 4)]), gf('#FFFFFF', '#BDEFFF', y - 14, y - 4)]),
                G([poly([(-6, y - 4), (0, y + 18), (6, y - 4)]), fl('#FFFFFF', 55)])]
    return out


def dove(flip=1):
    wing = smooth([(0, 0), (-10, -22), (-30, -30), (-22, -8)], .4)
    return [G([smooth([(-26, 4), (0, -6), (22, -2), (30, 4), (12, 12), (-10, 12)], .45), gf('#FFFFFF', '#D8E6FF', -8, 12)]),
            G([el(4, 4, (20, -1)), fl('#24304A')]),
            G([poly([(28, 1), (36, 3), (28, 5)]), fl('#F3C75A')]),
            G([wing, fl('#FFFFFF')], tr(p=(0, -2)))]


def crescent(r=78):
    """A real crescent: the outer edge, then the inner edge back, so the room shows through the bite."""
    pts = []
    for k in range(25):
        a = math.radians(70 + k * 220 / 24)
        pts.append((r * math.cos(a), r * math.sin(a)))
    ix, iy, ir = r * .42, -r * .16, r * .8
    a0 = math.atan2(pts[-1][1] - iy, pts[-1][0] - ix) % (2 * math.pi)
    a1 = math.atan2(pts[0][1] - iy, pts[0][0] - ix) % (2 * math.pi)
    for k in range(1, 24):  # back along the inner edge, through its left side
        a = a0 + (a1 - a0) * k / 24
        pts.append((ix + ir * math.cos(a), iy + ir * math.sin(a)))
    return [G([el(r * 2 + 60), rgf('#FFE9A8', '#FFE9A8', r + 30, .45, 0)]),
            G([poly(pts), gf('#FFF6CF', '#D9A441', -r, r, -r, r)])]


def lantern(scale=1.0, glass=('#FF5A6E', '#FFD25A', '#3FD0FF')):
    s = scale
    parts = [G([el(150 * s), rgf('#FFD98A', '#FFD98A', 75 * s, .55, 0, (0, 10 * s))]),
             G([smooth([(0, -78 * s), (8 * s, -70 * s), (0, -62 * s), (-8 * s, -70 * s)], .6), st('#F3C75A', 3 * s)]),
             G([poly([(-26 * s, -40 * s), (26 * s, -40 * s), (14 * s, -58 * s), (-14 * s, -58 * s)]), gf('#FFF6CF', '#B07A1E', -58 * s, -40 * s)]),
             G([poly([(-34 * s, -40 * s), (34 * s, -40 * s), (40 * s, 30 * s), (-40 * s, 30 * s)]), gf('#FFE9A8', '#FFB33C', -40 * s, 30 * s)])]
    for k, c in enumerate(glass):
        x = (-24 + k * 24) * s
        parts.append(G([poly([(x - 9 * s, -34 * s), (x + 9 * s, -34 * s), (x + 11 * s, 24 * s), (x - 11 * s, 24 * s)]), fl(c, 70)]))
    parts += [G([rc(84 * s, 8 * s, 3 * s, (0, 32 * s)), gf('#FFF6CF', '#B07A1E', -42 * s, 42 * s, -42 * s, 42 * s)]),
              G([poly([(-30 * s, 36 * s), (30 * s, 36 * s), (12 * s, 56 * s), (-12 * s, 56 * s)]), gf('#F3C75A', '#7A4C0E', 36 * s, 56 * s)]),
              G([el(10 * s, 10 * s, (0, 60 * s)), fl('#F3C75A')])]
    return parts


def trophy():
    gold = lambda y1, y2: gf('#FFF6CF', '#B07A1E', y1, y2, -60, 60)
    return [G([el(260), rgf('#FFE9A8', '#FFE9A8', 130, .5, 0)]),
            G([smooth([(-62, -70), (-92, -64), (-86, -20), (-44, 6)], .5, False), st('#C9912E', 9)]),
            G([smooth([(62, -70), (92, -64), (86, -20), (44, 6)], .5, False), st('#C9912E', 9)]),
            G([curve([[-66, -78], [66, -78], [0, 24]], [[0, 0], [0, 0], [56, 0]], [[0, 0], [0, 70], [-56, 0]]), gold(-78, 24)]),
            G([el(132, 16, (0, -78)), fl('#FFF6CF')]),
            G([rc(16, 40, 4, (0, 42)), gold(22, 62)]),
            G([rc(70, 14, 4, (0, 66)), gold(59, 73)]),
            G([rc(96, 22, 6, (0, 84)), gf('#5E3A12', '#2A1606', 73, 95)]),
            G([rc(56, 8, 2, (0, 84)), fl('#F3C75A')]),
            G([star(5, 20, 8, (0, -30)), fl('#FFFFFF', 85)])]


def laurel(side):
    out = []
    for k in range(7):
        a = math.radians(200 - k * 22) if side < 0 else math.radians(-20 + k * 22)
        x, y = 112 * math.cos(a), 112 * math.sin(a) - 10
        out.append(G([smooth([(0, -12), (6, 0), (0, 12), (-6, 0)], .7), gf('#B8F28A', '#2E8B57', -12, 12)], tr(p=(x, y), r=math.degrees(a) + 90)))
    return out


def cap():
    return [G([poly([(0, -30), (70, -8), (0, 14), (-70, -8)]), gf('#3A3A55', '#0E0E1A', -30, 14)]),
            G([poly([(-40, 2), (40, 2), (34, 30), (-34, 30)]), gf('#2A2A40', '#0B0B14', 2, 30)]),
            G([smooth([(0, -8), (36, 0), (48, 26), (46, 46)], .5, False), st('#FFD25A', 3)]),
            G([rc(10, 18, 3, (46, 54)), fl('#FFD25A')]),
            G([el(8, 8, (0, -8)), fl('#FFD25A')])]


def scroll():
    return [G([rc(150, 50, 8), gf('#FFF9EC', '#E9D9B5', -25, 25)]),
            G([el(18, 58, (-76, 0)), gf('#FFF9EC', '#CBB78F', -29, 29, -9, 9)]),
            G([el(18, 58, (76, 0)), gf('#FFF9EC', '#CBB78F', -29, 29, -9, 9)]),
            G([rc(16, 54, 2), fl('#C8102E')]),
            G([star(8, 14, 9, (0, 22)), fl('#C8102E')]),
            G([el(14, 14, (0, 22)), fl('#FFD25A')])]


def flower(c, center='#FFD25A', r=16):
    petals = [G([el(r, r * 1.6, (0, -r * .8)), gf('#FFFFFF', c, -r * 1.6, 0)], tr(r=k * 60)) for k in range(6)]
    return petals + [G([el(r * .9), fl(center)])]


def bouquet():
    out = [G([poly([(-36, 30), (36, 30), (12, 120), (-12, 120)]), gf('#FFE1EC', '#E59BB8', 30, 120)]),
           G([poly([(-12, 70), (12, 70), (0, 86)]), fl('#C8102E')])]
    for k, (x, y, rot) in enumerate([(-50, -40, -30), (50, -40, 30), (-28, -2, -15), (28, -2, 15), (0, -58, 0)]):
        out.append(G([smooth([(0, 0), (x * .4, y * .4 + 50), (0, 80)], .5, False), st('#3E9B5B', 4)]))
    for k, (x, y, rot) in enumerate([(-30, -26, -20), (30, -26, 20)]):
        out.append(G([smooth([(0, -16), (9, 0), (0, 16), (-9, 0)], .7), gf('#9BE39A', '#2E8B57', -16, 16)], tr(p=(x * 1.5, y + 40), r=rot * 2)))
    colors = ['#FF6B9A', '#FFFFFF', '#FFB0C8', '#B57BFF', '#FF4D6A', '#FFD1E0', '#FF8FB8']
    for k, (x, y) in enumerate([(-50, -40), (50, -40), (-26, -4), (26, -4), (0, -62), (-62, 6), (62, 6)]):
        out.append(G(flower(colors[k], r=15 + (k == 4) * 4), tr(p=(x, y), r=k * 13)))
    return out


def big_heart(r=90):
    return [G([el(r * 3.2), rgf('#FF6B9A', '#FF6B9A', r * 1.6, .55, 0)]),
            G([heart_path(r), gf('#FF8FB8', '#C8102E', -r * .6, r * .9, -r, r)]),
            G([smooth([(-r * .55, -r * .25), (-r * .35, -r * .5), (-r * .12, -r * .42)], .6, False), st('#FFFFFF', 6, 60)])]


def rattle():
    return [G([el(110), gf('#BDE7FF', '#5AA9E6', -55, 55)]),
            G([rc(110, 14, 0), fl('#FFFFFF', 60)]),
            G([rc(110, 10, 0, (0, 26)), fl('#FFD1E0', 80)]),
            G([el(20, 20, (-24, -18)), fl('#FFFFFF', 70)]),
            G([rc(18, 80, 9, (0, 90)), gf('#FFD1E0', '#FF8FB8', -9, 9, -9, 9)]),
            G([el(34, 34, (0, 136)), gf('#FFE9A8', '#F3C75A', 119, 153)])]


def glass(side):
    bowl = poly([(-26, -50), (26, -50), (8, 16), (-8, 16)])
    return [G([bowl, gf('#FFF6CF', '#F3C75A', -50, 16)]),
            G([poly([(-24, -48), (24, -48), (16, -20), (-16, -20)]), fl('#FFFFFF', 30)]),
            G([rc(5, 60, 2, (0, 46)), fl('#FFFFFF', 85)]),
            G([el(44, 9, (0, 76)), fl('#FFFFFF', 85)])]


def firework(x, y, c, t0, rays_n=14, r=90, seed=0):
    out = []
    lines = []
    for k in range(rays_n):
        a = k * 2 * math.pi / rays_n
        lines.append(G([poly([(math.cos(a) * r * .3, math.sin(a) * r * .3), (math.cos(a) * r, math.sin(a) * r)], False), st(c, 3.2)]))
    out.append(lay('fw', lines, (x, y), s=A([(0, [0, 0, 100]), (t0, [0, 0, 100]), (t0 + 14, [100, 100, 100]), (t0 + 28, [118, 118, 100])]),
                   o=A([(0, 0), (t0, 0), (t0 + 2, 100), (t0 + 20, 100), (t0 + 30, 0)])))
    out.append(lay('fwglow', [el(r * 1.8), rgf(c, c, r * .9, .6, 0)], (x, y), o=A([(0, 0), (t0, 0), (t0 + 4, 100), (t0 + 26, 0)])))
    out.append(lay('trail', [rc(3, 40, 1.5), gf('#FFFFFF', c, -20, 20)], (x, H + 20),
                   pos=A([(max(0, t0 - 14), [x, H + 20, 0]), (t0, [x, y, 0])]), o=A([(0, 0), (max(0, t0 - 14), 100), (t0, 100), (t0 + 1, 0)])))
    return out


# ---------------------------------------------------------------- shows
PARTIES = {
    'birthday': dict(bg='#FF4FB4', confetti=['#FFD25A', '#FF4FB4', '#3FD0FF', '#7CE38B', '#B57BFF', '#FFFFFF'], fall='confetti', garland='bunting'),
    'wedding': dict(bg='#FFE3EE', confetti=['#FFFFFF', '#FFD1E0', '#F3C75A'], fall='petal', garland='flowers'),
    'engagement': dict(bg='#FF8FB8', confetti=['#FFFFFF', '#FFD1E0', '#7FD3FF', '#F3C75A'], fall='heart', garland='hearts'),
    'eid': dict(bg='#FFD25A', confetti=['#FFD25A', '#FFFFFF', '#3FD0FF'], fall='star', garland='lights'),
    'ramadan': dict(bg='#FFB33C', confetti=['#FFD25A', '#FFF6CF'], fall='gold', garland='lights'),
    'victory': dict(bg='#FFD25A', confetti=['#FFD25A', '#FFFFFF', '#FF4D6A', '#3FD0FF', '#7CE38B'], fall='confetti', garland='bunting'),
    'graduation': dict(bg='#3FD0FF', confetti=['#FFD25A', '#FFFFFF', '#3FD0FF', '#B57BFF'], fall='confetti', garland='bunting'),
    'welcome': dict(bg='#B57BFF', confetti=['#FF8FB8', '#FFFFFF', '#FFD1E0', '#B57BFF'], fall='petal', garland='flowers'),
    'love': dict(bg='#FF2E55', confetti=['#FF4D6A', '#FF8FB8', '#FFFFFF'], fall='heart', garland='hearts'),
    'newyear': dict(bg='#6C7CFF', confetti=['#FFD25A', '#FFFFFF', '#3FD0FF', '#FF4FB4'], fall='gold', garland='lights'),
    'newbaby': dict(bg='#9CD7FF', confetti=['#BDE7FF', '#FFD1E0', '#FFFFFF', '#FFE9A8'], fall='star', garland='bunting'),
    'anniversary': dict(bg='#F3C75A', confetti=['#F3C75A', '#FFFFFF', '#FF8FB8'], fall='heart', garland='lights'),
}


def show(key):
    lh.END = 150
    t = PARTIES[key]; L = []
    L.append(lay('veil', [rc(W * 2, H * 2), fl('#0B0620', 100)], (CX, H / 2), o=A([(0, 0), (8, 62), (lh.END - 18, 62), (lh.END, 0)])))
    L.append(glow(t['bg']))
    L.append(rays(t['bg'] if key not in ('wedding',) else '#FFFFFF'))
    L += twinkles(['#FFFFFF', '#FFE9A8'], 16, seed=len(key))
    mid = []
    if key == 'birthday':
        for k, c in enumerate(['#FF4FB4', '#3FD0FF', '#FFD25A', '#7CE38B', '#B57BFF', '#FF6B6B', '#FFFFFF']):
            L.append(balloon(c, 30 + k * 50, 700 + (k % 3) * 40, 3.6 + (k % 4) * .6, 6 + k % 3 * 2, t0=4 + k * 3, size=.9 + (k % 2) * .25))
        mid.append(lay('cake', cake(), (CX, CY), s=pop(6), o=show_fade()))
        for k, (x, c) in enumerate([(-24, '#FF4FB4'), (0, '#3FD0FF'), (24, '#FFD25A')]):
            L_c = candle(x, c); L_c['ks']['s'] = pop(6); mid.append(L_c)
        for x in (-24, 0, 24):
            mid.append(flame(x))
    elif key in ('wedding', 'engagement', 'anniversary'):
        if key == 'anniversary':
            mid.append(lay('glassL', glass(-1), (CX - 44, CY), s=pop(6), r=A([(6, -30), (30, 14), (40, 8)]), o=show_fade()))
            mid.append(lay('glassR', glass(1), (CX + 44, CY), s=pop(6), r=A([(6, 30), (30, -14), (40, -8)]), o=show_fade()))
            mid.append(lay('clink', [star(8, 34, 10), fl('#FFFFFF')], (CX, CY - 40), s=A([(0, [0, 0, 100]), (30, [0, 0, 100]), (36, [130, 130, 100]), (48, [0, 0, 100])])))
            L += [lay(f'bub{k}', [el(6), fl('#FFFFFF', 70)], (CX, CY), pos=lin([(36, [CX + (k - 4) * 9, CY - 30, 0]), (lh.END, [CX + (k - 4) * 14, CY - 260, 0])]),
                      o=A([(0, 0), (36, 0), (40, 90), (lh.END, 0)])) for k in range(9)]
        else:
            gem = key == 'engagement'
            mid.append(lay('ringA', ring(46, 11, gem=gem), (CX - (0 if gem else 30), CY), s=pop(6), r=A([(6, -40), (24, -8)]) if not gem else swing(6, 50), o=show_fade()))
            if not gem:
                mid.append(lay('ringB', ring(46, 11, gem=True), (CX + 30, CY + 6), s=pop(12), r=A([(12, 40), (30, 10)]), o=show_fade()))
            mid.append(lay('shine', [star(4, 26, 5), fl('#FFFFFF')], (CX + (18 if not gem else 0), CY - 76), s=A([(0, [0, 0, 100]), (34, [0, 0, 100]), (42, [120, 120, 100]), (52, [0, 0, 100]), (90, [0, 0, 100]), (98, [100, 100, 100]), (108, [0, 0, 100])]),
                           r=lin([(0, 0), (lh.END, 180)])))
            if key == 'wedding':
                for k, (y, d) in enumerate([(160, 1), (210, -1)]):
                    x0, x1 = (-60, W + 60) if d > 0 else (W + 60, -60)
                    L.append(lay(f'dove{k}', dove(), (x0, y), s=A([(0, [d * 100, 100, 100])] + [(f, [d * 100, 70 if j % 2 else 100, 100]) for j, f in enumerate(range(10, 150, 7))]),
                                 pos=lin([(8 + k * 10, [x0, y, 0]), (lh.END, [x1, y - 60, 0])])))
            else:
                for k in range(8):
                    L.append(lay(f'h{k}', [heart_path(12 + k % 3 * 4), fl(['#FF4D6A', '#FF8FB8', '#FFFFFF'][k % 3])], (40 + k * 40, H + 30),
                                 pos=lin([(10 + k * 6, [40 + k * 40, H + 30, 0]), (lh.END, [40 + k * 40 + (k % 2 * 2 - 1) * 30, 60, 0])]), r=swing(12, 30)))
    elif key in ('eid', 'ramadan'):
        if key == 'eid':
            mid.append(lay('moon', crescent(80), (CX, CY - 10), s=pop(6), r=A([(6, -30), (30, -12)]), o=show_fade()))
            mid.append(lay('star', [star(5, 22, 9), gf('#FFF6CF', '#F3C75A', -22, 22)], (CX + 46, CY - 46), s=A([(0, [0, 0, 100]), (18, [0, 0, 100]), (28, [120, 120, 100]), (34, [100, 100, 100])]), r=swing(10, 40)))
            for k, x in enumerate((60, 300)):
                L.append(lay(f'string{k}', [poly([(0, -200), (0, 30)], False), st('#F3C75A', 2)], (x, 0)))
                L.append(lay(f'lan{k}', lantern(.7, ('#3FD0FF', '#FFD25A', '#7CE38B') if k else ('#FF5A6E', '#FFD25A', '#B57BFF')), (x, 90),
                             r=swing(9, 46, k * 10), s=pop(4 + k * 6)))
        else:
            mid.append(lay('lantern', lantern(1.45), (CX, CY + 20), s=pop(6), r=swing(5, 60), o=show_fade()))
            mid.append(lay('rope', [poly([(0, -400), (0, 0)], False), st('#F3C75A', 3)], (CX, CY - 92), r=swing(5, 60), o=show_fade()))
            mid.append(lay('moon', crescent(36), (CX + 100, 110), s=pop(16)))
    elif key in ('victory',):
        mid.append(lay('trophy', trophy(), (CX, CY), s=pop(6), o=show_fade()))
        mid.append(lay('laurelL', laurel(-1), (CX, CY), s=pop(14), o=show_fade()))
        mid.append(lay('laurelR', laurel(1), (CX, CY), s=pop(14), o=show_fade()))
    elif key == 'graduation':
        mid.append(lay('scroll', scroll(), (CX, CY + 70), s=pop(10), o=show_fade()))
        mid.append(lay('cap', cap(), (CX, CY - 40), pos=A([(4, [CX, CY + 40, 0]), (26, [CX, CY - 150, 0]), (50, [CX, CY - 40, 0])]),
                       r=A([(4, 0), (50, 720)]), s=pop(4, 130, 118), o=show_fade()))
    elif key == 'welcome':
        mid.append(lay('bouquet', bouquet(), (CX, CY), s=pop(6), r=swing(4, 50), o=show_fade()))
    elif key == 'love':
        mid.append(lay('heart', big_heart(86), (CX, CY), s=A([(0, [0, 0, 100]), (6, [0, 0, 100]), (16, [118, 118, 100])] +
                       [(t0, [v, v, 100]) for t0, v in zip(range(24, 150, 10), [100, 112, 100, 116] * 4)]), o=show_fade()))
        for k in range(10):
            L.append(lay(f'h{k}', [heart_path(9 + k % 3 * 4), fl(['#FF4D6A', '#FF8FB8', '#FFFFFF'][k % 3])], (20 + k * 34, H + 30),
                         pos=lin([(6 + k * 5, [20 + k * 34, H + 30, 0]), (lh.END, [20 + k * 34 + (k % 2 * 2 - 1) * 26, 40, 0])]), r=swing(14, 28)))
    elif key == 'newyear':
        for k, (x, y, c, t0) in enumerate([(100, 180, '#FFD25A', 14), (260, 140, '#3FD0FF', 30), (180, 260, '#FF4FB4', 46), (80, 330, '#7CE38B', 64),
                                            (290, 300, '#FFFFFF', 78), (160, 120, '#B57BFF', 94), (240, 230, '#FFD25A', 108)]):
            L += firework(x, y, c, t0, r=70 + (k % 3) * 18)
    elif key == 'newbaby':
        mid.append(lay('rattle', rattle(), (CX, CY - 40), s=pop(6), r=swing(14, 24), o=show_fade()))
        for k, c in enumerate(['#BDE7FF', '#FFD1E0', '#FFE9A8', '#C9F2D9', '#BDE7FF']):
            L.append(balloon(c, 40 + k * 70, 700 + (k % 2) * 50, 3.8, 6, t0=6 + k * 4, size=.8))
    L += mid
    L += burst(t['confetti'], t0=14, seed=len(key) * 3)
    if key not in ('newyear',):
        L += burst(t['confetti'], t0=60, n=26, seed=len(key) * 5, origin=(CX, CY - 30))
    return doc(f'party-{key}', L)


# ---------------------------------------------------------------- loops over the room
def garland(kind, colors):
    pts = [(-10, 10), (60, 40), (130, 52), (180, 54), (230, 52), (300, 40), (370, 10)]
    out = [lay('cord', [smooth(pts, .4, False), st('#FFFFFF', 1.6, 70)], (0, 0))]
    n = 13
    for k in range(n):
        u = k / (n - 1); x = -6 + u * 372
        y = 10 + 44 * math.sin(math.pi * u)
        c = colors[k % len(colors)]
        if kind == 'bunting':
            body = [poly([(-11, 0), (11, 0), (0, 22)]), gf('#FFFFFF', c, -4, 22)]
            out.append(lay(f'flag{k}', body, (x, y), r=swing(6, 34 + k % 4 * 4, k * 3)))
        elif kind == 'lights':
            body = [G([el(22), rgf(c, c, 11, .7, 0)]), G([el(8, 11), fl(c)])]
            frames = []; tt = (k * 7) % 30
            frames.append((0, 100))
            while tt < lh.END:
                frames += [(tt, 100), (tt + 8, 45), (tt + 16, 100)]; tt += 30
            seen = {}
            for f in frames: seen[f[0]] = f[1]
            out.append(lay(f'bulb{k}', body, (x, y + 6), o=A(sorted(seen.items()))))
        elif kind == 'flowers':
            out.append(lay(f'fl{k}', flower(c, r=9), (x, y + 4), r=swing(10, 40, k * 3)))
        else:
            out.append(lay(f'ht{k}', [heart_path(9), fl(c)], (x, y + 8), s=breathe(90, 112, 30, k * 2)))
    return out


def loop(key):
    lh.END = 120
    t = PARTIES[key]
    L = falling(t['fall'], t['confetti'], 16, seed=len(key) * 13)
    L += garland(t['garland'], t['confetti'])
    return doc(f'party-{key}-loop', L)


if __name__ == '__main__':
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for key in PARTIES:
        json.dump(show(key), open(f'{out}/{key}.json', 'w'), separators=(',', ':'))
        json.dump(loop(key), open(f'{out}/{key}-loop.json', 'w'), separators=(',', ':'))
    print(len(PARTIES))
