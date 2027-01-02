#!/usr/bin/env python3
"""The Flipboard's safety catch, made from nothing but numbers (brief 245): no recording, the same file every time. And the tools
`guns.py` and `measure.py` beside it work with.

    python3 dev/sounds/make.py <folder>              the catch as a WAV
    python3 dev/sounds/make.py <folder> --install    and as safety.caf in HITList/Resources/Sounds

Needs numpy. The shot and the load of 1.0.4 were drawn here as well, and sounded like it ("underwater"): since 1.0.5 both come from
recordings of real guns (`guns.py`).
"""
import os
import subprocess
import sys
import wave

import numpy as np

RATE = 44_100
FINE = 4            # drawn four times as fine, so that a fast glide or a bent edge folds nothing back into what is heard
R = RATE * FINE


# What a sound is built from

def clock(seconds):
    return np.arange(int(round(seconds * R))) / R


def dB(x):
    return 10 ** (x / 20)


def at(t, begin, x):
    """`x`, begun `begin` seconds later."""
    return np.concatenate([np.zeros(int(round(begin * R))), x])[:len(t)]


def swell(t, rise, fade):
    """Comes in as half a cosine over `rise`, then dies away by 1/e every `fade`: no edge of its own."""
    return np.where(t < rise, 0.5 - 0.5 * np.cos(np.pi * np.minimum(t, rise) / rise), np.exp(-np.maximum(t - rise, 0) / fade))


def shape(x, low=None, high=None, steep=2):
    """Lets through what lies between two frequencies, as steeply as a Butterworth filter of that order."""
    f = np.fft.rfftfreq(len(x), 1 / R)
    gain = np.ones_like(f)
    if low:
        gain /= np.sqrt(1 + (low / np.maximum(f, 1e-6)) ** (2 * steep))
    if high:
        gain /= np.sqrt(1 + (f / high) ** (2 * steep))
    return np.fft.irfft(np.fft.rfft(x) * gain, len(x))


def hush(t, low, high, seed):
    """Noise between two frequencies, as strong as a sine of 1."""
    n, spare = len(t), R // 20
    x = shape(np.random.default_rng(seed).standard_normal(n + 2 * spare), low, high)[spare:spare + n]
    return x / np.sqrt(np.mean(x ** 2)) / np.sqrt(2)


def blow(x, touch):
    """What a blow leaves of `x` when it lasts `touch` seconds: the longer, the duller and rounder. Its peak is 1."""
    push = np.sin(np.pi * np.linspace(0, 1, max(int(touch * R), 3)))
    x = np.convolve(x, push / push.sum())[:len(x)]
    return x / np.max(np.abs(x))


# A small hard mechanism

def hit(t, center, width, count, fade, touch, seed, spread):
    """Metal on metal: many pitches close together (`width` octaves around `center`), gone within `fade`. The high ones
    begin first and the low ones `spread` later, as a blow travels: all at once it was a spike, at random it was a purr."""
    rng = np.random.default_rng(seed)
    place = (np.arange(count) + rng.uniform(.15, .85, count)) / count * width - width / 2
    pitches = center * 2 ** place
    loud = np.exp(-.5 * (place / (width / 3)) ** 2) * rng.uniform(.7, 1, count)
    x = np.zeros_like(t)
    for f, a, p in zip(pitches, loud, place):
        s = np.maximum(t - spread * (place[-1] - p) / (place[-1] - place[0]), 0)
        x += a * np.sin(2 * np.pi * f * s) * swell(s, min(.6 / f, .0007), fade * (center / f) ** .6) * (s > 0)
    return blow(x, touch)


def frame(t, f, fade, touch, seed, spread):
    """What holds it: five low pitches at uneven distances, so that they never meet again and swell a second time."""
    rng = np.random.default_rng(seed).uniform(.75, 1, 5)
    x = np.zeros_like(t)
    for i, (r, a) in enumerate(zip((1, 1.23, 1.44, 1.81, 2.13), rng)):
        s = np.maximum(t - spread * (4 - i) / 4, 0)
        x += a * (1 - .12 * i) * np.sin(2 * np.pi * f * r * s) * swell(s, .0008, fade / r ** .7) * (s > 0)
    return blow(x, touch)


def slide(t, length, low, high, seed):
    """Metal running in its guide until it stops at `length`: a dull hiss that grows."""
    grain = .75 + .25 * shape(np.abs(np.random.default_rng(seed + 1).standard_normal(len(t))), high=420)
    gate = np.where(t < length, np.clip(t / length, 0, 1) ** 1.6, np.exp(-np.maximum(t - length, 0) / .0022))
    return hush(t, low, high, seed) * gate * grain


def steel(t, fade):
    """A short ring: six pitches near one another and in no simple ratio, or it is a bell, and then a telephone."""
    turns = np.random.default_rng(3).uniform(0, 6, 6)
    parts = ((1730, .55), (2120, .8), (2480, 1), (2890, .85), (3350, .5), (3910, .25))
    return sum(a * np.sin(2 * np.pi * f * t + turn) * swell(t, .0012, fade * (2400 / f) ** .8) for (f, a), turn in zip(parts, turns))


def safety(t):
    """A safety catch: a tick and, 34 ms on, its click."""
    x = at(t, .001, .265 * hit(t, 3000, 1.4, 12, .0031, .0003, 6394, .0010))
    x += at(t, .027, dB(-12.7) * slide(t, .008, 1610, 3390, 3189))
    x += at(t, .035, hit(t, 1694, 1.6, 16, .0028, .0004, 3180, .0016) + .965 * frame(t, 783, .0052, .0007, 3184, .0015))
    return x + at(t, .036, dB(-27.4) * steel(t, .0134))


# From a drawing to a file

def coarse(x):
    """From the fine drawing to 44.1 kHz, everything above 20 kHz taken out first."""
    k = np.arange(255) - 127
    taps = np.sinc(2 * 19_500 / R * k) * np.blackman(255)
    return np.convolve(x, taps / taps.sum(), mode='same')[::FINE]


def loudness(x):
    """LUFS of all of it over one second (ITU-R BS.1770's weighting; a meter's window says little about 200 ms)."""
    n = len(x) + RATE
    z = np.exp(2j * np.pi * np.fft.rfftfreq(n, 1 / RATE) / RATE)
    a, w, q = 10 ** (4 / 40), 2 * np.pi * 1500 / RATE, np.sqrt(2)
    c, s = np.cos(w), np.sin(w) / (2 / q)
    r = 2 * np.sqrt(a) * s
    shelf = a * ((a + 1 + (a - 1) * c + r) - 2 * (a - 1 + (a + 1) * c) / z + (a + 1 + (a - 1) * c - r) / z ** 2) \
        / ((a + 1 - (a - 1) * c + r) + 2 * (a - 1 - (a + 1) * c) / z + (a + 1 - (a - 1) * c - r) / z ** 2)
    w = 2 * np.pi * 38 / RATE
    c, s = np.cos(w), np.sin(w)
    low = (1 + c) / 2 * (1 - 2 / z + 1 / z ** 2) / ((1 + s) - 2 * c / z + (1 - s) / z ** 2)
    return -0.691 + 10 * np.log10(np.sum(np.fft.irfft(np.fft.rfft(x, n) * shelf * low, n) ** 2) / RATE)


def finished(draw, seconds, lufs):
    x = shape(draw(clock(seconds)), low=140, high=11_000)
    x = np.tanh(x / np.max(np.abs(x))) / np.tanh(1)          # its peaks bent a little: rounder, and kinder to a small speaker
    x = coarse(x)
    up, down = int(.0006 * RATE), int(.030 * RATE)           # from silence and back to it, so neither end is a click
    x[:up] *= .5 - .5 * np.cos(np.pi * np.arange(up) / up)
    x[-down:] *= .5 + .5 * np.cos(np.pi * np.arange(down) / (down - 1))
    return x * dB(lufs - loudness(x))


def write(x, path):
    noise = np.random.default_rng(1).uniform(-.5, .5, (2, len(x))).sum(0) * (np.abs(x) >= 1e-5)
    whole = np.round(x * 32767 + noise).clip(-32768, 32767).astype('<i2')
    whole[0] = whole[-1] = 0
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(whole.tobytes())


def into_the_app(path, name):
    subprocess.run(['afconvert', '-f', 'caff', '-d', f'LEI16@{RATE}', '-c', '1', path,
                    os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../HITList/Resources/Sounds', name + '.caf')], check=True)


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    os.makedirs(sys.argv[1], exist_ok=True)
    path = os.path.join(sys.argv[1], 'safety.wav')
    write(finished(safety, .10, -37.5), path)
    if '--install' in sys.argv:
        into_the_app(path, 'safety')
