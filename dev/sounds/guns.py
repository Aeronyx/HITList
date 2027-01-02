#!/usr/bin/env python3
"""HITList's two sounds (brief 250): a shot for a completed task and a gun being loaded for an added one, cut and layered
from recordings of real guns. Four of each are made here, and the app has two of each.

    python3 dev/sounds/guns.py <folder>
        all eight as WAV, and their numbers as numbers.json
    python3 dev/sounds/guns.py <folder> --install pistol silenced slide magazine
        and into the app: the shot it comes with and the other one, the load it comes with and the other one, with their names

Needs numpy and ffmpeg (macOS's own `afconvert` finds nothing in these flac files). The recordings are in `recordings/`, all CC0.
`measure.py` draws and measures what this makes, `hear.swift` says what a trained ear calls it: ask it about the sound in a room as well
(`measure.py --room`), where a pump made here was a sneeze once. Whoever made them could not listen. What they held on to: a shot is one real
blast, whole for some 10 ms and then gone, and behind it the one small thing that makes it real. A load is a real clack at six tenths of its
speed, deep and full, and 100 to 130 ms later one at its own, bright: in that order.
"""
import functools
import glob
import json
import os
import re
import subprocess
import sys

import numpy as np

from make import R, RATE, clock, coarse, dB, into_the_app, loudness, shape, swell, write
from measure import heard, phone, sharpness

HERE = os.path.dirname(os.path.abspath(__file__))


# What a sound is built from. Times are milliseconds, pitches Hz, strengths dB.

@functools.lru_cache(None)
def recording(number, side):
    """One side of a recording, as fine as everything here. A shot (they came as mp3) begins with its first sound: two programs
    begin the same mp3 12 ms apart."""
    path = glob.glob(os.path.join(HERE, 'recordings', number + '.*'))[0]
    read = ['ffmpeg', '-v', 'error', '-nostdin', '-i', path, '-af', f'pan=mono|c0=c{side}', '-ar', str(R), '-f', 'f64le', '-']
    x = np.frombuffer(subprocess.run(read, check=True, capture_output=True).stdout)
    return np.concatenate([np.zeros(R // 10), x[np.argmax(np.abs(x) > .1) if path.endswith('.mp3') else 0:], np.zeros(R // 10)])


def taken(number, start, length, speed=1., side=0, fade=4.):
    """`length` ms of a recording from `start` on, gone within its last `fade`, and then played at `speed`: at .6 a clack is
    that of a thing nearly twice the size."""
    spare = R // 50
    begin, n = R // 10 + round(start * R / 1000), round(length * R / 1000)
    x = recording(number, side)[begin - spare:begin + n + spare]
    whole = round(len(x) / speed)
    lines = np.fft.rfft(x)[:whole // 2 + 1]
    x = np.fft.irfft(np.pad(lines, (0, whole // 2 + 1 - len(lines))), whole)[round(spare / speed):][:round(n / speed)] * whole / len(x)
    up, down = (round(ms * R / 1000 / speed) for ms in (.1, fade))
    x[:up] *= .5 - .5 * np.cos(np.pi * np.arange(up) / up)
    x[-down:] *= .5 + .5 * np.cos(np.pi * np.arange(down) / down)
    return x


def unit(x):
    return x / np.max(np.abs(x))


def colored(x, *points):
    """`x` through a filter drawn by hand: (Hz, dB), joined in octaves. It acts after the fact only (minimum phase): through
    `shape` a crack would be heard before it happens."""
    size = 1 << 15
    f = np.maximum(np.fft.rfftfreq(size, 1 / R), 1)
    echo = np.fft.irfft(np.interp(np.log2(f), np.log2([p[0] for p in points]), [p[1] for p in points]) * np.log(10) / 20)
    echo[1:size // 2] *= 2
    echo[size // 2 + 1:] = 0
    n = len(x) + size
    return np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(np.fft.irfft(np.exp(np.fft.rfft(echo))), n), n)[:len(x)]


def dying(x, hold, fade):
    """As it is for `hold`, then less by 1/e every `fade`."""
    return x * np.exp(-np.maximum(np.arange(len(x)) * 1000 / R - hold, 0) / fade)


def pressed(x, drive):
    """Its peaks bent round and the rest brought up to them: more to hear under the same ceiling."""
    return np.tanh(drive * unit(x)) / np.tanh(drive)


def layers(length, *parts):
    """(begin, dB, sound), one over the other."""
    x = np.zeros(round(length * R / 1000))
    for begin, gain, part in parts:
        i = round(begin * R / 1000)
        x[i:i + len(part)] += dB(gain) * part[:len(x) - i]
    return x


# The shot

def even(x, after):
    """`x` without the crackles in it from `after` on: nothing there stands out of its surroundings."""
    def level(ms):
        hill = np.hanning(round(ms * R / 1000))
        n = len(x) + len(hill)
        return np.sqrt(np.maximum(np.fft.irfft(np.fft.rfft(x ** 2, n) * np.fft.rfft(hill / hill.sum(), n), n)[len(hill) // 2:][:len(x)], 1e-12))
    return np.where(np.arange(len(x)) * 1000 / R < after, x, x * np.minimum(1, 1.1 * level(90) / level(3)))


def blast(*bands, speed=1., side=0, length=330):
    """The rifle (0397), the one recording that is all of a shot at once: every pitch from 100 Hz to 15 kHz in half a
    millisecond. In bands, as of a real shot each has an end of its own: (up to this pitch, dB, whole for, then dying within,
    and how much of it stays as the air around it, which takes 120 to go). Without that air every shot was a knock on a door."""
    x = even(taken('0397', -.2, length * speed, speed, side, fade=90), 150)
    f, lines, left, y = np.fft.rfftfreq(len(x), 1 / R), np.fft.rfft(x), 1, 0
    for top, gain, hold, fade, air in bands:
        part = left / (1 + (f / top) ** 4)
        band, left = np.fft.irfft(lines * part, len(x)), left - part
        y = y + dB(gain) * ((1 - dB(air)) * dying(band, hold, fade) + dB(air) * dying(band, hold, 120))
    return unit(colored(y, (60, -8), (110, 0), (20_000, 0)))


def crack(start=0, speed=1.):
    """The shotgun (0532), outdoors and near: one clean edge and 5 ms, nothing else. Of its five shots the first is the one whose
    top isn't cut off, and the third, 2398.9 later, the heaviest."""
    x = taken('0532', start - .3, 18, speed, fade=9)
    return unit(colored(x, (130, -10), (350, 0), (2000, 2), (5000, 3), (12_000, 0)))


def breech(speed=1., length=60):
    """The slide of a pistol (1986) run home: 8 ms of steel, with the little it does before."""
    return unit(colored(taken('1986', 353, length, speed, fade=35), (150, -20), (500, -6), (1500, 0), (6000, 0), (12_000, -4)))


def brass(seed, speed=1.):
    """An empty case hitting the floor: the tick of a hammer (1993) and, computed, for no recording has it, the ring of a small
    tube. It has few tones, and each is two, a hair apart, for no case is quite round: a real coin on concrete looks the same."""
    t, rng, ring = clock(.17), np.random.default_rng(seed), 0
    for pitch, strength, fade in ((5050, 1, .019), (6900, .5, .011), (9800, .9, .013), (12_300, .4, .0065), (14_100, .3, .005)):
        strength, fade = strength * rng.uniform(.4, 1), fade * rng.uniform(.8, 1.2)
        for apart, share in ((-.0055, 1), (.0055 * rng.uniform(.7, 1.3), rng.uniform(.5, .95))):
            ring = ring + strength * share * np.sin(2 * np.pi * pitch * speed * (1 + apart) * t + rng.uniform(0, 2 * np.pi)) * swell(t, .0003, fade)
    tick = colored(taken('1993', 93.2, 8, 1.25, fade=5), (400, -20), (1000, -9), (3000, -2), (6000, 0), (16_000, 0))
    return unit(layers(170, (0, 6, unit(tick)), (.1, 0, unit(ring))))


def thud():
    """The low half of the .357 Magnum (0438), 10 ms of it: the weight of a hand or a heavy part, and no tone."""
    return unit(colored(dying(taken('0438', -.6, 110, fade=40), 2, 8), (100, -14), (200, -2), (290, 0), (620, 0), (1250, -14), (3100, -34)))


def pistol():
    return layers(360, (1, 2, crack(0, 1.3)), (1.2, 0, blast((600, 4, 5.5, 21, -25), (2500, 0, 12, 32, -12), (np.inf, 3, 8, 13, -12), side=1)),
                  (82, -10, breech(.95)))


def silenced():
    """No edge, and under 1 kHz nothing but a short "p". What is left is air, and above 2.5 kHz it stays twice as long as the pistol's."""
    air = blast((450, -10, 2, 7, -34), (1100, -7, 3, 12, -24), (2400, 0, 9, 30, -14), (5200, 3.5, 9, 28, -14), (np.inf, 0, 7, 18, -15), side=1, length=300)
    soft = round(.0025 * R)
    air[:soft] *= np.sin(np.pi / 2 * np.arange(soft) / soft) ** 2
    return layers(320, (.5, 0, air), (.8, -7, thud()), (71, -5, breech()))


def magnum():
    return layers(420, (1, -3, crack(2398.9, .9)),
                  (1.2, 0, blast((230, 3, 26, 22, -24), (600, 6, 18, 30, -19), (2500, 0, 14, 36, -7), (np.inf, 3, 12, 15, -7), speed=.92, length=370)),
                  (122, -12, breech(.68)))


def shell():
    return layers(400, (1, 4, crack(0, 1.3)), (1.2, 0, blast((600, 4, 4, 16, -28), (2500, 0, 6, 15, -14), (np.inf, 4, 6, 9, -14), side=1, length=310)),
                  (150, -8, brass(3, .96)), (218, -11, brass(4, .99)), (262, -16, brass(8, .95)))


# The load

DEEP = (120, -10), (300, 3), (900, 3.5), (2200, .5), (6000, -1), (12_000, -6)
BRIGHT = (200, -14), (700, -2), (2000, 1), (5000, 2), (9000, -1), (15_000, -6)


def clack(number, start, length, speed, fade, *tilt):
    return unit(colored(taken(number, start, length, speed, fade=fade), *tilt))


def slide():
    """One slide twice: drawn back (deep), let go (bright), and its little catches on the way."""
    back = pressed(layers(90, (0, 0, clack('1986', 366.3, 32, .55, 18, *DEEP)),
                          (2.8, -1, clack('1992', 84.3, 26, .5, 16, (90, -10), (220, 2), (700, 3), (2000, -3), (6000, -10))), (2.5, -7, thud())), 1.3)
    home = pressed(clack('1986', 366.3, 80, 1.04, 50, *BRIGHT), 1.6)
    return layers(260, (1, -6, back), (52, -25, clack('1986', 107, 45, .9, 10, *BRIGHT)), (121, 0, home))


def pump():
    """The fore-end of a shotgun: a heavier slide (1984), lower both times, and each stop has the run before it, teeth and all."""
    back = pressed(layers(130, (0, 0, clack('1984', 1492, 62, .56, 24, *DEEP)), (34, -8, thud())), 1.5)
    forth = pressed(clack('1984', 1458, 97, .9, 30, (200, -10), (500, 1), (1200, 2), (3000, 2), (6000, 1), (12_000, -3)), 1.6)
    return layers(290, (0, -6, back), (106, 0, forth))


def magazine():
    """Pushed home (1991, a real one) with the flat of the hand, and its catch, a snap of steel (1986)."""
    home = pressed(layers(110, (0, 0, clack('1991', 542.5, 60, .6, 30, *DEEP)), (4, -7, thud())), 1.6)
    catch = pressed(clack('1986', 156.3, 60, 1., 40, *BRIGHT), 3)
    return layers(230, (0, -19, clack('1990', 409, 24, .8, 10, *BRIGHT)), (20, -6.5, home), (120, 0, catch))


def hammer():
    """A thumb on the hammer: two clicks and nothing else."""
    first = pressed(clack('1992', 84.2, 44, .58, 30, (100, -4), (300, 5), (900, 4), (2500, -1), (7000, -5), (14_000, -12)), 2)
    second = pressed(layers(80, (0, 0, clack('1993', 93.2, 70, .9, 50, (200, -14), (700, 3), (1800, 5), (4000, 3), (9000, -2), (15_000, -8))),
                            (.5, -6, clack('1992', 84.3, 50, 1.05, 30, *BRIGHT))), 3.5)
    return layers(230, (1, -4.5, first), (109, 0, second))


#: Each sound, and what one hears.
SHOTS = {'pistol': (pistol, 'A pistol, dry and near: one hard crack with weight behind it, over at once, and the slide running home.'),
         'silenced': (silenced, 'A pistol with a silencer: a tight "pfft" of air instead of the crack, and then the slide\'s tick.'),
         'magnum': (magnum, 'A big one: lower and longer, with a boom under the crack, and a heavy slide a little later.'),
         'shell': (shell, 'A light, quick shot, and its empty case ringing on the floor: ting, ting-ting.')}
LOADS = {'slide': (slide, 'A pistol\'s slide drawn back and let go: a full "chk", its small catches, and a bright "chak".'),
         'pump': (pump, 'A shotgun\'s pump, back and forth: each stop has its run of small teeth before it.'),
         'magazine': (magazine, 'A magazine pushed home: a scrape, a deep "tock" with the hand behind it, and the click of its catch.'),
         'hammer': (hammer, 'A hammer drawn back: two dry clicks, a low one and a high one, and nothing else.')}


# From layers to a file

#: How loud each gets, in sone, as one really hears it ("room" in `measure.py`). By these two numbers the shot is made quieter, or the
#: load louder. In 1.0.4 the shot had 5.0 ("too loud") and the load 3.2 ("a bit too quiet"); Bubble, which was neither, has 3.8, and of
#: macOS's own a sent message 3.1 and the camera's shutter 4.0.
LOUD = {'complete': 3.6, 'add': 3.6}

#: What they stand in for, measured the same way.
BEFORE = {'complete': {'name': 'Shot of 1.0.4', 'ms': 380, 'sone': 13.5, 'sone phone': 13.8, 'sone room': 5.0, 'LUFS': -32.0, 'sharpness': 1.06, 'peak dB': -13.1},
          'add': {'name': 'Load of 1.0.4', 'ms': 270, 'sone': 9.6, 'sone phone': 10.1, 'sone room': 3.2, 'LUFS': -37.5, 'sharpness': 1.57, 'peak dB': -14.0}}


def finished(x, sone):
    x = coarse(shape(colored(x, (20, -40), (45, -18), (80, -3), (160, 0), (20_000, 0)), high=15_000, steep=3))
    up, down = round(.00035 * RATE), round(.040 * RATE)                # from silence and back to it, so neither end is a click
    x[:up] *= .5 - .5 * np.cos(np.pi * np.arange(up) / up)
    x[-down:] *= .5 + .5 * np.cos(np.pi * np.arange(down) / (down - 1))
    low, high = -60, 20
    for _ in range(24):
        gain = (low + high) / 2
        low, high = (gain, high) if heard(unit(x) * dB(gain), 74, 35)[1].max() < sone else (low, gain)
    return unit(x) * dB(gain)


def numbers(x):
    parts, loud = heard(x)
    found = {'ms': (1000 * len(x) / RATE, 0), 'sone': (loud.max(), 1), 'sone phone': (heard(phone(x))[1].max(), 1),
             'sone room': (heard(x, 74, 35)[1].max(), 1), 'LUFS': (loudness(x), 1), 'sharpness': (sharpness(parts), 2),
             'peak dB': (20 * np.log10(np.abs(x).max()), 1)}
    return {name: round(float(value), digits or None) for name, (value, digits) in found.items()}


def install(folder, names):
    """Two shots and two loads into the app, the first of each as the one it comes with, and their names into its code and its
    screen test. What is stored on people's devices is `shot`, `whiz`, `load` or `pump`, whatever they sound like."""
    shots, loads = ([n for n in names if n in kind] for kind in (SHOTS, LOADS))
    if len(names) != 4 or len(shots) != 2 or len(loads) != 2:
        sys.exit(f'two of {", ".join(SHOTS)} and two of {", ".join(LOADS)}: of each the one the app comes with, then the other')
    for stored, name in zip(('shot', 'whiz', 'load', 'pump'), shots + loads):
        into_the_app(os.path.join(folder, name + '.wav'), stored)
        enum = 'CompletionSound' if name in SHOTS else 'AddSound'
        for path, before in ((f'HITList/Support/Delight/{enum}.swift', rf'case \.{stored}: '), ('HITListUITests/SoundSetUITests.swift', rf'let {stored} = ')):
            path = os.path.join(HERE, '../..', path)
            with open(path) as file:
                text, found = re.subn(f'({before})"[^"]*"', rf'\g<1>"{name.capitalize()}"', file.read())
            if found != 1:
                sys.exit(f'{path} should have one line with {before}"…", and has {found}')
            with open(path, 'w') as file:
                file.write(text)
        print(f'{stored}.caf is now {name.capitalize()}')


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    folder, told = sys.argv[1], []
    os.makedirs(folder, exist_ok=True)
    for kind, sounds in (('complete', SHOTS), ('add', LOADS)):
        for name, (made, said) in sounds.items():
            x = finished(made(), LOUD[kind])
            write(x, os.path.join(folder, name + '.wav'))
            told.append({'name': name.capitalize(), 'for': kind, 'description': said, **numbers(x), 'before': BEFORE[kind]})
            print(f'{name:10s}', ', '.join(f'{k} {v}' for k, v in numbers(x).items()))
    with open(os.path.join(folder, 'numbers.json'), 'w') as file:
        json.dump(told, file, indent=1)
    if '--install' in sys.argv:
        install(folder, sys.argv[sys.argv.index('--install') + 1:])
