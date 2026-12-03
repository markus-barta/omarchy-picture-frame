#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The slideshow takes a new file date from the sync: the photo on screen is
# given another date, and a photo is added to the folder, as the sync does;
# its date (and so its number) follows. Copies of five photos only, never the
# originals.
# usage: redate-app-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: redate-app-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/redate-$$
mkdir -p "$R/photos" "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1771 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
ls "$P"/*.jpg | head -5 | xargs -I{} cp -p {} "$R/photos/"
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=30\nfill=false\nnight=off\nnumber=x/y\n' > $R/config/picture-frame/frame.conf
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
    timeout 45 qml6 harness.qml -- app=$app out=$R/out size=1024x768 shots=0 limit=36 steps=$(printf "photo,%.0s" $(seq 1 36))photo \
    photos=$R/photos backlight=$R/backlight names=A,B remote=$R/remote state=$R/state > $R/run.log 2>&1 ) &
A=$!
sleep 7
python3 - "$R/remote/state.json" "$R/photos" <<'PY'
import json, os, sys, time
s = json.load(open(sys.argv[1]))
photo = s["photo"]
print("before: photo %s taken %s" % (photo["id"][:8], photo["taken"]))
path = os.path.join(sys.argv[2], photo["id"] + ".jpg")
when = time.mktime((2001, 2, 3, 12, 0, 0, 0, 0, -1))
os.utime(path, (when, when))
time.sleep(5)
s = json.load(open(sys.argv[1]))
print("info R2a: only the date set: the slideshow still tells %s (it reads dates when it reads the folder)" % s["photo"]["taken"])
import glob, shutil
extra = sorted(glob.glob(os.path.join(os.environ["FRAME_PHOTOS"], "*.jpg")))[10]     # not one of the five copied
shutil.copy2(extra, sys.argv[2])
time.sleep(6)
s = json.load(open(sys.argv[1]))
ok = s["photo"]["id"] == photo["id"] and s["photo"]["taken"] == "2001-02-03"
print("%s R2: a photo added to the folder: the new date is read with it  | photo %s taken %s" % (
    "ok  " if ok else "FAIL", s["photo"]["id"][:8], s["photo"]["taken"]))
PY
wait $A
grep -i -E 'error|undefined|cannot' $R/run.log | sort | uniq -c | head -4
echo "test folder: $R"
