#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The wait for the next photo and a night's wake follow the wall clock, even
# when the timer that looks at the clock fires early and often (as Qt's
# animation clock makes it do on the tablet): the look is forced on every
# step of the harness, whatever its pace. Without a screen; own settings and state.
#   run 1, the day:   W1 every change comes at the announced next_at, not before
#   run 2, the night: W2 woken from outside, still awake 30 s later
#                     W3 dark again about a minute after the wake
# usage: wallclock-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: wallclock-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/wall-$$
# its own settings and stand-in backlight: other tests may run beside it
mkdir -p "$R/remote" "$R/state" "$R/remote2" "$R/state2" "$R/config/picture-frame" "$R/backlight" "$R/out"
B=$R/backlight
echo 2047 > "$B/max_brightness"
run() {  # seconds, steps, remote, state
    ( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
        timeout $(( $1 + 10 )) qml6 harness.qml -- app=$app out=$R/out size=1024x768 shots=0 limit=$1 steps=$2 \
        photos=$P backlight=$B names=A,B remote=$3 state=$4 > $3/run.log 2>&1 ) &
}
look() {
    python3 - "$1/state.json" "$B/brightness" "$2" "$3" <<'PY'
import json, sys, time
s = json.load(open(sys.argv[1])); b = open(sys.argv[2]).read().strip()
ok = eval(sys.argv[4])
print("%s %s  | screen %s | photo %s | next_at %s | backlight %s" % (
    "ok  " if ok else "FAIL", sys.argv[3], s.get("screen"), s["position"]["index"], s.get("next_at"), b))
PY
}

echo "=== run 1: the day, ten-second interval, the timer's look forced on every step ==="
echo 1771 > "$B/brightness"
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=10\nfill=false\nmotion=true\nnight=off\n' > $R/config/picture-frame/frame.conf
run 50 "photo,$(printf 'call:advanceTick,%.0s' $(seq 1 40))photo" "$R/remote" "$R/state"
A=$!
python3 - "$R/remote/state.json" <<'PY'
import json, sys, time
end = time.time() + 46
last = None; due = None; seen = []
while time.time() < end:
    try:
        s = json.load(open(sys.argv[1]))
    except Exception:
        time.sleep(0.1); continue
    index = s["position"]["index"]
    if last is not None and index != last and due:
        seen.append(time.time() - due)
    if index != last or s.get("next_at"):
        due = s.get("next_at") or due
    last = index
    time.sleep(0.1)
# next_at is in whole seconds (half a second either way) and the state file
# is written once a second: a change is seen up to 2 s after its next_at, and
# never more than the rounding before it.
ok = len(seen) >= 3 and all(-0.6 <= late <= 2.0 for late in seen)
print("%s W1: %d changes, each this long after its announced next_at: %s" % (
    "ok  " if ok else "FAIL", len(seen), ", ".join("%.1f s" % late for late in seen)))
PY
wait $A

echo "=== run 2: the night, a one-minute wake (test value), the wake's look forced on every step ==="
hour=$(date +%-H)
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=month\nseconds=10\nfill=false\nmotion=true\nnight=%s-%s\nnightStyle=dark\nnightWake=1\n' $hour $(( (hour + 2) % 24 )) > $R/config/picture-frame/frame.conf
run 110 "photo,$(printf 'call:wakeTick,%.0s' $(seq 1 75))photo" "$R/remote2" "$R/state2"
A=$!
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote2/inbox.new" && mv "$R/remote2/inbox.new" "$R/remote2/inbox.json"; }
sleep 8
look "$R/remote2" "W2a: dark in the night hours" 's.get("screen") == "off"'
hand '{"form":3,"for":"w","seq":1,"commands":[]}'; sleep 2.4
hand '{"form":3,"for":"w","seq":2,"commands":[{"id":"w1","name":"next","by":'$(soon)'}]}'
woke=$(python3 - "$R/remote2/state.json" <<'PY'
import json, sys, time
end = time.time() + 6
while time.time() < end:
    try:
        if json.load(open(sys.argv[1])).get("screen") != "off":
            print("%.3f" % time.time()); break
    except Exception:
        pass
    time.sleep(0.1)
PY
)
[ -n "$woke" ] || echo "FAIL W2: the next from outside did not wake it"
at() { python3 -c 'import time,sys; time.sleep(max(0, float(sys.argv[1]) + float(sys.argv[2]) - time.time()))' "$woke" "$1"; }
at 30
look "$R/remote2" "W2: 30 s after the wake, its look forced all along: still awake" 's.get("screen") in ("on", "dim")'
at 64
look "$R/remote2" "W3: about a minute after the wake: dark again" 's.get("screen") == "off" and b == "0"'
wait $A
grep -h -i -E 'error|undefined|cannot' $R/remote/run.log $R/remote2/run.log | sort | uniq -c | head -4
echo "test folder: $R"
