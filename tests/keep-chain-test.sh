#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Settings survive a new version's first start. Release 7 (the tablet/ folder
# of tag v261203065627.0.0) writes names on photos and photos left out; then
# the build under test starts on that file, which lacks the settings added
# since (as release 8 found the tablet's file), and starts again.
# usage: keep-chain-test.sh <app folder> <release-7 app folder> [label]     (folders: see frame-env.sh)
app=$(cd "${1:?usage: keep-chain-test.sh <app folder> <release-7 app folder> [label]}" && pwd) || exit 1
r7=$(cd "${2:?usage: keep-chain-test.sh <app folder> <release-7 app folder> [label]}" && pwd) || exit 1
label=${3:-build}
. "$(dirname "$0")/frame-env.sh"
# all photos of the folder but the two left out
show=$(( $(photo_count) - 2 ))
R=$T/keep-$$; mkdir -p $R/config/picture-frame $R/backlight $R/state $R/out $R/remote
echo 1465 > $R/backlight/brightness; echo 2047 > $R/backlight/max_brightness
printf '[General]\nauto=false\nrotation=90\nshuffle=false\ndate=day\nseconds=120\nfill=true\nalbumView=tiles\nalbumZoom=large\n' > $R/config/picture-frame/frame.conf
run() { ( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
  timeout 90 qml6 harness.qml -- app=$1 out=$R/out size=1024x768 shots=0 limit=80 steps="$2" photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state > $R/run-$3.log 2>&1 ) }
count() { python3 - $R/config/picture-frame/frame.conf "$R/remote/state.json" <<'PY'
import sys, json, re
t = open(sys.argv[1]).read()
def val(k):
    m = re.search(r"^%s=(.*)$" % k, t, re.M); return m.group(1) if m else None
tags = val("tags") or ""; hidden = val("hidden") or ""
try:
    of = json.load(open(sys.argv[2]))["position"]["of"]
except Exception:
    of = None
print("%d %d %s %s %s" % (tags.count("[") if tags.startswith('"') else 0, hidden.count(".jpg"), of, val("albumView"), val("albumZoom")))
PY
}
run $r7 "photo,tag:A,next,photo,tag:B,next,photo,call:hideCurrent,photo,call:hideCurrent,photo,photo" r7
set -- $(count); echo "release 7 wrote: names on $1 photos, $2 left out, view $4/$5"
run $app "photo,photo,photo,photo" first
set -- $(count); first="$1 $2 $4 $5"
[ "$1" = 2 ] && [ "$2" = 2 ] && [ "$4" = tiles ] && [ "$5" = large ] && echo "ok   K1 ($label): after its first start the file still holds the names on 2 photos, the 2 left out and the album view (tiles, large)" || echo "FAIL K1 ($label): after its first start: names on $1, left out $2, view $4/$5"
run $app "photo,photo,photo,photo" second
set -- $(count)
[ "$1" = 2 ] && [ "$2" = 2 ] && [ "$3" = "$show" ] && echo "ok   K2 ($label): started again, $show photos in the show (2 left out)" || echo "FAIL K2 ($label): started again: names on $1, left out $2, show of $3 (wanted $show)"
# K3: a later version adds a setting early in the list, and starts on the
# photo last shown (so nothing changes after loading): its first start must
# keep the settings too. Built from the build under test plus one setting.
F=$R/future; mkdir -p $F; cp -r $app/. $F/
python3 - $F/Main.qml <<'PY'
import sys
p = sys.argv[1]; t = open(p).read()
old = '        property string date: "off"       // off, year, month, day\n'
assert t.count(old) == 1
open(p, "w").write(t.replace(old, old + '        property string laterSetting: "new"\n'))
PY
run $F "photo,photo,photo,photo" future
set -- $(count)
[ "$1" = 2 ] && [ "$2" = 2 ] && [ "$4" = tiles ] && [ "$5" = large ] && grep -q '^laterSetting=new' $R/config/picture-frame/frame.conf && echo "ok   K3 ($label): a later version with a new setting, starting on the same photo: the names, the left out and the view are kept" || echo "FAIL K3 ($label): a later version with a new setting: names on $1, left out $2, view $4/$5"
echo "test folder: $R"
