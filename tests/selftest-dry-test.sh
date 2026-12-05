#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The nightly self-test end to end, as a dry run: frame-selftest.py runs
# run.sh for one quick test (number-test.sh) against the app, in a test folder
# of its own, and prints its log and its summary line. Started as by hand
# (--now: at any hour), with a stand-in power folder that says the cable is in
# (GitHub's runners have no power supplies to read). Here without its sandbox
# (FRAME_SELFTEST_UNSANDBOXED=1, a lock file of its own, the room limits
# waived: it runs inside the night's own run as well); the sandbox itself is
# sandbox-test.sh's, on the tablet.
# usage: selftest-dry-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: selftest-dry-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/selftestdry-$$
mkdir -p "$R/power/lightning"
echo USB > "$R/power/lightning/type"; echo 1 > "$R/power/lightning/online"
: > "$R/lock"
FRAME_SELFTEST_UNSANDBOXED=1 FRAME_SELFTEST_LOCKFILE=$R/lock FRAME_SELFTEST_FREE=1 FRAME_SELFTEST_MEM=1 \
    FRAME_SELFTEST_DRY=1 FRAME_APP=$app FRAME_SELFTEST_TESTS=$here FRAME_TEST_DIR=$R/cache \
    FRAME_PHOTOS=$P FRAME_ONLY= FRAME_SELFTEST_POWER=$R/power timeout 150 python3 "$app/frame-selftest.py" --now > "$R/out.txt" 2>&1
code=$?
python3 - "$R/out.txt" "$R/cache" "$app" "$code" <<'PY'
import json, os, re, sys
out_path, cache, app, code = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
out = open(out_path, errors="replace").read()
found = re.findall(r"^self-test summary: (.*)$", out, re.M)
try:
    s = json.loads(found[-1]) if found else {"error": "no summary line"}
except ValueError as error:
    s = {"error": str(error)}
release = json.load(open(os.path.join(app, "version", "release.json"))).get("version", "")
log = os.path.join(cache, "selftest.log")
text = open(log).read() if os.path.exists(log) else ""
groups = s.get("groups") or [{}]
checks = [
    ("D1: the dry run ended with exit 0, its summary line says so, marked dry, not stopped, with the app's release",
     code == 0 and s.get("exit") == 0 and s.get("dry") is True and s.get("stopped") is None and s.get("release") == release),
    ("D2: one test ran, number-test.sh in the group quick, all four checks ok",
     len(s.get("groups", [])) == 1 and {k: groups[0].get(k) for k in ("group", "test", "ok", "fail", "result")}
     == {"group": "quick", "test": "number-test.sh @app", "ok": 4, "fail": 0, "result": "ok"}
     and isinstance(groups[0].get("seconds"), int)),
    ("D3: no FAIL lines", s.get("failed") == []),
    ("D4: the log in the test folder and stdout both hold the run: its own line, the test's output and run.sh's table",
     all("==== frame-selftest " in t and "=== quick: number-test.sh @app" in t and "=== summary" in t for t in (text, out))
     and s.get("log") == log),
]
for name, ok in checks:
    print("%s %s%s" % ("ok  " if ok else "FAIL", name, "" if ok else "  | %s" % json.dumps(s)[:400]))
PY
tail -2 "$R/out.txt"
echo "test folder: $R"
