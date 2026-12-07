#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Automatic brightness: the brightness follows the room's light from where it
# was last set by hand (the square root of the light's change), smoothed over
# the pace chosen, never in a jump; small changes of the light are let be;
# set by hand in automatic mode, that brightness holds for the light then;
# by hand ("Von Hand") it does not follow; set from the server or all the
# way down, it still behaves. Reads what it does (look:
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
# until_seen <n>: waits (at most 10 s) until n looks have been logged; last_at: the last one's brightness
until_seen() { local end=$((SECONDS + 10)); until [ "$(seen)" -ge "$1" ]; do [ $SECONDS -ge $end ] && return 1; sleep 0.05; done; }
last_at() { grep "harness: look autoBrightness " "$log" | tail -1 | sed 's/.*harness: look autoBrightness //' | python3 -c 'import json, sys; print(json.load(sys.stdin)["at"])'; }
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"; }

# the first inbox after a start is taken as done: one without commands first
hand '{"form":3,"for":"a","seq":1,"commands":[]}'
app_hold run $log 180 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P battery=$R/battery backlight=$R/backlight light=$R/light remote=$R/remote state=$R/state

mark=$(seen); watch 4
check "A1: on at the start: the brightness found (0.716) is the one wanted at this light (100 lx)" \
      'len(a) >= 4 and n["active"] and n["ref"] == [100, 0.716] and abs(n["at"] - 0.716) < 0.005'

lux 25
mark=$(seen); watch 8; step bar; watch 28
check "A2: a quarter of the light: it glides down to about half (0.363), never in a jump, also when the bar opens on the way" \
      'len(a) >= 36 and abs(a[-1]["at"] - 0.363) < 0.008 and all(a[i]["at"] <= a[i-1]["at"] + 0.001 for i in range(1, len(a))) and max(abs(a[i]["at"] - a[i-1]["at"]) for i in range(1, len(a))) < 0.2 and any(0.42 < x["at"] < 0.68 for x in a)'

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

# back to automatic: the brightness then (0.5) is the one wanted at this light (25 lx)
mark=$(seen); step do:brightnessMode:tap:0; watch 6
check "A7: switched on again: it starts from the brightness then, at the light then" \
      'len(a) >= 6 and n["active"] and n["ref"] == [25, 0.5] and all(abs(x["at"] - 0.5) < 0.006 for x in a)'

# the server sets 0.3: set by hand, it holds at this light
mark=$(seen); hand '{"form":3,"for":"a","seq":2,"commands":[{"id":"b1","name":"set","by":'$(soon)',"args":{"brightness":0.3}}]}'; watch 10
check "A8: set from the server (0.3): it holds, it is not glided back" \
      'len(a) >= 10 and n["ref"] == [25, 0.3] and abs(n["at"] - 0.3) < 0.006 and all(abs(x["at"] - 0.3) < 0.006 for x in a[4:])'

# all the way down by hand, then much brighter: it still answers the light
mark=$(seen); step do:autoBrightness:setAt:0; watch 6
check "A9: set all the way down: it holds there, wanted at this light" \
      'len(a) >= 6 and n["ref"] == [25, 0] and n["at"] == 0'
lux 400
mark=$(seen); watch 24
check "A10: then 16 times the light: it still rises" \
      'len(a) >= 24 and a[-1]["at"] > 0.05'

# the server sends the brightness it has now, while the light changes: it holds
mark=$(seen); step do:autoBrightness:setAt:0.5; watch 6
check "A11a: set by hand (0.5 at 400 lx)" 'len(a) >= 6 and n["ref"] == [400, 0.5] and abs(n["at"] - 0.5) < 0.006'
lux 100; hand '{"form":3,"for":"a","seq":3,"commands":[{"id":"b2","name":"set","by":'$(soon)',"args":{"brightness":0.5}}]}'
mark=$(seen); watch 16
# (the frame reads its inbox now and then: the light may drop a glide step before the command is read)
check "A11: the server sends the brightness it has (0.5) as the light drops: it holds at the new light" \
      'len(a) >= 16 and n["ref"] == [100, 0.5] and all(abs(x["at"] - 0.5) < 0.08 for x in a) and all(abs(x["at"] - 0.5) < 0.006 for x in a[6:])'

# "night now" with the bar just opened, while a glide below the floor is under
# way: the night keeps the brightness reached, not the one last kept (0.3), and
# the wake brings it back
mark=$(seen); step do:autoBrightness:setAt:0.3; watch 6
check "C3a: set by hand below the floor (0.3 at 100 lx)" 'len(a) >= 6 and n["ref"] == [100, 0.3] and abs(n["at"] - 0.3) < 0.006'
lux 400
# Mid-glide by what the frame shows, not by the clock (a busy runner glides
# further in the same time): one look at a time until the brightness is past
# 0.36, then "night now" at once.
mark=$(seen)
for look in $(seq 1 40); do
    step wait:0.25 look:autoBrightness
    until_seen $((mark + look)) || break
    awk -v at="$(last_at)" 'BEGIN { exit !(at > 0.36) }' && break
done
mark=$(seen); step look:autoBrightness do:autoBrightness:nightNowRead; watch 6; step do:autoBrightness:wake; watch 3
check "C3: night now mid-glide below the floor, the backlight read during the fade: the night keeps the brightness reached, and the wake brings it back" \
      'len(a) >= 10 and 0.36 < a[0]["at"] < 0.55 and a[6]["black"] > 0.36 and abs(a[6]["black"] - a[0]["at"]) < 0.08 and min(x["at"] for x in a[7:]) > a[6]["black"] - 0.006'
lux 100

# switched off in the middle of a glide up from below the floor: the brightness
# stays where it was, also when the bar opens (its veil is kept as set)
mark=$(seen); step do:autoBrightness:setAt:0.3; watch 6
check "C2a: set by hand below the floor (0.3 at 100 lx)" 'len(a) >= 6 and n["ref"] == [100, 0.3] and abs(n["at"] - 0.3) < 0.006'
lux 400
mark=$(seen); watch 4; step do:brightnessMode:tap:1; watch 3; step bar; watch 6
check "C2: switched off mid-glide (on its way up): it stays there, also when the bar opens" \
      'len(a) >= 13 and not n["active"] and a[-1]["at"] > 0.32 and max(x["at"] for x in a[-8:]) - min(x["at"] for x in a[-8:]) < 0.006'

# a battery reading that changes percent and status at once never passes through "critical"
printf 'POWER_SUPPLY_STATUS=Discharging\nPOWER_SUPPLY_CAPACITY=6\n' > "$R/battery/uevent"
mark=$(seen); step bar; watch 3
check "C1a: 6 %, discharging: not critical, the bar open" 'len(a) >= 3 and not n["critical"] and n["osd"] == "bar"'
printf 'POWER_SUPPLY_STATUS=Charging\nPOWER_SUPPLY_CAPACITY=5\n' > "$R/battery/uevent"
mark=$(seen); step bar; watch 3
check "C1: then 5 %, charging in one reading: never critical on the way (the bar stays open)" \
      'len(a) >= 3 and not any(x["critical"] for x in a) and n["osd"] == "bar"'

app_stop "the checks are done"
app_wait

# Over a restart: set by hand (0.3) by hand ("Von Hand"), switched to automatic while
# no sensor answers (the anchor is due, not taken), then started again with a sensor:
# it takes 0.3 at that light, not the anchor kept from before (0.716 at 100 lx).
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\nbrightnessAuto=false\nbrightnessPace=2\nautoRefLux=100\nautoRefAt=0.716\n' > $R/config/picture-frame/frame.conf
mkdir -p "$R/light2"
: > "$R/more"; log=$R/run-b1.log
app_hold run-b1 $log 60 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P battery=$R/battery backlight=$R/backlight light=$R/light2 remote=$R/remote state=$R/state
mark=0; step do:autoBrightness:setAt:0.3 do:brightnessMode:tap:0; watch 6
check "B1a: no sensor: switched on, the anchor waits" 'len(a) >= 6 and not n["active"] and abs(n["at"] - 0.3) < 0.006'
app_stop "the first run is done"
app_wait
grep -q '^autoNeeded=true' $R/config/picture-frame/frame.conf && grep -q '^autoDay=0.3$' $R/config/picture-frame/frame.conf && echo "ok   B1b: the wish (0.3) and that its light is due are kept in the settings" || echo "FAIL B1b: the wish (0.3) and that its light is due are kept in the settings  | $(grep -E '^(autoNeeded|autoDay|brightnessAuto)' $R/config/picture-frame/frame.conf | tr '\n' ' ')"
lux 100
: > "$R/more"; log=$R/run-b2.log
app_hold run-b2 $log 60 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P battery=$R/battery backlight=$R/backlight light=$R/light remote=$R/remote state=$R/state
mark=0; watch 12
check "B1: started again with a sensor: it takes 0.3 at this light, not the anchor from before" \
      'len(a) >= 12 and n["active"] and n["ref"] == [100, 0.3] and all(abs(x["at"] - 0.3) < 0.006 for x in a)'
app_stop "the checks are done"
app_wait
