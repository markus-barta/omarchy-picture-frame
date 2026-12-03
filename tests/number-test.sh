#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The photo number from the server: a choice like the e-ink frame's, reported
# back, a value it does not have ignored. Without a screen; own settings and state.
# usage: number-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: number-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/num-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/out" "$R/backlight"
echo 1771 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf '[General]\nauto=false\nrotation=0\nshuffle=true\ndate=day\nseconds=30\nfill=false\nnight=off\n' > $R/config/picture-frame/frame.conf
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"; }
look() {
    python3 - "$R/remote/state.json" "$1" "$2" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
ok = eval(sys.argv[3])
print("%s %s  | number %r | choices %r | ignored %r" % ("ok  " if ok else "FAIL", sys.argv[2],
      s["settings"].get("number"), s.get("choices", {}).get("number"), s.get("ignored")))
PY
}
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
    timeout 30 qml6 harness.qml -- app=$app out=$R/out size=1024x768 shots=0 limit=26 steps=$(printf 'photo,%.0s' $(seq 1 26))photo \
    photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state > $R/run.log 2>&1 ) &
A=$!
sleep 4
look "N0: off at first, the choices offered as the e-ink frame's" 's["settings"].get("number") == "off" and s.get("choices", {}).get("number") == ["off", "x", "x/y"]'
hand '{"form":3,"for":"t","seq":1,"commands":[]}'; sleep 2.4
hand '{"form":3,"for":"t","seq":2,"commands":[{"id":"n1","name":"set","by":'$(soon)',"args":{"number":"x/y"}}]}'
sleep 3
look "N1: set to x/y from outside: reported, nothing ignored" 's["settings"].get("number") == "x/y" and s.get("ignored") == [] and "n1" in s.get("done", [])'
hand '{"form":3,"for":"t","seq":3,"commands":[{"id":"n2","name":"set","by":'$(soon)',"args":{"number":"y"}}]}'
sleep 3
look "N2: a value it does not have: ignored, the setting stays" 's["settings"].get("number") == "x/y" and "number" in s.get("ignored", [])'
grep -q '^number=x/y' $R/config/picture-frame/frame.conf && echo "ok   N3: kept in the settings file" || echo "FAIL N3: not in the settings file"
wait $A
grep -i -E 'error|undefined|cannot' $R/run.log | sort | uniq -c | head -4
echo "test folder: $R"
