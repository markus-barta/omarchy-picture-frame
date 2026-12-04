#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Leaving a photo out asks where: this device (chosen by itself after 5 s) or
# all devices. Photos left out before there was a choice count as left out on
# all devices. Own settings, state, stand-in backlight; the photos are only read.
# usage: hide-scope-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: hide-scope-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/hidescope-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
# two photos left out by an earlier version, with no scope kept
a=$(ls "$P" | grep -E '\.jpg$' | sed -n 3p); b=$(ls "$P" | grep -E '\.jpg$' | sed -n 4p)
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\nhidden="[\\"%s\\",\\"%s\\"]"\n' "$a" "$b" > $R/config/picture-frame/frame.conf
app_run run $R/run.log 60 app=$app out=$R/out size=1024x768 steps=photo,photo,call:hideCurrent,photo,photo,photo,photo,photo \
    photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
python3 - "$R/config/picture-frame/frame.conf" "$a" "$b" "$(photo_count)" "$R/run.log" <<'PY'
import json, re, sys
conf, a, b, total, log = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
t = open(conf).read()
def kept(key):
    found = re.search(r"^%s=(.*)$" % key, t, re.M)
    if not found:
        return None
    value = found.group(1)
    if value.startswith('"') and value.endswith('"'):
        value = value[1:-1].replace('\\"', '"')
    return json.loads(value)
hidden, scope = kept("hidden"), kept("hiddenScope")
new = [name for name in (hidden or []) if name not in (a, b)]
ok = hidden is not None and len(hidden) == 3 and len(new) == 1
print("%s H1: a photo left out joins the two left out before  | hidden %s" % ("ok  " if ok else "FAIL", len(hidden or [])))
ok = scope is not None and sorted(scope) == sorted([a, b])
print("%s H2: the two from before count as left out on all devices; the new one, with no choice made in 5 s, on this device only  | all devices %s" % ("ok  " if ok else "FAIL", len(scope or []) if scope is not None else None))
shows = [int(m.group(1)) for m in re.finditer(r"in the show: (\d+)", open(log).read())]
ok = bool(shows) and shows[-1] == total - 3
print("%s H3: the show has the album less the three  | %s of %s" % ("ok  " if ok else "FAIL", shows[-1] if shows else None, total))
PY
echo "pictures: $R/out"
