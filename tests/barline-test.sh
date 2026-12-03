#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The bar's quiet line, as on the e-ink frame: when the next photo comes
# ("nächstes um HH:MM", for a wait of a minute or more), and while charging
# the time to full once the charge has risen for three minutes. Own
# settings, state, stand-in battery and backlight; output on the disk.
# usage: barline-test.sh <app folder> [rotation]     (folders: see frame-env.sh)
app=$(cd "${1:?usage: barline-test.sh <app folder> [rotation]}" && pwd) || exit 1
rot=${2:-90}
. "$(dirname "$0")/frame-env.sh"
R=$T/barline-$$-$rot; mkdir -p $R/config/picture-frame $R/backlight $R/state $R/remote $R/battery $R/out $R/out2 $R/config2/picture-frame $R/remote2 $R/state2
echo 1465 > $R/backlight/brightness; echo 2047 > $R/backlight/max_brightness
battery() { printf 'POWER_SUPPLY_STATUS=%s\nPOWER_SUPPLY_CAPACITY=%s\nPOWER_SUPPLY_CHARGE_FULL=5000000\nPOWER_SUPPLY_CHARGE_NOW=%s\nPOWER_SUPPLY_CURRENT_NOW=%s\n' "$1" "$2" "$3" "$4" > "$R/battery/uevent.new" && mv "$R/battery/uevent.new" "$R/battery/uevent"; }
battery Charging 40 2000000 900000
printf '[General]\nauto=true\nrotation=%s\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\n' $rot > $R/config/picture-frame/frame.conf
# the charge rises 4000 every 10 s: 24000 a minute, so from about 2 000 000 of 5 000 000 the full is about two hours away.
# It stops within a second of the mark to discharge: the third bar comes about 8 s after the second.
( c=2000000; for i in $(seq 1 400); do sleep 1; [ -f $R/discharge ] && break; [ $((i % 10)) = 0 ] || continue; c=$((c + 4000)); battery Charging 40 $c 900000; done ) &
F=$!
steps="bar,$(printf 'photo,%.0s' $(seq 1 135))bar,photo,photo,photo,photo,bar"
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
    timeout 350 qml6 harness.qml -- app=$app out=$R/out size=1024x768 shots=0 limit=340 steps=$steps \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote state=$R/state > $R/run.log 2>&1 ) &
A=$!
# after the second bar (about 4 min in): on battery, discharging
for i in $(seq 1 1440); do [ $(grep -c 'state at bar' $R/run.log 2>/dev/null) -ge 2 ] && break; kill -0 $A 2>/dev/null || break; sleep 0.25; done
touch $R/discharge; wait $F; battery Discharging 39 1990000 400000
wait $A
python3 - $R/run.log $R/remote/state.json <<'PY'
import sys, re, json, time
bars = [line.split(" | bar line: ")[1] for line in open(sys.argv[1]) if "state at bar" in line and " | bar line: " in line]
nexts = [line.split(" | next_ms: ")[1].strip() for line in open(sys.argv[1]) if "state at bar" in line and " | next_ms: " in line]
def say(ok, what, line): print("%s %s  | %s" % ("ok  " if ok else "FAIL", what, line.split(" | next_ms")[0].strip()))
if len(bars) < 3:
    print("FAIL the bar was not opened three times (%d)" % len(bars)); sys.exit()
hm = time.strftime("%H:%M", time.localtime(int(float(nexts[0])) / 1000)) if float(nexts[0]) > 0 else None
say(hm is not None and ("nächstes um " + hm) in bars[0], "L1: a two-minute wait: \"nächstes um %s\" (from the time the state tells)" % hm, bars[0])
say("lädt" in bars[0] and "voll in" not in bars[0], "L2: charging for less than three minutes: \"lädt\", no time to full yet", bars[0])
say("lädt, voll in ca. 2 h" in bars[1], "L3: charging for four minutes at a rise of 24000 a minute from about 2 090 000 of 5 000 000: \"lädt, voll in ca. 2 h\"", bars[1])
say(re.search(r"Akku 39 % · noch ca\. [0-9,]+ (h|min)", bars[2]) is not None and "voll in" not in bars[2], "L4: on battery again: the time left, no time to full", bars[2])
PY
# L5: a wait of 30 s: no time for the next photo in the bar
printf '[General]\nauto=true\nrotation=%s\nshuffle=false\ndate=day\nseconds=30\nfill=false\nbrightnessScale=2\n' $rot > $R/config2/picture-frame/frame.conf
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config2 \
    timeout 40 qml6 harness.qml -- app=$app out=$R/out2 size=1024x768 limit=30 steps=photo,bar \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote2 state=$R/state2 > $R/run2.log 2>&1 )
line=$(grep 'state at bar' $R/run2.log | sed 's/.* | bar line: //; s/ | next_ms.*//')
case "$line" in *nächstes*) echo "FAIL L5: a 30-second wait: no next time in the bar  | $line";; "") echo "FAIL L5: no bar line";; *) echo "ok   L5: a 30-second wait: no next time in the bar  | $line";; esac
echo "pictures: $R/out2"
grep -i -E 'error|TypeError|undefined' $R/run.log $R/run2.log | sort | uniq -c | head -3
