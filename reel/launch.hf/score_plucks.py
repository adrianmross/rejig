# The second score: plucked strings, small sung syllables and a bouncing half-time beat, in D. All of it is made here.
from scipy.signal import lfilter
from synth import *

CH = {"D": ("D2", ["A3", "D4", "F#4", "A4"]), "G": ("G2", ["B3", "D4", "F#4", "A4"]), "A": ("A2", ["A3", "C#4", "E4", "B4"]), "B": ("B2", ["B3", "D4", "F#4", "A4"])}
BARS = "DGA" "BGDAB" "GDA" "BGA" "DABGA"  # the name | the keyboard | desktops | the agent's screen | both at work, and home
# what moves on screen, and the note that moves with it: up for up, higher as a tile grows
HITS = {4: "D5", 10.5: "F#5", 11.25: "D5", 12: "G5", 13: "A5", 13.5: "B5", 15: "F#5", 15.5: "A5", 17.5: "C#6", 18.25: "B5", 19: "E5", 20: "F#5", 22: "A5", 24: "F#5", 26: "D5",
        27.5: "B5", 31.5: "C#6", 32.5: "A5", 34.75: "E5", 36.5: "D5", 38.5: "B5", 40.5: "E5", 41.25: "A5"}

strings = {}
def string(n, bright=.5, secs=1.4):  # a plucked string: a burst of noise going round a loop, a little duller each time
    key = (n, bright, secs)
    if key not in strings:
        f = hz(n); size = int(SR / f - .5); r = np.random.default_rng(int(f)); count = int(secs * SR * (size + .5) * f / SR) + 9
        burst = lfilter([bright], [1, bright - 1], r.uniform(-1, 1, size)); burst -= burst.mean()
        burst -= .7 * np.roll(burst, int(size * .22))  # plucked nearer one end
        x = np.zeros(count); x[:size] = burst
        loop = np.zeros(size + 2); loop[0] = 1; keep = .5 ** (1 / (f * .55)); loop[size] = loop[size + 1] = -.5 * keep
        y = lfilter([1], loop, x)
        y = np.interp(np.arange(int(secs * SR)) * (size + .5) * f / SR, np.arange(count), y)  # to pitch
        y += .35 * band(y, 180, 420) + .25 * band(y, 900, 1600)  # a small wooden body
        y *= np.clip((secs - np.arange(len(y)) / SR) / .2, 0, 1); y = y / np.sqrt((y[:4800] ** 2).mean()) * .25
        strings[key] = np.tanh(y * 1.8) / 1.5  # the pluck rounded off, so the note is heard as much as the nail
    return strings[key]
def pick(n, t, g, pan=0.0, short=0.0, bright=.5, send=.22, secs=1.4):
    x = string(n, bright, secs)
    if short: x = x * np.exp(-np.arange(len(x)) / SR / short)
    put(music, x, t, g, pan, send)

VOWEL = {"ah": ((850, 1.0, 90), (1250, .5, 110), (2850, .22, 170)), "oh": ((520, 1.0, 80), (930, .45, 90), (2700, .1, 170)), "eh": ((620, 1.0, 80), (1950, .4, 120), (2900, .25, 170)), "oo": ((380, 1.0, 70), (900, .2, 90), (2600, .05, 170))}
def sing(n, secs, vowel="ah", start="oo", seed=1):  # one syllable, two voices: a breathy buzz through the shape of a mouth
    t = T(secs + .12); f = hz(n); out = np.zeros(len(t)); r = np.random.default_rng(seed)
    for cents, drift in ((-7, .3), (8, 1.9)):
        bend = f * 2 ** ((cents - 180 * np.exp(-t / .028) + 14 * np.sin(2*np.pi*5.4*t + drift) * np.clip(t / .3 - .4, 0, 1)) / 1200)
        ph = 2*np.pi*np.cumsum(bend) / SR
        out += sum(np.sin(k * ph) * k ** -1.25 for k in range(1, int(min(26, 9000 / f)) + 1))
    out += r.standard_normal(len(t)) * .10 * (1 + 3 * np.exp(-t / .02))
    def mouth(v):
        y = np.zeros(len(t))
        for c, g, w in VOWEL[v]:
            c *= 1.12; q = np.exp(-np.pi * w / SR); y += g * lfilter([1 - q], [1, -2 * q * np.cos(2*np.pi*c/SR), q * q], out) * (2*np.pi*c/SR) * 4
        return y
    k = np.exp(-t / .035); y = mouth(start) * k + mouth(vowel) * (1 - k)
    y *= np.minimum(t / .008, 1) * np.clip((secs + .12 - t) / .12, 0, 1)
    return y / np.sqrt((y ** 2).mean()) * .2
def voice(n, t, secs, g, vowel="ah", pan=0.0, start="oo"):
    x = sing(n, secs, vowel, start, int(t * 8)); put(music, x, t, g, pan, .3)
    put(music, x, t + .375, g * .22, -pan or .5, .3)  # an echo, three sixteenths behind

def sub(n, t, secs, g=.34, slide=None):
    x = T(secs); f = hz(n) * (2 ** (-np.exp(-x / .03) * .5 / 12) if slide is None else (hz(slide) / hz(n)) ** np.exp(-x / .05))
    s = np.tanh(1.3 * np.sin(2*np.pi*np.cumsum(f)/SR)) + .16 * np.sin(4*np.pi*np.cumsum(f)/SR)
    put(music, s * np.minimum(x / .005, 1) * np.clip((secs - x) / .06, 0, 1) * np.exp(-x / .7), t, g)
def block(f, t, g, pan):  # a wood block
    x = T(.09); put(music, (np.sin(2*np.pi*f*x) + .5*np.sin(2*np.pi*f*1.52*x)) * np.minimum(x / .001, 1) * np.exp(-x / .016), t, g, pan, .18)
def snap(t, g):
    for d, k in ((0, .5), (.009, .6), (.019, 1)): put(music, noise(.12, 1300, 4800, .012 if k < 1 else .035), t + d, g * k, .05, .3)
def shaker(t, g): put(music, noise(.05, 7000, 14000, .012), t, g, .3, .05)

# two-bar figures in sixteenths: (step, chord note, loudness); the tune is the third voice, over four bars
FIGURE = [[(0, 0, 1), (3, 2, .8), (6, 3, .95), (8, 1, .6), (10, 2, .75), (11, 3, .55), (14, 1, .8)],
          [(0, 0, 1), (3, 3, .85), (5, 2, .55), (6, 1, .8), (9, 2, .7), (10, 3, .8), (12, 1, .75), (13, 2, .5), (14, 3, .7), (15, 1, .45)]]
TUNE = [[(0, "F#5", 1), (3, "E5", .8), (6, "D5", .9), (11, "A4", .7), (14, "D5", .8)], [(0, "B4", .9), (6, "D5", .8), (8, "F#5", 1), (11, "E5", .8)],
        [(0, "E5", 1), (3, "C#5", .8), (6, "A4", .8), (10, "B4", .7), (12, "C#5", .9), (14, "E5", .8)], [(2, "D5", .8), (6, "F#5", 1), (9, "A5", .7), (12, "F#5", .8)]]
SONG = {4: [(0, "A4", .3, "ah"), (3, "D5", .2, "eh"), (6, "F#5", .5, "ah")], 6: [(0, "F#5", .22, "ah"), (3, "E5", .2, "oh"), (6, "D5", .4, "oh"), (12, "A4", .22, "ah")], 8: [(0, "E5", .25, "ah"), (4, "C#5", .2, "eh"), (6, "E5", .6, "oh"), (14, "A5", .2, "ah")],
        20: [(8, "D5", .2, "eh"), (11, "F#5", .4, "ah")], 22: [(0, "A5", .3, "ah"), (4, "F#5", .2, "eh"), (6, "D5", .5, "oh")], 24: [(0, "E5", .25, "ah"), (3, "C#5", .2, "oh"), (6, "E5", .6, "ah")], 26: [(0, "D5", .5, "oh"), (8, "F#5", .3, "ah")],
        38: [(6, "B4", .2, "eh"), (8, "D5", .4, "ah")], 40: [(0, "E5", .25, "ah"), (3, "C#5", .2, "eh"), (6, "E5", .3, "ah"), (10, "A5", .5, "ah")]}

def bar(k, c, t):
    root, tones = CH[c]; S = .125; quiet = 32 <= t < 37  # the agent's chimes have the top to themselves
    put(music, pad(tones[:3], 2.1), t - .1, .05, 0, .5)
    for s, n, g in FIGURE[k % 2]: pick(tones[n], t + s*S, .5*g, -.35 if s % 2 else -.15, .22, .45)
    for s, n, g in TUNE[k % 4]:
        if t + s*S in HITS or quiet or 28 <= t < 31.5: continue
        if CH[c][0][0] in "GB" and n == "E5": n = "F#5"
        pick(n, t + s*S, .34*g, .4, .3, .75, .35)
    if quiet: [pick(tones[n], t + s*S, .2, .4, .16, .5) for s, n in ((3, 3), (6, 2), (11, 3), (14, 2))]
    for s, n, d, v in SONG.get(t, []): voice(n, t + s*S, d, .42, v, .12 if s % 4 else -.12)
    # sixteenths lean a hair late; what lands on the eighths is on the picture's grid
    late = lambda s: t + s*S + (.012 if s % 2 else 0)
    for s in ((0, 7, 10) if k % 2 else (0, 6, 10)): put(music, kick(), late(s), .62 if s == 0 else .5)
    for s in (4, 12): snap(late(s), .34)
    for s in range(16): shaker(late(s), (.10, .04, .07, .05)[s % 4])
    for s, f, p in (((3, 1180, .5), (6, 880, -.5), (11, 1180, .5), (14, 1320, -.3)) if k % 2 else ((3, 880, -.5), (7, 1180, .5), (10, 880, -.5), (13, 1320, .3), (15, 1180, .5))): block(f, late(s), .09 if quiet else .17, p)
    nxt = CH[BARS[k + 1]][0] if k + 1 < len(BARS) else "D2"
    sub(root, t, .55); sub(root, late(6), .3, .3); sub(root[:-1] + "3" if root[0] in "DG" else root, late(10), .28, .24); sub(root, t + 1.75, .22, .26, nxt)
    if t + 2 in (10, 22, 26, 32, 42):  # a scene ends here: the strings run up into the next
        for i in range(4): pick(CH["A"][1][i] if k + 1 == len(BARS) else tones[i], t + 1.5 + i*S, .3 + .08*i, .5 - .3*i, .15, .8)
        put(music, rise(.75), t + 1.25, .07, 0, .2)

def play():
    # 0: windows land one on another, each on a string that does not quite agree with the last
    for t, n, p in ((0, "D4", 0), (.5, "G#4", -.4), (1, "C5", .4), (1.5, "F4", -.3), (2, "B4", .1)):
        pick(n, t, .95, p, 0, .6, .35); pick(n[:-1] + str(int(n[-1]) - 1), t, .6, p, .3); put(fx, noise(.05, 500, 2500, .014), t, .3, p); block(700 + 90*t, t, .2, p)
    for i in range(8): shaker(2 + i*.25, .03 + .012*i)
    for i, s in enumerate((2.5, 2.75, 3, 3.125, 3.25, 3.375, 3.5, 3.625, 3.75, 3.875)): pick(("D4", "A4", "D4", "E4", "F#4", "G4", "A4", "B4", "C#5", "D5")[i], s, .3 + .05*i, .4 - .08*i, .16, .7)
    for i in range(4): put(music, kick(), 2 + i*.5, .1 + .08*i)
    put(fx, rise(1), 3, .1, 0, .2)
    for k, c in enumerate(BARS): bar(k, c, 4 + 2*k)
    for t, n in HITS.items():  # a string, doubled below, and a syllable where a tile moves
        pick(n, t, .5, .1, .35, .85, .35); pick(n[:-1] + str(int(n[-1]) - 1), t, .4, -.1, .3, .6)
        if 10 <= t < 21: voice(n[:-1] + str(min(5, int(n[-1]))), t, .16, .36, "ah" if t % 1 else "eh", .2)
    # 42: the name, a chord rolled upward, and the tiles of the icon
    for i, n in enumerate(("D3", "A3", "D4", "F#4", "A4", "D5", "F#5")): pick(n, 42 + i*.03, .6 - .03*i, -.4 + .13*i, 0, .7, .4, 3.8)
    for t, n, g in ((43, "A4", .3), (43.375, "D5", .26), (43.75, "F#5", .3), (44.5, "D5", .2)): pick(n, t, g, .3, 0, .6, .5)
    put(music, pad(["D3", "A3", "D4", "F#4"], 3.6), 42, .2, 0, .4); put(music, kick(), 42, .6); sub("D2", 42, 1.6, .36); snap(42, .3)
    voice("A4", 42, 1.1, .3, "ah", -.3); voice("D5", 42, 1.1, .3, "ah", .3); voice("F#5", 42.02, 1.2, .3, "ah")
    for dt, n, p in ((0, "A4", -.3), (.125, "D5", .3), (.25, "F#5", .2), (.5, "A5", 0)): put(music, bell(hz(n), 3, .8), 42 + dt, .14, p, .6)
