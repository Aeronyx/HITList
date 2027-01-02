#!/usr/bin/env python3
"""Draws and measures sounds for whoever can't listen to them (briefs 245 and 250).

    python3 dev/sounds/measure.py <picture.png> <sound>…              each sound's numbers, and its wave, spectrogram and loudness
    python3 dev/sounds/measure.py --run <folder> <add> <completion>   ten adds in a row and a completion while the last still rings
    python3 dev/sounds/measure.py --room <folder> <sound>…            each as a phone plays it in a small room, for `hear.swift`

Sounds are .wav or .caf. Needs numpy and matplotlib. What the numbers say:
LUFS  all of its K-weighted energy over one second (ITU-R BS.1770), as `make.py` sets it
sone  how loud it gets to the ear (Glasberg and Moore's model, simplified; a sine of 1 is 84 dB): 1 sone is a 1 kHz tone of 40 dB,
      twice the number sounds twice as loud. A wide sound is far louder to the ear than a narrow one of the same LUFS. In brackets
      the same through a phone's small speaker
room  the same as one really hears it: a sine of 1 is 74 dB, a phone at two thirds or a Mac at half, and the room itself has 35 dB(A).
      What is spread thin or dull goes under there first, and a crisp sound keeps its loudness: `cartoon.py` goes by this one
sharp how sharp it is, in acum (DIN 45692): a 1 kHz tone has 1, a hiss 2.5
bands where its energy is, in percent; 3 to 6 kHz is where a small speaker turns harsh
"""
import os
import subprocess
import sys
import tempfile
import wave

import numpy as np

from make import RATE, loudness, write


def read(path):
    if not path.endswith('.wav'):
        out = os.path.join(tempfile.mkdtemp(), 'x.wav')
        subprocess.run(['afconvert', '-f', 'WAVE', '-d', f'LEI16@{RATE}', '-c', '1', path, out], check=True)
        path = out
    with wave.open(path) as w:
        return np.frombuffer(w.readframes(w.getnframes()), '<i2') / 32768


# An ear

def erb(f):
    return 21.4 * np.log10(4.37 * f / 1000 + 1)


CENTERS = (10 ** (np.arange(erb(60), erb(15_000), .5) / 21.4) - 1) * 1000 / 4.37
STEP = .002


def heard(x, full=84, room=None):
    """Loudness at every 2 ms in each half band of the ear (sone), smoothed as the ear does in the second. A sine of 1 is `full` dB;
    under it there is silence, or the noise of a quiet room, `room` dB(A) of it."""
    n, h = int(.012 * RATE), int(STEP * RATE)
    window = np.hanning(n)
    x = np.concatenate([np.zeros(n // 2), x, np.zeros(n + RATE // 4)])
    power = np.abs(np.fft.rfft([x[i:i + n] * window for i in range(0, len(x) - n, h)], 2048)) ** 2 / (window ** 2).sum() / RATE * 2
    f = np.fft.rfftfreq(2048, 1 / RATE)
    k = np.maximum(f, 30) / 1000
    canal = 6.5 * np.exp(-.6 * (k - 3.3) ** 2) - 1.82 * k ** -.8 - .0005 * k ** 4
    slope = 4 * CENTERS / (24.7 * (4.37 * CENTERS / 1000 + 1))
    away = np.abs(f - CENTERS[:, None]) / CENTERS[:, None] * slope[:, None]
    spread = ((1 + away) * np.exp(-away) * 10 ** (canal / 10)).T
    excited, under = power @ spread * f[1] * 10 ** ((full + 3) / 10), 4.2
    if room:
        air = np.where((f > 50) & (f < 12_000), np.maximum(f, 60.) ** -1.66, 0)                # 5 dB less each octave
        weight = 1.59 * (12_194 ** 2 * f ** 4) ** 2 / ((f ** 2 + 20.6 ** 2) * (f ** 2 + 12_194 ** 2)) ** 2 / (f ** 2 + 107.7 ** 2) / (f ** 2 + 737.9 ** 2)
        under = under + air @ spread * 10 ** (room / 10) / (air * weight).sum()
    parts = np.maximum(.04 * ((excited + under) ** .2 - under ** .2), 0)
    level, smooth = 0., []
    for now in parts.sum(1):
        level += (1 - np.exp(-STEP / (.022 if now > level else .050))) * (now - level)
        smooth.append(level)
    return parts, np.array(smooth)


def phone(x):
    """Roughly what a phone's speaker leaves: nothing under 300 Hz, a little forward at 2 to 4 kHz."""
    f = np.maximum(np.fft.rfftfreq(len(x) + RATE, 1 / RATE), 1)
    gain = (1 + .5 * np.exp(-.5 * (np.log2(f / 2900) / .55) ** 2)) / np.sqrt(1 + (330 / f) ** 8) / np.sqrt(1 + (f / 14_000) ** 4)
    return np.fft.irfft(np.fft.rfft(x, len(x) + RATE) * gain)[:len(x)]


def in_a_room(x):
    """What comes to the ear when a phone plays it on a desk: the first answers of the walls, and a soft rest of 60 ms."""
    rng, n = np.random.default_rng(2), RATE // 2
    t, answer = np.arange(n) / RATE, np.zeros(n)
    answer[0] = 1
    for late, strength in ((.0031, .35), (.0079, .25), (.0133, .20), (.0210, .15)):
        answer[int(late * RATE)] = strength * rng.choice((-1, 1))
    rest = np.fft.rfft(rng.standard_normal(n)) / np.sqrt(1 + (np.fft.rfftfreq(n, 1 / RATE) / 4000) ** 2)
    rest = np.fft.irfft(rest, n)
    return np.convolve(phone(x), answer + .02 * rest / rest.std() * np.exp(-t / .060) * (t > .004))


def sharpness(parts):
    bark = 26.81 * CENTERS / (1960 + CENTERS) - .53
    weight = np.where(bark < 15.8, 1, .15 * np.exp(.42 * (bark - 15.8)) + .85)
    return .11 * (parts.sum(0) * weight * bark).sum() / parts.sum()


# Numbers and pictures

def spectrogram(x, n=512, hop=32):
    window = np.hanning(n)
    x = np.concatenate([np.zeros(n // 2), x, np.zeros(n)])
    lines = np.abs(np.fft.rfft([x[i:i + n] * window for i in range(0, len(x) - n, hop)], 4096)).T / window.sum() * 2
    return lines, np.arange(lines.shape[1]) * hop / RATE * 1000, np.fft.rfftfreq(4096, 1 / RATE)


def centroid(lines, f):
    power = lines ** 2
    middle = (power * f[:, None]).sum(0) / np.maximum(power.sum(0), 1e-14)
    return np.where(power.sum(0) > power.sum(0).max() * 1e-4, middle, np.nan)


def numbers(name, x):
    parts, smooth = heard(x)
    whole = np.abs(np.fft.rfft(x, 1 << 17)) ** 2
    f = np.fft.rfftfreq(1 << 17, 1 / RATE)
    bands = [100 * whole[(f >= a) & (f < b)].sum() / whole.sum() for a, b in ((0, 300), (300, 1000), (1000, 3000), (3000, 6000), (6000, 22_050))]
    middle = centroid(*spectrogram(x)[::2])
    middle = middle[~np.isnan(middle)]
    peak = 20 * np.log10(np.abs(x).max())
    edge = max(np.abs(np.diff(x[:20])).max(), np.abs(x[-20:]).max())
    return (f'{name:20s} {len(x) / RATE * 1000:4.0f} {peak:6.1f} {peak - 10 * np.log10(np.mean(x ** 2)):5.1f} {loudness(x):6.1f} '
            f'{smooth.max():5.1f} ({heard(phone(x))[1].max():4.1f}) {heard(x, 74, 35)[1].max():4.1f} {sharpness(parts):5.2f}   '
            f'{middle[:len(middle) // 3].mean():5.0f} {middle[len(middle) // 3:2 * len(middle) // 3].mean():5.0f} {middle[-len(middle) // 3:].mean():5.0f}   '
            + ' '.join(f'{b:5.1f}' for b in bands) + f'  {edge:.4f}')


HEAD = f"{'':20s}   ms   peak crest   LUFS  sone (phone) room sharp   centroid of each third    <300   -1k   -3k   -6k   >6k  edge"


def draw(sounds, path, span=500):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    figure, axes = plt.subplots(len(sounds), 3, figsize=(19, 2.5 * len(sounds)), squeeze=False, gridspec_kw=dict(width_ratios=[1.1, 1.3, .9]))
    figure.patch.set_facecolor('white')
    for (left, middle, right), (name, x) in zip(axes, sounds):
        left.plot(np.arange(len(x)) / RATE * 1000, x, lw=.6, color='#2a5fa8')
        left.set(xlim=(0, span), ylim=(-.75, .75))
        left.set_title(name, loc='left', fontsize=11, fontweight='bold')
        lines, t, f = spectrogram(x)
        middle.pcolormesh(t, f, 20 * np.log10(lines + 1e-7), vmin=-95, vmax=-20, cmap='magma', shading='auto', rasterized=True)
        middle.plot(t, centroid(lines, f), color='#8fe3ff', lw=1.2)
        middle.set(yscale='log', ylim=(120, 16_000), xlim=(0, span), facecolor='black')
        middle.set_yticks([200, 500, 1000, 3000, 6000, 12_000], ['200', '500', '1 kHz', '3 kHz', '6 kHz', '12 kHz'], fontsize=8)
        middle.minorticks_off()
        parts, smooth = heard(x)
        t = np.arange(len(smooth)) * STEP * 1000
        right.plot(t, parts.sum(1), lw=.9, color='#9db7d6', label='at each moment')
        right.plot(t, smooth, lw=1.6, color='#b3432b', label='as the ear adds it up')
        right.set(xlim=(0, span), ylim=(0, 32))
    for axis, title in zip(axes[0][1:], ('spectrogram, and its middle (blue)', 'loudness in sone')):
        axis.set_title(title, loc='left', fontsize=9)
    axes[0][2].legend(fontsize=8, frameon=False, loc='upper right')
    for axis in axes[-1]:
        axis.set_xlabel('ms', fontsize=8)
    for axis in axes[:, ::2].flat:
        axis.grid(alpha=.25)
    plt.tight_layout()
    plt.savefig(path, dpi=80)
    print(path)


def run(folder, add, completion, players=3):
    """As `CompletionSoundPlayer` does it: three players take turns, so a fourth sound cuts the first off if that still plays."""
    os.makedirs(folder, exist_ok=True)
    a, c = read(add), read(completion)
    for apart in (1.0, .25, .12):
        x = np.zeros(int((10 * apart + 1.2) * RATE))
        starts = [int((.05 + i * apart) * RATE) for i in range(10)]
        cut = 0
        for i, s in enumerate(starts):
            end = min(len(a), starts[i + players] - s) if i + players < 10 else len(a)
            cut += end < len(a)
            x[s:s + end] += a[:end]
        s = starts[-1] + int(.060 * RATE)
        x[s:s + len(c)] += c
        name = f'ten-adds-{int(apart * 1000)}ms-then-a-completion'
        write(x, os.path.join(folder, name + '.wav'))
        print(f'{name}: peak {20 * np.log10(np.abs(x).max()):.1f} dB, loudest {heard(x)[1].max():.1f} sone '
              f'(one add {heard(a)[1].max():.1f}, the completion alone {heard(c)[1].max():.1f}), cut off {cut}')


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    if sys.argv[1] == '--run':
        run(*sys.argv[2:5])
    elif sys.argv[1] == '--room':
        os.makedirs(sys.argv[2], exist_ok=True)
        for path in sys.argv[3:]:
            heard_there = in_a_room(read(path))
            write(heard_there / np.abs(heard_there).max() / 2, os.path.join(sys.argv[2], os.path.splitext(os.path.basename(path))[0] + '.wav'))
    else:
        found = [(os.path.splitext(os.path.basename(p))[0], read(p)) for p in sys.argv[2:]]
        print(HEAD)
        for name, x in found:
            print(numbers(name, x))
        draw(found, sys.argv[1])
