#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The full night mode, without a screen and without touching the installed
# frame: own settings, own state folder (the night mark), a stand-in
# backlight and battery, commands through a hand-over folder.
# usage: night-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: night-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/night-$$
mkdir -p "$R/state" "$R/battery" "$R/out" "$R/config/picture-frame" "$R/backlight"
B=$R/backlight
echo 1771 > "$B/brightness"; echo 2047 > "$B/max_brightness"
battery() { printf 'POWER_SUPPLY_STATUS=%s\nPOWER_SUPPLY_CAPACITY=80\n' "$1" > "$R/battery/uevent"; }
battery Charging
hour=$(date +%-H)
from=$hour; to=$(( (hour + 2) % 24 ))
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=5\nfill=false\nnight=%s-%s\nnightStyle=dark\nnightWake=1\nnightLevel=0.2\n' $from $to > $R/config/picture-frame/frame.conf
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/inbox.new" && mv "$R/inbox.new" "$R/inbox.json"; }
look() {  # label, python condition on s (state), b (backlight), m (night mark)
    python3 - "$R/state.json" "$B/brightness" "$R/state/night" "$1" "$2" <<'PY'
import json, sys, time
try:
    s = json.load(open(sys.argv[1]))
except Exception as error:
    print("FAIL %s  state unreadable: %s" % (sys.argv[4], error)); raise SystemExit
b = open(sys.argv[2]).read().strip()
try:
    m = open(sys.argv[3]).read().strip()
except OSError:
    m = "(none)"
ok = eval(sys.argv[5])
print("%s %s  | screen %s | photo %s | next_at %s | night_until %s | backlight %s | mark %r" % (
    "ok  " if ok else "FAIL", sys.argv[4], s.get("screen"), s["position"]["index"], s.get("next_at"),
    s.get("night_until"), b, m))
PY
}
F='"for":"abc123"'
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
    qml6 harness.qml -- app=$app out=$R/out size=1024x768 shots=0 limit=215 steps=$(printf 'photo,%.0s' $(seq 1 215))photo photos=$P \
    battery=$R/battery backlight=$B names=A,B remote=$R state=$R/state > $R/run.log 2>&1 ) &
A=$!
echo "night hours $from-$to (now $(date +%H:%M)); style dark; a tap wakes for 1 minute (test value)"
sleep 36
look "N1: in the night hours: dark, backlight off, the show stands, the sync rests" \
     's.get("screen") == "off" and s.get("next_at") is None and s.get("night_until") and b == "0" and m.isdigit() and s.get("held") == "night"'
grep -q '^nightBlackAt=0\.[0-9]' $R/config/picture-frame/frame.conf && echo "ok   N1: the brightness before the night is on disk while the backlight is off ($(grep '^nightBlackAt=' $R/config/picture-frame/frame.conf))" || echo "FAIL N1: nightBlackAt not on disk: $(grep '^nightBlackAt' $R/config/picture-frame/frame.conf)"
p1=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["position"]["index"])' $R/state.json)
sleep 11
look "N1: eleven seconds later, at a five-second interval, the same photo" "s['position']['index'] == $p1"
hand '{"form":3,'$F',"seq":1,"commands":[]}'; sleep 2.4
hand '{"form":3,'$F',"seq":2,"commands":[{"id":"w1","name":"next","by":'$(soon)'}]}'
sleep 3
look "N2: a next from outside wakes it: the night's brightness, the next photo, the sync may run" \
     's.get("screen") == "dim" and s["position"]["index"] == '$((p1 + 1))' and b not in ("0", "1771") and m == "" and s.get("held") is None'
sleep 37
hand '{"form":3,'$F',"seq":5,"commands":[{"id":"w2","name":"next","by":'$(soon)'}]}'
sleep 28
look "N2b: a further next from outside 40 s into the wake keeps it awake past the minute" 's.get("screen") == "dim"'
sleep 40
look "N3: a minute after the last command, dark again" 's.get("screen") == "off" and b == "0" and m.isdigit()'
hand '{"form":3,'$F',"seq":3,"commands":[{"id":"s1","name":"set","by":'$(soon)',"args":{"night_style":"dim"}}]}'
sleep 3
look "N4: set to dimmed: the screen comes back, dimmed, the show goes on" 's.get("screen") == "dim" and s.get("next_at") and b != "0"'
battery Discharging
sleep 33
look "N4: on battery the night is dark all the same" 's.get("screen") == "off" and b == "0"'
battery Charging
hand '{"form":3,'$F',"seq":4,"commands":[{"id":"s2","name":"set","by":'$(soon)',"args":{"night":"off"}}]}'
sleep 3
look "N5: the night hours taken away from outside: day brightness at once, the show runs, the sync may run" \
     's.get("screen") == "on" and s.get("next_at") and s.get("night_until") is None and b not in ("0",) and m == ""'
wait $A
grep -i -E 'error|warning|undefined|cannot|failed' $R/run.log | grep -v 'state at' | sort | uniq -c | cut -c1-200 | head -6
echo "test folder: $R"
