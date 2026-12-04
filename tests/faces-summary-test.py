#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""What the face finder writes for a photo, from the faces the detector gave:
the surest face (seen in the most quarter turns, then the best score) comes
after the box around all of them. Needs no OpenCV.

usage: faces-summary-test.py <frame-faces.py>"""
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("faces", sys.argv[1])
faces = importlib.util.module_from_spec(spec)
spec.loader.exec_module(faces)
failed = []


def check(name, got, want):
    ok = got == want
    print("%s %s%s" % ("ok  " if ok else "FAIL", name, "" if ok else "  | got %r, want %r" % (got, want)))
    if not ok:
        failed.append(name)


def face(left, top, right, bottom, score):
    """A find as turned_back gives it: (box, eyes, score, core), in pixels."""
    middle = (top + bottom) / 2
    eyes = [(left + (right - left) * 0.35, middle), (left + (right - left) * 0.65, middle)]
    return (left, top, right, bottom), eyes, score, (left + 10, top + 10, right - 10, bottom - 10)


W, H = 600, 800     # a tall photo
# A child's face high up, seen upright and in all three turns; something low
# down (legs and a toy) taken for a larger face in one turn only.
child = face(230, 190, 350, 330, 0.93)
toy = face(150, 560, 500, 800, 0.82)
seen = [(turn, child[0]) for turn in range(4)] + [(3, toy[0])]
got = faces.summary([child, toy], seen, W, H)
check("F1: twenty numbers", len(got), 20)
check("F2: the box around all faces holds both", got[2:6], [0.25, 0.2375, 0.8333, 1.0])
check("F3: the surest face is the one seen in four turns, though the other is larger", got[12:16],
      [round(230 / W, 4), round(190 / H, 4), round(350 / W, 4), round(330 / H, 4)])
check("F4: its eyes are where the ride goes for it", got[10:12], [round(((230 + 120 * 0.35) + (230 + 120 * 0.65)) / 2 / W, 4), 0.325])

# A baby lying down: its face found in one turn only, and nothing else: it is the surest.
lying = face(100, 300, 260, 420, 0.86)
got = faces.summary([lying], [(1, lying[0])], W, H)
check("F5: a single face seen in one turn is still the surest", got[12:16], got[2:6])

# Two real faces, both seen in all turns: the better score is the surest.
mother = face(80, 100, 200, 240, 0.95)
father = face(400, 120, 520, 260, 0.91)
got = faces.summary([father, mother], [(t, mother[0]) for t in range(4)] + [(t, father[0]) for t in range(4)], W, H)
check("F6: of two seen as often, the better score", got[12], round(80 / W, 4))

# Weaker sightings count for the turns: the toy seen in two more turns with
# low scores outranks a face seen once.
got = faces.summary([child, toy], [(0, child[0]), (3, toy[0]), (1, toy[0]), (2, toy[0])], W, H)
check("F7: the turns it was seen in decide before the score", got[13], round(560 / H, 4))

check("F8: no faces: nothing", faces.summary([], [], W, H), [])

# A small face seen in all four turns beside a false face more than 1 / MIN_SHARE
# times its size, seen once: the small one is the surest and is not put aside.
small = face(280, 100, 320, 140, 0.9)          # 40 x 40
big = face(50, 400, 550, 790, 0.8)             # 500 x 390, far over 1 / 0.15 times
got = faces.summary([small, big], [(t, small[0]) for t in range(4)] + [(2, big[0])], W, H)
check("F9: a small face seen in every turn beside a much larger false one is the surest, not put aside",
      (got[12:16], got[2], got[3]), ([round(280 / W, 4), round(100 / H, 4), round(320 / W, 4), round(140 / H, 4)], round(50 / W, 4), round(100 / H, 4)))
print()
print("FAILED: %s" % ", ".join(failed) if failed else "all checks passed")
sys.exit(1 if failed else 0)
