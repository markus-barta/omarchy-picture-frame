#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The fast lane's check before an install, about half a minute: the new build
# starts on a copy of the frame's own settings file, shows a photo, writes its
# state, and leaves every setting as it was (only lastShown and starts may
# move). Own folders on the disk; the installed frame is not touched; values
# of settings are never printed, only key names. For the tablet only: it
# needs the frame's own settings (FRAME_SETTINGS, default its usual place).
# usage: smoke-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: smoke-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
settings=${FRAME_SETTINGS:-$HOME/.config/picture-frame/frame.conf}
[ -f "$settings" ] || { echo "FAIL S0: no settings file of the frame at $settings (tablet only)"; exit 1; }
R=$T/smoke-$$; mkdir -p $R/config/picture-frame $R/backlight $R/state $R/remote $R/battery $R/out
echo 1465 > $R/backlight/brightness; echo 2047 > $R/backlight/max_brightness
printf 'POWER_SUPPLY_STATUS=Full\nPOWER_SUPPLY_CAPACITY=99\n' > $R/battery/uevent
cp -p "$settings" $R/config/picture-frame/frame.conf
cp -p $R/config/picture-frame/frame.conf $R/before.conf
( cd $H && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=$R/config \
    timeout 60 qml6 harness.qml -- app=$app out=$R/out size=1024x768 shots=0 limit=50 steps=photo,photo,photo,bar,photo,photo \
    photos=$P battery=$R/battery backlight=$R/backlight names=A,B remote=$R/remote state=$R/state > $R/run.log 2>&1 )
echo "exit $?"
grep -q 'harness: done' $R/run.log && echo "ok   S1: started, went through its steps and ended" || echo "FAIL S1: no clean end  | $(tail -2 $R/run.log | tr '\n' ' ' | cut -c1-200)"
e=$(grep -c -i -E 'error|TypeError|ReferenceError|undefined|cannot' $R/run.log)
[ "$e" = 0 ] && echo "ok   S2: no error in the log" || { echo "FAIL S2: $e error lines"; grep -i -E 'error|TypeError|ReferenceError|undefined|cannot' $R/run.log | sort | uniq -c | head -4 | cut -c1-200; }
python3 - $R/remote/state.json $R/before.conf $R/config/picture-frame/frame.conf <<'PY'
import json, sys, re
try:
    s = json.load(open(sys.argv[1]))
    ok = s.get("photo") and s["photo"].get("id") and "held" in s and s.get("position", {}).get("of", 0) > 0
    print("%s S3: state written with a photo, its place and held  | of %s | held %r | next_at %s" % ("ok  " if ok else "FAIL", s.get("position", {}).get("of"), s.get("held"), "set" if s.get("next_at") else None))
except Exception as error:
    print("FAIL S3: no state: %s" % error)
def keys(path):
    found, section = {}, ""
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.rstrip("\n")
        if line.startswith("["):
            section = line; continue
        if "=" in line:
            k, v = line.split("=", 1); found[section + k] = v
    return found
a, b = keys(sys.argv[2]), keys(sys.argv[3])
moved = sorted(k for k in a if k in b and a[k] != b[k] and not k.endswith(("lastShown", "starts")))
gone = sorted(k for k in a if k not in b)
new = sorted(k for k in b if k not in a)
ok = not moved and not gone
print("%s S4: the frame's own settings kept (%d keys)  | changed %s | gone %s | new %s" % ("ok  " if ok else "FAIL", len(a), moved or "none", gone or "none", new or "none"))
PY
