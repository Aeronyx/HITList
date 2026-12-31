#!/usr/bin/env python3
"""HITList's own sounds, made here from nothing but numbers (brief 245): no recording, no sample, the same file every time.

    python3 dev/sounds/make.py <folder>              every sound as a WAV: the five in the app and the ones that lost
    python3 dev/sounds/make.py <folder> --install    and the five as .caf in HITList/Resources/Sounds

Needs numpy. `measure.py` beside it draws and measures what this makes, `hear.swift` says what a trained ear calls it.

What the app has: `load` and `pump` (a task added), `shot` and `whiz` (a task completed), `safety` (a switch flipped).
Nobody who made them could listen, so each number below was found by measuring, a few hundred tries for each sound:
a click that the ear takes for a click and not for a telephone or a frog, a stop with one decay after it, little from
3 to 6 kHz, nothing that matters under 300 Hz (a phone's speaker has none of it).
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


def falling(t, high, low, pace):
    """A pitch that falls quickly at first and then settles: its frequency at every moment."""
    return low + (high - low) * np.exp(-t / pace)


def tone(frequency):
    return np.sin(2 * np.pi * np.cumsum(frequency) / R)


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


def breath(frequency, width, seed):
    """Air that rides on a moving pitch, `width` Hz to each side of it at every moment. Wide on purpose: narrow air
    flutters a hundred times a second, which is heard as a croak."""
    n, spare = len(frequency), R // 20
    rng = np.random.default_rng(seed)

    def air(w):
        x = sum(turn * shape(rng.standard_normal(n + 2 * spare), high=w)[spare:spare + n] for turn in (1, 1j))
        return x / np.sqrt(np.mean(np.abs(x) ** 2))

    narrow, wide = air(width.min()), air(width.max())
    way = (width - width.min()) / (width.max() - width.min())
    return np.real((np.sqrt(1 - way) * narrow + np.sqrt(way) * wide) * np.exp(2j * np.pi * np.cumsum(frequency) / R))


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


def coil(t):
    """A spring let go: one chirp, high before low, as a coil carries it. More than one is a frog, a wobble a turkey."""
    return tone(falling(t, 3300, 1500, .010)) * swell(t, .003, .013)


def chk(t, center, length, hiss, frame_at, frame_loud, fade, frame_fade, touch, bounce, bounce_ms, ticks, spread, frame_spread,
        between, seed):
    """"ch", a slide with two tiny ticks on the way, and "k", the stop, and what little it bounces."""
    x = dB(hiss) * slide(t, length, center * between[0], center * between[1], seed)
    x += at(t, length * .30, .8 * ticks * hit(t, center * 1.8, 1.4, 9, .0020, .0003, seed + 1, .0008))
    x += at(t, length * .66, ticks * hit(t, center * 1.6, 1.4, 9, .0022, .0003, seed + 2, .0008))
    x += at(t, length, hit(t, center, 1.7, 16, fade, touch, seed + 3, spread))
    x += at(t, length + .0004, frame_loud * frame(t, center * frame_at, frame_fade, touch * 1.8, seed + 4, frame_spread))
    return x + at(t, length + bounce_ms / 1000, dB(bounce) * hit(t, center * 1.12, 1.6, 12, fade * .7, touch, seed + 5, spread))


def chkchk(t, first, second, apart, softer, ring, ring_fade, spring):
    """Drawn back, let go: two stops `apart`, the first `softer`; after the second a little steel and a hint of a spring."""
    a, b = first['length'], first['length'] + apart
    x = softer * chk(t, touch=.00035, between=(.85, 2.0), **first)
    x += at(t, b - second['length'], chk(t, touch=.00045, between=(.90, 2.1), **second))
    x += at(t, a + .001, dB(ring - 7) * steel(t, .008))
    return x + at(t, b + .001, dB(ring) * steel(t, ring_fade)) + at(t, b + .003, dB(spring) * coil(t))


def load(t):
    """Small and dry; the second click five eighths of the first's pitch, and fuller."""
    both = dict(hiss=-11.6, bounce=-17.5, ticks=.17, spread=.0027, frame_spread=.0027)
    return chkchk(t, dict(center=1900, length=.030, frame_at=.513, frame_loud=.72, fade=.0039, frame_fade=.0059, bounce_ms=8.2, seed=4947, **both),
                  dict(center=1120, length=.036, frame_at=.427, frame_loud=.80, fade=.0062, frame_fade=.0070, bounce_ms=10.2, seed=8942, **both),
                  apart=.127, softer=.73, ring=-26.3, ring_fade=.0132, spring=-32)


def pump(t):
    """The larger one: longer slides, lower stops, a wooden grip."""
    both = dict(hiss=-9.4, bounce=-14, ticks=.41, spread=.0013, frame_spread=.0010)
    return chkchk(t, dict(center=1583, length=.0338, frame_at=.430, frame_loud=.80, fade=.0033, frame_fade=.0063, bounce_ms=6.9, seed=3058, **both),
                  dict(center=1029, length=.0434, frame_at=.437, frame_loud=1.27, fade=.0056, frame_fade=.0082, bounce_ms=8.6, seed=4905, **both),
                  apart=.135, softer=.81, ring=-30.2, ring_fade=.0162, spring=-31)


def safety(t):
    """A safety catch: a tick and, 34 ms on, its click."""
    x = at(t, .001, .265 * hit(t, 3000, 1.4, 12, .0031, .0003, 6394, .0010))
    x += at(t, .027, dB(-12.7) * slide(t, .008, 1610, 3390, 3189))
    x += at(t, .035, hit(t, 1694, 1.6, 16, .0028, .0004, 3180, .0016) + .965 * frame(t, 783, .0052, .0007, 3184, .0015))
    return x + at(t, .036, dB(-27.4) * steel(t, .0134))


# Something small and quick, and gone

def thump(t, high, low, pace, fade, puff, muffle, touch=.002):
    """A cork, a cushion: a pitch that drops at once and a puff of dull air."""
    x = tone(falling(t, high, low, pace)) * swell(t, touch, fade) + puff * hush(t, 380, 1300, 5) * swell(t, .0012, .010)
    return shape(np.tanh(1.5 * x), high=muffle)


def shot(t, start=2510, end=480, pace=.050, begin=.014, tail=.077, pitch=.72, air=.94, width=.40, seed=86):
    """"Pew": the thump, and from it a falling tone with air around it. The tone lets go before the air does; held to the
    end it was a telephone, without air a synthesizer."""
    s, on = np.maximum(t - begin, 0), t >= begin
    f = falling(s, start, end, pace)
    x = 1.1 * thump(t, 790, 255, .008, .017, .50, 1490)
    x += pitch * np.where(on, swell(s, .0096, .049), 0) * (tone(f) + dB(-20) * tone(2 * f))
    return x + shape(air * np.where(on, swell(s, .012, tail), 0) * breath(f, 60 + width * f, seed), high=3200, steep=1)


def whiz(t, seed=160):
    """It flies by: a pitch that bends from high to low as it passes, 80 ms in, loudest there and gone at once."""
    past = t - .080
    f = np.sqrt(2760 * 620) * (2760 / 620) ** (-past / np.sqrt(past ** 2 + .036 ** 2) / 2)
    come = np.clip(t / .030, 0, 1)
    near = 1 / (1 + ((t - .076) / .053) ** 2) * come ** 1.3 * np.where(past < .055, 1, np.exp(-np.maximum(past - .055, 0) / .040))
    x = .39 * thump(t, 638, 261, .013, .014, .73, 1600)
    x += .85 * np.exp(-.5 * ((t - .076) / .030) ** 2) * come * (tone(f) + dB(-28) * tone(2 * f))
    return x + shape(.74 * near * breath(f, 60 + .386 * f, seed), high=4200, steep=1)


# The ones that lost, kept to be compared with

def bell(t):
    """The first load: a few long pitches for each click. A telephone to every ear."""
    def struck(parts, touch):
        return blow(sum(a * np.sin(2 * np.pi * f * t) * np.exp(-t / fade) for f, a, fade in parts), touch)
    x = at(t, .020, .5 * struck([(1175, 1, .0105), (1890, .55, .008), (690, .40, .009)], .0006))
    x += at(t, .138, struck([(545, .95, .021), (872, 1, .018), (1385, .50, .013)], .0008))
    return x + at(t, .139, dB(-21) * swell(t, .0015, .042) * (np.sin(2 * np.pi * 2210 * t) + .7 * np.sin(2 * np.pi * 2262 * t + 1)))


def cylinder(t):
    """A revolver's cylinder: four small ticks, and home. A frog."""
    x = sum(at(t, .001 + s, g * hit(t, 2100 - 90 * i, 1.3, 12, .0026, .0004, 700 + i, .0008))
            for i, (s, g) in enumerate(((0, .30), (.026, .36), (.050, .42), (.072, .50))))
    return x + at(t, .135, hit(t, 1250, 1.7, 16, .0050, .0005, 820, .0016) + .9 * frame(t, 560, .0080, .0008, 824, .0010))


def toy(t):
    """The load with a real spring in it, three turns of it. Fun once."""
    x = load(t)
    for k in range(3):
        x += at(t, .165 + .024 * k, dB(-17) * .62 ** k * tone(falling(t, 1500, 760, .010)) * swell(t, .0012, .013))
    return x


def laser(t):
    """The shot with hardly any air: a synthesizer."""
    return shot(t, start=2350, end=640, pace=.075, begin=.010, tail=.085, pitch=1.2, air=.30, width=.10)


def dart(t):
    """The shot without its tone: a slap and a hiss."""
    return shot(t, pitch=0, air=1.1, width=.45)


def ricochet(t):
    """Longer and higher, with the flutter of something that tumbles. Not for ten tasks in a row."""
    s = np.maximum(t - .006, 0)
    f = falling(s, 3000, 820, .130) * (1 + .018 * np.sin(2 * np.pi * np.cumsum(falling(s, 62, 26, .12)) / R))
    near = np.where(t < .006, 0, swell(s, .006, .125))
    return .55 * thump(t, 1400, 420, .011, .012, .45, 1500) + near * (.55 * tone(f) + dB(-16) * tone(1.5 * f) + .5 * breath(f, 60 + .20 * f, 8))


def target(t):
    """The shot, and far off the plink of a tin target. The ear hears a wine glass."""
    s = np.maximum(t - .215, 0)
    return shot(t) + dB(-19) * np.where(t < .215, 0, swell(s, .0012, .040)) * sum(a * np.sin(2 * np.pi * f * t) for f, a in ((1976, 1), (2637, .5), (4186, .22)))


#: Each sound: how it is drawn, what it is for, its length in seconds.
APP = {'load': (load, 'add', .27), 'pump': (pump, 'add', .29), 'shot': (shot, 'complete', .38), 'whiz': (whiz, 'complete', .36),
       'safety': (safety, 'flip', .10)}
LOST = {'lost-load-bell': (bell, 'add', .27), 'lost-load-cylinder': (cylinder, 'add', .26), 'lost-load-toy': (toy, 'add', .29),
        'lost-shot-laser': (laser, 'complete', .40), 'lost-shot-dart': (dart, 'complete', .38),
        'lost-shot-ricochet': (ricochet, 'complete', .48), 'lost-shot-target': (target, 'complete', .42)}

#: How much there is of each, in LUFS (all of its K-weighted energy, spread over one second). Bubble has -25.7 and Drop
#: -32.4, and at those the new ones were twice as loud to the ear, being wider: what counts is that the shot's loudest
#: moment is as loud as Bubble's, and the load a little under macOS's own screenshot click (`measure.py`, "sone").
LEVEL = {'complete': -32.0, 'add': -37.5, 'flip': -37.5}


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


def finished(draw, kind, seconds):
    x = shape(draw(clock(seconds)), low=140, high=11_000)
    x = np.tanh(x / np.max(np.abs(x))) / np.tanh(1)          # its peaks bent a little: rounder, and kinder to a small speaker
    x = coarse(x)
    up, down = int(.0006 * RATE), int(.030 * RATE)           # from silence and back to it, so neither end is a click
    x[:up] *= .5 - .5 * np.cos(np.pi * np.arange(up) / up)
    x[-down:] *= .5 + .5 * np.cos(np.pi * np.arange(down) / (down - 1))
    return x * dB(LEVEL[kind] - loudness(x))


def write(x, path):
    noise = np.random.default_rng(1).uniform(-.5, .5, (2, len(x))).sum(0) * (np.abs(x) >= 1e-5)
    whole = np.round(x * 32767 + noise).clip(-32768, 32767).astype('<i2')
    whole[0] = whole[-1] = 0
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(whole.tobytes())


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    folder = sys.argv[1]
    os.makedirs(folder, exist_ok=True)
    for name, sound in {**APP, **LOST}.items():
        write(finished(*sound), os.path.join(folder, name + '.wav'))
    if '--install' in sys.argv:
        home = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../HITList/Resources/Sounds')
        for name in APP:
            subprocess.run(['afconvert', '-f', 'caff', '-d', 'LEI16@44100', '-c', '1', os.path.join(folder, name + '.wav'),
                            os.path.join(home, name + '.caf')], check=True)
        print('in the app:', ', '.join(APP))
