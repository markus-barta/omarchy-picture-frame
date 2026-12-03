#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The state's display fields with one photo and with many (next_at only when a next photo can come).
# Own settings, a stand-in backlight and a stand-in battery that charges (a
# real one at 5 % or less would hold the show).
# usage: remote-fields-test.sh <app folder>     (folders: see frame-env.sh)
A=$(cd "${1:?usage: remote-fields-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/fields-$$; mkdir -p $R/one $R/config/picture-frame $R/backlight $R/battery $R/out
echo 1771 > $R/backlight/brightness; echo 2047 > $R/backlight/max_brightness
printf 'POWER_SUPPLY_STATUS=Charging\nPOWER_SUPPLY_CAPACITY=80\n' > $R/battery/uevent
ls "$P"/*.jpg | head -1 | xargs -I{} ln -s {} $R/one/
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=5\nfill=false\nnight=off\n' > $R/config/picture-frame/frame.conf
for album in one many; do
    photos=$R/one; [ $album = many ] && photos=$P
    mkdir -p $R/$album-remote
    ( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
        qml6 harness.qml -- app=$A out=$R/out size=1024x768 shots=0 limit=12 steps=$(printf 'photo,%.0s' $(seq 1 12))photo photos=$photos \
        battery=$R/battery backlight=$R/backlight names=A,B remote=$R/$album-remote state=$R/$album-state > $R/$album.log 2>&1 ) &
    sleep 4
    # Sampled for eight seconds: with many photos next_at is there between
    # changes (never in the past), and empty only while a change is under way;
    # with one photo it is never there.
    python3 - $R/$album-remote/state.json $album <<'PY'
import json, sys, time
end = time.time() + 8
seen = []
while time.time() < end:
    try:
        s = json.load(open(sys.argv[1]))
        seen.append((time.time(), s.get("next_at"), s["position"]["of"], s["playing"], (s["photo"] or {}).get("shown_at"), s.get("screen")))
    except Exception:
        pass
    time.sleep(0.2)
ints = [n for _, n, *rest in seen if isinstance(n, int)]
if sys.argv[2] == "one":
    ok = seen and not ints
else:
    # the state file is written once a second: a next_at just reached may stand in it up to a second longer
    ok = ints and all(n >= at - 1.5 for at, n, *rest in seen if isinstance(n, int)) and len(ints) >= len(seen) // 2
last = seen[-1] if seen else (0, None, None, None, None, None)
print("%s %s album: photos %s | playing %s | next_at there in %d of %d samples, never past | screen %s" % (
    "ok  " if ok else "FAIL", sys.argv[2], last[2], last[3], len(ints), len(seen), last[5]))
PY
    wait
done
echo "test folder: $R"
