#!/usr/bin/env python3
"""Generates every sound in res://audio/ procedurally (numpy only, no samples).

    python3 tools/gen_audio.py            # writes audio/*.wav and audio/*.ogg

Loops (ambience bed, music pad, drag swish) are synthesised in the frequency
domain or with whole-number cycles per loop, so they repeat seamlessly.
One-shots are short mono WAVs; the game varies their pitch and volume.
Every file is peak-normalised to the level noted next to it; the mix levels
live in scripts/sound.gd (and are mirrored by tools/render_mix.py).
"""
import os
import subprocess
import wave

import numpy as np

SR = 44100
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "audio")
rng = np.random.default_rng(7)


def db(x):
    return 10 ** (x / 20.0)


def norm(x, peak_db):
    m = np.max(np.abs(x)) or 1.0
    return x / m * db(peak_db)


def fade(x, a=0.002, r=0.01):
    n = len(x)
    ia, ir = int(a * SR), int(r * SR)
    if ia:
        x[:ia] *= np.linspace(0, 1, ia)
    if ir:
        x[n - ir:] *= np.linspace(1, 0, ir)
    return x


def write_wav(name, x):
    x = np.clip(x, -1, 1)
    with wave.open(os.path.join(OUT, name), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype("<i2").tobytes())


def write_ogg(name, x, stereo=None, q=4):
    tmp = os.path.join(OUT, "_tmp.wav")
    data = x if stereo is None else np.stack([x, stereo], 1)
    ch = 1 if stereo is None else 2
    data = np.clip(data, -1, 1)
    with wave.open(tmp, "wb") as w:
        w.setnchannels(ch)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((data * 32767).astype("<i2").tobytes())
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", tmp, "-c:a", "libvorbis",
                    "-q:a", str(q), os.path.join(OUT, name)], check=True)
    os.remove(tmp)


def spectral_noise(n, shape):
    """Circular (perfectly looping) noise with magnitude response shape(f)."""
    spec = np.fft.rfft(rng.standard_normal(n))
    f = np.fft.rfftfreq(n, 1 / SR)
    spec *= shape(f)
    return np.fft.irfft(spec, n)


def lp1(x, fc):
    """One-pole lowpass (time domain, for one-shots)."""
    a = np.exp(-2 * np.pi * fc / SR)
    y = np.zeros_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y


def t_of(sec):
    return np.arange(int(sec * SR)) / SR


def droplet(f0=900, f1=2100, dur=0.16, decay=30.0, body=0.0):
    """Water 'plip': a resonant bubble whose pitch rises as it closes (Minnaert)."""
    t = t_of(dur)
    f = f0 + (f1 - f0) * (1 - np.exp(-t / 0.025))
    ph = 2 * np.pi * np.cumsum(f) / SR
    env = (1 - np.exp(-t * 1500)) * np.exp(-t * decay)
    x = np.sin(ph) * env
    # A little click of the impact and a low 'thup' body.
    click = rng.standard_normal(len(t)) * np.exp(-t * 900) * 0.25
    x += lp1(click, 3000)
    if body:
        x += np.sin(2 * np.pi * 180 * t) * np.exp(-t * 45) * body
    return fade(x)


def main():
    os.makedirs(OUT, exist_ok=True)

    # ---------------------------------------------------- ambience bed (loop)
    L = 24.0
    n = int(L * SR)
    t = np.arange(n) / SR
    # Soft low rumble: pinkish noise, lowpassed ~350 Hz, a gentle bump at 120 Hz.
    def rumble(f):
        f = np.maximum(f, 1.0)
        return (1 / np.sqrt(f)) / (1 + (f / 320.0) ** 4) * (1 - np.exp(-f / 30.0))
    left = spectral_noise(n, rumble)
    right = spectral_noise(n, rumble)
    # Faint airy hiss of moving water, band 600-2500 Hz, much quieter.
    def hiss(f):
        return np.exp(-((np.log(np.maximum(f, 1) / 1300.0)) ** 2) / 0.35)
    hl, hr = spectral_noise(n, hiss), spectral_noise(n, hiss)
    # Slow swells with whole cycles per loop (seamless).
    sw = 0.72 + 0.18 * np.sin(2 * np.pi * 2 * t / L) + 0.10 * np.sin(2 * np.pi * 3 * t / L + 1.3)
    sw2 = 0.72 + 0.18 * np.sin(2 * np.pi * 2 * t / L + 0.6) + 0.10 * np.sin(2 * np.pi * 5 * t / L + 2.1)
    left = left / np.std(left) * sw
    right = right / np.std(right) * sw2
    left += hl / np.std(hl) * 0.06 * sw2
    right += hr / np.std(hr) * 0.06 * sw
    # Distant bubble trickles: tiny, lowpassed plips in little runs, wrapped around the loop.
    trick_l = np.zeros(n)
    trick_r = np.zeros(n)
    for run in range(7):
        start = rng.uniform(0, L)
        pan = rng.uniform(0.2, 0.8)
        for k in range(rng.integers(3, 9)):
            st = start + k * rng.uniform(0.05, 0.16)
            d = droplet(rng.uniform(500, 900), rng.uniform(900, 1600), 0.12, 40)
            d = lp1(d, 1400) * rng.uniform(0.3, 1.0)
            i0 = int(st * SR)
            idx = (i0 + np.arange(len(d))) % n
            trick_l[idx] += d * (1 - pan)
            trick_r[idx] += d * pan
    left += trick_l * 2.2
    right += trick_r * 2.2
    m = max(np.max(np.abs(left)), np.max(np.abs(right)))
    write_ogg("ambience_water.ogg", left / m * db(-6), right / m * db(-6))

    # ---------------------------------------------------- music pad (loop)
    # A slow, sparse pentatonic pad (D major pentatonic: D A F# with a soft E):
    # frequencies are rounded to whole cycles per loop so it repeats seamlessly.
    L = 32.0
    n = int(L * SR)
    t = np.arange(n) / SR
    def cyc(f):
        return round(f * L) / L
    pad_l = np.zeros(n)
    pad_r = np.zeros(n)
    chords = [(146.83, 220.0, 293.66, 369.99), (164.81, 246.94, 329.63, 440.0)]
    for ci, ch in enumerate(chords):
        # Each chord breathes in over half the loop (raised cosine, whole cycle).
        env = 0.5 - 0.5 * np.cos(2 * np.pi * (t / L - 0.5 * ci))
        env = env ** 1.5
        for j, f in enumerate(ch):
            for det, side in ((-0.6, 0), (0.6, 1)):
                fr = cyc(f + det * (j + 1) / 4)
                v = np.sin(2 * np.pi * fr * t + rng.uniform(0, 6.28))
                v += 0.25 * np.sin(2 * np.pi * cyc(fr * 2) * t)
                v *= env / (1 + j * 0.35)
                (pad_l if side == 0 else pad_r)[:] += v
    # Soften: gentle spectral lowpass (circular, keeps the loop seamless).
    def soft(x):
        s = np.fft.rfft(x)
        f = np.fft.rfftfreq(len(x), 1 / SR)
        return np.fft.irfft(s / (1 + (f / 900.0) ** 2), len(x))
    pad_l, pad_r = soft(pad_l), soft(pad_r)
    m = max(np.max(np.abs(pad_l)), np.max(np.abs(pad_r)))
    write_ogg("music_pad.ogg", pad_l / m * db(-6), pad_r / m * db(-6), q=3)

    # ---------------------------------------------------- music chime (one note, pitched in game)
    # Koto / music-box hybrid at A4: a Karplus-Strong pluck plus soft bell partials.
    f0 = 440.0
    dur = 3.2
    nn = int(dur * SR)
    per = int(SR / f0)
    buf = rng.uniform(-1, 1, per) * np.hanning(per)
    ks = np.zeros(nn)
    ks[:per] = buf
    for i in range(per, nn):
        ks[i] = 0.4985 * (ks[i - per] + ks[i - per + 1]) if i - per + 1 < nn else 0
    tt = np.arange(nn) / SR
    bell = (np.sin(2 * np.pi * f0 * tt) * np.exp(-tt * 1.6)
            + 0.35 * np.sin(2 * np.pi * f0 * 2.0 * tt) * np.exp(-tt * 3.0)
            + 0.12 * np.sin(2 * np.pi * f0 * 3.01 * tt) * np.exp(-tt * 5.0)
            + 0.05 * np.sin(2 * np.pi * f0 * 4.2 * tt) * np.exp(-tt * 8.0))
    chime = lp1(ks, 2500) * 0.8 + bell * 0.6
    chime *= 1 - np.exp(-tt * 400)
    write_wav("chime.wav", fade(norm(chime, -3), 0.001, 0.3))

    # ---------------------------------------------------- one-shots
    # Tap plips (3 variants), with a little body thump.
    for i, (a, b) in enumerate([(780, 1900), (900, 2300), (680, 1650)]):
        write_wav(f"plip{i}.wav", norm(droplet(a, b, 0.2, 26, body=0.25), -1))
    # Food plinks on the surface: small, higher, shorter.
    for i, (a, b) in enumerate([(1500, 3100), (1750, 3500), (1300, 2800)]):
        write_wav(f"plink{i}.wav", norm(droplet(a, b, 0.09, 55), -1))
    # Gulp: a soft low pop (lip smack + low bubble).
    for i, f in enumerate([300, 360]):
        t = t_of(0.14)
        fr = f * (1 + 1.4 * np.exp(-t / 0.012))
        x = np.sin(2 * np.pi * np.cumsum(fr) / SR) * (1 - np.exp(-t * 2000)) * np.exp(-t * 38)
        x += lp1(rng.standard_normal(len(t)) * np.exp(-t * 300), 1200) * 0.6
        write_wav(f"gulp{i}.wav", norm(fade(x), -1))
    # Bubble pops at the surface (3 variants): very short bright blip.
    for i, (a, b) in enumerate([(1100, 2600), (1300, 3000), (950, 2200)]):
        x = droplet(a, b, 0.07, 75)
        write_wav(f"bubble{i}.wav", norm(x, -1))
    # Petal landing: a barely-there tick.
    for i, fc in enumerate([2500, 3400]):
        t = t_of(0.05)
        x = lp1(rng.standard_normal(len(t)), fc) * np.exp(-t * 160)
        x += np.sin(2 * np.pi * fc * 0.7 * t) * np.exp(-t * 120) * 0.3
        write_wav(f"tick{i}.wav", norm(fade(x, 0.0005, 0.005), -1))
    # Startle swirl: a quick filtered-noise whoosh that sweeps up then down.
    t = t_of(0.55)
    nz = rng.standard_normal(len(t))
    fc = 400 + 2200 * np.sin(np.pi * np.minimum(t / 0.4, 1)) ** 2
    y = np.zeros_like(nz)
    acc = acc2 = 0.0
    for k in range(len(nz)):
        a = np.exp(-2 * np.pi * fc[k] / SR)
        acc = (1 - a) * nz[k] + a * acc
        acc2 = (1 - a) * acc + a * acc2
        y[k] = acc - acc2  # band-ish
    env = np.sin(np.pi * np.minimum(t / 0.5, 1)) ** 1.5
    y *= env
    y += droplet(500, 1200, 0.55, 12) * 0.25
    write_wav("swirl.wav", norm(fade(y, 0.005, 0.05), -1))
    # Air sip at the surface: a small slurp (two quick plips + suction noise).
    t = t_of(0.3)
    x = lp1(rng.standard_normal(len(t)), 1800) * np.exp(-((t - 0.08) / 0.05) ** 2) * 0.6
    d1 = droplet(700, 1500, 0.15, 35)
    d2 = droplet(950, 2000, 0.12, 40)
    x[:len(d1)] += d1 * 0.7
    o = int(0.1 * SR)
    x[o:o + len(d2)] += d2 * 0.6
    write_wav("sip.wav", norm(fade(x), -1))
    # Nibble: a tiny soft kiss/tick.
    t = t_of(0.06)
    fr = 900 * (1 + np.exp(-t / 0.008))
    x = np.sin(2 * np.pi * np.cumsum(fr) / SR) * (1 - np.exp(-t * 3000)) * np.exp(-t * 90)
    write_wav("nibble.wav", norm(fade(x), -1))
    # UI clicks: soft wooden 'tock' (two variants: on / off).
    for i, f in enumerate([1250, 950]):
        t = t_of(0.08)
        x = np.sin(2 * np.pi * f * t) * np.exp(-t * 70) + 0.4 * np.sin(2 * np.pi * f * 2.7 * t) * np.exp(-t * 140)
        x += lp1(rng.standard_normal(len(t)) * np.exp(-t * 800), 4000) * 0.3
        write_wav(f"click{i}.wav", norm(fade(x, 0.0005, 0.01), -1))
    # Drag swish: a 2 s seamless band-limited noise loop; the game moves its volume
    # and a lowpass on its bus with the drag speed.
    n = int(2.0 * SR)
    def swish_shape(f):
        return np.exp(-((np.log(np.maximum(f, 1) / 900.0)) ** 2) / 0.9) / (1 + (f / 5000) ** 2)
    sl = spectral_noise(n, swish_shape)
    write_wav("swish_loop.wav", norm(sl, -3))
    print("wrote", sorted(os.listdir(OUT)))


if __name__ == "__main__":
    main()
