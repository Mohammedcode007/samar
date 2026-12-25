import json, sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lottie_help import *
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'make_rank_art.py')).read()
exec('def gem(' + src.split('\ndef gem(')[1].split('def badge(')[0])   # gem, bolt, crown, headset, shield, vipstar, moon
vipsrc = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'make_vip_art.py')).read()
exec(vipsrc.split("TIERS = {")[0].split("from lottie_help import *")[1])  # G, wing, shield_path, crown_parts, shine_layer, GOLD…

def check(c):
    return [gr([poly([(-20, 0), (-6, 16), (22, -16)], False), st(c['deep'], 14)]), gr([poly([(-20, 0), (-6, 16), (22, -16)], False), st('#FFFFFF', 8)])]
EMB = {'merchant': gem, 'agent': bolt, 'admin': crown, 'support': headset, 'supervisor': check, 'vip': vipstar, 'star': moon}
P = {
  'merchant':   {'base1': '#1BB5A3', 'base2': '#0B5E63', 'light': '#7FF3DF', 'deep': '#064146', 'gem': '#FF5C8A'},
  'agent':      {'base1': '#FF9F2E', 'base2': '#B34A0B', 'light': '#FFE08A', 'deep': '#6E2A05', 'gem': '#FFFFFF'},
  'admin':      {'base1': '#E8434F', 'base2': '#7A1022', 'light': '#FFD36E', 'deep': '#4E0814', 'gem': '#36D1FF'},
  'support':    {'base1': '#3D8BFF', 'base2': '#173E9C', 'light': '#A9D4FF', 'deep': '#0C2466', 'gem': '#FFFFFF'},
  'supervisor': {'base1': '#2FBF6A', 'base2': '#0E6B37', 'light': '#B6F7C9', 'deep': '#07401F', 'gem': '#FFFFFF'},
  'vip':        {'base1': '#9B5CFF', 'base2': '#45168F', 'light': '#FFDF7E', 'deep': '#2A0A5E', 'gem': '#FFFFFF'},
  'star':       {'base1': '#3A4C8F', 'base2': '#141B3D', 'light': '#FFE7A3', 'deep': '#0B1029', 'gem': '#FFFFFF'},
}
def rank_crest(key):
    t = P[key]; W = H = 300; c = (150, 160)
    L = []
    L.append(layer('glow', [G([el(250), fl(t['light'])])], c, s=pulse(86, 100), o=A([(0, 16), (END / 2, 36), (END, 16)])))
    rays = [G([poly([(0, 0), (-7, -140), (7, -140)]), fl(t['light'], 30)], tr(r=i * 22.5)) for i in range(16)]
    L.append(layer('rays', rays, c, r=A([(0, 0), (END, 45)]), o=A([(0, 50), (END / 2, 90), (END, 50)])))
    for side in (-1, 1):
        L.append(layer(f'wing{side}', [G(wing(side, 1.0, t))], (c[0] + 50 * side, c[1] - 6), r=A([(0, 0), (END / 2, -6 * side), (END, 0)])))
    L.append(layer('shield', [G([G([shield_path(1.1), fl(GOLD['deep'])]), G([shield_path(1.02), gf(GOLD['hi'], GOLD['lo'], -66, 72)]),
                              G([shield_path(.9, 2), gf(t['base1'], t['base2'], -60, 66), st(GOLD['deep'], 2)]),
                              G([shield_path(.72, 5), gf(t['base2'], t['base1'], -46, 56), st(GOLD['hi'], 1.6)]),
                              G([el(90, 36, (0, -34)), fl('#FFFFFF', 12)])])], c))
    L.append(shine_layer('shine', shield_path(1.02), c, 110, 150))
    em = EMB[key](t)
    L.append(layer('emblem', [G(em)], (c[0], c[1] + 2), s=A([(0, [72, 72, 100]), (END / 2, [80, 80, 100]), (END, [72, 72, 100])])))
    L.append(layer('crown', [G(crown_parts(t, .78))], (c[0], c[1] - 84), s=pulse(100, 104)))
    # a jewelled ribbon under the shield (the rank's name is written by the app beside it)
    rib = [(-70, -12), (70, -12), (82, 0), (70, 12), (-70, 12), (-82, 0)]
    L.append(layer('ribbon', [G([G([poly(rib), gf(t['base1'], t['base2'], -12, 12), st(GOLD['deep'], 6)]), G([poly(rib), st(GOLD['mid'], 3)]),
                                 G([star(4, 9, 3, (-30, 0)), star(4, 12, 4, (0, 0)), star(4, 9, 3, (30, 0)), fl(GOLD['hi'])]),
                                 G([el(7, p=(-74, 0)), el(7, p=(74, 0)), fl(t['light'])])])], (c[0], c[1] + 74)))
    L += sparkles(c[0], c[1] - 10, 112, '#FFFFFF', 5, 10)
    return doc2(f'{key}-crest', L, W, H)
out = sys.argv[1]
for k in EMB: json.dump(rank_crest(k), open(f'{out}/{k}.json', 'w'), separators=(',', ':'))
