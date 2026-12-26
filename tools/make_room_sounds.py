"""Samar's own room sounds, made from tones and noise: no recordings from anywhere.

    python tools/make_room_sounds.py mobile-app/assets/sounds

Writes party/<celebration>.m4a (the music of each celebration) and board/<name>.m4a (the room's sound board:
applause, zaghrouta, darbuka…). The team can give a celebration another sound from the dashboard.
"""
import os, subprocess, sys
import numpy as np
from scipy import signal

SR = 44100
rng = np.random.default_rng(21)


def t(d): return np.arange(int(round(SR * d))) / SR
def n(d): return int(round(SR * d))
def noise(d): return rng.uniform(-1, 1, n(d))
def band(x, lo, hi, order=2):
    b, a = signal.butter(order, [lo / (SR / 2), min(hi / (SR / 2), .99)], 'band'); return signal.lfilter(b, a, x)
def low(x, f, order=2):
    b, a = signal.butter(order, f / (SR / 2), 'low'); return signal.lfilter(b, a, x)
def high(x, f, order=2):
    b, a = signal.butter(order, f / (SR / 2), 'high'); return signal.lfilter(b, a, x)
def dec(d, k=6.0, a=.004):
    x = np.exp(-k * t(d)); A = n(a)
    if A: x[:A] *= np.linspace(0, 1, A)
    return x
def adsr(d, a=.01, r=.2):
    x = np.ones(n(d)); A, R = n(a), n(min(r, d * .9))
    if A: x[:A] = np.linspace(0, 1, A)
    if R: x[-R:] *= np.linspace(1, 0, R)
    return x
def tone(f0, d, f1=None, wave='sine', vib=0, vibf=5.5, harm=None):
    tt = t(d); f = np.linspace(f0, f1 or f0, len(tt))
    if vib: f = f * (1 + vib * np.sin(2 * np.pi * vibf * tt))
    ph = 2 * np.pi * np.cumsum(f) / SR
    if harm: return sum(a * np.sin(ph * (k + 1)) for k, a in enumerate(harm))
    if wave == 'sine': return np.sin(ph)
    if wave == 'tri': return 2 / np.pi * np.arcsin(np.sin(ph))
    if wave == 'saw': return 2 * ((ph / (2 * np.pi)) % 1) - 1
    if wave == 'square': return np.sign(np.sin(ph)) * .6
def put(buf, x, at, gain=1.0):
    i = n(at)
    if i >= len(buf): return
    end = min(len(buf), i + len(x)); buf[i:end] += x[:end - i] * gain
def canvas(d): return np.zeros(n(d))
def mix(*parts):
    out = np.zeros(max(len(x) for x in parts))
    for x in parts: out[:len(x)] += x
    return out
def norm(x, peak=.9): return x / (np.max(np.abs(x)) + 1e-9) * peak
def reverb(x, room=.35, delays=(.029, .037, .041, .053), tail=1.2):
    out = np.concatenate([x, np.zeros(n(tail))])
    for k, dl in enumerate(delays):
        d = n(dl); g = room * (.85 ** k); y = np.zeros_like(out)
        for j in range(1, 14):
            if d * j >= len(out): break
            y[d * j:] += out[:len(out) - d * j] * (g ** j)
        out = out + low(y, 5000) * .6
    return out
NOTE = {n_: 440 * 2 ** ((i - 9) / 12) for i, n_ in enumerate(['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'])}
def hz(name, octave=4): return NOTE[name] * 2 ** (octave - 4)

# --- instruments ---
def bell(f, d=1.6):
    return tone(f, d, harm=[1, .0]) * dec(d, 3) + tone(f * 2.76, d) * dec(d, 6) * .4 + tone(f * 5.4, d) * dec(d, 9) * .2 + tone(f * .5, d) * dec(d, 2) * .2
def pluck(f, d=.6):
    """Karplus-Strong: a plucked string (an oud-like voice)."""
    N = int(SR / f); buf = rng.uniform(-1, 1, N); out = np.zeros(n(d))
    for i in range(len(out)):
        out[i] = buf[i % N]
        buf[i % N] = .5 * (buf[i % N] + buf[(i + 1) % N]) * .996
    return out * adsr(d, .001, .1)
def brass(f, d, vib=.004):
    x = tone(f, d, wave='saw', vib=vib) if vib else tone(f, d, wave='saw')
    env = adsr(d, .04, .12)
    return low(x, 900 + 2200 * min(1, d)) * env
def flute(f, d):
    return (tone(f, d, vib=.008, vibf=5) + .15 * tone(f * 2, d) + .05 * band(noise(d), f, f * 3)) * adsr(d, .06, .15)
def piano(f, d=1.2):
    return (tone(f, d) + .5 * tone(f * 2, d) * dec(d, 5) + .25 * tone(f * 3, d) * dec(d, 8)) * dec(d, 3, .003)
def harp(f, d=1.0):
    return (tone(f, d) + .3 * tone(f * 2, d) + .1 * tone(f * 3, d)) * dec(d, 4, .002)
def clap(): return band(noise(.05), 900, 3200) * dec(.05, 70, .001)
def dum(): return mix(tone(95, .35, 55) * dec(.35, 9, .002), low(noise(.05), 300) * dec(.05, 60) * .5)
def tak(): return mix(high(noise(.06), 2500) * dec(.06, 70, .001) * .8, tone(820, .05) * dec(.05, 50) * .3)
def snare(): return mix(band(noise(.12), 1200, 6000) * dec(.12, 28, .001) * .9, tone(200, .1, 160) * dec(.1, 30) * .4)
def crash(d=1.6): return high(noise(d), 4000) * dec(d, 2.5, .002)
def boom(): return mix(low(noise(1.2), 140) * dec(1.2, 3.5, .003) * 2.5, tone(60, 1.0, 35) * dec(1.0, 4) * .8)
def crackle(d=1.0):
    x = np.zeros(n(d))
    for _ in range(int(d * 70)):
        put(x, high(noise(.008), 3000) * dec(.008, 300), rng.uniform(0, d), rng.uniform(.2, 1))
    return x
def crowd(d, cheer=True):
    base = sum(band(noise(d), f * .7, f * 1.4) * (1 + .4 * np.sin(2 * np.pi * rng.uniform(1, 3) * t(d) + rng.uniform(0, 6))) for f in (400, 800, 1500, 2500))
    out = base * adsr(d, .3, .8) * .5
    if cheer:
        for _ in range(7):
            s = rng.uniform(0, d * .6); dd = rng.uniform(.5, 1.2); f0 = rng.uniform(500, 900)
            put(out, tone(f0, dd, f0 * 1.5, vib=.03, vibf=6) * adsr(dd, .05, .3) * .25, s)
    return out
def applause(d=3.0, rate=34):
    out = canvas(d)
    times = np.sort(rng.uniform(0, d, int(d * rate)))
    for s in times:
        put(out, clap(), s, rng.uniform(.3, 1.0))
    return out * adsr(d, .25, .9)
def zaghrouta(d=2.6, f=1250):
    """The joyful trill of Egyptian weddings: a high voice and a fast tongue."""
    tt = t(d); f_ = f * (1 + .05 * np.linspace(0, 1, len(tt)))
    ph = 2 * np.pi * np.cumsum(f_ * (1 + .03 * np.sin(2 * np.pi * 9.5 * tt))) / SR
    voice = np.sin(ph) + .35 * np.sin(2 * ph) + .12 * np.sin(3 * ph)
    trill = .55 + .45 * np.sign(np.sin(2 * np.pi * 9.5 * tt))
    return low(voice * trill, 4000) * adsr(len(tt) / SR, .08, .35)[:len(tt)]

def seq(notes, inst, step, start=0.0, buf=None, gain=1.0):
    """notes: list of (name, octave, beats) or None for a rest."""
    at = start
    for item in notes:
        if item is None: at += step; continue
        name, octv, beats = item
        if name:
            put(buf, inst(hz(name, octv), step * beats + .3), at, gain)
        at += step * beats
    return at


def party(key):
    d = 6.0; b = canvas(d)
    if key == 'birthday':
        put(b, tone(300, .5, 900, wave='saw') * adsr(.5, .01, .1) * .25, 0)  # party horn
        seq([('C', 5, 1), ('E', 5, 1), ('G', 5, 1), ('C', 6, 2), ('G', 5, 1), ('C', 6, 3)], bell, .18, .4, b, .7)
        for k, f in enumerate([523, 659, 784, 1046]): put(b, piano(f, 2.2) * .25, 1.7)
        put(b, crowd(3.5), 1.6, .5); put(b, applause(3.2), 2.0, .4)
    elif key in ('wedding', 'engagement'):
        for k, f in enumerate([hz('G', 5), hz('E', 5), hz('C', 5), hz('G', 4)] * 2):
            put(b, bell(f, 2.0) * .6, k * .32)
        put(b, zaghrouta(2.8), 1.1, .55)
        if key == 'wedding': put(b, zaghrouta(2.2, 1400), 2.4, .4)
        put(b, applause(2.8, 26), 2.6, .3)
    elif key in ('eid', 'ramadan'):
        hij = [('D', 5, 1), ('Eb', 5, 1), ('F#', 5, 1), ('G', 5, 2), ('A', 5, 1), ('G', 5, 1), ('F#', 5, 1), ('Eb', 5, 1), ('D', 5, 3)]
        inst = pluck if key == 'eid' else flute
        seq(hij, inst, .22, .2, b, .9)
        if key == 'eid':
            for k in range(16):
                put(b, (dum() if k % 4 in (0, 3) else tak()) * .7, .2 + k * .22)
        else:
            for k, f in enumerate([1568, 2093, 2637]): put(b, bell(f, 1.6) * .25, 2.4 + k * .2)
    elif key in ('victory', 'graduation'):
        fan = [('C', 4, 1), ('C', 4, 1), ('C', 4, 1), ('C', 4, 3), ('Ab', 3, 3), ('Bb', 3, 3), ('C', 4, 2), ('Bb', 3, 1), ('C', 4, 6)] if key == 'victory' else \
              [('G', 4, 2), ('C', 5, 2), ('E', 5, 2), ('G', 5, 4), ('E', 5, 2), ('G', 5, 6)]
        end = seq(fan, lambda f, dd: brass(f, dd) + .6 * brass(f * 1.5, dd), .14, .1, b, .7)
        put(b, crash(2.0), end - .9, .5)
        put(b, crowd(3.5), end - 1.0, .6)
        if key == 'graduation': put(b, applause(3.0), end - .8, .4)
    elif key == 'welcome':
        for k, f in enumerate([hz(x, 5) for x in ['C', 'D', 'E', 'G', 'A']] + [hz(x, 6) for x in ['C', 'D', 'E', 'G']]):
            put(b, harp(f, 1.6) * .6, k * .07)
        for k, f in enumerate([1046, 1318, 1568]): put(b, bell(f, 1.8) * .3, 1.0 + k * .25)
        put(b, applause(2.4, 22), 1.6, .3)
    elif key == 'love':
        arp = [hz(x, o) for x, o in [('F', 4), ('A', 4), ('C', 5), ('E', 5), ('F', 5), ('E', 5), ('C', 5), ('A', 4)]] * 2
        for k, f in enumerate(arp): put(b, harp(f, 1.4) * .5, k * .2)
        for k in range(6):
            put(b, tone(55, .15, 40) * dec(.15, 18), .3 + k * .8)
            put(b, tone(50, .12, 38) * dec(.12, 20) * .7, .3 + k * .8 + .22)
    elif key == 'newyear':
        for k, s in enumerate([.0, .5, 1.1, 1.5, 2.2, 2.6, 3.0]):
            put(b, high(noise(.35), 2000) * np.linspace(0, 1, n(.35)) * .3, s)  # whistle up
            put(b, boom() * .6, s + .35); put(b, crackle(1.0) * .5, s + .45)
        put(b, crowd(3.5), 2.0, .6)
    elif key == 'newbaby':
        box = [('E', 6, 1), ('G', 6, 1), ('C', 7, 2), ('B', 6, 1), ('G', 6, 1), ('A', 6, 2), ('G', 6, 1), ('E', 6, 1), ('C', 6, 3)]
        seq(box, lambda f, dd: bell(f, 1.2) * .7, .22, .2, b, .8)
    elif key == 'anniversary':
        for k in range(2): put(b, mix(bell(2637, 1.4) * .5, bell(3520, 1.2) * .3), .1 + k * .12)  # glasses
        for k, ch in enumerate([['F', 'A', 'C'], ['D', 'F', 'A'], ['Bb', 'D', 'F'], ['C', 'E', 'G']]):
            for x in ch: put(b, piano(hz(x, 4), 2.0) * .3, .6 + k * .9)
    return reverb(b, .3)


def board(key):
    if key == 'applause': return reverb(applause(3.0), .2, tail=.4)
    if key == 'cheer': return mix(crowd(2.8), applause(2.6, 20) * .5)
    if key == 'zaghrouta': return reverb(zaghrouta(2.6), .25, tail=.5)
    if key == 'darbuka':
        b = canvas(2.2)
        for k, w in enumerate('DTTDTTDT DTDTTTD'):
            if w == 'D': put(b, dum(), k * .13)
            elif w == 'T': put(b, tak(), k * .13)
        return b
    if key == 'drumroll':
        b = canvas(2.6)
        for k in range(36): put(b, snare(), k * .05, .3 + .7 * k / 36)
        put(b, crash(1.0), 1.85); put(b, dum() * .8, 1.85)
        return b
    if key == 'rimshot':
        b = canvas(1.4)
        put(b, tone(190, .2, 130) * dec(.2, 14), 0); put(b, tone(150, .25, 95) * dec(.25, 12), .18)
        put(b, mix(crash(.9) * .8, snare() * .5), .42)
        return b
    if key == 'airhorn':
        b = canvas(2.0)
        for k, (s, d) in enumerate([(0, .28), (.38, .28), (.76, .9)]):
            put(b, sum(brass(f, d, .0) for f in (440, 554, 659, 880)) * .5, s)
        return b
    if key == 'tada':
        b = canvas(2.0)
        put(b, sum(brass(hz(x, 4), .16) for x in ['C', 'E', 'G']) * .5, 0)
        put(b, sum(brass(hz(x, o), 1.4) for x, o in [('C', 4), ('E', 4), ('G', 4), ('C', 5)]) * .5, .2)
        for k in range(8): put(b, bell(2000 + k * 300, .6) * .08, .3 + k * .05)
        return reverb(b, .25, tail=.6)
    if key == 'sadtrombone':
        b = canvas(2.8)
        for k, (f, d) in enumerate([(392, .4), (370, .4), (349, .4)]): put(b, brass(f, d, .01), k * .45)
        w = brass(330, 1.3, .03); put(b, w * (1 + .3 * np.sin(2 * np.pi * 6 * t(len(w) / SR)))[:len(w)], 1.35)
        return b
    if key == 'crickets':
        b = canvas(2.6)
        for g in range(5):
            for k in range(3): put(b, tone(4600, .03) * adsr(.03, .004, .01) * .5, g * .5 + k * .05)
        return b
    if key == 'heartbeat':
        b = canvas(2.6)
        for k in range(3):
            put(b, tone(60, .16, 40) * dec(.16, 16), k * .85); put(b, tone(52, .14, 36) * dec(.14, 18) * .7, k * .85 + .22)
        return low(b, 200) * 3
    if key == 'kiss':
        b = canvas(.7)
        put(b, band(noise(.12), 800, 3000) * np.linspace(1, 0, n(.12)) * .4, 0)
        put(b, tone(600, .1, 1800) * dec(.1, 20) * .8, .1)
        return b
    if key == 'boing':
        tt = t(1.2); f = 300 + 180 * np.sin(2 * np.pi * 9 * tt) * np.exp(-2.5 * tt)
        return np.sin(2 * np.pi * np.cumsum(f) / SR) * dec(1.2, 2.5)
    raise KeyError(key)


PARTIES = ['birthday', 'wedding', 'engagement', 'eid', 'ramadan', 'victory', 'graduation', 'welcome', 'love', 'newyear', 'newbaby', 'anniversary']
BOARD = ['applause', 'cheer', 'zaghrouta', 'darbuka', 'drumroll', 'rimshot', 'airhorn', 'tada', 'sadtrombone', 'crickets', 'heartbeat', 'kiss', 'boing']


def write(x, path):
    x = norm(np.asarray(x, dtype=float))
    raw = (x * 32767).astype('<i2').tobytes()
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-f', 's16le', '-ar', str(SR), '-ac', '1', '-i', '-', '-c:a', 'aac', '-b:a', '96k', path], input=raw, check=True)


if __name__ == '__main__':
    root = sys.argv[1]
    for folder, names, make in (('party', PARTIES, party), ('board', BOARD, board)):
        os.makedirs(f'{root}/{folder}', exist_ok=True)
        for k in names:
            write(make(k), f'{root}/{folder}/{k}.m4a')
    print(len(PARTIES) + len(BOARD))
