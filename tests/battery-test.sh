#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# "Bitte laden": on battery at 5 % or less the show stands under a notice,
# and goes on when the tablet charges. Own settings, state, stand-in battery
# and backlight; output on the disk, not in the runtime folder.
# usage: battery-test.sh <app folder> [rotation]     (folders: see frame-env.sh)
app=$(cd "${1:?usage: battery-test.sh <app folder> [rotation]}" && pwd) || exit 1
rot=${2:-0}
. "$(dirname "$0")/frame-env.sh"
R=$T/battery-$$-$rot; mkdir -p $R/config/picture-frame $R/backlight $R/state $R/remote $R/battery $R/out
echo 1465 > $R/backlight/brightness; echo 2047 > $R/backlight/max_brightness
battery() { printf 'POWER_SUPPLY_STATUS=%s\nPOWER_SUPPLY_CAPACITY=%s\n' "$1" "$2" > "$R/battery/uevent"; }
battery Discharging 40
printf '[General]\nauto=true\nrotation=%s\nshuffle=false\ndate=day\nseconds=5\nfill=false\nbrightnessScale=2\n' $rot > $R/config/picture-frame/frame.conf
look() {
    python3 - "$R/remote/state.json" "$1" "$2" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
ok = eval(sys.argv[3])
print("%s %s  | next_at %s | battery %s | photo %s" % ("ok  " if ok else "FAIL", sys.argv[2], s.get("next_at"), s.get("battery"), s["position"]["index"]))
PY
}
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
    timeout 130 qml6 harness.qml -- app=$app out=$R/out size=1024x768 limit=120 steps=$(printf 'photo,%.0s' $(seq 1 75))photo \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote state=$R/state > $R/run.log 2>&1 ) &
A=$!
sleep 8
# sampled for six seconds: during a change next_at is empty for a moment
python3 - "$R/remote/state.json" <<'PY'
import json, sys, time
end = time.time() + 6; seen = False
while time.time() < end and not seen:
    seen = json.load(open(sys.argv[1])).get("next_at") is not None
    time.sleep(0.3)
print("%s B1: on battery at 40 %%: the show runs (a next photo announced)" % ("ok  " if seen else "FAIL"))
PY
battery Discharging 4
sleep 34          # the battery is read every 30 s
p=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["position"]["index"])' $R/remote/state.json)
look "B2: at 4 % on battery: the show stands (no next photo announced), held: battery" 's.get("next_at") is None and s["battery"]["percent"] == 4 and s.get("held") == "battery"'
sleep 12
look "B3: twelve seconds later at a five-second interval: the same photo" "s['position']['index'] == $p"
# a next and a resume from outside at 4 %: nothing moves, no next photo announced
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"; }
id0=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["photo"]["id"])' $R/remote/state.json)
hand '{"form":3,"for":"b","seq":1,"commands":[]}'; sleep 2.4
hand '{"form":3,"for":"b","seq":2,"commands":[{"id":"b1","name":"next","by":'$(soon)'},{"id":"b2","name":"resume","by":'$(soon)'}]}'
sleep 4
python3 - "$R/remote/state.json" "$id0" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
ok = s["photo"]["id"] == sys.argv[2] and s.get("next_at") is None and "b1" in s.get("done", [])
print("%s B5: a next and a resume from outside at 4 %%: the same photo on screen, no next announced  | photo %s | next_at %s | done %s" % ("ok  " if ok else "FAIL", s["photo"]["id"][:8], s.get("next_at"), s.get("done")))
PY
battery Charging 4
# the battery is read every 30 s: within 45 s the show goes on and the photo changes
python3 - "$R/remote/state.json" "$id0" <<'PY'
import json, sys, time
start = time.time(); end = start + 45
while time.time() < end:
    s = json.load(open(sys.argv[1]))
    if s["photo"]["id"] != sys.argv[2]:
        time.sleep(1.5); h = json.load(open(sys.argv[1])).get("held", "missing")
        print("%s B4: charging: the show goes on (the next photo after %.0f s), held %r" % ("ok  " if h is None else "FAIL", time.time() - start, h)); break
    time.sleep(0.5)
else:
    print("FAIL B4: charging: no next photo within 45 s")
PY
wait $A
echo "pictures: $R/out"
grep -i -E 'error|TypeError|undefined' $R/run.log | sort | uniq -c | head -3
