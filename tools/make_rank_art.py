import json, math, os, sys
FR, END = 30, 90
def S(v): return {"a": 0, "k": v}
def A(frames):  # [(t, value)]
    ks = []
    for i, (t, v) in enumerate(frames):
        k = {"t": t, "s": v if isinstance(v, list) else [v]}
        if i < len(frames) - 1:
            n = len(k["s"])
            k["i"] = {"x": [0.45] * n, "y": [1] * n}; k["o"] = {"x": [0.55] * n, "y": [0] * n}
        ks.append(k)
    return {"a": 1, "k": ks}
def hexc(h, a=1):
    h = h.lstrip('#'); return [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)] + [a]
def tr(p=(0, 0), s=100, r=0, o=100):
    return {"ty": "tr", "p": S(list(p)), "a": S([0, 0]), "s": S([s, s]) if not isinstance(s, dict) else s,
            "r": S(r) if not isinstance(r, dict) else r, "o": S(o) if not isinstance(o, dict) else o, "sk": S(0), "sa": S(0)}
def el(w, h=None, p=(0, 0)): return {"ty": "el", "p": S(list(p)), "s": S([w, h or w]), "d": 1}
def rc(w, h, rad=0, p=(0, 0)): return {"ty": "rc", "p": S(list(p)), "s": S([w, h]), "r": S(rad), "d": 1}
def poly(pts, closed=True):
    z = [[0, 0]] * len(pts)
    return {"ty": "sh", "d": 1, "ks": S({"c": closed, "v": [list(p) for p in pts], "i": z, "o": z})}
def curve(v, i, o, closed=True): return {"ty": "sh", "d": 1, "ks": S({"c": closed, "v": v, "i": i, "o": o})}
def star(pts, outer, inner, p=(0, 0), rot=0):
    return {"ty": "sr", "sy": 1, "d": 1, "pt": S(pts), "p": S(list(p)), "r": S(rot), "ir": S(inner), "is": S(0), "or": S(outer), "os": S(0)}
def fl(c, o=100): return {"ty": "fl", "c": S(hexc(c)), "o": S(o) if not isinstance(o, dict) else o, "r": 1}
def gf(c1, c2, y1=-60, y2=60, x1=0, x2=0, o=100):
    a, b = hexc(c1), hexc(c2)
    return {"ty": "gf", "o": S(o), "r": 1, "t": 1, "s": S([x1, y1]), "e": S([x2, y2]),
            "g": {"p": 2, "k": S([0, a[0], a[1], a[2], 1, b[0], b[1], b[2]])}}
def st(c, w, o=100, dash=None):
    s = {"ty": "st", "c": S(hexc(c)), "o": S(o), "w": S(w), "lc": 2, "lj": 2, "ml": 4}
    if dash: s["d"] = [{"n": "d", "nm": "d", "v": S(dash[0])}, {"n": "g", "nm": "g", "v": S(dash[1])}, {"n": "o", "nm": "o", "v": S(0)}]
    return s
def gr(items, t=None): return {"ty": "gr", "it": items + [t or tr()]}
def layer(name, shapes, p, s=None, r=None, o=None, ind=[0]):
    ind[0] += 1
    return {"ddd": 0, "ind": ind[0], "ty": 4, "nm": name, "sr": 1, "ao": 0, "ip": 0, "op": END, "st": 0, "bm": 0,
            "ks": {"o": o or S(100), "r": r or S(0), "p": S([p[0], p[1], 0]), "a": S([0, 0, 0]), "s": s or S([100, 100, 100])},
            "shapes": shapes}
def pulse(lo, hi, phase=0):
    a, b = (lo, hi) if phase == 0 else (hi, lo)
    return A([(0, [a, a, 100]), (END / 2, [b, b, 100]), (END, [a, a, 100])])
def sparkles(cx, cy, radius, color, n=4, size=9):
    out = []
    for k in range(n):
        ang = -math.pi / 2 + k * 2 * math.pi / n + 0.6
        x, y = cx + radius * math.cos(ang), cy + radius * math.sin(ang)
        t0 = int(k * END / n)
        keys = sorted({(t0 % END), ((t0 + 15) % END), ((t0 + 30) % END)})
        frames = []
        for t in range(0, END + 1, 5):
            d = (t - t0) % END
            v = 0 if d > 30 else (100 * math.sin(math.pi * d / 30))
            frames.append((t, [round(v, 1)] * 2 + [100]))
        out.append(layer(f"sparkle{k}", [gr([star(4, size, size * 0.28), fl(color)])], (x, y),
                         s={"a": 1, "k": [{"t": t, "s": v} for t, v in frames]},
                         r=A([(0, 0), (END, 180)])))
    return out
def doc(name, layers, w=200, h=200):
    return {"v": "5.7.4", "fr": FR, "ip": 0, "op": END, "w": w, "h": h, "nm": name, "ddd": 0, "assets": [], "layers": layers}

# ---------- emblems (centered at 0,0, about ±38) ----------
def gem(c):
    out = [(-34, -12), (-20, -30), (20, -30), (34, -12), (0, 34)]
    return [gr([poly(out), gf('#FFFFFF', c['light'], -30, 34), st(c['deep'], 3)]),
            gr([poly([(-34, -12), (-20, -30), (20, -30), (34, -12)]), fl('#FFFFFF', 55)]),
            gr([poly([(-14, -12), (14, -12), (0, 34)]), fl(c['deep'], 30)]),
            gr([poly([(-20, -30), (-14, -12), (0, -30), (14, -12), (20, -30)], False), st(c['deep'], 2, 70)]),
            gr([poly([(-34, -12), (34, -12)], False), st(c['deep'], 2, 70)])]
def bolt(c):
    return [gr([poly([(8, -40), (-24, 6), (-2, 6), (-10, 40), (24, -8), (2, -8), (12, -40)]), gf('#FFFFFF', c['light'], -40, 40), st(c['deep'], 3)])]
def crown(c, metal=None):
    hi, lo = (metal or ('#FFFFFF', c['light']))
    body = poly([(-36, 20), (-38, -16), (-18, 2), (0, -30), (18, 2), (38, -16), (36, 20)])
    return [gr([body, gf(hi, lo, -30, 22), st(c['deep'], 3)]),
            gr([rc(74, 12, 4, (0, 24)), gf(lo, c['deep'], 18, 30), st(c['deep'], 3)]),
            gr([el(9, p=(-38, -18)), el(9, p=(38, -18)), el(11, p=(0, -32)), fl(hi), st(c['deep'], 2)]),
            gr([el(8, p=(0, 24)), fl(c['gem'])]), gr([el(6, p=(-22, 24)), el(6, p=(22, 24)), fl('#FFFFFF', 80)])]
def headset(c):
    k = 0.5523 * 30
    arc = curve([[-30, 6], [0, -28], [30, 6]], [[0, 0], [-k, 0], [0, -k]], [[0, -k], [k, 0], [0, 0]], False)
    return [gr([arc, st(c['deep'], 11)]), gr([arc, st('#FFFFFF', 6)]),
            gr([rc(16, 28, 7, (-30, 14)), rc(16, 28, 7, (30, 14)), gf('#FFFFFF', c['light'], 0, 28), st(c['deep'], 3)]),
            gr([curve([[30, 28], [8, 38]], [[0, 0], [10, 2]], [[0, 10], [0, 0]], False), st(c['deep'], 4)]),
            gr([el(10, p=(6, 38)), fl('#FFFFFF'), st(c['deep'], 2.5)])]
def shield(c):
    v = [[0, -38], [32, -26], [30, 6], [0, 38], [-30, 6], [-32, -26]]
    i = [[0, 0], [0, 0], [0, 0], [22, -10], [0, 0], [0, 0]]
    o = [[0, 0], [0, 0], [-2, 18], [0, 0], [-22, -10], [0, 0]]
    i[4] = [0, 0]; o[2] = [0, 0]
    sh = curve(v, [[0, 0], [0, 0], [0, -14], [18, 4], [-18, 16], [0, 0]], [[0, 0], [0, 14], [0, 0], [-18, 4], [0, -14], [0, 0]])
    sh = curve([[0, -38], [32, -26], [28, 8], [0, 38], [-28, 8], [-32, -26]],
               [[0, 0], [0, 0], [4, -14], [16, -8], [-14, 18], [0, 0]],
               [[0, 0], [0, 0], [-4, 16], [-16, -8], [14, -18], [0, 0]])
    sh = curve([[0, -38], [32, -26], [28, 8], [0, 38], [-28, 8], [-32, -26]],
               [[0, 0], [0, 0], [2, -16], [14, -10], [-12, 16], [0, 0]],
               [[0, 0], [0, 0], [-4, 16], [-14, -10], [4, -14], [0, 0]])
    return [gr([sh, gf('#FFFFFF', c['light'], -38, 38), st(c['deep'], 3)]),
            gr([poly([(-13, 0), (-3, 11), (15, -11)], False), st(c['deep'], 7)])]
def vipstar(c):
    return [gr([star(5, 40, 17, rot=0), gf('#FFFFFF', c['light'], -40, 36), st(c['deep'], 3)]),
            gr([star(5, 16, 7), fl('#FFFFFF', 80)])]
def moon(c):
    return [gr([el(70, p=(-4, 2)), gf('#FFFFFF', c['light'], -34, 36), st(c['deep'], 3)]),
            gr([el(58, p=(14, -8)), fl(c['base2'])]),
            gr([star(5, 13, 5.5, p=(18, 8)), fl('#FFFFFF')]), gr([star(4, 6, 2, p=(28, -14)), fl('#FFFFFF', 85)])]
def trophy(c):
    k = 0.5523
    cup = curve([[-30, -34], [30, -34], [0, 14]], [[0, 0], [0, 0], [22, 0]], [[0, 0], [0, 30], [-22, 0]])
    cup = curve([[-30, -34], [30, -34], [0, 14]], [[0, 0], [0, 0], [26, 0]], [[0, 0], [0, 34], [-26, 0]])
    cup = curve([[-30, -34], [30, -34], [0, 14]], [[-26, 0], [0, 0], [24, 0]], [[0, 0], [2, 34], [-24, 0]])
    cup = curve([[-30, -34], [30, -34], [0, 14]], [[-2, 34], [0, 0], [18, 0]], [[0, 0], [2, 34], [-18, 0]])
    handles = gr([el(26, p=(-30, -18)), el(26, p=(30, -18)), st(c['deep'], 9)]), gr([el(26, p=(-30, -18)), el(26, p=(30, -18)), st(c['light'], 4)])
    return [*handles, gr([cup, gf('#FFFFFF', c['light'], -34, 14), st(c['deep'], 3)]),
            gr([rc(10, 16, 2, (0, 20)), fl(c['light']), st(c['deep'], 2.5)]),
            gr([rc(40, 10, 3, (0, 32)), gf(c['light'], c['deep'], 26, 38), st(c['deep'], 2.5)]),
            gr([star(5, 10, 4, p=(0, -14)), fl('#FFFFFF')])]

def badge(name, emblem, c, ring=True, base=True, bob=False, w=200, h=200, glow_r=150):
    cx, cy = w / 2, h / 2
    L = []
    L += sparkles(cx, cy, 70 if base else 52, '#FFFFFF' if base else c['light'], 4, 9)
    L.append(layer('emblem', [gr(list(reversed(emblem(c))))], (cx, cy + (0 if base else 4)), s=pulse(100, 108),
                   r=A([(0, -4), (END / 2, 4), (END, -4)]) if bob else S(0)))
    if base:
        L.append(layer('shine', [gr([el(84, 42, (0, -18)), fl('#FFFFFF', 12)])], (cx, cy)))
        L.append(layer('disc', [gr([el(116), gf(c['base1'], c['base2'], -58, 58), st(c['deep'], 3)])], (cx, cy)))
    if ring:
        L.append(layer('ring', [gr([el(140), st(c['light'], 4, 90, (10, 9)), ])], (cx, cy), r=A([(0, 0), (END, 360)])))
        L.append(layer('ring2', [gr([el(152), st('#FFFFFF', 1.6, 45, (3, 14))])], (cx, cy), r=A([(0, 360), (END, 0)])))
    L.append(layer('glow', [gr([el(glow_r), fl(c['light'])])], (cx, cy), s=pulse(88, 104), o=A([(0, 14), (END / 2, 32), (END, 14)])))
    return doc(name, L, w, h)

P = {
  'merchant':   {'base1': '#1BB5A3', 'base2': '#0B5E63', 'light': '#7FF3DF', 'deep': '#064146', 'gem': '#FF5C8A'},
  'agent':      {'base1': '#FF9F2E', 'base2': '#B34A0B', 'light': '#FFE08A', 'deep': '#6E2A05', 'gem': '#FFFFFF'},
  'admin':      {'base1': '#E8434F', 'base2': '#7A1022', 'light': '#FFD36E', 'deep': '#4E0814', 'gem': '#36D1FF'},
  'support':    {'base1': '#3D8BFF', 'base2': '#173E9C', 'light': '#A9D4FF', 'deep': '#0C2466', 'gem': '#FFFFFF'},
  'supervisor': {'base1': '#2FBF6A', 'base2': '#0E6B37', 'light': '#B6F7C9', 'deep': '#07401F', 'gem': '#FFFFFF'},
  'vip':        {'base1': '#9B5CFF', 'base2': '#45168F', 'light': '#FFDF7E', 'deep': '#2A0A5E', 'gem': '#FFFFFF'},
  'star':       {'base1': '#3A4C8F', 'base2': '#141B3D', 'light': '#FFE7A3', 'deep': '#0B1029', 'gem': '#FFFFFF'},
}
EMB = {'merchant': gem, 'agent': bolt, 'admin': crown, 'support': headset, 'supervisor': shield, 'vip': vipstar, 'star': moon}
out = sys.argv[1]
for k, f in EMB.items():
    json.dump(badge(k, f, P[k]), open(f'{out}/ranks/{k}.json', 'w'), separators=(',', ':'))
METAL = {'first': ('#FFF3C4', '#E3A92F', '#7A4D08', '#E8434F'), 'second': ('#FFFFFF', '#B8C2D4', '#4E5970', '#3D8BFF'), 'third': ('#FFE2C4', '#C9824A', '#6B3714', '#2FBF6A')}
for place, (hi, lo, deep, g) in METAL.items():
    c = {'light': lo, 'deep': deep, 'gem': g}
    json.dump(badge(place, lambda c, hi=hi, lo=lo: crown(c, (hi, lo)), c, ring=False, base=False, bob=True, glow_r=120), open(f'{out}/top/{place}.json', 'w'), separators=(',', ':'))
# header: a trophy with turning rays, wide
c = {'light': '#F5C451', 'deep': '#6E4508', 'gem': '#FFFFFF', 'base1': '', 'base2': ''}
W, H = 360, 180
L = sparkles(W / 2, H / 2, 74, '#FFE7A3', 6, 10)
L.append(layer('trophy', [gr(list(reversed(trophy(c))))], (W / 2, H / 2 + 6), s=pulse(118, 128)))
rays = [gr([poly([(0, 0), (-8, -84), (8, -84)]), fl('#FFE7A3', 35)], tr(r=i * 30)) for i in range(12)]
L.append(layer('rays', rays, (W / 2, H / 2), r=A([(0, 0), (END, 60)]), o=A([(0, 60), (END / 2, 100), (END, 60)])))
L.append(layer('glow', [gr([el(150), fl('#F5C451')])], (W / 2, H / 2), s=pulse(90, 106), o=A([(0, 16), (END / 2, 32), (END, 16)])))
json.dump(doc('header', L, W, H), open(f'{out}/top/header.json', 'w'), separators=(',', ':'))
