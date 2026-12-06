#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The settings sheet's controls in the look of the server's frame settings:
# the interval, the wake and the slow zoom's time as dots on a line with
# "Eigene" (custom) at the end (while the show stands still, the interval's
# Eigene sets it going at the time in force), the night as a switch with a
# band from noon to noon above its hours, the night's brightness as a
# slider. The test taps
# them as a finger would (through the harness's do: steps, which call what a
# tap calls), reads what they show (look:) and what the frame tells
# (state.json); values from outside come through the inbox, as from the
# server. Own settings, state, stand-in backlight; the photos are only read.
# usage: sheet-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: sheet-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/sheet-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1771 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nnight=off\nnightLevel=0.1\nnightStyle=dim\nnightWake=10\nmotion=true\nmotionTime=full\nbrightnessScale=2\n' > $R/config/picture-frame/frame.conf
: > "$R/more"
seq=0
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"; }
# set <id> <args json>: settings from outside, as the server sends them
set_() {
    seq=$((seq + 1))
    hand '{"form":3,"for":"k","seq":'$seq',"commands":[{"id":"'$1'","name":"set","by":'$(soon)',"args":'$2'}]}'
}
# step <harness step>...: what the test does next on the sheet
step() { printf '%s\n' "$@" >> "$R/more"; }
looks() { local n; n=$(grep -c 'harness: look ' "$R/run.log" 2>/dev/null); echo "${n:-0}"; }
# check <name> <python expression>: waits up to 20 s for it to hold. In it:
#   st   the settings in state.json     s  all of state.json
#   lk   name -> what that item showed at its last look: since the mark
#   kept(key)  the value in the settings file
check() {
    python3 - "$R/remote/state.json" "$R/config/picture-frame/frame.conf" "$R/run.log" "$mark" "$1" "$2" <<'PY'
import json, re, sys, time
state, conf_file, log, mark, name, expr = sys.argv[1:7]
mark = int(mark)
def kept(key):
    found = re.search(r"^%s=(.*)$" % key, open(conf_file).read(), re.M)
    return found.group(1) if found else None
end = time.monotonic() + 20
ok, s, st, lk, why = False, {}, {}, {}, ""
while True:
    try:
        s = json.load(open(state)); st = s["settings"]
        lk = {}
        seen = [line for line in open(log, errors="replace") if "harness: look " in line]
        for line in seen[mark:]:
            item, shown = line.rstrip("\n").split("harness: look ", 1)[1].split(" ", 1)
            lk[item] = None if shown == "none" else json.loads(shown)
        ok = bool(eval(expr))
        why = ""
    except Exception as error:
        ok, why = False, " | %s: %s" % (type(error).__name__, error)
    if ok or time.monotonic() > end:
        break
    time.sleep(0.25)
shown = {key: st.get(key) for key in ("interval", "night", "night_wake", "night_brightness", "motion_time")}
print("%s %s  | %s | looks %s%s" % ("ok  " if ok else "FAIL", name, json.dumps(shown), json.dumps(lk), why))
PY
}

app_hold run $R/run.log 170 app=$app out=$R/out size=1024x768 steps=settings more=$R/more \
    photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
sleep 6
hand '{"form":3,"for":"k","seq":0,"commands":[]}'; sleep 2.4

# ---- the interval: dots on a line, "Eigene" at the end ----
mark=$(looks); step do:paceLine:tap:4 look:paceLine
check "K1: the dot \"30 s\" tapped: the interval is 30 s and the show runs; that dot is picked, not Eigene" \
      'st["interval"] == 30 and s["playing"] is True and lk["paceLine"]["picked"] == 4 and lk["paceLine"]["custom"] is False and lk["paceLine"]["stepper"] is False'
mark=$(looks); step do:paceLine:tap:custom look:paceLine
check "K2: \"Eigene\" tapped: it is picked and its stepper opens at the interval in force, 30 s; nothing changes yet" \
      'st["interval"] == 30 and lk["paceLine"]["picked"] == 9 and lk["paceLine"]["custom"] is True and lk["paceLine"]["stepper"] is True and lk["paceLine"]["shows"] == "30 s"'
mark=$(looks); step do:paceLine:enter:45 look:paceLine
check "K3: 45 s with Eigene's stepper: the interval is 45 s, kept, and it shows as Eigene at 45 s" \
      'st["interval"] == 45 and kept("seconds") == "45" and lk["paceLine"]["picked"] == 9 and lk["paceLine"]["custom"] is True and lk["paceLine"]["shows"] == "45 s"'
mark=$(looks); step do:paceLine:stepBy:1 look:paceLine
check "K4: the stepper's + once: 46 s" 'st["interval"] == 46 and lk["paceLine"]["shows"] == "46 s"'
mark=$(looks); step do:paceLine:enter:2 look:paceLine
check "K5: a number below the least (2 s) is kept within the range: 5 s, Eigene still picked" \
      'st["interval"] == 5 and lk["paceLine"]["picked"] == 9 and lk["paceLine"]["custom"] is True'
mark=$(looks); step do:paceLine:tap:6 look:paceLine
check "K6: the dot \"2 min\" after Eigene: 120 s, that dot picked, the stepper closed" \
      'st["interval"] == 120 and lk["paceLine"]["picked"] == 6 and lk["paceLine"]["stepper"] is False'

# ---- custom values from outside ----
set_ k1 '{"interval":75,"night_wake":15,"motion_time":25}'
sleep 3
mark=$(looks); step look:paceLine look:wakeLine look:rideLine
check "K7: values from outside that are none of the presets (75 s, 15 min, 25 s) show as Eigene picked, with their values" \
      'st["interval"] == 75 and st["night_wake"] == 15 and st["motion_time"] == 25 and s.get("ignored") == [] and lk["paceLine"]["picked"] == 9 and lk["paceLine"]["custom"] is True and lk["paceLine"]["shows"] == "1 min 15 s" and lk["wakeLine"]["picked"] == 4 and lk["wakeLine"]["shows"] == "15 min" and lk["rideLine"]["picked"] == 5 and lk["rideLine"]["shows"] == "25 s"'
# Paused with a time that is none of the presets: "Eigene" goes on at that time,
# as the extra choice for it did before the dots.
mark=$(looks); step do:paceLine:tap:0 look:paceLine
check "K8: the dot \"Aus\": the show stands still at 75 s, Aus picked" \
      's["playing"] is False and st["interval"] == 75 and lk["paceLine"]["picked"] == 0 and lk["paceLine"]["stepper"] is False'
mark=$(looks); step do:paceLine:tap:custom look:paceLine
check "K9: \"Eigene\" while it stands still: the show goes on at 75 s, Eigene picked at 1 min 15 s" \
      's["playing"] is True and st["interval"] == 75 and lk["paceLine"]["picked"] == 9 and lk["paceLine"]["custom"] is True and lk["paceLine"]["shows"] == "1 min 15 s"'
set_ k2 '{"interval":20}'
sleep 3
mark=$(looks); step look:paceLine
check "K10: a preset from outside (20 s) shows as its dot" 'st["interval"] == 20 and lk["paceLine"]["picked"] == 3 and lk["paceLine"]["custom"] is False'
mark=$(looks); step do:paceLine:tap:0 do:paceLine:tap:custom look:paceLine
check "K11: Aus, then \"Eigene\" at the preset 20 s: the show goes on at 20 s, and Eigene stays picked with its stepper at 20 s" \
      's["playing"] is True and st["interval"] == 20 and lk["paceLine"]["picked"] == 9 and lk["paceLine"]["stepper"] is True and lk["paceLine"]["shows"] == "20 s"'

# ---- the wake and the slow zoom's time ----
mark=$(looks); step do:wakeLine:tap:3 look:wakeLine
check "K12: the wake's dot \"Früh\": the wake lasts until the morning" 'st["night_wake"] == "morning" and lk["wakeLine"]["picked"] == 3 and lk["wakeLine"]["custom"] is False'
mark=$(looks); step motion do:rideLine:tap:3 look:rideLine settings
check "K13: the slow zoom's dot \"Halb\": half of the time a photo is shown" 'st["motion_time"] == "half" and lk["rideLine"]["picked"] == 3 and lk["rideLine"]["custom"] is False'

# ---- the night: a switch, a band from noon to noon, the hours ----
mark=$(looks); step look:nightBand look:nightTimes
check "K14: the night off: the band is dim and shows 23-7, the night the switch turns on (start 0.4583, end 0.7917)" \
      'st["night"] is None and lk["nightBand"] == {"start": 0.4583, "end": 0.7917, "parts": [[0.4583, 0.7917]], "on": False} and lk["nightTimes"]["value"] == "23-7"'
mark=$(looks); step do:nightSwitch:flipped:true look:nightBand
check "K15: the switch on: the night is 23:00 to 07:00, lit on the band" \
      'st["night"] == {"start": "23:00", "end": "07:00"} and lk["nightBand"]["on"] is True'
mark=$(looks); step do:nightTimes:tap:1 look:nightBand look:nightTimes
check "K16: the hours 22–7 tapped: the night is 22:00 to 07:00, lit from 0.4167 to 0.7917 of the band" \
      'st["night"] == {"start": "22:00", "end": "07:00"} and kept("night") == "22-7" and lk["nightBand"] == {"start": 0.4167, "end": 0.7917, "parts": [[0.4167, 0.7917]], "on": True} and lk["nightTimes"]["value"] == "22-7"'
set_ k3 '{"night":{"start":"23:00","end":"12:00"}}'
sleep 3
mark=$(looks); step look:nightBand look:nightTimes
check "K17: a night ending at 12:00 (from outside) ends at the band's right end: lit from 0.4583 to 1, and its hours show as a choice" \
      'st["night"] == {"start": "23:00", "end": "12:00"} and lk["nightBand"] == {"start": 0.4583, "end": 1, "parts": [[0.4583, 1]], "on": True} and lk["nightTimes"]["value"] == "23-12" and lk["nightTimes"]["picked"] >= 0'
set_ k4 '{"night":{"start":"10:00","end":"14:00"}}'
sleep 3
mark=$(looks); step look:nightBand
check "K18: a night over noon (10:00 to 14:00) is lit in two pieces, at both ends of the band" \
      'st["night"] == {"start": "10:00", "end": "14:00"} and lk["nightBand"]["parts"] == [[0.9167, 1], [0, 0.0833]]'
mark=$(looks); step do:nightSwitch:flipped:false look:nightBand
check "K19: the switch off: no night; the band is dim and keeps showing 10:00 to 14:00" \
      'st["night"] is None and kept("night") == "off" and lk["nightBand"]["on"] is False and lk["nightBand"]["start"] == 0.9167'
mark=$(looks); step do:nightSwitch:flipped:true
check "K20: the switch on again: the night it showed, 10:00 to 14:00" 'st["night"] == {"start": "10:00", "end": "14:00"}'

# ---- the night's brightness: a slider with its value ----
mark=$(looks); step do:nightLevel:enter:0.23 look:nightLevel
check "K21: the slider at 0.23: the night's brightness is 0.23, shown as 23 %" \
      'st["night_brightness"] == 0.23 and lk["nightLevel"]["shows"] == "23 %"'

# Pictures of the sheet with Eigene open and the night on, for a look.
step do:paceLine:tap:custom settings
sleep 6
app_stop "the checks are through"
app_wait
# The new controls must run without QML errors.
errors=$(grep -E 'TypeError|ReferenceError|Binding loop|Unable to assign|is not a function|Cannot read' $R/run.log | grep -c -E 'DotLine|NightBand|ValueSlider|Segmented|Stepper|SettingRow|Toggle|Main\.qml')
if [ "$errors" = 0 ]; then echo "ok   K22: no QML errors from the sheet's controls"; else echo "FAIL K22: $errors QML errors from the sheet's controls"; fi
grep -E 'TypeError|ReferenceError|Binding loop|Unable to assign|is not a function|Cannot read|harness: do ' $R/run.log | sort | uniq -c | head -8
echo "test folder: $R"
