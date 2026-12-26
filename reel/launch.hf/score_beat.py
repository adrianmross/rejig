# The first score: marimba over a straight beat, in A.
from synth import *

# one unbroken run of two-second bars from 4.0 to 42.0. The chords share notes, so a change is a step and not a jump
CH = {"A": ("A2", ["A3", "C#4", "E4"]), "F": ("F#2", ["A3", "C#4", "F#4"]), "D": ("D2", ["A3", "D4", "F#4"]), "E": ("E2", ["G#3", "B3", "E4"])}
BARS = "AFE" "AFDEA" "FDE" "FDE" "AEFDE"  # the name | the keyboard | desktops | the agent's screen | both at work, and home
WAVE = (0, 2, 1, 2, 0, 2, 1, 3, 0, 2, 1, 2, 3, 2, 1, 2)  # the marimba's line runs over two bars, so it comes round half as often
# what moves on screen, and the note that moves with it: up for up, higher as a tile grows
HITS = {4: "A5", 4.25: "C#6", 4.5: "E6", 10.5: "E5", 11.25: "C#5", 12: "F#5", 13: "A5", 13.5: "C#6", 15: "F#5", 15.5: "A5", 17.5: "B5", 18.25: "A5", 19: "E5", 20: "F#5",
        22: "D5", 24: "E5", 24.25: "G#5", 24.5: "B5", 26: "F#5", 27: "C#6", 31.5: "B5", 32: "E5", 38.5: "D6", 40.5: "E5", 41.25: "G#5"}
FILLS = (10, 22, 26, 32, 42)  # a scene ends here: the last beat leans into the next
def chord(c, t, secs, gain=.13): put(music, pad(CH[c][1], secs + .1), max(0, t - .1), gain, 0, .35)
def bar(k, c, t):
    root, tri = CH[c]
    drums = 1 if t < 26 else .92
    chord(c, t, 2)
    up = {0: 1, 1: 1, 2: 1, 3: 2}  # the fourth note is the lowest one, an octave up
    for i in range(8):
        at, n = t + i*.25, WAVE[(k % 2)*8 + i]
        if at not in HITS: put(music, pluck(hz(tri[n % 3])*2*up[n]), at, .13*(1.15 if i % 4 == 0 else .85), .45 if i % 2 else -.45, .3)
        if i in (0, 3, 4, 6): put(music, bass(hz(root), .24), at, .26)
        if i % 2 == 0: put(music, kick(), at, .5*drums)
        else: put(music, noise(.06, 6000, 13000, .018), at, .16*drums, .2)
        if i % 8 in (2, 6): put(music, noise(.16, 1200, 5200, .05), at, .2*drums, -.1, .25)
    if k + 1 < len(BARS): put(music, bass(hz(CH[BARS[k + 1]][0])*(1.5 if BARS[k + 1] == c else 1), .2), t + 1.75, .16)  # the bass is already on its way
    if t + 2 in FILLS:
        for i in range(4): put(music, noise(.05, 6000, 13000, .014), t + 1.5 + i*.125, .06 + .03*i, .2 - .1*i)
        put(music, rise(.75), t + 1.25, .07, 0, .2)

def play():
    # 0: windows land one on another, a little sour; the beat comes in under them, then one key puts it right
    put(music, pad(["A2", "E3"], 3.9), 0, .1, 0, .4)
    for t, n, p in ((0, "A4", 0), (.5, "G#4", -.4), (1, "D5", .4), (1.5, "D#5", -.3), (2, "G4", .1)):
        put(fx, pluck(hz(n), d=.16), t, .3, p, .3); put(fx, noise(.05, 500, 2500, .014), t, .3, p)
    for i in range(8): put(music, noise(.06, 6000, 13000, .018), 2 + i*.25, .02 + .014*i, .2)
    for i in range(4): put(music, kick(), 2 + i*.5, .1 + .08*i)
    put(fx, rise(1), 3, .13, 0, .2)
    for k, c in enumerate(BARS): bar(k, c, 4 + 2*k)
    for t, n in HITS.items():
        put(music, pluck(hz(n), d=.26), t, .17, 0, .35); put(music, pluck(hz(n)/2, d=.2), t, .08, 0, .2)
    # 42: the name, where each tile of the icon is a note
    chord("A", 42, 3.4, .17); put(music, kick(), 42, .55); put(music, bass(hz("A2")/2, 1.0), 42, .3)
    for dt, n, p in ((0, "A4", -.3), (.125, "C#5", .3), (.25, "E5", .2), (.5, "A5", 0)): put(music, bell(hz(n), 3, .8), 42 + dt, .17, p, .6)
