#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The night mode, second part: "night now" outside the night hours, a change of
# the waking time during a wake, and a restart of the frame while it is dark.
# usage: night-test2.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: night-test2.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/night2-$$
mkdir -p "$R/state" "$R/battery" "$R/out" "$R/config/picture-frame" "$R/backlight"
B=$R/backlight
echo 1771 > "$B/brightness"; echo 2047 > "$B/max_brightness"
printf 'POWER_SUPPLY_STATUS=Charging\nPOWER_SUPPLY_CAPACITY=80\n' > "$R/battery/uevent"
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/inbox.new" && mv "$R/inbox.new" "$R/inbox.json"; }
look() {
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
print("%s %s  | screen %s | next_at %s | night_until %s | backlight %s | mark %r" % (
    "ok  " if ok else "FAIL", sys.argv[4], s.get("screen"), s.get("next_at"), s.get("night_until"), b, m))
PY
}
run() {  # name, at most seconds, steps: the app stays on after its steps until the test ends it
    app_hold "$1" $R/$1.log $2 app=$app out=$R/out size=1024x768 shots=0 steps=$3 photos=$P \
        battery=$R/battery backlight=$B names=A,B remote=$R state=$R/state
}
idle() { printf 'photo,%.0s' $(seq 1 $1); }
F='"for":"abc123"'
hour=$(date +%-H)
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=5\nfill=false\nnight=off\nnightStyle=dark\nnightWake=1\nnightLevel=0.2\n' > $R/config/picture-frame/frame.conf

echo "=== run 1: no night hours; night now from the moon; a wake ends it; the moon again ==="
run run1 160 "$(idle 3)call:nightNowAsked,$(idle 60)call:nightNowAsked,photo"
sleep 13
look "N6: night now outside the night hours: dark until the morning, backlight off, the sync rests" \
     's.get("screen") == "off" and s.get("night_until") and time.localtime(s["night_until"]).tm_hour == 7 and b == "0" and m.isdigit()'
hand '{"form":3,'$F',"seq":1,"commands":[]}'; sleep 2.4
hand '{"form":3,'$F',"seq":2,"commands":[{"id":"b1","name":"set","by":'$(soon)',"args":{"brightness":0.3}}]}'
sleep 3
look "N7: a brightness set from outside while dark: still dark, backlight still off" 's.get("screen") == "off" and b == "0" and s["settings"]["brightness"] == 0.3'
hand '{"form":3,'$F',"seq":3,"commands":[{"id":"w1","name":"resume","by":'$(soon)'}]}'
sleep 3
look "N7: a resume wakes it at the brightness last asked for (0.3: the floor 1126 and a veil), not the one before the night, not zero; night now is over" 's.get("screen") == "on" and b == "1126" and m == "" and s.get("night_until") is None'
sleep 75
look "N8: outside the night hours a wake ends night now: still light past the one-minute wake, the show runs" 's.get("screen") == "on" and b == "1126" and s.get("next_at")'
python3 - "$R/state.json" <<'PY'
import json, sys, time
end = time.monotonic() + 45
while time.monotonic() < end:
    try:
        if json.load(open(sys.argv[1])).get("screen") == "off":
            break
    except Exception:
        pass
    time.sleep(0.3)
PY
sleep 2.5      # the black comes in over 1.5 s; the backlight goes off after it
look "N8b: the moon again: dark again until the morning" 's.get("screen") == "off" and s.get("night_until") and b == "0"'
app_stop "the checks are through"
app_wait
echo "=== run 2: in the night hours, dark; the frame ends and starts again while dark ==="
echo 1771 > "$B/brightness"       # run 1 left the stand-in backlight at 0.3; the day starts at 1771 again
from=$hour; to=$(( (hour + 2) % 24 ))
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=5\nfill=false\nnight=%s-%s\nnightStyle=dark\nnightWake=1\nnightLevel=0.2\n' $from $to > $R/config/picture-frame/frame.conf
run run2 60 photo
sleep 38
look "N9: dark in the night hours" 's.get("screen") == "off" and b == "0"'
app_stop "the frame ends while dark, as when it is shut down"
app_wait
run run2b 60 photo
sleep 38
look "N9: after a restart while dark: still dark, backlight still off" 's.get("screen") == "off" and b == "0"'
hand '{"form":3,'$F',"seq":11,"commands":[]}'; sleep 2.4
hand '{"form":3,'$F',"seq":12,"commands":[{"id":"s2","name":"set","by":'$(soon)',"args":{"night":"off"}}]}'
sleep 3
look "N9: the night hours taken away: the day brightness comes back, not zero" 's.get("screen") == "on" and b == "1771" and m == ""'
app_stop "the checks are through"
app_wait
echo "=== run 3: the frame was stopped in a dark night and starts again in the day ==="
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=5\nfill=false\nnight=off\nnightStyle=dark\nnightWake=1\nnightOn=true\nnightBlackAt=0.2\ndayLevel=0.85\nbrightnessScale=2\n' > $R/config/picture-frame/frame.conf
echo 0 > "$B/brightness"; echo 1796277600 > "$R/state/night"
run run3 25 photo
sleep 7
look "N10: started in the day after a dark night: light at once, at the day brightness kept at the night's start (0.85 of 2047 is 1740), the show runs, the mark emptied" \
     's.get("screen") == "on" and b == "1740" and s.get("next_at") and m == ""'
app_stop "the checks are through"
app_wait
echo "=== run 4: in the night hours, a wake, then the waking time set to the morning ==="
echo 1771 > "$B/brightness"
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=5\nfill=false\nnight=%s-%s\nnightStyle=dark\nnightWake=1\nnightLevel=0.2\n' $hour $(( (hour + 2) % 24 )) > $R/config/picture-frame/frame.conf
run run4 120 photo
sleep 10
look "N12: dark in the night hours" 's.get("screen") == "off" and b == "0"'
hand '{"form":3,'$F',"seq":21,"commands":[]}'; sleep 2.4
hand '{"form":3,'$F',"seq":22,"commands":[{"id":"w4","name":"next","by":'$(soon)'}]}'
sleep 3
look "N12: a next wakes it, dimmed" 's.get("screen") == "dim" and b != "0"'
hand '{"form":3,'$F',"seq":23,"commands":[{"id":"s4","name":"set","by":'$(soon)',"args":{"night_wake":"morning"}}]}'
sleep 72
look "N12: the waking time set to the morning during the wake: still awake after the minute" 's.get("screen") == "dim" and b != "0"'
app_stop "the checks are through"
app_wait
grep -h -i -E 'error|warning|undefined|cannot|failed' $R/run*.log | grep -v 'state at' | sort | uniq -c | cut -c1-200 | head -6
echo "test folder: $R"
