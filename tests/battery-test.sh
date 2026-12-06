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
# state.json as a test reads it: the app rewrites it (empty for a moment), so a read waits up to 3 s for a whole one
cat > $R/state.py <<'PY'
import json, time
def state(path):
    end = time.monotonic() + 3
    while True:
        try:
            return json.load(open(path))
        except ValueError:
            if time.monotonic() > end:
                raise
            time.sleep(0.05)
PY
look() {
    PYTHONPATH=$R python3 - "$R/remote/state.json" "$1" "$2" <<'PY'
import json, sys
from state import state
s = state(sys.argv[1])
ok = eval(sys.argv[3])
print("%s %s  | next_at %s | battery %s | photo %s" % ("ok  " if ok else "FAIL", sys.argv[2], s.get("next_at"), s.get("battery"), s["position"]["index"]))
PY
}
# a picture every 1.6 s or so, until the test ends the app
app_hold run $R/run.log 150 app=$app out=$R/out size=1024x768 steps=$(printf 'photo,%.0s' $(seq 1 75))photo \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
sleep 8
# sampled for six seconds: during a change next_at is empty for a moment
PYTHONPATH=$R python3 - "$R/remote/state.json" <<'PY'
import json, sys, time
from state import state
end = time.monotonic() + 6; seen = False
while time.monotonic() < end and not seen:
    seen = state(sys.argv[1]).get("next_at") is not None
    time.sleep(0.3)
print("%s B1: on battery at 40 %%: the show runs (a next photo announced)" % ("ok  " if seen else "FAIL"))
PY
battery Discharging 4
sleep 34          # the battery is read every 30 s
p=$(PYTHONPATH=$R python3 -c 'import sys; from state import state; print(state(sys.argv[1])["position"]["index"])' $R/remote/state.json)
look "B2: at 4 % on battery: the show stands (no next photo announced), held: battery" 's.get("next_at") is None and s["battery"]["percent"] == 4 and s.get("held") == "battery"'
sleep 12
look "B3: twelve seconds later at a five-second interval: the same photo" "s['position']['index'] == $p"
# a next and a resume from outside at 4 %: nothing moves, no next photo announced
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"; }
id0=$(PYTHONPATH=$R python3 -c 'import sys; from state import state; print(state(sys.argv[1])["photo"]["id"])' $R/remote/state.json)
hand '{"form":3,"for":"b","seq":1,"commands":[]}'; sleep 2.4
hand '{"form":3,"for":"b","seq":2,"commands":[{"id":"b1","name":"next","by":'$(soon)'},{"id":"b2","name":"resume","by":'$(soon)'}]}'
sleep 4
PYTHONPATH=$R python3 - "$R/remote/state.json" "$id0" <<'PY'
import json, sys
from state import state
s = state(sys.argv[1])
ok = s["photo"]["id"] == sys.argv[2] and s.get("next_at") is None and "b1" in s.get("done", [])
print("%s B5: a next and a resume from outside at 4 %%: the same photo on screen, no next announced  | photo %s | next_at %s | done %s" % ("ok  " if ok else "FAIL", s["photo"]["id"][:8], s.get("next_at"), s.get("done")))
PY
# "Bitte laden" keeps the backlight low (a twelfth of its range: 170 of 2047) and
# the brightness asked for (1465 of 2047) in the settings, for a start meanwhile.
light() {
    python3 - "$R/backlight/brightness" "$R/config/picture-frame/frame.conf" "$1" "$2" <<'PY'
import re, sys
raw = int(open(sys.argv[1]).read().strip() or 0)
conf = open(sys.argv[2]).read()
def kept(key):
    found = re.search(r"^%s=(.*)$" % key, conf, re.M)
    return float(found.group(1)) if found else None
low, dim = kept("lowBatteryAt"), kept("dimAt")
ok = eval(sys.argv[4])
print("%s %s  | backlight %d of 2047 | lowBatteryAt %r | dimAt %r" % ("ok  " if ok else "FAIL", sys.argv[3], raw, low, dim))
PY
}
light "B6: at 4 % the backlight is low, the brightness asked for is kept" 'raw <= 170 and low is not None and abs(low - 1465 / 2047) < 0.01'
app_stop "a restart while the battery holds"
app_wait
app_hold run2 $R/run2.log 120 app=$app out=$R/out size=1024x768 steps=$(printf 'photo,%.0s' $(seq 1 60))photo \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
sleep 12
light "B7: started again at 4 %: still low, and the low light was not taken for the brightness asked for" 'raw <= 170 and low is not None and abs(low - 1465 / 2047) < 0.01 and (dim is None or dim < 0)'
battery Charging 4
# the battery is read every 30 s: within 45 s the show goes on and the photo changes
PYTHONPATH=$R python3 - "$R/remote/state.json" "$id0" <<'PY'
import json, sys, time
from state import state
start = time.monotonic(); end = start + 45
while time.monotonic() < end:
    s = state(sys.argv[1])
    if s["photo"]["id"] != sys.argv[2]:
        time.sleep(1.5); h = state(sys.argv[1]).get("held", "missing")
        print("%s B4: charging: the show goes on (the next photo after %.0f s), held %r" % ("ok  " if h is None else "FAIL", time.monotonic() - start, h)); break
    time.sleep(0.5)
else:
    print("FAIL B4: charging: no next photo within 45 s")
PY
sleep 2
light "B8: charging: the backlight back at the brightness asked for, nothing kept any more" 'abs(raw - 1465) <= 1 and (low is None or low < 0)'
app_stop "the checks are through"
app_wait
# A start while the battery already holds, with nothing kept from before: the
# cap comes once the brightness asked for is read, and that is what is kept.
battery Discharging 4
printf '1465\n' > $R/backlight/brightness
python3 - "$R/config/picture-frame/frame.conf" <<'PY'
import re, sys
p = sys.argv[1]; t = open(p).read()
open(p, "w").write(re.sub(r"^lowBatteryAt=.*\n", "", t, flags=re.M))
PY
app_hold run3 $R/run3.log 60 app=$app out=$R/out size=1024x768 steps=$(printf 'photo,%.0s' $(seq 1 25))photo \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
sleep 10
light "B9: started at 4 % with nothing kept: the backlight capped, the brightness asked for (1465) kept, not the start's default" 'raw <= 170 and low is not None and abs(low - 1465 / 2047) < 0.01'
app_stop "the checks are through"
app_wait
echo "pictures: $R/out"
grep -h -i -E 'error|TypeError|undefined' $R/run.log $R/run2.log $R/run3.log | sort | uniq -c | head -3
