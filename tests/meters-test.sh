#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The bar's line with its meters: how full the battery is, and how bright the
# room is from a light sensor, an IIO device under light= that may come late
# and go again. Reads what the line shows (look:barNote: its text and each
# meter as "<kind> <level>[ warn][ charging]"). Own settings, state, stand-in
# battery, backlight and sensor; the photos are only read.
# usage: meters-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: meters-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/meters-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/battery" "$R/light" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
battery() { printf 'POWER_SUPPLY_STATUS=%s\nPOWER_SUPPLY_CAPACITY=%s\n' "$1" "$2" > "$R/battery/uevent.new" && mv "$R/battery/uevent.new" "$R/battery/uevent"; }
lux() { printf '%s\n' "$1" > "$R/light/iio:device1/in_illuminance_input.new" && mv "$R/light/iio:device1/in_illuminance_input.new" "$R/light/iio:device1/in_illuminance_input"; }
battery Discharging 62
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\n' > $R/config/picture-frame/frame.conf
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
# check <name> <python expression on n, the bar note's last look since the
# mark>: waits up to 20 s for it to hold.
check() {
    python3 - "$log" "$mark" "$1" "$2" <<'PY'
import json, sys, time
log, mark, name, expr = sys.argv[1:5]
mark = int(mark)
end = time.monotonic() + 20
ok, n, why = False, None, "no look yet"
while True:
    try:
        seen = [line for line in open(log, errors="replace") if "harness: look barNote " in line]
        if len(seen) > mark:
            n = json.loads(seen[-1].split("harness: look barNote ", 1)[1])
            why = ""
            ok = bool(eval(expr))
    except Exception as error:
        why = "%s: %s" % (type(error).__name__, error)
    if ok or time.monotonic() > end:
        break
    time.sleep(0.25)
print("%s %s  | %r%s" % ("ok  " if ok else "FAIL", name, n, " | " + why if why and not ok else ""))
PY
}
# how many looks at the bar note so far: the mark for the next check
notes() { local n; n=$(grep -c 'harness: look barNote ' "$log" 2>/dev/null); echo "${n:-0}"; }
log=$R/run.log      # the run's log that check and notes read

app_hold run $R/run.log 150 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P battery=$R/battery backlight=$R/backlight light=$R/light remote=$R/remote state=$R/state

mark=$(notes); step bar wait:2.5 look:barNote
check "M1: no sensor yet: the battery with its meter, no light" \
      'n["meters"] == ["battery 0.62"] and "Akku 62 %" in n["text"] and "Licht" not in n["text"]'

# a sensor appears while the frame runs (its driver came later)
mkdir -p "$R/light/iio:device1"; lux 182
mark=$(notes); step bar wait:3 look:barNote
check "M2: a sensor that comes later is found: Licht 182 lx, its meter at 0.57" \
      '"Licht 182 lx" in n["text"] and n["meters"] == ["battery 0.62", "light 0.57"]'

lux 3.04
mark=$(notes); step bar wait:3 look:barNote
check "M3: a dark room: Licht 3,0 lx, the meter low (0.15)" \
      '"Licht 3,0 lx" in n["text"] and "light 0.15" in n["meters"]'

lux 2400
battery Discharging 9
mark=$(notes); step bar wait:3 look:barNote
check "M4: daylight (Licht 2.400 lx, 0.85) and a low battery that warns" \
      '"Licht 2.400 lx" in n["text"] and n["meters"] == ["battery 0.09 warn", "light 0.85"]'

battery Charging 80
mark=$(notes); step bar wait:3 look:barNote
check "M5: charging: the battery meter says so" \
      'n["meters"][0] == "battery 0.80 charging" and "lädt" in n["text"]'

rm "$R/light/iio:device1/in_illuminance_input"
mark=$(notes); step bar wait:4.5 look:barNote
check "M6: the sensor gone: the light leaves the line, the battery stays" \
      'n["meters"] == ["battery 0.80 charging"] and "Licht" not in n["text"]'

app_stop "the checks are done"
app_wait

# Portrait, everything at once (the next photo, charging, light, a failed
# sync): the line gets shorter to stay on the screen, the meters stay.
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\n' > $R/config/picture-frame/frame.conf
printf '{"ok": false, "at": "%s", "photos": 0}\n' "$(date -Iseconds)" > "$R/state/last-sync.json"
battery Charging 80; lux 2400
for size in 640x900 768x1024; do
    : > "$R/more"; log=$R/run-$size.log     # a log of its own: the run before left its stop mark beside its log
    app_hold run-$size $log 90 app=$app out=$R/out size=$size shots=0 steps=photo more=$R/more \
        photos=$P battery=$R/battery backlight=$R/backlight light=$R/light remote=$R/remote state=$R/state
    mark=0; step bar wait:3 look:barNote
    case $size in
    640x900) check "M7: 640 wide: shorter (battery and light in a word, no sync), within the screen, both meters" \
        'n["short"] >= 1 and n["width"] <= n["screen"] - 32 and "Abgleich" not in n["text"] and "Akku 80 %" in n["text"] and "2.400 lx" in n["text"] and n["meters"] == ["battery 0.80 charging", "light 0.85"]' ;;
    *) check "M8: 768 wide (the iPad upright): within the screen, both meters" \
        'n["width"] <= n["screen"] - 32 and n["meters"] == ["battery 0.80 charging", "light 0.85"]' ;;
    esac
    app_stop "the checks are done"
    app_wait
done
