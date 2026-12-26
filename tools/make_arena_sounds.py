"""Samar's own arena sounds, made from sine waves and noise (no samples from anywhere)."""
import numpy as np, subprocess, os, sys
SR = 44100
rng = np.random.default_rng(7)
def t(d): return np.arange(int(SR * d)) / SR
def env(n, a=.005, r=.2, curve=3):
    x = np.ones(n); A = int(SR * a)
    if A: x[:A] = np.linspace(0, 1, A)
    tail = np.linspace(1, 0, n - A) ** curve if n > A else []
    x[A:] = tail
    return x
def tone(f0, d, f1=None, wave='sine', vib=0):
    tt = t(d); f = np.linspace(f0, f1 or f0, len(tt))
    if vib: f = f * (1 + vib * np.sin(2 * np.pi * 6 * tt))
    ph = 2 * np.pi * np.cumsum(f) / SR
    if wave == 'sine': return np.sin(ph)
    if wave == 'tri': return 2 / np.pi * np.arcsin(np.sin(ph))
    if wave == 'saw': return 2 * ((ph / (2 * np.pi)) % 1) - 1
    if wave == 'square': return np.sign(np.sin(ph)) * .6
def noise(d): return rng.uniform(-1, 1, int(SR * d))
def lowpass(x, k=0.05):
    y = np.zeros_like(x); a = 0.0
    for i, v in enumerate(x): a += k * (v - a); y[i] = a
    return y
def lp(x, cutoff):  # fast one-pole via lfilter-like loop using numpy cumulative trick (approx)
    k = 1 - np.exp(-2 * np.pi * cutoff / SR)
    return lowpass(x, k)
def hp(x, cutoff): return x - lp(x, cutoff)
def mix(*parts):
    n = max(len(p) for p in parts); out = np.zeros(n)
    for p in parts: out[:len(p)] += p
    return out
def at(x, sec):
    return np.concatenate([np.zeros(int(SR * sec)), x])
def chord(freqs, d, wave='tri', r=3):
    return sum(tone(f, d, wave=wave) for f in freqs) / len(freqs) * env(int(SR * d), .01, curve=r)
def norm(x, peak=.89): return x / (np.max(np.abs(x)) + 1e-9) * peak
def echo(x, delay=.12, fb=.35, n=3):
    out = np.concatenate([x, np.zeros(int(SR * delay * n))])
    for k in range(1, n + 1):
        d = int(SR * delay * k); out[d:d + len(x)] += x * fb ** k
    return out

S = {}
S['pick'] = tone(900, .07, 1500, 'tri') * env(int(SR * .07), .002, curve=2) * .7
whoosh = lp(noise(.35), 2500) * np.sin(np.linspace(0, np.pi, int(SR * .35))) ** 2
S['play'] = mix(whoosh * .8, at(tone(120, .18, 60) * env(int(SR * .18), .002), .22) * .9)
S['hit'] = mix(lp(noise(.18), 1800) * env(int(SR * .18), .001, curve=4), tone(160, .22, 45) * env(int(SR * .22), .001, curve=2))
S['pierce'] = mix(tone(2400, .25, 600, 'saw') * env(int(SR * .25), .002, curve=3) * .35, hp(noise(.12), 3000) * env(int(SR * .12), .001) * .5, at(tone(140, .15, 60) * env(int(SR * .15)), .08))
S['shield'] = echo(sum(tone(f, .9) * env(int(SR * .9), .004, curve=4) for f in (1046, 1568, 2093, 2637)) / 4, .07, .3)
S['heal'] = echo(np.concatenate([chord([f, f * 1.5], .16, 'sine', 2) for f in (523, 659, 784, 1046)]), .1, .3)
bub = np.concatenate([tone(f, .07, f * 1.8) * env(int(SR * .07), .005, curve=2) for f in rng.uniform(180, 420, 9)])
S['poison'] = mix(bub * .8, lp(noise(.65), 600) * env(int(SR * .65), .05, curve=1.5) * .4)
crack = np.concatenate([hp(noise(.02), 4000) * env(int(SR * .02), .001) * rng.uniform(.3, 1) for _ in range(18)])
S['freeze'] = mix(crack * .7, tone(3200, 1.0, 1800) * env(int(SR * 1.0), .01, curve=2) * .25, tone(4100, .9, 2600) * env(int(SR * .9), .02, curve=2) * .18)
S['reflect'] = mix(tone(880, .12) * env(int(SR * .12), .002), at(tone(1320, .2) * env(int(SR * .2), .002), .12), at(tone(1760, .3) * env(int(SR * .3), .002, curve=2), .26))
rumble = lp(noise(1.6), 220) * np.linspace(.2, 1, int(SR * 1.6)) ** 2
S['storm'] = mix(rumble, at(mix(lp(noise(.9), 900) * env(int(SR * .9), .002, curve=2), tone(80, 1.0, 30) * env(int(SR * 1.0), .002, curve=1.5)), 1.4) * 1.3)
S['steal'] = mix(tone(200, .5, 1400, 'saw', vib=.05) * env(int(SR * .5), .02, curve=1) * .35, at(tone(1600, .15) * env(int(SR * .15)), .45))
S['focus'] = echo(tone(300, .55, 1200, 'tri') * env(int(SR * .55), .3, curve=1) * .8, .08, .3)
S['phoenix'] = mix(lp(noise(1.4), 1500) * np.linspace(0, 1, int(SR * 1.4)) ** 1.5 * .7, tone(220, 1.4, 880, 'saw') * np.linspace(0, 1, int(SR * 1.4)) * .25,
                   at(chord([523, 659, 784, 1046], 1.2, 'tri', 2), 1.3) * 1.2)
S['drain'] = mix(tone(900, .6, 180, 'tri', vib=.08) * env(int(SR * .6), .05, curve=1) * .6, lp(noise(.6), 900) * np.linspace(1, 0, int(SR * .6)) * .4, at(chord([392, 587], .35, 'sine'), .5))
S['fall'] = mix(tone(400, 1.2, 50, 'saw') * env(int(SR * 1.2), .005, curve=1.2) * .45, lp(noise(.8), 400) * env(int(SR * .8), .002, curve=2), at(tone(60, .8, 35) * env(int(SR * .8)), .3))
fan = [(523, 0), (659, .14), (784, .28), (1046, .42)]
S['victory'] = echo(mix(*[at(chord([f, f * 1.25, f * 1.5], .5, 'saw', 2) * .5, d) for f, d in fan], at(chord([1046, 1318, 1568, 2093], 1.4, 'saw', 2) * .7, .62)), .11, .25)
S['defeat'] = mix(*[at(tone(f, .45, f * .97, 'tri', vib=.02) * env(int(SR * .45), .01, curve=1.5), d) for f, d in [(392, 0), (370, .45), (349, .9)]], at(tone(330, 1.2, 300, 'tri', vib=.03) * env(int(SR * 1.2), .01, curve=1.5), 1.35))
S['turn'] = echo(tone(1318, .35) * env(int(SR * .35), .003, curve=3) * .7 + tone(1975, .35) * env(int(SR * .35), .003, curve=4) * .3, .09, .25)
S['start'] = mix(*[at(mix(lp(noise(.12), 700) * env(int(SR * .12), .001, curve=3), tone(90, .2, 50) * env(int(SR * .2))), d) for d in (0, .18, .36)],
                 at(chord([196, 247, 294, 392], 1.4, 'saw', 1.6) * .8, .5))
S['shake'] = np.concatenate([lp(noise(.08), 1200) * env(int(SR * .08), .002, curve=2) * (0.5 + k / 12) for k in range(8)])
S['open'] = mix(lp(noise(.5), 3000) * env(int(SR * .5), .001, curve=3), tone(100, .4, 40) * env(int(SR * .4)), at(echo(np.concatenate([tone(f, .08) * env(int(SR * .08)) for f in (1568, 2093, 2637, 3136, 2637, 3136)]), .06, .35) * .6, .15))
S['legendary'] = echo(mix(chord([262, 330, 392, 523], 2.0, 'saw', 1.4) * .7, at(chord([523, 659, 784, 1046, 1318], 1.6, 'tri', 1.6), .35), lp(noise(2.0), 4000) * np.linspace(0, 1, int(SR * 2.0)) * env(int(SR * 2.0), .5, curve=1) * .15), .13, .3)

out = sys.argv[1]
os.makedirs(out, exist_ok=True)
for name, x in S.items():
    x = norm(np.asarray(x, dtype=float))
    raw = (x * 32767).astype('<i2').tobytes()
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-f', 's16le', '-ar', str(SR), '-ac', '1', '-i', '-', '-c:a', 'aac', '-b:a', '96k', f'{out}/{name}.m4a'], input=raw, check=True)
print(len(S))
