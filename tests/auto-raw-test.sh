#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Real QML/worker/timer path with two fake IIO devices. No real sysfs writes.
# usage: auto-raw-test.sh <app folder> (folders: see frame-env.sh)
app=$(cd "${1:?usage: auto-raw-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/auto-raw-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/battery" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
battery() { printf 'POWER_SUPPLY_STATUS=%s\nPOWER_SUPPLY_CAPACITY=%s\n' "$1" "$2" > "$R/battery/uevent.new" && mv "$R/battery/uevent.new" "$R/battery/uevent"; }
sensor() {
    local dir="$R/light/iio:device$1"
    mkdir -p "$dir"
    # Each file replaced whole, like sysfs; the reader checks exposure twice.
    echo "$2" > "$dir/in_illuminance_input.new" && mv "$dir/in_illuminance_input.new" "$dir/in_illuminance_input"
    echo "$3" > "$dir/in_illuminance_both_raw.new" && mv "$dir/in_illuminance_both_raw.new" "$dir/in_illuminance_both_raw"
    echo "$4" > "$dir/in_illuminance_integration_time.new" && mv "$dir/in_illuminance_integration_time.new" "$dir/in_illuminance_integration_time"
    echo "$5" > "$dir/in_illuminance_calibscale.new" && mv "$dir/in_illuminance_calibscale.new" "$dir/in_illuminance_calibscale"
    echo 0 > "$dir/in_illuminance_ir_raw"
    echo ct821 > "$dir/name"
}
battery Charging 80
sensor 0 10 19000 0.1 1; sensor 4 3 5000 0.1 1
printf '[General]\nauto=false\nrotation=0\nshuffle=false\nseconds=120\nbrightnessScale=2\nbrightnessAuto=true\nbrightnessPace=2\nnight=off\n' > "$R/config/picture-frame/frame.conf"
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
log=$R/run.log
# Keep requesting observations until the named conditions hold (at most 60 s).
# Stability checks also observe a real time window, independent of how many
# looks a busy tablet manages. Only one look is outstanding at a time; a
# successful check consumes it before the next sensor scenario starts.
# a: this check's looks; n: latest; trail: preceding look + a (for step checks).
# The expression returns named conditions, all checked over the full trace.
# Optional third argument: seconds the conditions must keep holding.
check() {
    python3 - "$log" "$R/more" "$1" "$2" "${3:-0}" <<'PY'
import json, sys, time
log, more, name, expr, hold = sys.argv[1:]
prefix = "harness: look autoBrightness "
def looks():
    try:
        with open(log, errors="replace") as source:
            return [json.loads(line.split(prefix, 1)[1]) for line in source
                    if prefix in line and line.endswith("\n")]
    except FileNotFoundError:
        return []

previous = looks()
mark = len(previous)
before = previous[-1:]
end = time.monotonic() + 60
ok, a, n, why = False, [], None, "no look yet"
pending, holding = False, None
next_look, max_step = 0, 0
count = mark
while True:
    try:
        observed = looks()
        if len(observed) > count:
            count, pending = len(observed), False
            a = observed[mark:]
            n = a[-1]
            trail = before + a
            max_step = max((abs(right["at"] - left["at"])
                            for left, right in zip(trail, trail[1:])), default=0)
            conditions = eval(expr)
            failed = [key for key, passed in conditions.items() if not passed]
            why = "failed: " + ", ".join(failed) if failed else "observation window incomplete"
            if failed:
                holding = None
            elif holding is None:
                holding = time.monotonic()
            ok = not failed and time.monotonic() - holding >= float(hold)
    except Exception as error:
        why = "%s: %s" % (type(error).__name__, error)
        holding = None
    if ok or time.monotonic() > end:
        break
    if not pending and time.monotonic() >= next_look:
        with open(more, "a") as steps:
            steps.write("look:autoBrightness\n")
        pending = True
        next_look = time.monotonic() + 0.5
    time.sleep(0.05)
print("%s %s | %r%s" % ("ok  " if ok else "FAIL", name, n,
      " | %s; observations=%d; max_step=%s" % (why, len(a), max_step if a else "n/a") if not ok else ""))
PY
}
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
seqno=1
send() {
    seqno=$((seqno + 1))
    printf '{"form":3,"for":"a","seq":%s,"commands":[{"id":"r%s","name":"set","by":%s,"args":%s}]}' "$seqno" "$seqno" "$(soon)" "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"
}
printf '{"form":3,"for":"a","seq":1,"commands":[]}' > "$R/remote/inbox.json"
app_hold run "$log" 360 app="$app" out="$R/out" size=1024x768 shots=0 steps=photo more="$R/more" \
    photos="$P" battery="$R/battery" backlight="$R/backlight" light="$R/light" remote="$R/remote" state="$R/state"

check "R1: coarse lux uses the brighter raw sensor; German relative label" \
    '{"auto running": n["active"] and n["on"] and not n["needed"], "raw mode": n["mode"] == "raw", "brighter sensor": 18900 < n["light"] < 19000, "relative label": "Messbereich" in n["label"] and "lx" not in n["label"], "initial anchor": 18900 < n["ref"][0] < 19000, "initial brightness": abs(n["at"] - 0.716) < 0.006}'
python3 - "$R/remote/state.json" <<'PY'
import json, sys, time
end = time.monotonic() + 10
ok, why = False, "state not ready"
while True:
    try:
        with open(sys.argv[1]) as source:
            s = json.load(source)
        conditions = {"form 3": s["form"] == 3,
                      "auto capability": s["choices"].get("brightness_auto") == [False, True],
                      "auto setting": s["settings"].get("brightness_auto") is True,
                      "current brightness": abs(s["settings"]["brightness"] - 0.72) < 0.01}
        failed = [key for key, passed in conditions.items() if not passed]
        ok, why = not failed, "failed: " + ", ".join(failed)
    except (OSError, ValueError, KeyError) as error:
        why = str(error)
    if ok or time.monotonic() > end:
        break
    time.sleep(0.1)
print(("ok   " if ok else "FAIL ") + "R2: auto availability and current brightness use existing settings/capabilities" + (" | " + why if not ok else ""))
PY

sensor 0 10 19057 0.1 1
check "R3: stable raw noise does not flicker" '{"new reading": 18950 < n["light"] < 19057, "no flicker": max(x["at"] for x in trail) - min(x["at"] for x in trail) < 0.006}' 6
sensor 0 10 38114 0.2 1; sensor 4 3 10000 0.2 1
check "R4: integration-time change preserves the light and brightness" '{"normalized light": 18950 < n["light"] < 19057, "no flicker": max(x["at"] for x in trail) - min(x["at"] for x in trail) < 0.006}' 6
sensor 0 10 9528.5 0.1 0.5; sensor 4 3 2500 0.1 0.5
check "R5: channel-gain change preserves the light and brightness" '{"normalized light": 18950 < n["light"] < 19057, "no flicker": max(x["at"] for x in trail) - min(x["at"] for x in trail) < 0.006}' 6
sensor 0 3 5000 0.1 1; sensor 4 10 19000 0.1 1
check "R6: swapping the shaded sensor leaves the room light unchanged" '{"brighter sensor": 18900 < n["light"] < 19000, "same brightness": abs(n["at"] - 0.716) < 0.01}' 6
sensor 0 3 5000 0.1 1; sensor 4 3 5000 0.1 1
check "R7: both shaded: glides down, keeping the physical backlight floor" '{"target band (0.34, 0.4)": 0.34 < n["at"] < 0.4, "physical floor never crossed": all(x["raw"] >= round(2047 * x["floor"]) for x in trail), "every observed step < 0.2": max_step < 0.2}'
sensor 0 0 0 0.1 1; sensor 4 0 0 0.1 1
check "R8: zero: existing automatic minimum, no invalid target" '{"zero light": n["light"] == 0, "automatic minimum": 0.119 <= n["at"] <= 0.126}'
# Physical backlight is still at 55%: 35 counts are below its 35.2 allowance.
sensor 0 0 35 0.1 1; sensor 4 0 35 0.1 1
check "R9: dark-room screen leakage cannot raise the backlight" '{"zero light": n["light"] == 0, "brightness stays at minimum": all(0.119 <= x["at"] <= 0.126 for x in trail)}' 6
sensor 0 65535 34000 0.1 1; sensor 4 65535 34000 0.1 1
check "R10: saturation glides to bright, never wraps to darkness" '{"bright output": n["at"] > 0.99, "raw overflow": n["mode"] == "raw", "saturated light": 37800 < n["light"] < 38000, "every observed step < 0.2": max_step < 0.2}'
sensor 0 100.25 34000 0.1 1; sensor 4 100.25 34000 0.1 1
check "R11: usable calibrated lux returns with no brightness jump" '{"lux mode": n["mode"] == "lux", "calibrated reading": n["lux"] == 100.25, "lux label": "lx" in n["label"], "wish intact": abs(n["ref"][1] - 0.716) < 0.006, "capped glide": max_step < 0.2}' 6

# A newly found coarse sensor requires raw again; the calibrated sensors
# provide both units in that same sweep. Then return to room light.
sensor 0 100.25 34000 0.1 1; sensor 4 100.25 34000 0.1 1
sensor 1 3 5000 0.1 1; step call:searchLight
check "R11b: mixed sensors return to raw without losing the wish" '{"raw mode": n["mode"] == "raw", "wish intact": abs(n["ref"][1] - 0.716) < 0.006, "capped glide": max_step < 0.2}' 6

sensor 0 10 19000 0.1 1; sensor 4 10 19000 0.1 1
check "R11c: room light restores the original brightness wish" '{"raw mode": n["mode"] == "raw", "wish intact": abs(n["ref"][1] - 0.716) < 0.006, "room brightness": abs(n["at"] - 0.716) < 0.012}'

# A two-hour scheduled night window enclosing now, including across midnight.
window=$(python3 - <<'PY'
import datetime, json
now = datetime.datetime.now().replace(minute=0, second=0, microsecond=0)
print(json.dumps({"night": {"start": (now-datetime.timedelta(hours=1)).strftime("%H:%M"), "end": (now+datetime.timedelta(hours=1)).strftime("%H:%M")}, "night_style":"dim", "night_brightness":0.1}))
PY
)
send "$window"
check "R12: scheduled dim night retains priority and the daytime wish" '{"auto inactive": not n["active"], "night brightness": abs(n["at"] - 0.1) < 0.006, "daytime wish": abs(n["ref"][1] - 0.716) < 0.006}'
send '{"night":null}'
check "R13: night ends: auto resumes at the daytime brightness" '{"auto running": n["active"] and n["on"], "daytime brightness": abs(n["at"] - 0.716) < 0.012}'
battery Discharging 5
step bar
check "R14: low battery retains priority with the daytime wish intact" '{"low battery": n["critical"], "auto inactive": not n["active"], "daytime wish": abs(n["ref"][1] - 0.716) < 0.006}'
python3 - "$R/backlight/brightness" <<'PY'
import sys, time
end = time.monotonic() + 10
ok, raw = False, None
while True:
    try:
        with open(sys.argv[1]) as source:
            raw = int(source.read())
        ok = 0 < raw <= 2047 // 12
    except (OSError, ValueError):
        pass
    if ok or time.monotonic() > end:
        break
    time.sleep(0.1)
print(("ok   " if ok else "FAIL ") + "R15: Bitte laden uses its existing low backlight" + (" | expected 0 < raw <= 170; raw=%r" % raw if not ok else ""))
PY
battery Charging 80
step bar; send '{"brightness_auto":false}'
check "R16: remote manual mode keeps priority" '{"manual mode": not n["on"] and not n["active"], "battery recovered": not n["critical"]}' 6
sensor 0 10 0 0.1 1; sensor 4 10 0 0.1 1; sensor 1 0 0 0.1 1
# Manual mode stops the auto sensor timer; request a real worker sweep so
# this checks a changed reading without waiting for the minute history poll.
step call:readLight
check "R17: in manual mode light changes leave brightness alone" '{"zero light": n["light"] == 0, "no flicker": max(x["at"] for x in trail) - min(x["at"] for x in trail) < 0.006}' 6
app_stop "the checks are done"
app_wait
