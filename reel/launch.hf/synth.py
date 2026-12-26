# The instruments, and the three buses they play into: music, fx and what goes to the room.
import numpy as np
from scipy.signal import butter, sosfilt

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
