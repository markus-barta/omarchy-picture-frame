#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Automatic brightness: the brightness follows the room's light from where it
# was last set by hand (the square root of the light's change), smoothed over
# the pace chosen, never in a jump; small changes of the light are let be;
# set by hand in automatic mode, that brightness holds for the light then;
# by hand ("Von Hand") it does not follow. Reads what it does (look:
# autoBrightness: active, at, target, lux, ref). Own settings, state,
# stand-in battery, backlight and sensor; the photos are only read.
# usage: auto-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: auto-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/auto-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/battery" "$R/out" "$R/light/iio:device0"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf 'POWER_SUPPLY_STATUS=Charging\nPOWER_SUPPLY_CAPACITY=80\n' > "$R/battery/uevent"
printf 'OF_FULLNAME=/soc/i2c@20a113000/light-sensor@29\n' > "$R/light/iio:device0/uevent"
lux() { echo "$1" > "$R/light/iio:device0/in_illuminance_input.new" && mv "$R/light/iio:device0/in_illuminance_input.new" "$R/light/iio:device0/in_illuminance_input"; }
lux 100
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\nbrightnessAuto=true\nbrightnessPace=2\n' > $R/config/picture-frame/frame.conf
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
log=$R/run.log
seen() { local n; n=$(grep -c "harness: look autoBrightness " "$log" 2>/dev/null); echo "${n:-0}"; }
# looks: the autoBrightness looks since the mark, as a list; check <name> <expression on a (all) and n (the last)>
check() {
    python3 - "$log" "$mark" "$1" "$2" <<'PY'
import json, sys, time
log, mark, name, expr = sys.argv[1:5]
mark = int(mark)
end = time.monotonic() + 25
ok, a, n, why = False, [], None, "no look yet"
while True:
    try:
        seen = [json.loads(line.split("harness: look autoBrightness ", 1)[1]) for line in open(log, errors="replace") if "harness: look autoBrightness " in line]
        a = seen[mark:]
        if a:
            n = a[-1]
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
watch() { local i; for i in $(seq 1 "$1"); do step wait:0.5 look:autoBrightness; done; }

app_hold run $log 150 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P battery=$R/battery backlight=$R/backlight light=$R/light remote=$R/remote state=$R/state

mark=$(seen); watch 4
check "A1: on at the start: the brightness found (0.716) is the one wanted at this light (100 lx)" \
      'len(a) >= 4 and n["active"] and n["ref"] == [100, 0.716] and abs(n["at"] - 0.716) < 0.005'

lux 25
mark=$(seen); watch 36
check "A2: a quarter of the light: it glides down to about half (0.363), never in a jump" \
      'len(a) >= 36 and abs(a[-1]["at"] - 0.363) < 0.008 and max(abs(a[i]["at"] - a[i-1]["at"]) for i in range(1, len(a))) < 0.2 and any(0.42 < x["at"] < 0.68 for x in a)'

lux 26
mark=$(seen); watch 8
check "A3: a small change of the light (25 to 26 lx) is let be" \
      'len(a) >= 8 and max(x["at"] for x in a) - min(x["at"] for x in a) < 0.006'

lux 400
mark=$(seen); watch 24
check "A4: much brighter (400 lx): it glides up to full" \
      'len(a) >= 24 and a[-1]["at"] > 0.97 and max(abs(a[i]["at"] - a[i-1]["at"]) for i in range(1, len(a))) < 0.2'

mark=$(seen); step do:autoBrightness:setAt:0.5; watch 8
check "A5: set by hand in automatic mode (0.5 at 400 lx): that holds for this light" \
      'len(a) >= 8 and n["ref"] == [400, 0.5] and all(abs(x["at"] - 0.5) < 0.006 for x in a)'

mark=$(seen); step do:brightnessMode:tap:1; lux 25; watch 10
check "A6: by hand (Von Hand): the light changes, the brightness stays" \
      'len(a) >= 10 and not n["active"] and all(abs(x["at"] - 0.5) < 0.006 for x in a)'

app_stop "the checks are done"
app_wait
