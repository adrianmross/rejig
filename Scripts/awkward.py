#!/usr/bin/env python3
"""Typical situations, with windows that misbehave the way real apps do: `make awkward`.

Each window is a small app of its own (Sources/awkward) with one bad habit switched
on. They open on the agent screen, the display with no monitor, and never take the
keyboard. Every situation ends with the same questions: do tiled windows overlap,
is the mark where the window really is, does Rejig still answer.

"ok" and "FAIL" lines are checks; "saw" lines are what happened, for a person to judge.
"""
import json
import signal
import subprocess
import sys
import time

AWKWARD = ".build/debug/awkward"
fails = 0
procs = []


def rejig(*args, timeout=5):
    try:
        p = subprocess.run(["rejig", *map(str, args)], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return False, "no answer in %ss" % timeout
    return p.returncode == 0, (p.stdout or p.stderr).strip()


def windows():
    ok, out = rejig("list-windows")
    return {w["id"]: w for w in json.loads(out) if w["id"]} if ok else {}


def look(n):
    """(state, x, y, w, h) of window number n, or None."""
    w = windows().get(n)
    if not w or not w["frame"]:
        return None
    return (w["state"], *[round(w["frame"][k]) for k in "xywh"])


def even(label, a, b):
    """A window that is only slow has refused nothing: the two share the workspace equally."""
    fa, fb = look(a), look(b)
    check(label + ": the two are the same size", bool(fa and fb) and abs(fa[3] - fb[3]) <= 20, "%s and %s" % (fa, fb))


def mark(n):
    ok, out = rejig("marks")
    for m in json.loads(out) if ok else []:
        if m.get("id") == n:
            return tuple(round(m[k]) for k in "xywh")
    return None


def opened(*flags, at=0, w=500, h=400):
    """Starts a window on the agent screen; each a step further in, so no two share a frame."""
    p = subprocess.Popen(
        [AWKWARD, "--frame", "%d,%d,%d,%d" % (ax + 60 + at * 50, ay + 60 + at * 50, w, h), *map(str, flags)],
        stdout=subprocess.PIPE, text=True)
    procs.append(p)
    n = int(p.stdout.readline())
    time.sleep(1)
    return p, n


def tile(n, wait=1.2):
    """Into the layout. The command is a toggle, so only a floating window is sent it."""
    f = look(n)
    if f and f[0] == "tiled":
        return True
    ok, out = rejig("layout", "floating", "tiling", "--window-id", n)
    time.sleep(wait)
    return ok


def clear():
    for p in procs:
        p.kill()
        p.wait()
    procs.clear()
    time.sleep(1.2)


def check(what, ok, detail=""):
    global fails
    print(("ok    " if ok else "FAIL  ") + what + (": %s" % detail if detail and not ok else ""))
    fails += not ok


def saw(what, *ns):
    print("saw   %s: %s" % (what, " | ".join(str(look(n)) for n in ns)))


def near(a, b, by=4):
    return a is not None and b is not None and all(abs(x - y) <= by for x, y in zip(a, b))


def overlapping(*ns):
    """Pairs of tiled windows that share more than a sliver of screen."""
    tiled = [(n, f[1:]) for n in ns for f in [look(n)] if f and f[0] == "tiled"]
    out = []
    for i, (a, (x1, y1, w1, h1)) in enumerate(tiled):
        for b, (x2, y2, w2, h2) in tiled[i + 1:]:
            if min(x1 + w1, x2 + w2) - max(x1, x2) > 4 and min(y1 + h1, y2 + h2) - max(y1, y2) > 4:
                out.append((a, b))
    return out


def sound(what, *ns):
    """The questions asked after every situation."""
    pairs, waited = overlapping(*ns), 0
    while pairs and waited < 3:  # room may still be being made for one that won't shrink: given 1.2 s more
        waited += 1
        time.sleep(0.4)
        pairs = overlapping(*ns)
    if waited:
        print("saw   %s: overlapped at first, looked again %d times" % (what, waited))
    check("%s: tiled windows don't overlap" % what, not pairs, str([(look(a), look(b)) for a, b in pairs]))
    for n in ns:
        f = look(n)
        if f and f[0] == "tiled":
            m = mark(n)
            for _ in range(6):  # still gliding: told where it is bound, marked where it has got to
                if near(m, f[1:]):
                    break
                time.sleep(0.4)
                f, m = look(n) or f, mark(n)
            check("%s: the mark is on window %d" % (what, n), near(m, f[1:]), "mark %s, window %s, all marks %s" % (m, f[1:], rejig("marks")[1].replace("\n", "")))
    check("%s: rejig still answers" % what, rejig("list-workspaces", timeout=2)[0])


ok, out = rejig("agent-screen", timeout=20)  # making a display takes a few seconds the first time
if not ok:
    sys.exit("rejig is not running: %s" % out)
screen = json.loads(out)
ax, ay, full = int(screen["x"]), int(screen["y"]), int(screen["w"])
rejig("agent-screen", "tile")
time.sleep(1)

try:
    # two ordinary windows: the script itself is sound
    _, a = opened(at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    saw("two ordinary windows", a, b)
    fa, fb = look(a), look(b)
    check("ordinary: both tiled at about half", bool(fa and fb) and fa[0] == fb[0] == "tiled" and abs(fa[3] - fb[3]) < 6, str((fa, fb)))
    sound("ordinary", a, b)
    clear()

    # a window that won't shrink to half (an App Store page)
    _, a = opened("--min", "1300,300", at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    saw("minimum size 1300, tiled beside another", a, b)
    fa = look(a)
    check("minimum size: the window really refuses to shrink", bool(fa) and fa[3] >= 1300, str(fa))
    sound("minimum size", a, b)
    for step in ["right", "left", "right"]:
        rejig("move", step, "--window-id", a)
        time.sleep(1.2)
        saw("minimum size, moved %s" % step, a, b)
        sound("minimum size, moved %s" % step, a, b)
    clear()

    # a window that arrives a moment after it is sent (an app that animates)
    _, a = opened("--late", "0.6", at=0)  # long enough to be caught in the act by a script
    _, b = opened(at=1)
    tile(a, wait=2), tile(b, wait=2)
    saw("late by 0.6s, tiled beside another", a, b)
    sound("late", a, b)
    even("late", a, b)
    before = look(a)
    rejig("move", "right", "--window-id", a)
    time.sleep(0.45)  # the glide is over and the window, sent back by its app, has yet to follow
    during, marked = look(a), mark(a)
    check("late: the window really is late", bool(before and during) and during[1:] == before[1:], "%s then %s" % (before, during))
    check("late: mid-move the mark is where the window is", near(marked, during and during[1:]), "mark %s, window %s" % (marked, during))
    time.sleep(1.5)
    saw("late, after the move", a, b)
    sound("late, after the move", a, b)
    even("late, after the move", a, b)
    clear()

    # slower than Rejig waits before deciding a window refused its tile
    _, a = opened("--late", "0.8", at=0)
    _, b = opened(at=1)
    tile(a, wait=2.5), tile(b, wait=2.5)
    saw("late by 0.8s, tiled beside another", a, b)
    fa = look(a)
    check("very late: a slow window still ends up tiled", bool(fa) and fa[0] == "tiled", str(fa))
    sound("very late", a, b)
    even("very late", a, b)
    clear()

    # a window that goes without its app saying so (Safari)
    pa, a = opened(at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    pa.send_signal(signal.SIGUSR1)
    time.sleep(2.5)
    saw("the neighbour vanished without notice", b)
    fb = look(b)
    check("vanished: the neighbour fills the space", bool(fb) and fb[3] > full - 30, str(fb))
    sound("vanished", b)
    clear()

    # an app that dies outright
    pa, a = opened(at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    pa.kill()
    time.sleep(2.5)
    fb = look(b)
    check("killed: the neighbour fills the space", bool(fb) and fb[3] > full - 30, str(fb))
    sound("killed", b)
    clear()

    # a window that can't be resized at all (System Settings)
    _, a = opened("--fixed", at=0, w=700, h=500)
    _, b = opened(at=1)
    tile(a), tile(b)
    saw("fixed size 700x500, tiled beside another", a, b)
    sound("fixed size", a, b)
    clear()

    # a window that resizes itself just after it is tiled
    _, b = opened(at=1)
    tile(b)
    p = subprocess.Popen([AWKWARD, "--frame", "%d,%d,500,400" % (ax + 60, ay + 60), "--grow"], stdout=subprocess.PIPE, text=True)
    procs.append(p)
    a = int(p.stdout.readline())
    time.sleep(0.15)
    tile(a, wait=2.5)
    saw("grew by itself just after being tiled", a, b)
    sound("grew by itself", a, b)
    clear()

    # an app that stops answering for three seconds while its neighbour is moved
    pa, a = opened(at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    pa.send_signal(signal.SIGUSR2)
    time.sleep(0.2)
    t = time.time()
    answered, out = rejig("move", "left", "--window-id", b, timeout=4)
    check("frozen neighbour: a move elsewhere is answered in under a second", answered and time.time() - t < 1, "%.1fs %s" % (time.time() - t, out))
    time.sleep(4.5)
    saw("after the neighbour woke", a, b)
    sound("frozen neighbour", a, b)
    clear()

    # three across, the stubborn one in the middle; then an ordinary one closes
    _, a = opened(at=0)
    _, b = opened("--min", "1000,300", at=1)
    pc, c = opened(at=2)
    tile(a), tile(b), tile(c)
    saw("three across, minimum 1000 in the middle", a, b, c)
    sound("three across", a, b, c)
    pc.kill()
    time.sleep(2.5)
    saw("three across, after one closed", a, b)
    sound("three across, one closed", a, b)
    clear()

    # two that can't both fit: together they want more than the screen is wide
    _, a = opened("--min", "1100,300", at=0)
    _, b = opened("--min", "1100,300", at=1)
    tile(a), tile(b)
    saw("two minimums of 1100 on a 1920 screen", a, b)  # they must overlap: only that Rejig copes is checked
    check("two that can't both fit: rejig still answers", rejig("list-workspaces", timeout=2)[0])
    clear()

    # stacked, with one that won't shrink to half the height
    _, a = opened("--min", "300,800", at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    rejig("layout", "tiles", "vertical", "--window-id", a)
    time.sleep(1.5)
    saw("stacked, minimum height 800", a, b)
    sound("stacked", a, b)
    clear()

    # stubborn and late at once
    _, a = opened("--min", "1300,300", "--late", "0.25", at=0)
    _, b = opened(at=1)
    tile(a, wait=2), tile(b, wait=2)
    saw("minimum 1300 and late by 0.25s", a, b)
    sound("stubborn and late", a, b)
    clear()

    # the neighbour grows until the stubborn one would have to go below its minimum
    _, a = opened("--min", "800,300", at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    for _ in range(3):
        rejig("resize", "smart", "+150", "--window-id", b)
        time.sleep(0.8)
    saw("neighbour grown by 450 against a minimum of 800", a, b)
    sound("squeezed by a neighbour", a, b)
    clear()

    # the accordion, with one that won't shrink
    _, a = opened("--min", "1300,300", at=0)
    _, b = opened(at=1)
    _, c = opened(at=2)
    tile(a), tile(b), tile(c)
    rejig("layout", "accordion", "horizontal", "--window-id", b)
    time.sleep(1.5)
    saw("accordion with a minimum of 1300", a, b, c)
    check("accordion: rejig still answers", rejig("list-workspaces", timeout=2)[0])
    clear()

    # moved back and forth faster than a late window can follow
    _, a = opened("--late", "0.25", at=0)
    _, b = opened(at=1)
    tile(a), tile(b)
    for step in ["right", "left", "right", "left", "right"]:
        rejig("move", step, "--window-id", a)
    time.sleep(2.5)
    saw("five quick moves of a late window", a, b)
    fa, fb = look(a), look(b)
    check("quick moves: both still tiled", bool(fa and fb) and fa[0] == fb[0] == "tiled", str((fa, fb)))
    sound("quick moves", a, b)
finally:
    clear()
    if screen.get("new"):
        rejig("agent-screen", "off")

print("%d failed" % fails)
sys.exit(1 if fails else 0)
