#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The history: a tap on the light or the battery in the bar's line opens it.
# It shows both over a span to choose (1 min to 48 h): the last 49 h from
# history.json, written every 5 minutes, and every reading of the last 15
# minutes for the short spans. While it is open, it reads each light sensor
# twice a second, to show where the sensor sits and how it reacts. Two
# stand-in sensors (at 0x29 and 0x5c, as on the iPad mini 4); the brighter
# one counts. Presses as a finger would (press:/release:), reads what the
# history shows (look:historySheet). Own settings, state, battery, backlight
# and sensors; the photos are only read.
# usage: history-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: history-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/history-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/battery" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf 'POWER_SUPPLY_STATUS=Discharging\nPOWER_SUPPLY_CAPACITY=62\n' > "$R/battery/uevent"
sensor() {  # <device> <address> <lux> <raw>
    local d="$R/light/iio:device$1"
    mkdir -p "$d"
    printf 'DEVTYPE=iio_device\nOF_NAME=light-sensor\nOF_FULLNAME=/soc/i2c@20a113000/light-sensor@%s\n' "$2" > "$d/uevent"
    echo "$3" > "$d/in_illuminance_input.new" && mv "$d/in_illuminance_input.new" "$d/in_illuminance_input"
    echo "$4" > "$d/in_illuminance_both_raw"; echo $(($4 / 8)) > "$d/in_illuminance_ir_raw"
}
sensor 0 5c 3 5552
sensor 1 29 7 8092
# a history from before: every 30 min over the last 24 h, the battery falling from 100 to 54
python3 - "$R/state/history.json" <<'PY'
import json, sys, time
now = int(time.time() * 1000)
battery = [[now - (48 - i) * 1800000, 100 - i, 0] for i in range(47)]
light = [[now - (48 - i) * 1800000, 150.0] for i in range(47)]
json.dump({"battery": battery, "light": light}, open(sys.argv[1], "w"))
PY
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\n' > "$R/config/picture-frame/frame.conf"
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
log=$R/run.log
seen() { local n; n=$(grep -c "harness: look $1 " "$log" 2>/dev/null); echo "${n:-0}"; }
# check <item> <name> <python expression on n, the item's last look since the mark>: waits up to 20 s.
check() {
    python3 - "$log" "$mark" "$1" "$2" "$3" "$R/light" "$R/more" <<'PY' || app_failed=1
import json, sys, time
log, mark, item, name, expr = sys.argv[1:6]
light_base = sys.argv[6]
def isolated(n, devices):
    return (n["lightBase"] == light_base and sorted(n["sensorDirs"]) ==
            sorted(light_base + "/iio:device" + str(i) for i in devices))
mark = int(mark)
end = time.monotonic() + 20
ok, n, why = False, None, "no look yet"
observed = mark
pending = None
while True:
    try:
        seen = [line for line in open(log, errors="replace") if "harness: look %s " % item in line]
        if len(seen) > mark:
            n = json.loads(seen[-1].split("harness: look %s " % item, 1)[1])
            why = ""
            ok = bool(eval(expr))
        if pending is not None and len(seen) > pending:
            pending = None
        observed = len(seen)
    except Exception as error:
        why = "%s: %s" % (type(error).__name__, error)
    if ok or time.monotonic() > end:
        break
    # Once the scripted look has landed, keep observing until the condition
    # holds. At most one extra look is outstanding; never retry the tap.
    if observed > mark and pending is None:
        with open(sys.argv[7], "a") as more:
            more.write("look:" + item + "\n")
        pending = observed
    time.sleep(0.25)
print("%s %s  | %r%s" % ("ok  " if ok else "FAIL", name, n, " | " + why if why and not ok else ""))
sys.exit(0 if ok else 1)
PY
}

app_hold run "$log" 150 app="$app" out="$R/out" size=1024x768 shots=0 steps=photo more="$R/more" \
    photos="$P" battery="$R/battery" backlight="$R/backlight" light="$R/light" remote="$R/remote" state="$R/state"

mark=$(seen barNote); step bar wait:3 look:barNote
check barNote "H1: coarse lux and raw counts: meaningful relative light" \
      '"Messbereich" in n["text"] and "lx" not in n["text"] and "light" in " ".join(n["meters"])'

mark=$(seen historySheet); step press:barPart-light release:barPart-light wait:2 look:historySheet
check historySheet "H2: a tap on the light opens the history: 24 h from the file, both sensors live with their addresses" \
      'n["shown"] and n["span"] == 86400000 and n["battery"] >= 47 and n["light"] >= 47 and sorted(n["sensors"]) == ["0x29 8092", "0x5C 5552"] and isolated(n, [0, 1])'

sensor 1 29 2 1200
mark=$(seen historySheet); step wait:2 look:historySheet
check historySheet "H3: live: a hand over 0x29 shows within a second; 0x5c is the brighter now" \
      '"0x29 1200" in n["sensors"] and "0x5C 5552" in n["sensors"]'

mark=$(seen historySheet); step do:historyView:tap:0 wait:1.5 look:historySheet
check historySheet "H4: the 1 Min view draws the readings of the last minute" \
      'n["span"] == 60000 and n["relative"] >= 3 and n["battery"] >= 1'

# Keep a finger down while a new light reading changes the bar's model.
# It must not destroy the battery's tap target and cancel the release.
mark=$(seen barNote); step photo wait:1 bar wait:1 look:barNote
check barNote "H5a: before pressing, the light still shows the original reading" \
      '"light 0.08" in n["meters"]'
pressed=$(grep -c 'harness: press barPart-battery sent' "$log")
step press:barPart-battery
python3 - "$log" "$pressed" <<'PY' || app_failed=1
import sys, time
log, before = sys.argv[1], int(sys.argv[2])
end = time.monotonic() + 20
while time.monotonic() < end:
    if open(log, errors="replace").read().count("harness: press barPart-battery sent") > before:
        break
    time.sleep(.1)
else:
    print("FAIL H5: the battery never received the press before the light change")
    sys.exit(1)
PY
mark=$(seen barNote)
sensor 0 5c 3 6552
step call:readLight wait:1 look:barNote
check barNote "H5b: a light reading changes while the battery stays pressed" \
      '"light 0.10" in n["meters"]'
mark=$(seen historySheet); step release:barPart-battery wait:1.5 look:historySheet
check historySheet "H5: a tap on the battery survives a light update and keeps the span chosen before" \
      'n["shown"] and n["span"] == 60000'

mark=$(seen historySheet); step do:historyView:tap:5 wait:1 look:historySheet
check historySheet "H7: the 48 Std view draws the minutes from the file" \
      'n["span"] == 172800000 and n["battery"] >= 47 and n["light"] >= 47'

mark=$(seen historySheet); step photo wait:1 look:historySheet
check historySheet "H6: closed (as a tap beside it does), it is gone" 'not n["shown"]'

# a sensor that comes later, while the others answer: found when the history opens again
sensor 2 3c 50 20000
mark=$(seen historySheet); step bar wait:1 press:barPart-light release:barPart-light wait:2.5 look:historySheet
check historySheet "H8: a sensor that comes later is found, also when others answer already" \
      'n["shown"] and len(n["sensors"]) == 3 and any(one.startswith("0x3C ") for one in n["sensors"]) and isolated(n, [0, 1, 2])'
mark=$(seen barNote); step photo wait:1 bar wait:2.5 look:barNote
check barNote "H9: and its brighter raw channel counts on the relative scale" '"Licht 30 % des Messbereichs" in n["text"]'

app_stop "the checks are done"
app_wait
