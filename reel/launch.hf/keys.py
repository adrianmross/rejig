# When each key goes down and comes up: python3 keys.py writes typing.js, so film.js shows each letter as sound.py plays its key.
# Fast, but a person: easy pairs roll into each other, words start with a breath, symbols and digits take a reach.
import json
import numpy as np

rng = np.random.default_rng(11)
LEFT = set("qwertasdfgzxcvb12345")
FINGER = {c: i for i, g in enumerate(("1qaz", "2wsx", "3edc", "4rfv5tgb", "6yhn7ujm", "8ik,", "9ol.", "0p;/-='[]")) for c in g}
SHIFTED = {"(": "9", ")": "0", ":": ";", "{": "[", "}": "]", '"': "'", "+": "=", "_": "-"}
CODE = {" ": "Space", "-": "Minus", "=": "Equal", ",": "Comma", ".": "Period", ";": "Semicolon", "\n": "Enter", "/": "Slash"}
code = lambda k: CODE.get(k) or ("Digit" + k if k.isdigit() else "Key" + k.upper())

def type_out(text, start, end):
    gaps, prev = [], None
    for c in text:
        k = SHIFTED.get(c, c.lower())
        g = 1.0
        if prev is not None:
            if k == prev: g = 1.15
            elif " " in (k, prev): g = .85 if k == " " else 1.25
            elif FINGER.get(k) == FINGER.get(prev): g = 1.35
            elif (k in LEFT) != (prev in LEFT): g = .78
            if k in "-=,.;90" or k.isdigit(): g *= 1.3
            if c in SHIFTED or c.isupper(): g *= 1.25
            if k == "\n": g = 2.2
            if prev == "\n": g = 2.4
            g *= np.exp(rng.normal(0, .2))
        gaps.append(0 if prev is None else g)
        prev = k
    at = np.cumsum(gaps); at = start + at / at[-1] * (end - start)
    keys = []
    for i, (c, t) in enumerate(zip(text, at)):
        up = t + float(np.clip(rng.normal(.085, .014), .055, .12))  # often still down as the next one lands
        again = next((u for d, u in zip(text[i + 1:], at[i + 1:]) if SHIFTED.get(d, d.lower()) == SHIFTED.get(c, c.lower())), 99)
        keys.append([code(SHIFTED.get(c, c.lower())), round(float(t), 3), round(min(up, again - .03), 3)])
    # shift is held from just before the letter until just after it
    shifts = [["ShiftLeft", round(t - .055, 3), round(t + .05, 3)] for c, (_, t, _u) in zip(text, keys) if c in SHIFTED or c.isupper()]
    return {"text": text, "at": [k[1] for k in keys], "keys": sorted(keys + shifts, key=lambda k: k[1])}

film = {
    "hold": type_out("rejig hold --window-id 4127 --agent-screen\n", 27.7, 31.45),
    "code": type_out("let wide = Layout(gap: 8)\nwide.tiles(3, in: screen)", 32.9, 36.45),
    "list": type_out("rejig list-windows\n", 36.95, 38.3),
}
open("typing.js", "w").write("const TYPING = " + json.dumps(film) + ";\n")
for n, f in film.items():
    d = np.diff(f["at"]); print(n, len(d) + 1, "keys, gaps ms", *(round(1000 * v) for v in (d.min(), np.median(d), d.max())))
