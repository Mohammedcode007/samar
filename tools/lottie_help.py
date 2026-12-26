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
                         s={"a": 1, "k": [dict({"t": t, "s": v}, **({"i": {"x": [1, 1, 1], "y": [1, 1, 1]}, "o": {"x": [0, 0, 0], "y": [0, 0, 0]}} if j < len(frames) - 1 else {})) for j, (t, v) in enumerate(frames)]},
                         r=A([(0, 0), (END, 180)])))
    return out
def doc(name, layers, w=200, h=200):
    return {"v": "5.7.4", "fr": FR, "ip": 0, "op": END, "w": w, "h": h, "nm": name, "ddd": 0, "assets": [], "layers": layers}

