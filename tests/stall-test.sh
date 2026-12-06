#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Files that wait on hardware never stall the slideshow. On the tablet the
# battery's uevent takes 0.2 to 0.3 s to read and a light sensor that has gone
# to sleep 0.5 s; read on the app's own thread, each froze taps and fades that
# long. Here both are named pipes that nobody writes until the checks are
# done: a read of either waits for as long as the test wants. The app must
# still take taps meanwhile (harness touch:, look:stageTouch), and once the
# pipes answer, the battery and the light come through.
# Own settings, state, stand-in backlight, battery and sensor; the photos are only read.
# usage: stall-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: stall-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/stall-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/battery" "$R/light/iio:device0" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\n' \
    > $R/config/picture-frame/frame.conf
mkfifo "$R/battery/uevent" "$R/light/iio:device0/in_illuminance_input"
printf 'OF_FULLNAME=/soc/i2c@0/light@29\n' > "$R/light/iio:device0/uevent"
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
looks() { local n; n=$(grep -c 'harness: look ' "$R/run.log" 2>/dev/null); echo "${n:-0}"; }
# The pipes answer, as often as they are read, while $R/feed is there.
feed() {
    touch "$R/feed"
    ( while [ -e "$R/feed" ]; do
          timeout 1 sh -c "printf 'POWER_SUPPLY_STATUS=Discharging\nPOWER_SUPPLY_CAPACITY=64\n' > '$R/battery/uevent'"
      done ) &
    ( while [ -e "$R/feed" ]; do
          timeout 1 sh -c "echo 182 > '$R/light/iio:device0/in_illuminance_input'"
      done ) &
}
# check <name> <python expression>: waits up to 20 s for it to hold. In it:
#   lk   label -> what look:<item>@label showed since the mark
check() {
    python3 - "$R/run.log" "$mark" "$1" "$2" <<'PY'
import json, sys, time
log, mark, name, expr = sys.argv[1:5]
mark = int(mark)
end = time.monotonic() + 20
ok, lk, why = False, {}, ""
while True:
    try:
        text = open(log, errors="replace").read()
        lk = {}
        seen = [line for line in text.splitlines() if "harness: look " in line]
        for line in seen[mark:]:
            item, shown = line.split("harness: look ", 1)[1].split(" ", 1)
            lk[item.split("@", 1)[-1]] = None if shown == "none" else json.loads(shown)
        ok = bool(eval(expr))
        why = ""
    except Exception as error:
        ok, why = False, " | %s: %s" % (type(error).__name__, error)
    if ok or time.monotonic() > end:
        break
    time.sleep(0.25)
print("%s %s  | looks %s%s" % ("ok  " if ok else "FAIL", name, json.dumps(lk), why))
PY
}

app_hold stall $R/run.log 90 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P battery=$R/battery backlight=$R/backlight light=$R/light remote=$R/remote state=$R/state

# The app reads the battery as it starts and the light every minute and
# whenever the bar opens: from here on, reads of both pipes are waiting.
mark=$(looks); step wait:2 look:stageTouch@start touch:stageTouch:0.5,0.5:0,0 wait:0.5 look:stageTouch@t1 \
                    touch:stageTouch:0.5,0.5:0,0 wait:0.5 look:stageTouch@t2
check "W1: with the battery and the light sensor not answering, a tap opens the bar and the next closes it" \
      'lk["start"]["osd"] == "" and lk["t1"]["osd"] == "bar" and lk["t2"]["osd"] == ""'
mark=$(looks); step touch:stageTouch:0.85,0.5:0,0 wait:1.5 look:stageTouch@t3
check "W2: still not answering: a tap on the right quarter brings the next photo" \
      'lk["t3"]["at"] == 2'
# Now the pipes answer; the bar opens again and shows what they said.
feed
mark=$(looks); step wait:1 touch:stageTouch:0.5,0.5:0,0 wait:3 look:barNote@note
check "W3: once they answer, the bar shows the battery (64 %) and the light (182 lx)" \
      '"Licht 182 lx" in lk["note"]["text"] and lk["note"]["meters"] == ["battery 0.64", "light 0.57"]'
app_stop "the checks are done"
app_wait
rm -f "$R/feed"
wait
