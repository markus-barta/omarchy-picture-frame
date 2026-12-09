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
# it ends by itself after its steps
app_start run $R/run.log 340 app=$app out=$R/out size=1024x768 shots=0 steps=$steps \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
# after the second bar (about 4 min in): on battery, discharging
for i in $(seq 1 1440); do [ $(grep -c 'state at bar' $R/run.log 2>/dev/null) -ge 2 ] && break; kill -0 $app_pid 2>/dev/null || break; sleep 0.25; done
touch $R/discharge; wait $F; battery Discharging 39 1990000 400000
app_wait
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
CONFIG=$R/config2 app_run run2 $R/run2.log 30 app=$app out=$R/out2 size=1024x768 steps=photo,bar \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote2 state=$R/state2
line=$(grep 'state at bar' $R/run2.log | sed 's/.* | bar line: //; s/ | next_ms.*//')
case "$line" in *nächstes*) echo "FAIL L5: a 30-second wait: no next time in the bar  | $line";; "") echo "FAIL L5: no bar line";; *) echo "ok   L5: a 30-second wait: no next time in the bar  | $line";; esac
echo "pictures: $R/out2"
# L6-L8: the gauge says "Charging" but the charge falls 4000 every 10 s (the
# screen takes more than the cable gives): after a minute and a half still
# "lädt", after four minutes "lädt nicht" and no time to full; then it rises
# 8000 every 10 s, and a minute and a half later it says "lädt" again.
mkdir -p $R/battery3 $R/out3 $R/config3/picture-frame $R/remote3 $R/state3
battery3() { printf 'POWER_SUPPLY_STATUS=Charging\nPOWER_SUPPLY_CAPACITY=40\nPOWER_SUPPLY_CHARGE_FULL=5000000\nPOWER_SUPPLY_CHARGE_NOW=%s\nPOWER_SUPPLY_CURRENT_NOW=300000\n' "$1" > "$R/battery3/uevent.new" && mv "$R/battery3/uevent.new" "$R/battery3/uevent"; }
battery3 2000000
printf '[General]\nauto=true\nrotation=%s\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\n' $rot > $R/config3/picture-frame/frame.conf
# falls until the mark to rise, then rises; it stops at the mark to end
( c=2000000; for i in $(seq 1 600); do sleep 1; [ -f $R/end3 ] && break; [ $((i % 10)) = 0 ] || continue
  if [ -f $R/rise3 ]; then c=$((c + 8000)); else c=$((c - 4000)); fi; battery3 $c; done ) &
F3=$!
steps3="bar,$(printf 'photo,%.0s' $(seq 1 50))bar,$(printf 'photo,%.0s' $(seq 1 85))bar,$(printf 'photo,%.0s' $(seq 1 50))bar"
CONFIG=$R/config3 app_start run3 $R/run3.log 480 app=$app out=$R/out3 size=1024x768 shots=0 steps=$steps3 \
    photos=$P battery=$R/battery3 backlight=$R/backlight names=A,B remote=$R/remote3 state=$R/state3
# after the third bar (about 4 min in): the charge rises
for i in $(seq 1 1440); do [ $(grep -c 'state at bar' $R/run3.log 2>/dev/null) -ge 3 ] && break; kill -0 $app_pid 2>/dev/null || break; sleep 0.25; done
touch $R/rise3
app_wait
touch $R/end3; wait $F3 2>/dev/null
python3 - $R/run3.log <<'PY3'
import sys
bars = [line.split(" | bar line: ")[1].split(" | next_ms")[0].strip() for line in open(sys.argv[1]) if "state at bar" in line and " | bar line: " in line]
def say(ok, what, line): print("%s %s  | %s" % ("ok  " if ok else "FAIL", what, line))
if len(bars) < 4:
    print("FAIL L6: the bar was not opened four times (%d)" % len(bars)); sys.exit()
say("lädt" in bars[1] and "lädt nicht" not in bars[1], "L6: charging, the charge falling for a minute and a half: still \"lädt\"", bars[1])
say("lädt nicht" in bars[2] and "voll in" not in bars[2], "L7: \"Charging\" but the charge fell for four minutes: \"lädt nicht\", no time to full", bars[2])
say("lädt" in bars[3] and "lädt nicht" not in bars[3], "L8: the charge rising again for a minute and a half: \"lädt\" again", bars[3])
PY3
grep -i -E 'error|TypeError|undefined' $R/run.log $R/run2.log $R/run3.log | sort | uniq -c | head -3
