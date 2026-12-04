#!/usr/bin/env python3
"""Offline render of the game's mix, to sanity-check levels (and make a preview).

    python3 tools/render_mix.py out.wav [seconds]

Uses the same audio/ files and the same levels as scripts/sound.gd (parsed from
it), a scripted ~20 s of play (taps, a drag, feeding, gulps, bubbles, a sip,
nibbles, UI clicks) over the water bed and music, the Deep bus approximated by
a lowpass and a small comb reverb, and constant-power panning by screen x.
It reports the peak and RMS before the master limiter (the game adds a hard
limiter at -1.5 dBFS on top).
"""
import os
import re
import subprocess
import sys
import wave

import numpy as np

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SR = 44100
rng = np.random.default_rng(3)


def load(name):
    path = os.path.join(ROOT, "audio", name)
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", path, "-f", "s16le", "-ac", "2",
                          "-ar", str(SR), "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, "<i2").reshape(-1, 2).astype(np.float64) / 32768.0


def db(x):
    return 10 ** (x / 20.0)


src = open(os.path.join(ROOT, "scripts", "sound.gd")).read()
KINDS = {}
for m in re.finditer(r'"(\w+)": \[\[([^\]]*)\], (-?[\d.]+), (\d+), ([\d.]+), ([\d.]+), ([\d.]+)\]', src):
    files = re.findall(r'"(\w+)"', m.group(2))
    KINDS[m.group(1)] = dict(files=files, db=float(m.group(3)), pj=float(m.group(6)), dj=float(m.group(7)))
const = {k: float(v) for k, v in re.findall(r"const (\w+_DB) := (-?[\d.]+)", src)}
assert KINDS and const, "could not parse sound.gd"

dur = float(sys.argv[2]) if len(sys.argv) > 2 else 20.0
N = int(dur * SR)
dry = np.zeros((N, 2))
deep_bus = np.zeros((N, 2))
cache = {}


def get(name):
    if name not in cache:
        cache[name] = load(name)
    return cache[name]


def resample(x, pitch):
    idx = np.arange(0, len(x) - 1, pitch)
    i0 = idx.astype(int)
    f = (idx - i0)[:, None]
    return x[i0] * (1 - f) + x[i0 + 1] * f


def place(buf, x, t, gain, pan=0.5):
    i0 = int(t * SR)
    if i0 >= N:
        return
    x = x[: N - i0]
    a = np.array([np.cos(pan * np.pi / 2), np.sin(pan * np.pi / 2)]) * np.sqrt(2)
    buf[i0:i0 + len(x)] += x * gain * a


def event(kind, t, x=0.5, gain_db=0.0, pitch=1.0, deep=0.0):
    k = KINDS[kind]
    f = k["files"][rng.integers(len(k["files"]))]
    p = pitch * (1 + rng.uniform(-k["pj"], k["pj"])) * (1 - 0.12 * deep)
    g = k["db"] + gain_db + rng.uniform(-k["dj"], k["dj"]) * 0.5 - 3 * deep
    s = resample(get(f + ".wav"), p)
    pan = 0.5 + (x - 0.5) * 0.55
    place(deep_bus if deep > 0.45 else dry, s, t, db(g), pan)


# Bed and music (music fades in over 2 s like the game's bus fade).
amb = get("ambience_water.ogg")
fade_in = np.minimum(np.arange(N) / (2.5 * SR), 1.0)[:, None]
dry += np.resize(amb, (N, 2)) * db(const["AMBIENCE_DB"]) * fade_in
pad = get("music_pad.ogg")
mfade = np.minimum(np.arange(N) / (2.0 * SR), 1.0)[:, None]
dry += np.resize(pad[int(5 * SR):], (N, 2)) * db(const["PAD_DB"]) * mfade
SCALE = [293.66, 329.63, 369.99, 440.0, 493.88, 587.33, 659.25, 739.99, 880.0]
chime = get("chime.wav")
t, note = 2.5, 4
while t < dur:
    note = int(np.clip(note + rng.choice([-2, -1, -1, 1, 1, 2, 0]), 0, 8))
    g = const["CHIME_DB"] + rng.uniform(-4, 0) - (note - 4) * 0.6
    place(dry, resample(chime, SCALE[note] / 440.0), t, db(g))
    t += rng.uniform(3.5, 9.0) if rng.random() > 0.3 else rng.uniform(0.35, 0.7)

# Scripted play.
for tt, x, s in [(1.5, 0.3, 1.0), (2.6, 0.7, 0.6), (3.4, 0.5, 1.0), (3.6, 0.55, 0.4)]:
    event("plip", tt, x, -7 + 9 * s, 1.15 - 0.23 * s, deep=0.3)
event("swirl", 3.4, 0.5, -3)
# A tap right on a fish: flinch.
event("plip", 5.0, 0.4, 1.0, 1.25)
event("swirl", 5.0, 0.4, -8, 1.35)
# Drag from 6 to 8 s: the swish layer (level envelope, lowpass opening with speed).
sw = np.resize(get("swish_loop.wav"), (int(2.2 * SR), 2))
lvl = np.sin(np.linspace(0, np.pi, len(sw))) ** 1.2
y = np.zeros_like(sw)
acc = np.zeros(2)
for i in range(len(sw)):
    fc = 450 + 3600 * lvl[i] ** 2
    a = np.exp(-2 * np.pi * fc / SR)
    acc = (1 - a) * sw[i] + a * acc
    y[i] = acc
place(dry, y * lvl[:, None] * 2.0, 6.0, db(const["SWISH_DB"]))
# Double-tap feed: 7 plinks, then gulps as fish eat.
for i in range(7):
    event("plink", 9.0 + i * 0.07 + rng.uniform(0, 0.05), 0.45 + rng.uniform(-0.1, 0.1), rng.uniform(-2, 1), rng.uniform(0.9, 1.2))
for tt in [10.8, 11.3, 11.5, 12.4, 13.1]:
    event("gulp", tt, rng.uniform(0.3, 0.7), 0, 1.1)
# Bubbles popping, deep and shallow events, a sip, a petal, nibbles, UI.
for tt in np.arange(0.5, dur, 0.7):
    if rng.random() < 0.45:
        event("bubble", tt, rng.uniform(0.2, 0.8), rng.uniform(-1, 1), rng.uniform(0.9, 1.6))
event("sip", 14.0, 0.6)
event("tick", 14.8, 0.3)
for tt in [16.0, 16.7, 17.6]:
    event("nibble", tt, 0.5, 0, 1.1, deep=0.6)
event("plip", 15.5, 0.5, -12, 0.7, deep=0.6)
event("click", 18.6, 0.75)
event("click_off", 19.2, 0.75)

# Deep bus: lowpass 1.5 kHz + a small comb reverb (dry 0.85 / wet 0.28).
a = np.exp(-2 * np.pi * 1500 / SR)
lp = np.zeros_like(deep_bus)
acc = np.zeros(2)
for i in range(N):
    acc = (1 - a) * deep_bus[i] + a * acc
    lp[i] = acc
wet = np.zeros_like(lp)
for d, g in [(0.029, 0.5), (0.037, 0.45), (0.041, 0.42), (0.053, 0.38)]:
    k = int(d * SR)
    c = np.zeros_like(lp)
    for i in range(k, N, k):
        c[i:i + k] = lp[i - k:i][: len(c[i:i + k])] + c[i - k:i][: len(c[i:i + k])] * g
    wet += c * 0.25
mix = dry + lp * 0.85 + wet * 0.28
mix *= 0.8  # default Volume setting (0.8 linear on Master)

peak = np.max(np.abs(mix))
rms = np.sqrt(np.mean(mix ** 2))
print(f"peak {20*np.log10(peak):.2f} dBFS  rms {20*np.log10(rms):.2f} dBFS  clipped samples {np.sum(np.abs(mix) >= 1.0)}")
out = np.clip(mix, -1, 1)
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes((out * 32767).astype("<i2").tobytes())
