# The film's score and effects, 46 s at 120 bpm. Needs numpy and scipy; see docs/launch-film.md.
# Music and effects are made here; the keys are recorded Cherry MX Browns (switches/, MIT, from Mechvibes).
# Times match film.js, and typing comes from typing.js, so every letter of a command has its own key.
import json
import subprocess
import sys
from pathlib import Path
import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
from scipy.io import wavfile

SR, DUR = 48000, 46
N = SR * DUR
rng = np.random.default_rng(7)
music, fx, wet = (np.zeros((N + SR * 4, 2)) for _ in range(3))
NOTE = {n: i for i, n in enumerate("C C# D D# E F F# G G# A A# B".split())}
hz = lambda n: 440 * 2 ** ((NOTE[n[:-1]] + 12 * int(n[-1]) - 57) / 12)

def put(bus, s, t, gain=1.0, pan=0.0, send=0.0):
    i = int(t * SR)
    a = (pan + 1) * np.pi / 4
    st = np.outer(s * gain, [np.cos(a), np.sin(a)]) * 1.41
    bus[i:i + len(s)] += st
    wet[i:i + len(s)] += st * send

T = lambda secs: np.arange(int(secs * SR)) / SR
def band(s, lo, hi):
    return sosfilt(butter(2, [lo, hi], "bandpass", fs=SR, output="sos"), s)
def pluck(f, secs=.9, d=.22):  # marimba
    t = T(secs)
    return (np.sin(2*np.pi*f*t) + .2*np.sin(2*np.pi*f*3.99*t)*np.exp(-t/.05)) * np.minimum(t/.003, 1) * np.exp(-t/d)
def bell(f, secs=2.2, d=.6):
    t = T(secs)
    return (np.sin(2*np.pi*f*t) + .25*np.sin(2*np.pi*f*2.76*t)*np.exp(-t/.2)) * np.minimum(t/.004, 1) * np.exp(-t/d)
def pad(notes, secs):
    t = T(secs + .6)
    s = sum(np.sin(2*np.pi*hz(n)*k*t + p) * g for n in notes for k, p, g in ((1, 0, 1), (1.004, 2, .8), (.996, 4, .8), (2.002, 1, .22)))
    return s / len(notes) * np.minimum(t/.35, 1) * np.clip((secs + .6 - t)/.6, 0, 1)
def bass(f, secs):
    t = T(secs)
    return np.tanh(1.6*(np.sin(2*np.pi*f*t) + .3*np.sin(4*np.pi*f*t))) * np.minimum(t/.006, 1) * np.clip((secs - t)/.05, 0, 1) * np.exp(-t/.5)
def kick():
    t = T(.32)
    return np.sin(2*np.pi*(48*t + 5.2*(1 - np.exp(-t/.028)))) * np.exp(-t/.1)
def noise(secs, lo, hi, d):
    t = T(secs)
    return band(rng.standard_normal(len(t)), lo, hi) * np.exp(-t/d)
def whoosh(secs, lo, hi):
    n = int(secs*SR); a = np.linspace(0, 1, n); x = rng.standard_normal(n)
    return (band(x, lo, lo*2.2)*(1 - a) + band(x, hi, hi*1.8)*a) * np.sin(np.pi*a)**2
def rise(secs):
    n = int(secs*SR); a = np.linspace(0, 1, n)
    return band(rng.standard_normal(n), 900, 7000) * a**3

CH = {"A": ("A2", ["A3", "C#4", "E4"]), "F": ("F#2", ["F#3", "A3", "C#4"]), "D": ("D2", ["D3", "F#3", "A3"]), "E": ("E2", ["E3", "G#3", "B3"])}
def chord(c, t, secs, gain=.13): put(music, pad(CH[c][1], secs), t, gain, 0, .35)
def bar(c, t, drums=1, arp=1, secs=2.0):
    root, tri = CH[c]
    chord(c, t, secs)
    n = int(secs / .25)
    seq = [tri[0], tri[2], tri[1], tri[2], tri[0], tri[2], tri[1], tri[1]]
    for i in range(n):
        at = t + i*.25
        if arp: put(music, pluck(hz(seq[i % 8])*2), at, .13*arp*(1.15 if i % 4 == 0 else .85), .45 if i % 2 else -.45, .3)
        if i in (0, 3, 4, 6): put(music, bass(hz(root), .24), at, .26*max(drums, .6))
        if drums:
            if i % 2 == 0: put(music, kick(), at, .5*drums)
            else: put(music, noise(.06, 6000, 13000, .018), at, .16*drums, .2)
            if i % 8 in (2, 6): put(music, noise(.16, 1200, 5200, .05), at, .2*drums, -.1, .25)

# 0: windows land one on another, a little sour; then one key puts it right
put(music, pad(["A2", "E3"], 3.6), 0, .1, 0, .4)
for t, n, p in ((0, "A4", 0), (.5, "G#4", -.4), (1, "D5", .4), (1.5, "D#5", -.3), (2, "G4", .1)):
    put(fx, pluck(hz(n), d=.16), t + .02, .3, p, .3); put(fx, noise(.05, 500, 2500, .014), t + .02, .3, p)
put(fx, rise(1), 3, .13, 0, .2)
bar("A", 4)
# 6: the name, first time: the beat carries straight on under it
bar("F", 6); bar("E", 8)
put(fx, whoosh(.7, 400, 2600), 6, .3, 0, .2)
put(fx, whoosh(.55, 2400, 500), 9.2, .28, 0, .2)
# and at the end, where each tile of the icon is a note
def name(t, hold):
    for c, tt, g in (("A", t, .17),): chord(c, tt, hold, g)
    put(fx, whoosh(.7, 400, 2600), t, .3, 0, .2)
    for dt, n, p in ((.52, "A4", -.3), (.6, "C#5", .3), (.68, "E5", .2), (.8, "A5", 0)): put(music, bell(hz(n), 3, .8), t + dt, .17, p, .6)
    put(music, kick(), t + .55, .55); put(music, bass(hz("A2")/2, 1.0), t + .55, .3)
# 10 to 21: the keyboard
for i, c in enumerate("AFDEA"): bar(c, 10 + 2*i, 1, 1)
bar("E", 20, 1, 1, 1.0)
# 21: desktops, at the same level
bar("D", 21); bar("E", 23); bar("D", 25, secs=1.5)
# 26.5: the agent, its four chimes over A, E, E and F
for i, c in enumerate("AFDAEFD"): bar(c, 26.5 + 2*i, 1 if i == 0 else .85, 1)
chord("E", 40.5, 1.2, .13); put(fx, rise(1.2), 40.93, .11, 0, .2)
name(41.6, 3.8)

# a soft, low knock as windows move
MOVES = (4, 10.5, 11.25, 12, 13, 13.5, 15, 17.5, 18.25, 19, 20, 21.75)
for t in MOVES: put(fx, noise(.09, 160, 700, .02), t + .001, .85)
for t in (4, 12, 17.5, 18.25, 19, 20): put(fx, whoosh(.3, 500, 2400), t, .3, 0, .15)
put(fx, whoosh(.55, 400, 1800), 21.75, .3, .2, .2); put(fx, whoosh(.55, 1800, 500), 23.2, .24); put(fx, whoosh(.55, 500, 2000), 25.7, .26)
put(fx, pluck(hz("E5"), d=.16), 15.52, .24, .3, .3)
put(fx, whoosh(.7, 400, 1500), 26.75, .25, .3, .2); put(fx, whoosh(.55, 600, 2800), 31.72, .36, .4, .3)
for i, n in enumerate(("A5", "B5", "C#6", "E6")): put(fx, bell(hz(n), 1.2, .25), 33.5 + i, .13, .5, .45)
put(fx, pluck(hz("C#6"), d=.1), 38.38, .12, 0, .3); put(fx, whoosh(.55, 2400, 500), 40.5, .28, -.2, .2)

# the music dips a little under each move
duck = np.ones(len(music))
for t in MOVES:
    i = int(t*SR); d = T(.25); duck[i:i + len(d)] = np.minimum(duck[i:i + len(d)], 1 - .35*np.exp(-d/.09))
t = T(1.8); room = rng.standard_normal((len(t), 2)) * np.exp(-t/.42)[:, None] * np.minimum(t/.012, 1)[:, None]
room = sosfilt(butter(2, [250, 6500], "bandpass", fs=SR, output="sos"), room, axis=0); room /= np.sqrt((room**2).sum(0))
mix = music*duck[:, None] + fx + .55*np.stack([fftconvolve(wet[:, c], room[:, c])[:len(wet)] for c in (0, 1)], 1)
mix = sosfilt(butter(2, 30, "highpass", fs=SR, output="sos"), mix, axis=0)[:N]
mix *= np.clip((DUR - np.arange(N)/SR)/1.2, 0, 1)[:, None]
mix += .9*sosfilt(butter(1, 1500, "highpass", fs=SR, output="sos"), mix, axis=0)  # air
level = .8 / np.percentile(np.abs(mix), 99.8)
mix = np.tanh(mix * level); top = .84 / np.abs(mix).max(); mix *= top

# the keys go on top of the finished mix, which stays as it is: each key's own recording,
# the press bottoming out on the frame its letter appears, then its release
typed = np.zeros((N, 2)); rng = np.random.default_rng(7)
HERE = Path(__file__).parent
raw = np.frombuffer(subprocess.run(["ffmpeg", "-v", "error", "-i", str(HERE / "switches/sound.ogg"), "-f", "f32le", "-ac", "1", "-ar", str(SR), "-"],
                                   capture_output=True, check=True).stdout, np.float32).astype(float)
CUT = json.loads((HERE / "switches/config.json").read_text())["definitions"]
ACROSS = {c: i % 10 for i, c in enumerate("QWERTYUIOPASDFGHJKL;ZXCVBNM,./1234567890")}
def switch(key, down, up, gain=.5, where=0.0):
    pitch, loud = rng.uniform(.975, 1.025), gain * 10 ** (rng.normal(0, 1.2) / 20)
    pan = where + ((ACROSS.get(key[-1], 5) - 4.5) / 4.5 * .22)
    for (a, b), at, level in zip(CUT[key]["timing"], (down, up), (1, .42)):
        x = raw[int(a * SR / 1000):int(b * SR / 1000)]
        x = np.interp(np.arange(0, len(x) - 1, pitch), np.arange(len(x)), x)
        x *= np.minimum(np.minimum(np.arange(len(x)) / 96, 1), np.arange(len(x))[::-1] / 480).clip(0, 1)
        hit = int(np.argmax(np.abs(x)))
        body = np.sqrt((x[max(0, hit - 240):hit + 1200] ** 2).mean())  # even out the takes by loudness, not by peak
        put(typed, np.tanh(x / body * .16 * level * 1.4) / 1.4, max(0, at - hit / SR), loud, pan)
TYPING = json.loads((HERE / "typing.js").read_text().split("=", 1)[1].rstrip(" ;\n"))
for name in ("hold", "list"):  # the commands only: the code is typed in silence, so the agent's chimes are heard
    for k, down, up in TYPING[name]["keys"]: switch(k, down, up, .4 if k in ("Enter", "Space") else .16 if k == "ShiftLeft" else .3)
# the shortcuts after the logo, softer than the typing: modifiers roll down first, the last key lands on the beat
SHORTCUTS = {10.5: "ControlLeft AltLeft ArrowRight", 11.25: "ControlLeft AltLeft ArrowDown", 12: "ControlLeft AltLeft ShiftLeft ArrowUp", 13: "AltLeft Equal", 13.5: "AltLeft Equal",
             15: "AltLeft KeyD", 17.5: "ControlLeft AltLeft KeyR", 18.25: "ControlLeft AltLeft KeyU", 19: "ControlLeft AltLeft KeyC", 20: "ControlLeft AltLeft KeyF", 21.75: "ControlLeft Digit2"}
for t, keys in SHORTCUTS.items():
    keys = keys.split()
    for i, k in enumerate(keys): switch(k, t - .034 * (len(keys) - 1 - i), t + .13 + .012 * i, .24 if i == len(keys) - 1 else .1)
typed += .9*sosfilt(butter(1, 1500, "highpass", fs=SR, output="sos"), typed, axis=0)
mix += np.tanh(typed * level) * top
wavfile.write(sys.argv[1], SR, (np.clip(mix, -1, 1) * 32767).astype(np.int16))
