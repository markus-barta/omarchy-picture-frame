#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The state's display fields with one photo and with many, sampled 40 times
# over eight seconds: the album's size, the show playing, a photo of the album
# on screen since a moment that has been, and next_at only when a next photo
# can come (null with one photo; with many, never past and at most the
# interval ahead). Own settings, a stand-in backlight and a stand-in battery
# that charges (a real one at 5 % or less would hold the show).
# usage: remote-fields-test.sh <app folder>     (folders: see frame-env.sh)
A=$(cd "${1:?usage: remote-fields-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/fields-$$; mkdir -p $R/one $R/config/picture-frame $R/backlight $R/battery $R/out
echo 1771 > $R/backlight/brightness; echo 2047 > $R/backlight/max_brightness
printf 'POWER_SUPPLY_STATUS=Charging\nPOWER_SUPPLY_CAPACITY=80\n' > $R/battery/uevent
ls "$P"/*.jpg | head -1 | xargs -I{} ln -s {} $R/one/
seconds=5
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=%s\nfill=false\nnight=off\n' $seconds > $R/config/picture-frame/frame.conf
for album in one many; do
    photos=$R/one want=1
    [ $album = many ] && photos=$P want=$(photo_count)
    mkdir -p $R/$album-remote
    app_hold $album $R/$album.log 25 app=$A out=$R/out size=1024x768 shots=0 steps=photo photos=$photos \
        battery=$R/battery backlight=$R/backlight names=A,B remote=$R/$album-remote state=$R/$album-state
    sleep 4
    python3 - $R/$album-remote/state.json $album $photos $want $seconds <<'PY'
import json, os, sys, time
path, album, folder, want, seconds = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
# the photos of the album, as the frame takes them from the folder
stems = {os.path.splitext(n)[0] for n in os.listdir(folder) if n.endswith((".jpg", ".jpeg", ".png", ".JPG", ".JPEG", ".PNG"))}
def number(value):
    return type(value) is int
def wrong(at, s):
    found = []
    place = s.get("position") or {}
    if place.get("of") != want:
        found.append("%r photos, not %d" % (place.get("of"), want))
    if not (number(place.get("index")) and 1 <= place["index"] <= want):
        found.append("place %r" % place.get("index"))
    if s.get("playing") is not True:
        found.append("playing %r" % s.get("playing"))
    photo = s.get("photo")
    if not isinstance(photo, dict) or photo.get("id") not in stems:
        found.append("photo %r, not one of the album's" % photo)
    # shown_at: whole seconds, at most a few minutes back, not ahead
    elif not (number(photo.get("shown_at")) and at - 300 <= photo["shown_at"] <= at + 1):
        found.append("shown_at %r" % photo.get("shown_at"))
    if "next_at" not in s:
        found.append("no next_at")
    elif album == "one":
        if s["next_at"] is not None:
            found.append("next_at %r with one photo" % s["next_at"])
    # next_at: whole seconds, and the state file is written once a second, so
    # one just reached may stand in it up to 1.5 s; never more than the
    # interval ahead (2 s for the rounding and the write)
    elif s["next_at"] is not None and not (number(s["next_at"]) and at - 1.5 <= s["next_at"] <= at + seconds + 2):
        found.append("next_at %r, %.1f s from now" % (s["next_at"], s["next_at"] - at if number(s["next_at"]) else 0))
    return found
end = time.monotonic() + 8
seen = []
while time.monotonic() < end:
    try:
        seen.append((time.time(), json.load(open(path))))
    except Exception:
        pass        # being written
    time.sleep(0.2)
bad = [(at, wrong(at, s)) for at, s in seen]
bad = [(at, found) for at, found in bad if found]
nexts = sum(1 for at, s in seen if s.get("next_at") is not None)
# with many photos next_at is empty only while a change is under way
ok = len(seen) >= 30 and not bad and (album == "one" or nexts >= len(seen) // 2)
last = seen[-1][1] if seen else {}
print("%s %s album: %d samples, %d with a fault | photos %s | playing %s | photo %s shown_at %s | next_at in %d samples | screen %s%s" % (
    "ok  " if ok else "FAIL", album, len(seen), len(bad), (last.get("position") or {}).get("of"), last.get("playing"),
    ((last.get("photo") or {}).get("id") or "")[:8], (last.get("photo") or {}).get("shown_at"), nexts, last.get("screen"),
    " | first fault: %s" % "; ".join(bad[0][1]) if bad else ""))
PY
    app_stop "the samples are taken"
    app_wait
done
echo "test folder: $R"
