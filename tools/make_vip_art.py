import json, math, sys
sys.path.insert(0, __import__('os').path.dirname(__file__))
from lottie_help import *

def G(items, t=None):
    """Groups are written bottom-first and reversed here (Lottie draws the first on top). A group of plain
    shapes keeps the Lottie order: the shapes, then strokes over fills, so the styles paint them."""
    if any(i.get('ty') == 'gr' for i in items):
        return gr(list(reversed(items)), t)
    shapes = [i for i in items if i.get('ty') not in ('fl', 'gf', 'st', 'gs')]
    strokes = [i for i in items if i.get('ty') in ('st', 'gs')]
    fills = [i for i in items if i.get('ty') in ('fl', 'gf')]
    return gr(shapes + strokes + fills, t)
def doc2(name, layers, w, h): return doc(name, list(reversed(layers)), w, h)
def smooth(pts, k=0.33):
    """Closed smooth curve through points (Catmull-Rom → bezier)."""
    n = len(pts); v, i, o = [], [], []
    for j in range(n):
        p0, p1, p2 = pts[j - 1], pts[j], pts[(j + 1) % n]
        tx, ty = (p2[0] - p0[0]) * k / 2, (p2[1] - p0[1]) * k / 2
        v.append(list(p1)); i.append([-tx, -ty]); o.append([tx, ty])
    return curve(v, i, o)
def mixed(spec):
    """[(x, y, smooth?)] closed path: corners stay sharp."""
    n = len(spec); v, i, o = [], [], []
    for j in range(n):
        x, y, sm = spec[j]
        v.append([x, y])
        if sm:
            p0, p2 = spec[j - 1], spec[(j + 1) % n]
            tx, ty = (p2[0] - p0[0]) * .22, (p2[1] - p0[1]) * .22
            i.append([-tx, -ty]); o.append([tx, ty])
        else:
            i.append([0, 0]); o.append([0, 0])
    return curve(v, i, o)
def scaled(path, f, dx=0, dy=0):
    k = path['ks']['k']
    return curve([[x * f + dx, y * f + dy] for x, y in k['v']], [[x * f, y * f] for x, y in k['i']], [[x * f, y * f] for x, y in k['o']], k['c'])

GOLD = {'hi': '#FFF6CF', 'mid': '#F3C75A', 'lo': '#B07A1E', 'deep': '#4A2C05'}

# ---------- letters (stroke font, 20 high, top at 0) ----------
def L_(v, i=None, o=None, closed=False):
    z = [[0, 0]] * len(v)
    return curve([list(p) for p in v], i or z, o or z, closed)
GLYPH = {
  'V': ([L_([(0, 0), (6, 20), (12, 0)])], 12),
  'I': ([L_([(0, 0), (0, 20)])], 0),
  'P': ([L_([(0, 20), (0, 0), (6, 0), (6, 11), (0, 11)], [[0, 0], [0, 0], [0, 0], [4.5, 0], [0, 0]], [[0, 0], [0, 0], [4.5, 0], [0, 0], [0, 0]])], 10),
  '1': ([L_([(1, 5), (6, 0), (6, 20)])], 7),
  '2': ([L_([(0, 5), (6, 0), (11, 5), (0, 20), (12, 20)], [[0, 0], [-3.5, 0], [0, -3], [5, -5], [0, 0]], [[0, -3], [3.5, 0], [0, 4], [0, 0], [0, 0]])], 12),
  '3': ([L_([(0, 2), (6, 0), (11, 5), (5, 10), (11, 15), (6, 20), (0, 18)],
            [[0, 0], [-3.5, 0], [0, -3], [3, 0], [0, -3], [3.5, 0], [2.5, 1.5]], [[2, -1.5], [3.5, 0], [0, 3], [3, 0], [0, 3], [-3.5, 0], [0, 0]])], 11),
  '4': ([L_([(9, 20), (9, 0), (0, 14), (12, 14)])], 12),
  '5': ([L_([(11, 0), (1, 0), (0, 9), (11, 14), (6, 20), (0, 18)], [[0, 0], [0, 0], [0, 0], [0, -4.5], [3.5, 0], [2.5, 1.5]], [[0, 0], [0, 0], [4, -2.5], [0, 4], [-3.5, 0], [0, 0]])], 11),
  ' ': ([], 4),
}
def word(text, h=20):
    """Groups that draw the text centered at 0,0, about h high."""
    f = h / 20; gap = 4.5
    width = sum(GLYPH[c][1] for c in text) + gap * (len(text) - 1)
    x = -width / 2; paths = []
    for c in text:
        for p in GLYPH[c][0]: paths.append(scaled(p, f, x * f, -10 * f))
        x += GLYPH[c][1] + gap
    # scale x positions: done above by multiplying x by f inside scaled offset
    return [G([*paths, st(GOLD['deep'], 6.5 * f)]), G([*paths, st('#FFF4CC', 3.2 * f)])]

# ---------- parts ----------
def leaf(length, width, angle_deg, base=(0, 0)):
    a = math.radians(angle_deg); ca, sa = math.cos(a), math.sin(a)
    def R(x, y): return [base[0] + x * ca - y * sa, base[1] + x * sa + y * ca]
    tip = R(length, 0)
    v = [R(0, 0), tip]
    i = [[0, 0], [0, 0]]; o = [[0, 0], [0, 0]]
    c1 = R(length * .35, -width); c2 = R(length * .75, -width * .7)
    d1 = R(length * .75, width * .5); d2 = R(length * .35, width * .7)
    o[0] = [c1[0] - v[0][0], c1[1] - v[0][1]]; i[1] = [c2[0] - tip[0], c2[1] - tip[1]]
    o[1] = [d1[0] - tip[0], d1[1] - tip[1]]; i[0] = [d2[0] - v[0][0], d2[1] - v[0][1]]
    return curve(v, i, o)
def wing(side, scale=1.0, tier=None):
    """Feathers fanning out from 0,0 to one side (-1 left, +1 right)."""
    out = []
    for n, (ln, wd, ang) in enumerate([(78, 15, -150), (92, 16, -170), (84, 15, 168), (64, 12, 148)]):
        a = ang if side < 0 else 180 - ang
        out.append(G([leaf(ln * scale, wd * scale, a), gf(GOLD['hi'], GOLD['lo'], -40 * scale, 30 * scale, -50 * side, 60 * side), st(GOLD['deep'], 2.4)]))
        out.append(G([leaf(ln * scale * .62, wd * scale * .3, a), fl(tier['light'] if tier else GOLD['hi'], 70)]))
    return out
SHIELD = [(-56, -58, False), (0, -66, True), (56, -58, False), (58, 6, True), (0, 72, False), (-58, 6, True)]
def shield_path(f=1.0, dy=0): return mixed([(x * f, y * f + dy, s) for x, y, s in SHIELD])
def crown_parts(t, f=1.0, dy=0):
    P = lambda pts: poly([(x * f, y * f + dy) for x, y in pts])
    body = P([(-36, 18), (-40, -14), (-18, 2), (0, -28), (18, 2), (40, -14), (36, 18)])
    return [G([body, gf(GOLD['hi'], GOLD['lo'], (-28 * f) + dy, 18 * f + dy), st(GOLD['deep'], 3 * f)]),
            G([rc(76 * f, 11 * f, 4 * f, (0, 20 * f + dy)), gf(GOLD['mid'], GOLD['lo'], 15 * f + dy, 26 * f + dy), st(GOLD['deep'], 2.5 * f)]),
            G([el(9 * f, p=(-40 * f, -16 * f + dy)), el(9 * f, p=(40 * f, -16 * f + dy)), fl(GOLD['hi']), st(GOLD['deep'], 2 * f)]),
            G([el(8 * f, p=(0, 20 * f + dy)), fl(t['gem'])]),
            G([el(5 * f, p=(-22 * f, 20 * f + dy)), el(5 * f, p=(22 * f, 20 * f + dy)), fl('#FFFFFF', 85)])]
def gem_parts(t, f=1.0, dy=0):
    P = lambda pts: poly([(x * f, y * f + dy) for x, y in pts])
    return [G([P([(-26, -8), (-15, -22), (15, -22), (26, -8), (0, 26)]), gf('#FFFFFF', t['light'], -22 * f + dy, 26 * f + dy), st(t['deep'], 2.5 * f)]),
            G([P([(-26, -8), (-15, -22), (15, -22), (26, -8)]), fl('#FFFFFF', 55)]),
            G([P([(-10, -8), (10, -8), (0, 26)]), fl(t['deep'], 28)])]
def plate(t, text, f=1.0):
    P = [(-74, -15), (74, -15), (88, 0), (74, 15), (-74, 15), (-88, 0)]
    pts = [(x * f, y * f) for x, y in P]
    return [G([poly(pts), gf(t['base1'], t['base2'], -15 * f, 15 * f), st(GOLD['deep'], 7 * f)]),
            G([poly(pts), st(GOLD['mid'], 3.4 * f)]),
            G([el(8 * f, p=(-80 * f, 0)), el(8 * f, p=(80 * f, 0)), fl(t['light']), st(GOLD['deep'], 1.6 * f)]),
            *word(text, 17 * f)]
def shine_layer(name, mask_path, pos, w, h, start=18, stop=48, angle=24):
    band = G([rc(26, h * 1.6, 0), fl('#FFFFFF', 55)],
             {"ty": "tr", "p": A([(0, [-w, 0]), (start, [-w, 0]), (stop, [w, 0]), (END, [w, 0])]), "a": S([0, 0]), "s": S([100, 100]), "r": S(angle), "o": S(100), "sk": S(0), "sa": S(0)})
    L = layer(name, [band], pos)
    L["hasMask"] = True
    L["masksProperties"] = [{"inv": False, "mode": "a", "pt": {"a": 0, "k": mask_path['ks']['k']}, "o": S(100), "x": S(0), "nm": "m"}]
    return L

# ---------- the crest (shown on the profile) ----------
def crest(t, n):
    W = H = 300; c = (150, 156)
    L = []
    L.append(layer('glow', [G([el(250), fl(t['light'])])], c, s=pulse(86, 100), o=A([(0, 16), (END / 2, 34), (END, 16)])))
    rays = [G([poly([(0, 0), (-7, -140), (7, -140)]), fl(t['light'], 30)], tr(r=i * 22.5)) for i in range(16)]
    L.append(layer('rays', rays, c, r=A([(0, 0), (END, 45)]), o=A([(0, 50), (END / 2, 90), (END, 50)])))
    for side in (-1, 1):
        L.append(layer(f'wing{side}', [G(wing(side, 1.0, t))], (c[0] + 50 * side, c[1] - 6),
                       r=A([(0, 0), (END / 2, -6 * side), (END, 0)])))
    L.append(layer('shield', [G([G([shield_path(1.1), fl(GOLD['deep'])]),
                              G([shield_path(1.02), gf(GOLD['hi'], GOLD['lo'], -66, 72)]),
                              G([shield_path(.9, 2), gf(t['base1'], t['base2'], -60, 66), st(GOLD['deep'], 2)]),
                              G([shield_path(.72, 5), gf(t['base2'], t['base1'], -46, 56), st(GOLD['hi'], 1.6)]),
                              G([el(90, 36, (0, -34)), fl('#FFFFFF', 12)])])], c))
    L.append(shine_layer('shine', shield_path(1.0), c, 110, 150))
    L.append(layer('gem', [G(gem_parts(t, 1.25, -4))], c, s=pulse(100, 110)))
    L.append(layer('crown', [G(crown_parts(t, .9))], (c[0], c[1] - 84), s=pulse(100, 104)))
    L.append(layer('plate', [G(plate(t, f'VIP {n}', .82))], (c[0], c[1] + 70)))
    L += sparkles(c[0], c[1] - 10, 112, '#FFFFFF', 5, 10)
    return doc2(f'vip{n}-crest', L, W, H)

# ---------- the avatar frame (512 canvas; the picture fills the middle 74%) ----------
def frame(t, n):
    W = H = 512; c = (256, 256)
    L = []
    L.append(layer('glow', [G([el(452), st(t['light'], 30)])], c, s=pulse(97, 103), o=A([(0, 18), (END / 2, 42), (END, 18)])))
    for side in (-1, 1):
        for (px, py, base, f) in ((146, -138, 40, 1.25), (150, 142, -36, .95)):
            b = base * -side
            L.append(layer(f'wing{side}{py}', [G(wing(side, f, t))], (c[0] + px * side, c[1] + py),
                           r=A([(0, b), (END / 2, b - 6 * side * (1 if py < 0 else -1)), (END, b)])))
    ring = [G([el(404), st(GOLD['deep'], 38)]), G([el(404), st(GOLD['mid'], 30)]), G([el(404), st(GOLD['hi'], 8, 70)]), G([el(402), gf(GOLD['hi'], GOLD['lo'], -200, 200, o=0)]),
            G([el(402), st(t['base1'], 11)]), G([el(402), st(t['light'], 2.4, 85, (5, 13))]),
            G([el(386), st(GOLD['hi'], 2.6)]), G([el(418), st(GOLD['hi'], 2.6)]),
            G([el(444), st(t['base2'], 7)]), G([el(444), st(GOLD['mid'], 2)])]
    L.append(layer('ring', [G(ring)], c))
    L.append(layer('beads', [G([el(402), st('#FFFFFF', 3.4, 90, (0.1, 24))])], c, r=A([(0, 0), (END, 120)])))
    L.append(layer('orbit', [G([el(444), st(t['light'], 3, 80, (2, 26))])], c, r=A([(0, 360), (END, 0)])))
    top = [G([el(96, 70, (0, 6)), fl(t['light'], 30)]), *crown_parts(t, 1.35)]
    L.append(layer('crown', [G(top)], (c[0], c[1] - 204), s=pulse(100, 106)))
    L.append(layer('crowngem', [G(gem_parts(t, .55, 0))], (c[0], c[1] - 212), s=pulse(100, 115)))
    L.append(layer('plate', [G(plate(t, f'VIP {n}', 1.35))], (c[0], c[1] + 214)))
    L.append(shine_layer('plateshine', poly([(-100, -20), (100, -20), (119, 0), (100, 20), (-100, 20), (-119, 0)]), (c[0], c[1] + 214), 140, 50, 50, 76))
    L += sparkles(c[0], c[1], 226, '#FFFFFF', 6, 12)
    return doc2(f'vip{n}-frame', L, W, H)


# ---------- the small mark beside the name, and the ornament on the chat bubble ----------
def mini(t, n):
    W, H = 120, 128; c = (60, 74)
    L = []
    L.append(layer('glow', [G([el(108), fl(t['light'])])], c, s=pulse(88, 100), o=A([(0, 18), (END / 2, 38), (END, 18)])))
    L.append(layer('shield', [G([G([shield_path(.74), fl(GOLD['deep'])]),
                              G([shield_path(.69), gf(GOLD['hi'], GOLD['lo'], -46, 50)]),
                              G([shield_path(.58, 2), gf(t['base1'], t['base2'], -40, 44), st(GOLD['deep'], 1.6)]),
                              G([el(60, 22, (0, -22)), fl('#FFFFFF', 14)])])], c))
    L.append(shine_layer('shine', shield_path(.69), c, 70, 100, 20, 46))
    L.append(layer('digit', [G(word(str(n), 34))], (c[0], c[1] + 2), s=pulse(100, 108)))
    L.append(layer('crown', [G(crown_parts(t, .5))], (c[0], c[1] - 50)))
    L += sparkles(c[0], c[1], 48, '#FFFFFF', 2, 8)
    return doc2(f'vip{n}-mini', L, W, H)

# ---------- the room entrance banner ----------
def entrance(t, n):
    W, H = 600, 260; c = (300, 140)
    L = []
    L.append(layer('glow', [G([el(560, 200), fl(t['light'])])], c, s=pulse(92, 104), o=A([(0, 18), (END / 2, 36), (END, 18)])))
    rays = [G([poly([(0, 0), (-10, -260), (10, -260)]), fl(t['light'], 26)], tr(r=i * 15)) for i in range(24)]
    L.append(layer('rays', rays, c, r=A([(0, 0), (END, 30)]), o=A([(0, 50), (END / 2, 100), (END, 50)])))
    for side in (-1, 1):
        L.append(layer(f'wing{side}', [G(wing(side, 1.55, t))], (c[0] + 150 * side, c[1] - 4),
                       r=A([(0, 0), (END / 2, -8 * side), (END, 0)])))
    L.append(layer('plate', [G(plate(t, f'VIP {n}', 1.9))], c))
    L.append(shine_layer('plateshine', poly([(-141, -29), (141, -29), (167, 0), (141, 29), (-141, 29), (-167, 0)]), c, 200, 70, 16, 46))
    L.append(layer('crown', [G([G([el(110, 70, (0, 4)), fl(t['light'], 30)]), *crown_parts(t, 1.25)])], (c[0], c[1] - 70), s=pulse(100, 106)))
    L.append(layer('gem', [G(gem_parts(t, .6, 0))], (c[0], c[1] - 76), s=pulse(100, 116)))
    L += sparkles(c[0], c[1] - 10, 120, '#FFFFFF', 7, 12)
    return doc2(f'vip{n}-entrance', L, W, H)

# ---------- what plays over the profile when someone visits ----------
def lin(frames):
    ks = []
    for j, (t, v, hold) in enumerate(frames):
        k = {"t": t, "s": v}
        if j < len(frames) - 1:
            if hold: k["h"] = 1
            else: k["i"] = {"x": [1], "y": [1]}; k["o"] = {"x": [0], "y": [0]}
        ks.append(k)
    return {"a": 1, "k": ks}
def falling(x, phase, size, color, top=-30, bottom=680, spin=360, shape='star'):
    """A loop with no jump: the piece falls from where it is to the bottom, and a twin falls from the top to there."""
    y0 = top + (bottom - top) * phase
    tb = max(1, round(END * (1 - phase)))
    body = star(4, size, size * .3) if shape == 'star' else el(size, size * .6)
    out = []
    for (ip, op, y1, y2) in ((0, tb, y0, bottom), (tb, END, top, y0)):
        if op <= ip: continue
        L = layer('fall', [G([body, fl(color)])], (0, 0), r=A([(0, 0), (END, spin)]))
        L["ks"]["p"] = lin([(ip, [x, y1, 0], False), (op, [x, y2, 0], False)])
        L["ip"], L["op"] = ip, op
        out.append(L)
    return out
def effect(t, n):
    import random
    rnd = random.Random(n * 7)
    W, H = 360, 640
    L = []
    for side in (-1, 1):
        beam = [G([poly([(0, 0), (-60, 760), (60, 760)]), gf('#FFFFFF', t['light'], 0, 700, o=100)])]
        L.append(layer(f'beam{side}', beam, (180 + 200 * side, -20), r=A([(0, 18 * side), (END / 2, 34 * side), (END, 18 * side)]),
                       o=A([(0, 10), (END / 2, 26), (END, 10)])))
    colors = [GOLD['hi'], GOLD['mid'], t['light'], '#FFFFFF']
    for k in range(26):
        L.extend(falling(rnd.uniform(10, 350), rnd.random(), rnd.uniform(5, 12), rnd.choice(colors),
                         spin=rnd.choice([180, 360, -360]), shape='star' if k % 3 else 'dot'))
    return doc2(f'vip{n}-effect', L, W, H)

TIERS = {
  1: {'base1': '#1FA88E', 'base2': '#0A4A45', 'light': '#7FF0D8', 'deep': '#053330', 'gem': '#36E0C0'},
  2: {'base1': '#2F7BEA', 'base2': '#0E2C70', 'light': '#9CCBFF', 'deep': '#081B47', 'gem': '#4FA8FF'},
  3: {'base1': '#D93A4E', 'base2': '#5E0B1C', 'light': '#FFB0BC', 'deep': '#3D0510', 'gem': '#FF4D6A'},
  4: {'base1': '#8E4FE8', 'base2': '#33116E', 'light': '#D6B8FF', 'deep': '#200947', 'gem': '#B57BFF'},
  5: {'base1': '#3A3A44', 'base2': '#0B0B10', 'light': '#FFE39A', 'deep': '#000000', 'gem': '#FFD25A'},
}
out = sys.argv[1]
for n, t in TIERS.items():
    json.dump(crest(t, n), open(f'{out}/vip{n}-crest.json', 'w'), separators=(',', ':'))
    json.dump(frame(t, n), open(f'{out}/vip{n}-frame.json', 'w'), separators=(',', ':'))
    for name, make in (('mini', mini), ('entrance', entrance), ('effect', effect)):
        json.dump(make(t, n), open(f'{out}/vip{n}-{name}.json', 'w'), separators=(',', ':'))
