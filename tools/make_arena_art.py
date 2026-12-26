import json, math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lottie_help import *
vipsrc = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'make_vip_art.py')).read()
exec(vipsrc.split("TIERS = {")[0].split("from lottie_help import *")[1])  # G, wing, shield_path, crown_parts, gem_parts, sparkles via lhelp

def shade(h, f):
    r, g, b = [int(h.lstrip('#')[i:i+2], 16) for i in (0, 2, 4)]
    if f >= 0: r, g, b = [int(x + (255 - x) * f) for x in (r, g, b)]
    else: r, g, b = [int(x * (1 + f)) for x in (r, g, b)]
    return '#%02X%02X%02X' % (r, g, b)
def rot(pts, deg):
    a = math.radians(deg); c, s = math.cos(a), math.sin(a)
    return [(x * c - y * s, x * s + y * c) for x, y in pts]

def blade(col, short=False):
    L = 70 if short else 86
    b = rot([(-10, -9), (L - 16, -6), (L, 0), (L - 16, 7), (-10, 9)], -38)
    edge = rot([(-10, -9), (L - 16, -6), (L, 0)], -38)
    guard = rot([(-16, -18), (-8, -18), (-8, 18), (-16, 18)], -38)
    handle = rot([(-56, -8), (-16, -8), (-16, 8), (-56, 8)], -38)
    pom = rot([(-60, 0)], -38)[0]
    return [G([poly(handle), gf(shade(col, -.55), shade(col, -.75), -20, 30), st('#0B0F1A', 2.5)]),
            G([poly(rot([(-50, -8), (-46, -8), (-46, 8), (-50, 8)], -38)), poly(rot([(-36, -8), (-32, -8), (-32, 8), (-36, 8)], -38)), fl(col, 80)]),
            G([poly(guard), gf('#E9EEF7', '#7C8699', -20, 20), st('#0B0F1A', 2)]),
            G([el(10, p=pom), fl('#E9EEF7'), st('#0B0F1A', 2)]),
            G([poly(b), gf('#FFFFFF', col, -50, 40, -40, 50), st(shade(col, -.6), 2.4)]),
            G([poly(edge, False), st('#FFFFFF', 2, 80)])]
def butterfly(col):
    b = rot([(-6, -7), (56, -9), (76, -2), (60, 6), (-6, 7)], -38)
    h1 = rot([(-58, -12), (-8, -9), (-8, -2), (-58, -4)], -38)
    h2 = rot([(-58, 4), (-8, 2), (-8, 9), (-58, 12)], -38)
    return [G([poly(h1), poly(h2), gf(shade(col, -.4), shade(col, -.8), -30, 30), st('#06130B', 2.4)]),
            G([el(8, p=rot([(-8, 0)], -38)[0]), fl('#E9EEF7'), st('#06130B', 2)]),
            G([poly(b), gf('#E6FFF1', col, -40, 40, -30, 40), st(shade(col, -.6), 2.4)]),
            G([poly(rot([(10, -6), (50, -7)], -38), False), st('#FFFFFF', 2, 70)])]
def rifle(col):
    body = [(-78, -6), (-20, -10), (40, -10), (40, 2), (-20, 4), (-30, 14), (-60, 14), (-78, 6)]
    barrel = [(40, -6), (84, -6), (84, -1), (40, -1)]
    mag = [(6, 2), (20, 2), (26, 26), (12, 28)]
    grip = [(-14, 2), (-2, 2), (-6, 22), (-18, 22)]
    scope = [(-8, -20), (28, -20), (28, -12), (-8, -12)]
    R = lambda p: rot(p, -12)
    return [G([poly(R(mag)), poly(R(grip)), fl(shade(col, -.7)), st('#140409', 2)]),
            G([poly(R(body)), gf(shade(col, .15), shade(col, -.55), -12, 14), st('#140409', 2.4)]),
            G([poly(R(barrel)), poly(R(scope)), gf('#D7DCE6', '#4C5466', -20, 0), st('#140409', 2)]),
            G([poly(R([(-60, -2), (10, -5)]), False), st('#FFFFFF', 2, 55)])]
def owl(col):
    eye = curve([[-62, 0], [0, -34], [62, 0], [0, 34]], [[0, 0], [-34, 0], [0, 0], [34, 0]], [[0, 0], [34, 0], [0, 0], [-34, 0]])
    eye = curve([[-62, 0], [62, 0]], [[0, 22], [0, -22]], [[0, -40], [0, 40]])
    eye = curve([[-62, 0], [0, -32], [62, 0], [0, 32]], [[22, 22], [-30, 0], [-22, -22], [30, 0]], [[22, -22], [30, 0], [-22, 22], [-30, 0]])
    return [G([eye, gf('#FFFFFF', shade(col, .5), -32, 32), st(shade(col, -.6), 3)]),
            G([el(44), gf(col, shade(col, -.5), -22, 22)]), G([el(18), fl('#0B0717')]), G([el(8, p=(-6, -6)), fl('#FFFFFF')])]
def flower(col):
    petals = [G([el(26, 44, (0, -24)), gf('#FFFFFF', col, -46, 0), st(shade(col, -.5), 2)], tr(r=i * 72)) for i in range(5)]
    return petals + [G([el(24), gf('#FFF6C2', '#F5B700', -12, 12), st('#7A5200', 2)])]
def mirror(col):
    return [G([el(96, 118), gf('#F2E7C9', '#B88A3A', -60, 60), st('#3B2A0E', 3)]), G([el(80, 102), gf('#FFFFFF', col, -50, 50)]),
            G([el(44, p=(-6, -6)), fl('#FFFFFF', 90)]), G([el(40, p=(8, -12)), fl(col)]), G([rc(14, 34, 5, (0, 70)), fl('#B88A3A'), st('#3B2A0E', 2)])]
def magnet(col):
    k = 0.5523 * 40
    u = curve([[-40, 20], [-40, -10], [40, -10], [40, 20]], [[0, 0], [0, 0], [0, -0], [0, 0]], [[0, 0], [0, -50], [0, 0], [0, 0]], False)
    u = curve([[-40, 24], [-40, -6], [40, -6], [40, 24]], [[0, 0], [0, 0], [0, -44], [0, 0]], [[0, 0], [0, -44], [0, 0], [0, 0]], False)
    return [G([u, st('#22060E', 32)]), G([u, st(col, 24)]), G([u, st(shade(col, .4), 6, 70)]),
            G([rc(30, 18, 3, (-40, 32)), rc(30, 18, 3, (40, 32)), gf('#FFFFFF', '#9AA3B5', 24, 42), st('#22060E', 2)])]
def hourglass(col):
    return [G([rc(84, 10, 4, (0, -52)), rc(84, 10, 4, (0, 52)), gf('#F3D7A3', '#8A5A1E', -10, 10), st('#3A2208', 2)]),
            G([poly([(-34, -46), (34, -46), (6, 0), (34, 46), (-34, 46), (-6, 0)]), gf('#FFFFFF', '#CFE6FF', -46, 46, o=100), st('#3A2208', 2.4)]),
            G([poly([(-22, -34), (22, -34), (0, -6)]), fl(col)]), G([poly([(-26, 44), (26, 44), (0, 22)]), fl(col)]),
            G([rc(4, 30, 2, (0, 10)), fl(col)])]
def meteor(col):
    tail = poly([(-8, -20), (86, -78), (52, -30), (96, -44), (22, 14)])
    inner = poly([(0, -10), (70, -58), (40, -20), (74, -30), (16, 6)])
    return [G([tail, gf('#FFE08A', col, 90, -70, 0, 0), st(shade(col, -.4), 1.5, 50)]), G([inner, fl('#FFF3C2', 70)]),
            G([el(64, p=(-10, 12)), gf('#FFD27A', shade(col, -.3), -20, 44), st('#3A1402', 3)]),
            G([el(16, p=(-20, 4)), el(10, p=(2, 24)), el(8, p=(-22, 28)), fl(shade(col, -.55))])]
def heart(col):
    h = curve([[0, 44], [0, -18]], [[62, -28], [-40, -44]], [[-62, -28], [40, -44]])
    t = {'light': '#FFE08A'}
    return [G(wing(-1, .8, t), tr(p=(-30, -6))), G(wing(1, .8, t), tr(p=(30, -6))),
            G([h, gf('#FF9A7A', col, -30, 44), st('#3A0605', 3)]), G([el(16, 10, (-18, -6)), fl('#FFFFFF', 70)])]
def snowshield(col):
    return [G([shield_path(1.0), gf('#FFFFFF', col, -66, 72), st('#0D3A55', 4)]),
            G([shield_path(.8, 4), gf(shade(col, .4), shade(col, -.3), -50, 60)]),
            *[G([poly([(0, -30), (0, 30)], False), st('#FFFFFF', 4)], tr(p=(0, 4), r=a)) for a in (0, 60, 120)]]
def crest(col):
    t = {'base1': col, 'base2': shade(col, -.6), 'light': shade(col, .4), 'deep': shade(col, -.75), 'gem': '#FFFFFF'}
    return [G(wing(-1, .85, t), tr(p=(-36, -4))), G(wing(1, .85, t), tr(p=(36, -4))),
            G([shield_path(.9), gf(GOLD['hi'], GOLD['lo'], -60, 66), st('#2A1606', 3)]),
            G([shield_path(.72, 3), gf(col, shade(col, -.6), -50, 56)]), *gem_parts(t, 1.0, -2)]
def suncrown(col):
    t = {'gem': '#FF3B30'}
    rays = [G([poly([(0, -30), (-6, -78), (6, -78)]), fl(col, 70)], tr(r=i * 30)) for i in range(12)]
    return rays + list(crown_parts(t, 1.2, 8))


def fang(col):
    l = poly([(-30, -30), (-6, -30), (-16, 34)]); r = poly([(6, -30), (30, -30), (16, 34)])
    gum = rc(84, 22, 10, (0, -38))
    drop = curve([[0, 28], [10, 46], [0, 54], [-10, 46]], [[0, 0], [0, -8], [6, 0], [0, 6]], [[0, 0], [0, 6], [-6, 0], [0, -8]])
    return [G([gum, gf('#FF6E8A', shade(col, -.5), -50, -26), st('#2A0410', 2.5)]),
            G([l, r, gf('#FFFFFF', '#D9DEE8', -30, 34), st('#2A0410', 2.5)]),
            G([drop, gf('#FF4D6A', '#8A0A1E', 28, 54), st('#2A0410', 1.5)], tr(p=(16, 6)))]
def hammer(col):
    head = rc(90, 40, 8, (0, -30)); handle = rc(16, 84, 6, (0, 30))
    bolt = poly([(4, -48), (-12, -26), (0, -26), (-6, -10), (12, -34), (0, -34), (8, -48)])
    return [G([handle, gf('#C99A5B', '#5A3A14', 0, 70), st('#1E1206', 2.5)]),
            G([head, gf('#E6ECF5', '#6B7690', -50, -10), st('#141A26', 3)]),
            G([rc(90, 8, 3, (0, -14)), fl(col)]),
            G([bolt, fl('#FFF2A8'), st(shade(col, -.4), 1.5)])]
def crystals(col):
    def hexa(x, y, w, h):
        return poly([(x, y - h), (x + w, y - h * .6), (x + w, y + h * .6), (x, y + h), (x - w, y + h * .6), (x - w, y - h * .6)])
    out = []
    for (x, y, w, h) in [(-34, 14, 16, 34), (34, 18, 15, 30), (0, -4, 22, 52)]:
        out.append(G([hexa(x, y, w, h), gf('#FFFFFF', col, y - h, y + h, x - w, x + w), st(shade(col, -.6), 2.5)]))
        out.append(G([poly([(x, y - h), (x, y + h)], False), st('#FFFFFF', 1.5, 60)]))
    return out
def lotus(col):
    petals = [G([el(26, 58, (0, -26)), gf('#FFFFFF', col, -56, 0), st(shade(col, -.5), 2)], tr(r=a)) for a in (-60, -30, 0, 30, 60)]
    water = G([el(120, 26, (0, 34)), gf(shade(col, .5), shade(col, -.4), 22, 46)])
    return [water] + petals + [G([el(18, p=(0, -2)), fl('#FFE27A'), st('#8A6200', 1.5)])]
def ninja(col):
    return [G([star(4, 64, 16), gf('#F2F5FA', '#5D6680', -60, 60), st('#0D111A', 3)]), G([el(18), fl('#0D111A')]),
            G([star(4, 64, 16), st(col, 1.5, 70)], tr(r=45, s=60))]
def snake(col):
    body = curve([[-60, 40], [-10, 10], [20, -30], [56, -44]], [[0, 0], [-40, 20], [-30, 30], [-14, 0]], [[40, -10], [30, -30], [16, -14], [0, 0]], False)
    return [G([body, st(shade(col, -.6), 26)]), G([body, st(col, 18)]), G([body, st('#E8FFB0', 4, 60, (2, 10))]),
            G([el(34, 26, (60, -46)), gf(col, shade(col, -.5), -60, -32), st(shade(col, -.6), 2.5)]),
            G([el(6, p=(66, -52)), fl('#FFF36A')]), G([poly([(76, -42), (90, -38), (84, -34), (90, -30), (76, -36)]), fl('#FF3B5A')])]
def icedragon(col):
    t = {'light': '#E6FBFF'}
    flake = [G([poly([(0, -40), (0, 40)], False), st('#FFFFFF', 6)], tr(r=a)) for a in (0, 60, 120)]
    tips = [G([poly([(-8, -30), (0, -40), (8, -30)], False), st('#FFFFFF', 4)], tr(r=a)) for a in range(0, 360, 60)]
    return [G(wing(-1, 1.0, t), tr(p=(-18, 0))), G(wing(1, 1.0, t), tr(p=(18, 0))),
            G([el(70), gf(shade(col, .4), shade(col, -.5), -35, 35), st('#0A2A44', 3)])] + flake + tips
def scarab(col):
    return [G([el(70, 84, (0, 8)), gf(GOLD['hi'], GOLD['lo'], -34, 50), st('#3A2404', 3)]),
            G([poly([(0, -34), (0, 50)], False), st('#3A2404', 3)]),
            G([el(40, 26, (0, -40)), gf(GOLD['mid'], GOLD['lo'], -52, -28), st('#3A2404', 2.5)]),
            *[G([poly([(x, y), (x + dx, y + dy)], False), st('#3A2404', 4)]) for (x, y, dx, dy) in [(-30, 0, -24, -10), (30, 0, 24, -10), (-30, 24, -24, 12), (30, 24, 24, 12)]],
            G([el(22, p=(0, 6)), gf('#FFFFFF', col, -6, 18), st('#3A2404', 2)])]
def fan(col):
    ribs = [G([poly([(0, 40), (-6, -50), (6, -50)]), gf('#FFFFFF', col, -50, 40), st(shade(col, -.5), 1.5)], tr(p=(0, 0), r=a)) for a in range(-60, 61, 20)]
    return ribs + [G([el(16, p=(0, 40)), fl('#2A1A06'), st(GOLD['mid'], 2)]), G([poly([(-40, 0), (40, 0)], False), st('#FFFFFF', 0.1, 0)])]
def wand(col):
    return [G([rc(10, 96, 4, (-14, 26)), gf('#F0E6FF', '#6B4AA8', -20, 70), st('#1A0E2E', 2)], tr(r=-24)),
            G([star(5, 34, 14, p=(16, -36)), gf('#FFFFFF', col, -70, -4), st(shade(col, -.5), 2.5)]),
            G([star(4, 8, 2, p=(-30, -50)), star(4, 6, 2, p=(46, -10)), fl('#FFFFFF')])]
def bow(col):
    k = 0.5523
    arc = curve([[-10, -70], [-10, 70]], [[0, 0], [60, 40]], [[60, -40], [0, 0]], False)
    return [G([arc, st(shade(col, -.6), 12)]), G([arc, st(col, 7)]), G([poly([(-10, -70), (-10, 70)], False), st('#F4F7FF', 2)]),
            G([poly([(-70, 0), (60, 0)], False), st('#E8E2D2', 4)]), G([poly([(60, -10), (82, 0), (60, 10)]), gf('#FFFFFF', col, 60, 82, -10, 10), st(shade(col, -.6), 1.5)]),
            G([poly([(-70, 0), (-82, -10), (-78, 0), (-82, 10)]), fl(col)])]
def chalice(col):
    cup = curve([[-40, -46], [40, -46], [0, 10]], [[0, 0], [0, 0], [26, 0]], [[0, 0], [0, 40], [-26, 0]])
    cup = curve([[-40, -46], [40, -46], [0, 10]], [[-4, 40], [0, 0], [24, 0]], [[0, 0], [4, 40], [-24, 0]])
    return [G([rc(12, 34, 3, (0, 26)), rc(58, 12, 5, (0, 46)), gf(GOLD['hi'], GOLD['lo'], 10, 52), st('#3A2404', 2.5)]),
            G([cup, gf(GOLD['hi'], GOLD['lo'], -46, 10), st('#3A2404', 3)]),
            G([el(76, 16, (0, -46)), gf('#FF5470', shade(col, -.5), -54, -38), st('#3A0610', 2)]),
            G([star(4, 7, 2, p=(-18, -20)), fl(col)])]

DRAW = {'sapphire_blade': lambda c: blade(c), 'spark_dagger': lambda c: blade(c, True), 'emerald_wings': butterfly,
        'storm_rifle': rifle, 'owl_eye': owl, 'dew_flower': flower, 'moon_mirror': mirror, 'void_magnet': magnet,
        'sand_clock': hourglass, 'ember_meteor': meteor, 'phoenix_heart': heart, 'frost_shield': snowshield,
        'dragon_crest': crest, 'sun_crown': suncrown,
        'vampire_fang': fang, 'thunder_hammer': hammer, 'crystal_wall': crystals, 'lotus_spring': lotus, 'ninja_star': ninja,
        'venom_snake': snake, 'ice_dragon': icedragon, 'golden_scarab': scarab, 'wind_fan': fan, 'star_wand': wand,
        'cosmic_bow': bow, 'royal_chalice': chalice}
COLORS = {'sapphire_blade': '#3D6BFF', 'spark_dagger': '#FFC23D', 'frost_shield': '#7FD8FF', 'owl_eye': '#C9A3FF', 'dew_flower': '#5BE3A8',
          'emerald_wings': '#19E07A', 'dragon_crest': '#FF7A2F', 'moon_mirror': '#B8C7FF', 'void_magnet': '#FF3D6E', 'storm_rifle': '#FF2E4D',
          'sun_crown': '#FFD24D', 'sand_clock': '#E8B26A', 'ember_meteor': '#FF6A1F', 'phoenix_heart': '#FF3B30',
          'vampire_fang': '#E0244A', 'thunder_hammer': '#FFD83D', 'crystal_wall': '#7AE7FF', 'lotus_spring': '#FF8FC8', 'ninja_star': '#9AA8C8',
          'venom_snake': '#7BE33A', 'ice_dragon': '#5CC8FF', 'golden_scarab': '#2BE0C8', 'wind_fan': '#A3F0D8', 'star_wand': '#C07BFF',
          'cosmic_bow': '#6B5BFF', 'royal_chalice': '#E03A5E'}

def card_art(key):
    col = COLORS[key]; W = H = 240; c = (120, 124)
    L = []
    L.append(layer('glow', [G([el(170), fl(col)])], c, s=pulse(84, 100), o=A([(0, 18), (END / 2, 38), (END, 18)])))
    L.append(layer('ring', [G([el(186), st(col, 2, 45, (3, 16))])], c, r=A([(0, 0), (END, 360)])))
    spin = {'dew_flower': A([(0, 0), (END, 72)]), 'owl_eye': S(0)}.get(key, A([(0, -4), (END / 2, 4), (END, -4)]))
    L.append(layer('item', [G(DRAW[key](col))], c, r=spin,
                   s=A([(0, [100, 100, 100]), (END / 2, [106, 106, 100]), (END, [100, 100, 100])])))
    L[-1]['ks']['p'] = A([(0, [c[0], c[1] + 4, 0]), (END / 2, [c[0], c[1] - 6, 0]), (END, [c[0], c[1] + 4, 0])])
    L += sparkles(c[0], c[1], 86, '#FFFFFF', 4, 9)
    return doc2(f'arena-{key}', L, W, H)

def chest():
    W = H = 320; c = (160, 178)
    L = []
    L.append(layer('glow', [G([el(280), fl('#4FE3FF')])], c, s=pulse(86, 102), o=A([(0, 14), (END / 2, 34), (END, 14)])))
    rays = [G([poly([(0, 0), (-9, -170), (9, -170)]), fl('#9BF2FF', 26)], tr(r=i * 20)) for i in range(18)]
    L.append(layer('rays', rays, (c[0], c[1] - 20), r=A([(0, 0), (END, 40)])))
    box = [G([rc(190, 104, 14, (0, 30)), gf('#FFB347', '#9C4A10', -20, 82), st('#3A1604', 4)]),
           G([rc(190, 14, 4, (0, 8)), rc(190, 14, 4, (0, 70)), rc(16, 104, 4, (-70, 30)), rc(16, 104, 4, (70, 30)), gf('#FFF0B8', '#C99232', 0, 80), st('#3A1604', 2)]),
           G([rc(34, 40, 8, (0, 34)), gf('#E6F6FF', '#6FA8C8', 14, 54), st('#0B2A3A', 2.5)]), G([el(12, p=(0, 36)), fl('#0B2A3A')])]
    L.append(layer('box', [G(box)], c))
    lid = [G([curve([[-95, 0], [95, 0], [95, -18], [-95, -18]], [[0, 0], [0, 0], [40, -40], [0, 0]], [[0, 0], [0, 0], [0, 0], [-40, -40]]),
              poly([(-95, 0), (95, 0), (95, -26), (-95, -26)]), gf('#4FD4FF', '#1C5E9C', -40, 0), st('#08243D', 4)]),
           G([rc(190, 10, 3, (0, -4)), gf('#FFF0B8', '#C99232', -8, 2), st('#3A1604', 2)]),
           G([poly([(-60, -28), (60, -28), (40, -40), (-40, -40)]), fl('#BDF3FF', 55)])]
    L.append(layer('lid', [G(lid)], (c[0], c[1] - 22), r=A([(0, 0), (12, -5), (24, 3), (36, 0), (END, 0)]),
                   s=A([(0, [100, 100, 100]), (12, [104, 96, 100]), (24, [100, 100, 100]), (END, [100, 100, 100])])))
    L += sparkles(c[0], c[1] - 10, 120, '#FFFFFF', 6, 12)
    return doc2('arena-chest', L, W, H)

out = sys.argv[1]
for k in DRAW: json.dump(card_art(k), open(f'{out}/{k}.json', 'w'), separators=(',', ':'))
json.dump(chest(), open(f'{out}/chest.json', 'w'), separators=(',', ':'))
