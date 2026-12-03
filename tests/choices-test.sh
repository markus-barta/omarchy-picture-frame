#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The frame's own night hours and night brightness are among the choices it
# offers (as on the tablet: 21-7 and 0 from an earlier version), and the show
# goes on from the photo last on screen after a start. Own settings, state,
# stand-in backlight; the photos are only read.
# usage: choices-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: choices-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/choices-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1771 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
# the photo last on screen: the 40th of the folder, or the middle one in a smaller folder
jpgs=$(ls "$P"/*.jpg | wc -l)
pick=$(( jpgs >= 40 ? 40 : (jpgs + 1) / 2 ))
last=$(ls "$P"/*.jpg | sed -n "${pick}p" | xargs basename | sed 's/\.jpg$//')
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nnight=21-7\nnightLevel=0\nnightStyle=dark\nbrightnessScale=2\nlastShown=%s\n' "$last" > $R/config/picture-frame/frame.conf
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"; }
look() {
    python3 - "$R/remote/state.json" "$1" "$2" "$last" <<'PY'
import json, sys
s = json.load(open(sys.argv[1])); last = sys.argv[4]
ok = eval(sys.argv[3])
print("%s %s  | night %r of %r | night_brightness %r of %r | photo %s | ignored %r" % ("ok  " if ok else "FAIL", sys.argv[2],
      s["settings"].get("night"), s["choices"].get("night"), s["settings"].get("night_brightness"), s["choices"].get("night_brightness"),
      (s["photo"] or {}).get("id", "")[:8], s.get("ignored")))
PY
}
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
    timeout 40 qml6 harness.qml -- app=$app out=$R/out size=1024x768 limit=30 steps=photo,photo,photo,settings,settings,$(printf 'photo,%.0s' $(seq 1 22))photo \
    photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state > $R/run.log 2>&1 ) &
A=$!
sleep 6
look "C1: the night hours 21-7 (no preset) are offered and told, among the presets in evening order" \
     's["settings"].get("night") == "21-7" and s["choices"].get("night") == ["off", "21-6", "21-7", "22-7", "23-7", "23-8"]'
look "C2: the night brightness 0 (no preset) is offered and told" \
     's["settings"].get("night_brightness") == 0 and s["choices"].get("night_brightness") == [0, 0.05, 0.1, 0.2, 0.3]'
look "C3: after the start, the photo last on screen" 's["photo"]["id"] == last'
hand '{"form":3,"for":"c","seq":1,"commands":[]}'; sleep 2.4
hand '{"form":3,"for":"c","seq":2,"commands":[{"id":"c1","name":"set","by":'$(soon)',"args":{"night":"21-7","night_brightness":0}}]}'
sleep 3
look "C4: the frame's own values set from outside: taken, nothing ignored" 's.get("ignored") == [] and "c1" in s.get("done", [])'
hand '{"form":3,"for":"c","seq":3,"commands":[{"id":"c2","name":"set","by":'$(soon)',"args":{"night":"22-7","night_brightness":0.1}}]}'
sleep 3
look "C5: presets chosen: the own values leave the choices" \
     's["settings"].get("night") == "22-7" and "21-7" not in s["choices"]["night"] and s["choices"]["night_brightness"] == [0.05, 0.1, 0.2, 0.3] and s["settings"]["night_brightness"] == 0.1'
grep -q "^lastShown=" $R/config/picture-frame/frame.conf && echo "ok   C6: the photo on screen is kept in the settings ($(grep '^lastShown=' $R/config/picture-frame/frame.conf | cut -c1-20)...)" || echo "FAIL C6: lastShown not kept"
wait $A
ls $R/out | head -3
grep -i -E 'error|undefined|cannot|TypeError' $R/run.log | sort | uniq -c | head -4
echo "test folder: $R"
