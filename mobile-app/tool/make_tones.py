# Makes the message and notice tones: assets/sounds/tones/<name>.m4a for the app, tool/android/raw/tone_<name>.ogg
# for Android notifications. Run from mobile-app: python3 tool/make_tones.py  (needs numpy and ffmpeg)
import numpy as np, wave, subprocess, os
SR = 44100
def T(d): return np.arange(int(SR * d)) / SR
def bell(f, d=0.8, k=1.0):
    t = T(d)
    return sum(a * np.sin(2 * np.pi * f * m * t) * np.exp(-t * r * k) for m, a, r in [(1, 1, 5), (2.0, .35, 8), (3.01, .15, 12), (4.2, .06, 16)])
def blip(f0, f1, d, decay=18):
    t = T(d); f = f0 + (f1 - f0) * (t / d) ** .6
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * decay) * np.minimum(1, t / .004)
def pluck(f, d=0.7):
    n = int(SR / f); buf = np.random.default_rng(int(f)).uniform(-1, 1, n); out = np.zeros(int(SR * d))
    for i in range(len(out)):
        out[i] = buf[i % n]; buf[i % n] = .996 * .5 * (buf[i % n] + buf[(i + 1) % n])
    return out
def at(parts, d):
    out = np.zeros(int(SR * d))
    for start, x in parts:
        s = int(SR * start); out[s:s + len(x)] += x[:len(out) - s]
    return out
TONES = {
    'pop': at([(0, blip(700, 1400, .16, 26))], .25),
    'bubble': at([(0, blip(500, 1100, .09, 30)), (.09, blip(700, 1500, .1, 30))], .3),
    'ding': at([(0, bell(1568, .7))], .8),
    'chirp': at([(0, blip(2200, 3400, .07, 25)), (.1, blip(2400, 3600, .08, 22))], .3),
    'drop': at([(0, blip(1500, 450, .14, 22)), (0, .3 * blip(3000, 900, .1, 30))], .3),
    'chime': at([(0, bell(1047)), (.12, bell(1319)), (.24, bell(1568))], 1.1),
    'bell': at([(0, bell(1318, .9, .7)), (.28, bell(1318, .9, .7) * .7)], 1.2),
    'harp': at([(i * .07, pluck(f) * .8) for i, f in enumerate([523, 659, 784, 988, 1175])], 1.1),
    'rise': at([(0, np.sin(2 * np.pi * np.cumsum(np.linspace(500, 1300, int(SR * .5))) / SR) * np.sin(np.pi * T(.5) / .5) ** 2), (.35, bell(1568, .5) * .5)], .9),
    'soft': at([(0, bell(659, .5, 1.6)), (.16, bell(988, .6, 1.4))], .8),
}
os.makedirs('assets/sounds/tones', exist_ok=True); os.makedirs('tool/android/raw', exist_ok=True)
for name, x in TONES.items():
    x = x / (np.max(np.abs(x)) + 1e-9) * .85
    tmp = f'/tmp/tone_{name}.wav'
    with wave.open(tmp, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((x * 32767).astype(np.int16).tobytes())
    norm = 'loudnorm=I=-18:TP=-1.5:LRA=7'
    subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-i', tmp, '-af', norm, '-ar', '44100', '-c:a', 'aac', '-b:a', '96k', f'assets/sounds/tones/{name}.m4a'], check=True)
    subprocess.run(['ffmpeg', '-loglevel', 'error', '-y', '-i', tmp, '-af', norm, '-ar', '44100', '-c:a', 'libvorbis', '-q:a', '4', f'tool/android/raw/tone_{name}.ogg'], check=True)
print('tones:', ', '.join(TONES))
