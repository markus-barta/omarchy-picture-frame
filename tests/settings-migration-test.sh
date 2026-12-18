#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Real Qt Settings load/write/restart, using synthetic files with every key
# from both releases. No production settings or sysfs are read or written.
# usage: settings-migration-test.sh <app folder> (folders: see frame-env.sh)
app=$(cd "${1:?usage: settings-migration-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
base=$T/settings-migration-$$
for version in 261209125245.0.0 261218095812.0.0; do
    R=$base/$version
    mkdir -p "$R/config/picture-frame" "$R/state" "$R/remote" "$R/backlight" "$R/out"
    echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
    cp "$here/fixtures/auto-settings-$version.conf" "$R/config/picture-frame/frame.conf"
    for pass in 1 2; do
        app_run "$version-$pass" "$R/run-$pass.log" 45 app="$app" out="$R/out" size=1024x768 shots=0 \
            steps=photo,bar,look:autoBrightness,photo photos="$P" state="$R/state" remote="$R/remote" \
            backlight="$R/backlight" light="$R/no-sensors"
        python3 - "$here/fixtures/auto-settings-$version.conf" "$R/config/picture-frame/frame.conf" "$version" "$pass" <<'PY' || app_failed=1
import json, math, re, sys

def settings(path):
    result = {}
    for line in open(path):
        if "=" not in line or line.startswith("#"):
            continue
        key, value = line.rstrip("\n").split("=", 1)
        # QSettings escapes quotes even without outer quotes: it writes
        # tags={\"test-photo\":[\"A\"]}, but accepts the quoted fixture too.
        # These fixtures use JSON-compatible INI escapes. Decode both forms,
        # then compare the exact string (including JSON order/spacing), never
        # just the parsed tag objects. Unsupported escapes must fail loudly.
        value = json.loads(value if value.startswith('"') else '"' + value + '"')
        if re.fullmatch(r"-?\d+(?:\.\d+)?", value):
            value = float(value)
        result[key] = value
    return result

before, after = map(settings, sys.argv[1:3])
version, passno = sys.argv[3], int(sys.argv[4])
migrated = version == "261218095812.0.0"
allowed = {"starts", "lastShown"} | ({"autoRefLux"} if migrated else set())
changed = [key for key, value in before.items() if key not in allowed and after.get(key) != value]
ok = not changed and after.get("starts") == before["starts"] + passno
kept_ok = ok
print(("ok   " if ok else "FAIL ") + f"{version} pass {passno}: all {len(before)} saved keys survive new-key loading; changed keys {changed}")
ok = (after.get("autoRefMode") == "raw" and after.get("autoRefLux") == -1
      and math.isclose(after.get("autoRefRaw", -1), before["autoRefLux"])) if migrated else (
      after.get("autoRefMode") == "lux" and after.get("autoRefLux") == 10 and after.get("autoRefRaw") == -1)
ok = ok and after.get("autoDay") == .716 and after.get("autoLast") == .716
print(("ok   " if ok else "FAIL ") + f"{version} pass {passno}: anchors and daytime wish survive migration/restart; rollback lux is safe")
sys.exit(0 if kept_ok and ok else 1)
PY
    done
done
[ "$app_failed" = 0 ]
