# The film's sound, 46 s at 120 bpm: python3 sound.py film.wav [beat|plucks]. Needs numpy and scipy; see docs/launch-film.md.
# Music and effects are made here; the keys are recorded Cherry MX Browns (switches/, MIT, from Mechvibes).
# Times match film.js, and typing comes from typing.js, so every letter of a command has its own key.
import importlib
import json
import subprocess
import sys
from pathlib import Path
from scipy.signal import fftconvolve
from scipy.io import wavfile
from synth import *

importlib.import_module("score_" + (sys.argv[2] if len(sys.argv) > 2 else "beat")).play()

# what moves: a soft, low knock, and air. A move's whoosh is loudest when the move is fastest
MOVES = (4, 10.5, 11.25, 12, 13, 13.5, 15, 17.5, 18.25, 19, 20, 21.75)
for t in MOVES: put(fx, noise(.09, 160, 700, .02), t + .001, .85)
for t in (4, 12, 17.5, 18.25, 19, 20): put(fx, whoosh(.3, 500, 2400), t - .08, .3, 0, .15)
put(fx, whoosh(.7, 400, 2600), 5.55, .3, 0, .2); put(fx, whoosh(.55, 2400, 500), 9.48, .28, 0, .2)
put(fx, whoosh(.55, 400, 1800), 21.73, .3, .2, .2); put(fx, whoosh(.55, 1800, 500), 23.73, .24); put(fx, whoosh(.55, 500, 2000), 25.73, .26)
put(fx, whoosh(.7, 400, 1500), 26.65, .25, .3, .2); put(fx, whoosh(.55, 600, 2800), 31.73, .36, .4, .3)
for i, n in enumerate(("A5", "B5", "C#6", "E6")): put(fx, bell(hz(n), 1.2, .25), 33 + i, .13, .5, .45)
put(fx, whoosh(.55, 2400, 500), 40.23, .28, -.2, .2); put(fx, whoosh(.7, 400, 2600), 41.55, .3, 0, .2)

# the caret ticks on the beat while it waits
for t in (27.5, 27.75, 36.5, 36.75): put(fx, noise(.03, 2200, 6500, .005) + .5*noise(.03, 700, 1400, .008), t, .5 if t % .5 == 0 else .3, 0, .12)

# the music dips a touch under each move
duck = np.ones(len(music))
for t in MOVES:
    i = int(t*SR); d = T(.25); duck[i:i + len(d)] = np.minimum(duck[i:i + len(d)], 1 - .12*np.exp(-d/.09))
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
over = np.abs(mix) > .85; mix[over] = np.sign(mix[over]) * (.85 + .1 * np.tanh((np.abs(mix[over]) - .85) / .1))  # a soft ceiling
wavfile.write(sys.argv[1], SR, (np.clip(mix, -1, 1) * 32767).astype(np.int16))
