#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# What the server may set beyond the presets: any value within the ranges the
# frame tells (the interval, the night in quarter hours, the wake, the night's
# brightness, the slow zoom's time), the photo options (transition, slow zoom,
# the date at half strength, the time range and years), and the commands
# "night_now" and "sync". A value outside a range is not taken and is told as
# ignored. Own settings, state, stand-in backlight; the photos are only read.
# usage: settings-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: settings-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/settings-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1771 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf '[General]\nauto=true\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nnight=off\nnightLevel=0.1\nnightStyle=dark\nbrightnessScale=2\n' > $R/config/picture-frame/frame.conf
seq=0
soon() { awk '{ printf "%.3f", $1 + 20 }' /proc/uptime; }
hand() { printf '%s' "$1" > "$R/remote/inbox.new" && mv "$R/remote/inbox.new" "$R/remote/inbox.json"; }
# send <id> <name> [args json]: one command, then a moment for it to be taken and told
send() {
    seq=$((seq + 1))
    local args=${3:+,\"args\":$3}
    hand '{"form":3,"for":"s","seq":'$seq',"commands":[{"id":"'$1'","name":"'$2'","by":'$(soon)$args'}]}'
    sleep 3
}
look() {
    python3 - "$R/remote/state.json" "$R/config/picture-frame/frame.conf" "$R/state" "$1" "$2" <<'PY'
import json, os, re, sys, time
s = json.load(open(sys.argv[1])); conf = open(sys.argv[2]).read(); state_dir = sys.argv[3]
def kept(key):
    found = re.search(r"^%s=(.*)$" % key, conf, re.M)
    return found.group(1) if found else None
st = s["settings"]
ok = eval(sys.argv[5])
print("%s %s  | ignored %r | done %r" % ("ok  " if ok else "FAIL", sys.argv[4], s.get("ignored"), s.get("done")[-2:]))
PY
}
app_hold run $R/run.log 90 app=$app out=$R/out size=1024x768 shots=0 steps=$(printf 'photo,%.0s' $(seq 1 50))photo \
    photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
sleep 6
hand '{"form":3,"for":"s","seq":0,"commands":[]}'; sleep 2.4
look "S1: the ranges are told: interval 5 s – 24 h, wake 1–240 min, slow zoom 1–120 s, with their presets; both commands offered" \
     's["choices"]["interval"] == {"kind": "int", "min": 5, "max": 86400, "presets": [5, 10, 20, 30, 60, 120, 300, 900]} and s["choices"]["night_wake"] == {"kind": "int", "min": 1, "max": 240, "presets": [5, 10, 30, "morning"]} and s["choices"]["motion_time"]["max"] == 120 and "night_now" in s["commands"] and "sync" in s["commands"] and st["night"] is None'
send s1 set '{"interval":90,"night_wake":15,"night_brightness":0.37,"motion_time":25}'
look "S2: values between the presets are taken: 90 s, a wake of 15 min, night brightness 0.37, a slow zoom of 25 s" \
     's.get("ignored") == [] and st["interval"] == 90 and st["night_wake"] == 15 and st["night_brightness"] == 0.37 and st["motion_time"] == 25 and kept("seconds") == "90"'
look "S3: and the next photo is announced within the new 90 s" \
     's.get("next_at") is not None and time.time() < s["next_at"] <= time.time() + 91'
send s2 set '{"interval":3,"night_wake":300,"night_brightness":0.6,"motion_time":0}'
look "S4: values outside the ranges are not taken and are told as ignored" \
     'sorted(s.get("ignored")) == ["interval", "motion_time", "night_brightness", "night_wake"] and st["interval"] == 90 and st["night_wake"] == 15'
send s3 set '{"night":{"start":"21:30","end":"06:45"}}'
look "S5: a night in quarter hours is taken and kept as 21:30-06:45" \
     's.get("ignored") == [] and st["night"] == {"start": "21:30", "end": "06:45"} and kept("night") == "21:30-06:45"'
send s4 set '{"night":{"start":"21:10","end":"06:45"}}'
look "S6: a night off the quarter hours is not taken" 's.get("ignored") == ["night"] and st["night"] == {"start": "21:30", "end": "06:45"}'
send s5 set '{"night":"22-7"}'
look "S7: whole hours as an earlier server sends them are still taken" 's.get("ignored") == [] and st["night"] == {"start": "22:00", "end": "07:00"} and kept("night") == "22-7"'
send s6 set '{"night":null}'
look "S8: null switches the night off" 's.get("ignored") == [] and st["night"] is None and kept("night") == "off"'
send s7 set '{"effect":"slide","motion":"strong","motion_way":"out","motion_target":"center","motion_faces":false,"motion_ease":false,"date_faint":true}'
look "S9: the photo options are taken and told" \
     's.get("ignored") == [] and st["effect"] == "slide" and st["motion"] == "strong" and st["motion_way"] == "out" and st["motion_target"] == "center" and st["motion_faces"] is False and st["motion_ease"] is False and st["date_faint"] is True and kept("motion") == "true" and kept("motionLevel") == "strong"'
send s8 set '{"motion":"off"}'
look "S10: the slow zoom switched off" 's.get("ignored") == [] and st["motion"] == "off" and kept("motion") == "false"'
first=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["choices"]["range_years"]["values"][0])' $R/remote/state.json)
send s9 set '{"range":"years","range_years":['$first']}'
look "S11: the range \"years\" with one year: taken, kept as years:$first, told as range years and range_years [$first]" \
     's.get("ignored") == [] and st["range"] == "years" and st["range_years"] == ['$first'] and kept("range") == "years:'$first'"'
send s10 set '{"range":"d30"}'
look "S12: another range: the years are no longer told" 's.get("ignored") == [] and st["range"] == "d30" and st["range_years"] == []'
send s11 set '{"range":"years"}'
look "S13: the range \"years\" with no year picked is not taken" 's.get("ignored") == ["range"] and st["range"] == "d30"'
send s15 set '{"range":"years","range_years":[]}'
look "S16: the range \"years\" asked for with none picked is refused, and the range stays d30" 's.get("ignored") == ["range"] and st["range"] == "d30" and kept("range") == "d30"'
send s16 set '{"night_brightness":0.371}'
look "S17: a night brightness off its step of 0.01 is not taken" 's.get("ignored") == ["night_brightness"] and st["night_brightness"] == 0.37'
send s17 set '{"overlay_style":"plate"}'
look "S18: how the date, the number and the marks sit on the photo: plate taken and kept; the e-ink frame's raster is not offered here" \
     's.get("ignored") == [] and st["overlay_style"] == "plate" and kept("overlayStyle") == "plate" and s["choices"]["overlay_style"] == ["fade", "soft", "outline", "tint", "plate"]'
send s18 set '{"overlay_style":"raster"}'
look "S19: raster is ignored, plate stays" 's.get("ignored") == ["overlay_style"] and st["overlay_style"] == "plate"'
send s12 set '{"range":"all"}'
send s13 sync
look "S14: sync: the request for the sync service is written" \
     '"s13" in s.get("done", []) and os.path.exists(os.path.join(state_dir, "sync-request"))'
send s14 night_now
look "S15: night_now: dark until the morning, held by the night, no next photo announced" \
     '"s14" in s.get("done", []) and s.get("screen") == "off" and s.get("held") == "night" and s.get("next_at") is None and s.get("night_until")'
app_stop "the checks are through"
app_wait
grep -i -E 'error|undefined|cannot|TypeError' $R/run.log | sort | uniq -c | head -4
echo "test folder: $R"
[ $app_failed = 0 ]
