#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Find where the faces are in the frame's photos.

The slideshow uses this to keep faces in view: its slow zoom moves about the
faces, and a photo cropped to fill the screen is cropped around them.

Optional. It needs OpenCV (the cv2 module) and the YuNet face model next to
this script; without them it says so and ends, and the frame works as before.

Writes ~/.local/state/picture-frame/focus.json: for every photo its file name
and either [] (no face found) or twenty numbers, all as fractions of the
photo's width and height: x, y, the point to ride to (the middle of the box
around all eyes); left, top, right, bottom of the box around all faces;
left, top, right, bottom of the box around all eyes, noses and mouths with
some room, the part that must stay in view; and then the same ten for the
surest face alone (its eyes, its box, its eyes, nose and mouth). Where not all
faces fit on the screen, the slideshow keeps the surest one in view. A photo
that has such an entry is not looked at again; one with the six or ten
numbers of an earlier version is, and so is every photo when the file's
"~format" is not this version's (a key no photo is named).

The surest face is the one seen in the most of the four quarter turns (a
real face is usually found in several; a pattern that looks like a face, a
toy, a hand, a blanket, mostly in one), then the one with the best score.
"""
import argparse
import json
import os
import sys
import time

LONG_SIDE = 800         # faces are looked for on a copy scaled to this
MIN_SCORE = 0.75
FORMAT = 2              # kept in the file as "~format": a file of another format is looked at anew
SEEN_SCORE = 0.5        # a weaker find still counts as having seen a face there, in that turn
MIN_SHARE = 0.15        # a face under this share of the largest one's area is a passer-by
CORE_ROOM = 0.3         # room around eyes, nose and mouth, as a share of their box's longer side


def state_home():
    return os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")


def config_home():
    return os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")


def photos_dir():
    try:
        with open(os.path.join(config_home(), "picture-frame", "config.json")) as handle:
            return os.path.expanduser(json.load(handle).get("photos_dir", "~/Pictures/frame"))
    except (OSError, ValueError):
        return os.path.expanduser("~/Pictures/frame")


def turned_back(face, turns, width, height):
    """A face found on a copy turned `turns` quarter turns counter-clockwise, as
    (box, eyes, score, core) in the upright copy of `width` x `height`; core
    is the box around eyes, nose and mouth with some room."""
    def point(x, y):
        if turns == 1:
            return width - 1 - y, x
        if turns == 2:
            return width - 1 - x, height - 1 - y
        if turns == 3:
            return y, height - 1 - x
        return x, y

    corners = [point(face[0], face[1]), point(face[0] + face[2], face[1] + face[3])]
    left, right = sorted(corner[0] for corner in corners)
    top, bottom = sorted(corner[1] for corner in corners)
    eyes = [point(face[4], face[5]), point(face[6], face[7])]
    # Both eyes, the tip of the nose and the corners of the mouth.
    marks = [point(face[i], face[i + 1]) for i in range(4, 14, 2)]
    marks_x, marks_y = [x for x, _ in marks], [y for _, y in marks]
    room = CORE_ROOM * max(max(marks_x) - min(marks_x), max(marks_y) - min(marks_y))
    core = (max(left, min(marks_x) - room), max(top, min(marks_y) - room),
            min(right, max(marks_x) + room), min(bottom, max(marks_y) + room))
    return (left, top, right, bottom), eyes, float(face[14]), core


def overlap(a, b):
    """How much two boxes cover each other, 0 to 1."""
    width = min(a[2], b[2]) - max(a[0], b[0])
    height = min(a[3], b[3]) - max(a[1], b[1])
    if width <= 0 or height <= 0:
        return 0.0
    shared = width * height
    return shared / ((a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - shared)


def look(cv2, detector, path):
    """[] or the twenty numbers for one photo; None if it cannot be read."""
    image = cv2.imread(path, cv2.IMREAD_COLOR)
    if image is None:
        return None
    height, width = image.shape[:2]
    scale = LONG_SIDE / max(width, height)
    if scale < 1:
        image = cv2.resize(image, (round(width * scale), round(height * scale)), interpolation=cv2.INTER_AREA)
        height, width = image.shape[:2]

    # The detector only knows upright faces, and babies get photographed lying
    # down: look at the photo in all four quarter turns.
    rotations = (None, cv2.ROTATE_90_COUNTERCLOCKWISE, cv2.ROTATE_180, cv2.ROTATE_90_CLOCKWISE)
    faces, seen = [], []
    for turns, rotation in enumerate(rotations):
        turned = image if rotation is None else cv2.rotate(image, rotation)
        detector.setInputSize((turned.shape[1], turned.shape[0]))
        _, found = detector.detect(turned)
        for face in (found if found is not None else []):
            if face[14] >= SEEN_SCORE:
                seen.append((turns, turned_back(face, turns, width, height)[0]))
            if face[14] >= MIN_SCORE:
                faces.append(turned_back(face, turns, width, height))
    return summary(faces, seen, width, height)


def summary(faces, seen, width, height):
    """The twenty numbers (or []) for the faces found, each (box, eyes, score,
    core) in pixels of a `width` x `height` copy; `seen`: every find of at
    least SEEN_SCORE as (turn, box)."""
    faces.sort(key=lambda face: -face[2])
    kept = []
    for face in faces:
        if all(overlap(face[0], other[0]) < 0.3 for other in kept):
            kept.append(face)
    if not kept:
        return []

    def area(face):
        return (face[0][2] - face[0][0]) * (face[0][3] - face[0][1])

    def turns_seen(face):
        return len({turns for turns, box in seen if overlap(face[0], box) >= 0.3})

    # The surest face is chosen before the small ones are put aside, and stays:
    # a pattern taken for a large face must not crowd out the real one.
    surest = max(kept, key=lambda face: (turns_seen(face), face[2]))
    largest = max(area(face) for face in kept)
    kept = [face for face in kept if face is surest or area(face) >= MIN_SHARE * largest]

    def share(value, whole):
        return round(min(1.0, max(0.0, float(value) / whole)), 4)

    def numbers(group):
        eyes_x = [x for _, eyes, _, _ in group for x, _ in eyes]
        eyes_y = [y for _, eyes, _, _ in group for _, y in eyes]
        return [share((min(eyes_x) + max(eyes_x)) / 2, width), share((min(eyes_y) + max(eyes_y)) / 2, height),
                share(min(face[0][0] for face in group), width), share(min(face[0][1] for face in group), height),
                share(max(face[0][2] for face in group), width), share(max(face[0][3] for face in group), height),
                share(min(face[3][0] for face in group), width), share(min(face[3][1] for face in group), height),
                share(max(face[3][2] for face in group), width), share(max(face[3][3] for face in group), height)]

    return numbers(kept) + numbers([surest])


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--photos", default=None, help="folder of photos (default: the frame's)")
    parser.add_argument("--out", default=os.path.join(state_home(), "picture-frame", "focus.json"))
    parser.add_argument("--model", default=os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                        "models", "face_detection_yunet_2023mar.onnx"))
    args = parser.parse_args()
    folder = args.photos or photos_dir()

    try:
        import cv2
    except ImportError:
        print("no OpenCV (cv2) here: faces are not looked for", flush=True)
        return 0
    if not hasattr(cv2, "FaceDetectorYN") or not os.path.exists(args.model):
        print("no face detector or model here: faces are not looked for", flush=True)
        return 0

    try:
        with open(args.out) as handle:
            known = json.load(handle)
    except (OSError, ValueError):
        known = {}
    names = sorted(name for name in os.listdir(folder) if name.lower().endswith((".jpg", ".jpeg", ".png")))
    # An entry of another length is from an earlier version: that photo is looked at again.
    # Entries of another format (an earlier version's way of choosing) are looked at again.
    same = isinstance(known, dict) and known.get("~format") == FORMAT
    focus = {name: known[name] for name in names if same and name in known and len(known[name]) in (0, 20)}
    todo = [name for name in names if name not in focus]
    if not todo and len(focus) + 1 == len(known):
        print("faces: nothing new among %d photos" % len(names), flush=True)
        return 0

    # Finds from SEEN_SCORE up: the weaker ones only count the turns a face was
    # seen in. Those of MIN_SCORE come out the same as with that as the floor,
    # as only a find of a better score can put one aside.
    detector = cv2.FaceDetectorYN.create(args.model, "", (LONG_SIDE, LONG_SIDE), SEEN_SCORE, 0.3, 50)
    started, with_faces = time.monotonic(), 0
    for count, name in enumerate(todo, 1):
        try:
            result = look(cv2, detector, os.path.join(folder, name))
        except cv2.error:
            result = None
        if result is not None:
            focus[name] = result
            with_faces += bool(result)
        if count % 25 == 0:
            print("faces: %d of %d looked at" % (count, len(todo)), flush=True)

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out + ".new", "w") as handle:
        json.dump(dict(focus, **{"~format": FORMAT}), handle, separators=(",", ":"))
    os.replace(args.out + ".new", args.out)
    print("faces: %d new photos looked at in %.0f s, %d with faces; %d photos known"
          % (len(todo), time.monotonic() - started, with_faces, len(focus)), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
