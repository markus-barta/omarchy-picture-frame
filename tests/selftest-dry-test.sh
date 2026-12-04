#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The nightly self-test end to end, as a dry run: frame-selftest.py runs
# run.sh for one quick test (number-test.sh) against the app, with a test
# folder and a state folder of its own, and writes its log and its summary.
# Started as by hand (--now: at any hour), with a stand-in power folder that
# says the cable is in (GitHub's runners have no power supplies to read).
# usage: selftest-dry-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: selftest-dry-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/selftestdry-$$
mkdir -p "$R/cache" "$R/state" "$R/power/lightning"
echo USB > "$R/power/lightning/type"; echo 1 > "$R/power/lightning/online"
FRAME_SELFTEST_DRY=1 FRAME_APP=$app FRAME_SELFTEST_TESTS=$here FRAME_TEST_DIR=$R/cache XDG_STATE_HOME=$R/state \
    FRAME_PHOTOS=$P FRAME_ONLY= FRAME_SELFTEST_POWER=$R/power timeout 150 python3 "$app/frame-selftest.py" --now > "$R/out.txt" 2>&1
code=$?
python3 - "$R/state/picture-frame/selftest.json" "$R/cache" "$app" "$code" <<'PY'
import glob, json, os, sys, time
path, cache, app, code = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
try:
    s = json.load(open(path))
except (OSError, ValueError) as error:
    s = {"error": str(error)}
release = json.load(open(os.path.join(app, "version", "release.json"))).get("version", "")
log = os.path.join(cache, "nightly-%s.log" % time.strftime("%Y%m%d"))
text = open(log).read() if os.path.exists(log) else ""
groups = s.get("groups") or [{}]
checks = [
    ("D1: the dry run ended with exit 0, its summary says so, marked dry, not stopped, with the app's release",
     code == 0 and s.get("exit") == 0 and s.get("dry") is True and s.get("stopped") is None and s.get("release") == release),
    ("D2: one test ran, number-test.sh in the group quick, all four checks ok",
     len(s.get("groups", [])) == 1 and {k: groups[0].get(k) for k in ("group", "test", "ok", "fail", "result")}
     == {"group": "quick", "test": "number-test.sh @app", "ok": 4, "fail": 0, "result": "ok"}
     and isinstance(groups[0].get("seconds"), int)),
    ("D3: no FAIL lines", s.get("failed") == []),
    ("D4: the log holds the run: its own line, the test's output and run.sh's table",
     "==== frame-selftest " in text and "=== quick: number-test.sh @app" in text and "=== summary" in text
     and s.get("log") == log),
]
for name, ok in checks:
    print("%s %s%s" % ("ok  " if ok else "FAIL", name, "" if ok else "  | %s" % json.dumps(s)[:400]))
PY
tail -3 "$R/out.txt"
echo "test folder: $R"
