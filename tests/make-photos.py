#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Write stand-in photos for the tests into a folder: plain colours and soft
gradients, nothing that looks like a person. They are named like the album's
photos (an upper-case GUID) and dated as the frame dates them, by the file's
time: over several years, with some days that have more than one photo.
The same photos and dates every time (a fixed seed).

  make-photos.py <folder> [count]       count: 60 if not given
"""
import datetime
import os
import random
import sys
import uuid

from PIL import Image

SIZES = [(1600, 1200), (1200, 1600), (1024, 768), (768, 1024), (1500, 1000), (1000, 1500)]


def picture(rng, size):
    """One colour, or four colours at the corners blended across."""
    def colour():
        return tuple(rng.randrange(256) for _ in range(3))
    if rng.random() < 0.25:
        return Image.new("RGB", size, colour())
    corners = Image.new("RGB", (2, 2))
    for xy in ((0, 0), (1, 0), (0, 1), (1, 1)):
        corners.putpixel(xy, colour())
    return corners.resize(size, Image.BILINEAR)


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    folder = sys.argv[1]
    count = int(sys.argv[2]) if len(sys.argv) == 3 else 60
    os.makedirs(folder, exist_ok=True)
    rng = random.Random(261203)
    first = datetime.date(2019, 1, 1).toordinal()
    last = datetime.date(2026, 11, 30).toordinal()
    days = []
    for _ in range(count):
        # about one photo in four on a day that already has one
        if days and rng.random() < 0.25:
            day = rng.choice(days)
        else:
            day = datetime.date.fromordinal(rng.randint(first, last))
        days.append(day)
        at = datetime.datetime(day.year, day.month, day.day, rng.randint(8, 19), rng.randrange(60), rng.randrange(60))
        when = at.timestamp()           # local time, as the frame reads it
        name = str(uuid.UUID(int=rng.getrandbits(128), version=4)).upper() + ".jpg"
        path = os.path.join(folder, name)
        picture(rng, rng.choice(SIZES)).save(path, "JPEG", quality=85)
        os.utime(path, (when, when))
    shared = sum(1 for day in set(days) if days.count(day) > 1)
    print("%d photos in %s, taken %s to %s, %d days with more than one" % (
        count, folder, min(days), max(days), shared))


if __name__ == "__main__":
    main()
