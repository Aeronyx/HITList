#!/usr/bin/env python3
"""HITList's two sounds (round 46): a cartoon's shot for a completed task, something small being loaded for an added one. Drawn from nothing
but numbers, the same file every time. Six and five of them are made here; the app has two of each.

    python3 dev/sounds/cartoon.py <folder>
        all eleven as WAV
    python3 dev/sounds/cartoon.py <folder> --install ricochet bullseye turned drops
        and into the app, with their names: the shot it comes with and the other one, the load it comes with and the other one

Needs numpy. `measure.py` draws and measures them, `hear.swift` says what a trained ear calls them.

What George said, by ear. Of 1.0.4's: the shot "feels the same as the old one, and too loud"; the load's clacks "are in the wrong order". Of eight cut
from recordings of real guns: "all very similar and now a bit too realistic. The old loading sound … felt like it fit in a Todolist app … The
gunshot … should be more cartoonish or sound potentially like a bullet ricochet." Of these: "I don't love them, but we're headed in the right direction."
"""
import os
import re
import sys

import numpy as np

from make import R, RATE, at, blow, clock, coarse, dB, frame, hit, hush, into_the_app, shape, slide, steel, swell, write
from measure import heard

HERE = os.path.dirname(os.path.abspath(__file__))


# What they are built from

def falling(t, high, low, pace):
    """A pitch that falls quickly at first and then settles: its frequency at every moment."""
    return low + (high - low) * np.exp(-t / pace)


def tone(frequency):
    return np.sin(2 * np.pi * np.cumsum(frequency) / R)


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


def thump(t, high, low, pace, fade, puff, muffle, touch=.002):
    """A cork, a cushion: a pitch that drops at once and a puff of dull air."""
    x = tone(falling(t, high, low, pace)) * swell(t, touch, fade) + puff * hush(t, 380, 1300, 5) * swell(t, .0012, .010)
    return shape(np.tanh(1.5 * x), high=muffle)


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


def unit(x): return x / np.max(np.abs(x))


def osc(f, *parts):
    """A tone with overtones: (times the pitch, dB)."""
    return sum(dB(g) * tone(n * f) for n, g in ((1, 0),) + parts)


def flutter(s, fast, slow, pace): return np.sin(2 * np.pi * np.cumsum(falling(s, fast, slow, pace)) / R)


def struck(t, begin, parts, touch=.0008):
    """A small thing that rings: (Hz, strength, dies within); each pitch twice, a hair apart, so that it shimmers."""
    s, on = np.maximum(t - begin, 0), t >= begin
    return on * sum(a * (np.sin(2 * np.pi * f * s) + .6 * np.sin(2 * np.pi * f * 1.006 * s + 1)) * swell(s, touch, fade) for f, a, fade in parts)

# Completing


def whine(t, begin, high, low, pace, fade, seed, fast=62, slow=27, deep=.022, bend=.14, air=.62, beat=.46):
    """A bullet that tumbles away: a whistle with much air in it that falls, and a beat in it that slows down."""
    s, on = np.maximum(t - begin, 0), t >= begin
    wave = flutter(s, fast, slow, .18)
    f = falling(s, high, low, pace) * (1 - bend * np.exp(-s / .010)) * (1 + deep * wave * np.clip(s / .03, 0, 1))
    loud = on * swell(s, .006, fade) * (1 - beat * (.5 + .5 * wave))
    return loud * (.72 * osc(f, (2, -21)) + air * shape(breath(f, 90 + .16 * f, seed), high=8000, steep=1))


def strike(t, begin=0., loud=1.):
    """What it glances off: a small bright tick with a stone's dull one under it."""
    return loud * at(t, begin, .6 * unit(hit(t, 2600, 1.7, 14, .0038, .0003, 77, .0006)) + .5 * thump(t, 1150, 420, .006, .011, .6, 2600))


def ricochet(t): return strike(t) + .95 * whine(t, .007, 4900, 1700, .17, .175, 11, fast=90, slow=40, beat=.62)


def twice(t):
    return strike(t) + .75 * whine(t, .006, 2900, 2250, .09, .040, 12, fast=58, slow=50) + strike(t, .118, .85) + 1.0 * whine(t, .124, 4000, 1100, .17, .150, 13, fast=70, slow=30)


def bullseye(t):
    """A pop, and the bell at the fair: ding."""
    pop = thump(t, 760, 240, .010, .020, .55, 1700)
    ring = struck(t, .092, ((784, .30, .060), (1568, 1.0, .130), (2350, .28, .060), (4240, .34, .055), (6100, .10, .025)), touch=.0006)
    return .95 * pop + .40 * ring + .22 * at(t, .092, unit(hit(t, 2600, 1.2, 10, .0025, .0004, 91, .0005)))


def tincan(t):
    """It flies, and hits a can."""
    f = falling(t, 3200, 1300, .060)
    way = (t < .110) * np.clip((.110 - t) / .012, 0, 1) * swell(t, .004, .080) * (.40 * osc(f, (2, -18)) + .75 * shape(breath(f, 90 + .22 * f, 31), high=7000, steep=1))
    can = struck(t, .110, ((826, .5, .015), (1408, 1.0, .021), (2318, .8, .015), (3496, .55, .011), (5278, .35, .007)), touch=.0005) + .8 * at(t, .110, unit(hit(t, 1900, 2.0, 18, .0050, .0004, 55, .0008)))
    return .5 * thump(t, 700, 250, .008, .014, .6, 1600) + .62 * way + .46 * can


def popgun(t):
    """A cork out of a toy gun: pop."""
    f = 560 + 760 * (1 - np.exp(-t / .0045))
    pop = osc(f, (2, -16)) * swell(t, .0010, .0095) + .55 * np.sin(2 * np.pi * 880 * t) * swell(t, .0010, .016)
    return pop + .85 * shape(hush(t, 500, 3800, 5) * swell(t, .0006, .0075), high=4200, steep=1) + .22 * shape(hush(t, 700, 2400, 6) * swell(np.maximum(t - .012, 0), .010, .045) * (t > .012), high=3000)


def pew(t):
    """A toy ray gun, and its little echo."""
    f = falling(t, 3300, 290, .042)
    x = (tone(f) - tone(3 * f) / 9 * (3 * f < 15_000) + tone(5 * f) / 25 * (5 * f < 15_000)) * swell(t, .002, .070)
    return x + at(t, .112, dB(-12) * shape(x, high=2200))

# Adding: 1.0.4's load, and what follows from it

SOFT = dict(hiss=-11.6, bounce=-17.5, ticks=.17, spread=.0027, frame_spread=.0027)
LIGHT = dict(center=1900, length=.030, frame_at=.513, frame_loud=.72, fade=.0039, frame_fade=.0059, bounce_ms=8.2, seed=4947, **SOFT)
DEEP = dict(center=1120, length=.036, frame_at=.427, frame_loud=.80, fade=.0062, frame_fade=.0070, bounce_ms=10.2, seed=8942, **SOFT)


def as_it_was(t): return chkchk(t, LIGHT, DEEP, apart=.127, softer=.73, ring=-26.3, ring_fade=.0132, spring=-32)


def turned(t): return chkchk(t, DEEP, LIGHT, apart=.127, softer=.92, ring=-26.3, ring_fade=.0132, spring=-32)


def softer(t):
    """The same, rounder and a little lower: something in a pocket."""
    low, high = dict(DEEP, center=930, fade=.0075, hiss=-30, bounce=-26, ticks=.05), dict(LIGHT, center=1500, fade=.0050, hiss=-30, bounce=-26, ticks=.05)
    return shape(chkchk(t, low, high, apart=.135, softer=.95, ring=-34, ring_fade=.012, spring=-40), high=3300, steep=1)


def wood(t):
    """Two wooden clops, low and high: a toy gun made of wood."""
    def clop(f, seed): return sum(a * np.sin(2 * np.pi * f * n * t) * swell(t, .0009, fade) for n, a, fade in ((1, 1, .0100), (2.57, .55, .0060), (4.95, .22, .0030))) + .45 * hush(t, 700, 4200, seed) * swell(t, .0006, .0035)
    return at(t, .002, .9 * clop(470, 3)) + at(t, .118, clop(790, 4)) + at(t, .131, .16 * clop(860, 6))


def drops(t):
    """Two soft drops, low and high, with a click in each: the old Drop, learning to load."""
    def drop(low, high): return osc(low + (high - low) * (1 - np.exp(-t / .010)), (2, -20)) * swell(t, .0022, .0150)
    return at(t, .002, .9 * drop(300, 460)) + at(t, .122, drop(470, 800)) + .34 * at(t, .002, unit(hit(t, 1300, 1.5, 12, .0035, .0005, 21, .001))) + .36 * at(t, .122, unit(hit(t, 1900, 1.5, 12, .0032, .0005, 22, .001)))


#: Each sound: how it is drawn, its length in seconds, and what Settings calls it.
SHOTS = {'ricochet': (ricochet, .56, 'Ricochet'), 'twice': (twice, .62, 'Double ricochet'), 'bullseye': (bullseye, .46, 'Bullseye'),
         'tincan': (tincan, .30, 'Tin can'), 'popgun': (popgun, .22, 'Pop gun'), 'pew': (pew, .34, 'Ray gun')}
LOADS = {'turned': (turned, .27, 'Load'), 'as-it-was': (as_it_was, .27, 'Load of 1.0.4'), 'softer': (softer, .28, 'Soft load'),
         'wood': (wood, .22, 'Wooden load'), 'drops': (drops, .22, 'Double drop')}

#: How loud each gets to the ear, in sone, in a quiet room ("room" in `measure.py`), and how much quieter George wanted it then, in dB.
LOUD = 3.3
QUIETER = {'shot': 2, 'load': 0}


def finished(draw, seconds, quieter):
    x = shape(draw(clock(seconds)), low=140, high=9_500)
    x = coarse(np.tanh(1.1 * unit(x)) / np.tanh(1.1))
    up, down = int(.0008 * RATE), int(.045 * RATE)                     # from silence and back to it, so neither end is a click
    x[:up] *= .5 - .5 * np.cos(np.pi * np.arange(up) / up)
    x[-down:] *= .5 + .5 * np.cos(np.pi * np.arange(down) / (down - 1))
    low, high = -60, 20
    for _ in range(24):
        gain = (low + high) / 2
        low, high = (gain, high) if heard(unit(x) * dB(gain), 74, 35)[1].max() < LOUD else (low, gain)
    return unit(x) * dB(gain - quieter)


def install(folder, names):
    """Two shots and two loads into the app, the first of each as the one it comes with, and their names into its code and its screen
    test. What is stored on people's devices is `shot`, `whiz`, `load` or `pump`, whatever they sound like."""
    shots, loads = ([n for n in names if n in kind] for kind in (SHOTS, LOADS))
    if len(names) != 4 or len(shots) != 2 or len(loads) != 2:
        sys.exit(f'two of {", ".join(SHOTS)} and two of {", ".join(LOADS)}: of each the one the app comes with, then the other')
    for stored, name in zip(('shot', 'whiz', 'load', 'pump'), shots + loads):
        into_the_app(os.path.join(folder, name + '.wav'), stored)
        enum, shown = ('CompletionSound', SHOTS[name][2]) if name in SHOTS else ('AddSound', LOADS[name][2])
        for path, before in ((f'HITList/Support/Delight/{enum}.swift', rf'case \.{stored}: '), ('HITListUITests/SoundSetUITests.swift', rf'let {stored} = ')):
            path = os.path.join(HERE, '../..', path)
            with open(path) as file:
                text, found = re.subn(f'({before})"[^"]*"', rf'\g<1>"{shown}"', file.read())
            if found != 1:
                sys.exit(f'{path} should have one line with {before}"…", and has {found}')
            with open(path, 'w') as file:
                file.write(text)
        print(f'{stored}.caf is now {shown}')


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    os.makedirs(sys.argv[1], exist_ok=True)
    for kind, sounds in (('shot', SHOTS), ('load', LOADS)):
        for name, (draw, seconds, _) in sounds.items():
            write(finished(draw, seconds, QUIETER[kind]), os.path.join(sys.argv[1], name + '.wav'))
    if '--install' in sys.argv:
        install(sys.argv[1], sys.argv[sys.argv.index('--install') + 1:])
