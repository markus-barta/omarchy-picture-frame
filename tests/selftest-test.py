#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The nightly self-test's wrapper without Qt: its summary of a canned run.sh
output (the table, the FAIL lines, a test that timed out or did not start),
and whole runs against a stand-in run.sh: the exit code passed on, the
summary file, the log, the environment run.sh gets, the dry run, what goes to
the trash (gio trash, into a trash of the test's own) and what stays, and
install.sh's --place. All in folders of its own; HOME is one of them. Off
Linux, gio's trash is the system's own (macOS: ~/.Trash, whatever
XDG_DATA_HOME says), so there a stand-in gio moves into the test's trash.

usage: selftest-test.py <frame-selftest.py>"""
import importlib.util
import io
import json
import os
import re
import subprocess
import sys
import tarfile
import tempfile
import time

wrapper = os.path.abspath(sys.argv[1])
spec = importlib.util.spec_from_file_location("selftest", wrapper)
selftest = importlib.util.module_from_spec(spec)
spec.loader.exec_module(selftest)
here = os.path.dirname(os.path.abspath(__file__))
failed = []


def check(name, got, want):
    ok = got == want
    print("%s %s%s" % ("ok  " if ok else "FAIL", name, "" if ok else "  | got %r, want %r" % (got, want)))
    if not ok:
        failed.append(name)


LONG = "x" * 400
CANNED = """\
=== night: night-test.sh @app  (at most 330 s, 9 checks)
ok   N1: dimmed at the start of the night
     (run) the app ended as it should: harness: done, exit 0

=== quick: sheet-test.sh @app  (at most 200 s, 22 checks)
ok   K1: the dot "30 s" tapped
FAIL K10: a preset from outside (20 s) shows as its dot  | {"interval": 20}
test folder: /home/tablet/.cache/frame-tests/sheet-123

=== quick: hide-sync-test.sh @app  (at most 360 s, 18 checks)
ok   F1: the list comes back
FAIL F4: the late PNG is left out
FAIL F4: the late PNG is left out
FAIL L1: %s

=== battery: battery-test.sh @app 90  (at most 330 s, 9 checks)
ok   B1: on battery at 40 %%: the show runs

FAIL keep-chain-test.sh: release 7's app not found (tag v261203065627.0.0; set FRAME_R7)
=== quick: remote-fields-test.sh @app  (at most 90 s, 2 checks)
ok   R1: fields
ok   R2: more fields

=== summary
ok    night  night-test.sh @app: 9 ok, 212 s
FAIL  quick  sheet-test.sh @app: 21 ok, 1 FAIL, 21 of 22 ok, 82 s
FAIL  quick  hide-sync-test.sh @app: 17 ok, 3 FAIL, 17 of 18 ok, 70 s
FAIL  battery  battery-test.sh @app 90: 1 ok, timed out after 330 s, 1 of 9 ok, 345 s
FAIL  quick  keep-chain-test.sh: release 7's app not found
ok    quick  remote-fields-test.sh @app: 2 ok, 24 s
""" % LONG

# ---- the summary of a canned output ----
groups, lines = selftest.summarize(CANNED.splitlines(True))
check("S1: a line per test of run.sh's table: group, test, ok, FAIL lines, seconds, result", groups, [
    {"group": "night", "test": "night-test.sh @app", "ok": 9, "fail": 0, "seconds": 212, "result": "ok"},
    {"group": "quick", "test": "sheet-test.sh @app", "ok": 21, "fail": 1, "seconds": 82, "result": "FAIL"},
    {"group": "quick", "test": "hide-sync-test.sh @app", "ok": 17, "fail": 3, "seconds": 70, "result": "FAIL"},
    {"group": "battery", "test": "battery-test.sh @app 90", "ok": 1, "fail": 0, "seconds": 345, "result": "FAIL"},
    {"group": "quick", "test": "keep-chain-test.sh", "ok": 0, "fail": 0, "seconds": None, "result": "FAIL"},
    {"group": "quick", "test": "remote-fields-test.sh @app", "ok": 2, "fail": 0, "seconds": 24, "result": "ok"}])
check("S2: the FAIL lines, each once, in their order; a test that timed out without one is told by its row; "
      "a test that did not start, once", lines[:2] + lines[3:], [
          'K10: a preset from outside (20 s) shows as its dot  | {"interval": 20}',
          "F4: the late PNG is left out",
          "keep-chain-test.sh: release 7's app not found (tag v261203065627.0.0; set FRAME_R7)",
          "battery battery-test.sh @app 90: 1 ok, timed out after 330 s, 1 of 9 ok, 345 s"])
check("S3: a long FAIL line is cut to 300 characters", (len(lines[2]), lines[2][:4], lines[2][-1]), (300, "L1: ", "…"))
groups, lines = selftest.summarize(["FAIL no qml6 (Qt 6's QML runtime) on the PATH\n"])
check("S4: run.sh ended before any test: no table, its FAIL line told", (groups, lines),
      ([], ["no qml6 (Qt 6's QML runtime) on the PATH"]))

# ---- whole runs against a stand-in run.sh ----
base = tempfile.mkdtemp(prefix="selftest-unit-")
home, tests, app, cache, state = (os.path.join(base, name) for name in ("home", "tests", "app", "cache", "state"))
for folder in (home, tests, os.path.join(app, "version"), cache, state):
    os.makedirs(folder)
with open(os.path.join(app, "version", "release.json"), "w") as handle:
    json.dump({"version": "261204162926.0.0"}, handle)
with open(os.path.join(tests, "canned.txt"), "w") as handle:
    handle.write(CANNED)
with open(os.path.join(tests, "run.sh"), "w") as handle:
    handle.write('#!/bin/bash\nprintf "%s|%s|%s|%s|%s|%s\\n" "$*" "$FRAME_APP" "$FRAME_R7" "$FRAME_TEST_DIR" "$FRAME_PHOTOS" '
                 '"${FRAME_ONLY:-}" > "$(dirname "$0")/asked.txt"\ncat "$(dirname "$0")/canned.txt"\nexit "${CANNED_EXIT:-1}"\n')
env = {key: value for key, value in os.environ.items() if not key.startswith(("FRAME_", "XDG_"))}
env.update(HOME=home, FRAME_APP=app, FRAME_TEST_DIR=cache, FRAME_SELFTEST_TESTS=tests, XDG_STATE_HOME=state,
           XDG_DATA_HOME=os.path.join(home, ".local", "share"))
if not sys.platform.startswith("linux"):
    stand_in = os.path.join(base, "bin")
    os.makedirs(stand_in)
    with open(os.path.join(stand_in, "gio"), "w") as handle:
        handle.write('#!/bin/sh\n[ "$1" = trash ] || exit 1\nshift\n[ "$1" != -- ] || shift\n'
                     'mkdir -p "$XDG_DATA_HOME/Trash/files" && mv "$1" "$XDG_DATA_HOME/Trash/files/"\n')
    os.chmod(os.path.join(stand_in, "gio"), 0o755)
    env["PATH"] = stand_in + os.pathsep + env.get("PATH", "")
    print("     (not Linux: a stand-in gio, so that nothing reaches the system's own trash)")
today = time.strftime("%Y%m%d")
log = os.path.join(cache, "nightly-%s.log" % today)
summary_file = os.path.join(state, "picture-frame", "selftest.json")


def run(extra=None, stdin=None):
    return subprocess.run([sys.executable, wrapper] + (extra or []), env=env, input=stdin,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)


# Old logs and old folders of the tests, and things that are not the tests' own.
old = time.time() - 4 * 86400
for day in range(1, 10):
    open(os.path.join(cache, "nightly-202611%02d.log" % day), "w").close()
for name in ("num-111", "battery-222-90", "hidesync-333", "r7-444", "selftestdry-555",
             "num-666", "keepme-1", "pictures", "logs", "num-abc", "num-111x"):
    os.makedirs(os.path.join(cache, name, "inside"))
with open(os.path.join(cache, "night-777"), "w") as handle:
    handle.write("a file, not a test's folder")
for name in os.listdir(cache):
    if name != "num-666" and not name.startswith("nightly-"):
        os.utime(os.path.join(cache, name), (old, old))
os.utime(os.path.join(cache, "num-666"), (time.time() - 86400, time.time() - 86400))

done = run()
summary = json.load(open(summary_file))
check("S5: the run ends with run.sh's exit code, and the summary tells it", (done.returncode, summary["exit"]), (1, 1))
check("S6: the summary: form 1, the release, the tests and FAIL lines as parsed, not a dry run, the log",
      (summary["form"], summary["release"], summary["groups"], summary["failed"], summary["dry"], summary["log"]),
      (1, "261204162926.0.0", selftest.summarize(CANNED.splitlines(True))[0],
       selftest.summarize(CANNED.splitlines(True))[1], False, log))
stamp = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$")
check("S7: started and ended as times with their offset, in order, and the file put in place whole (no .new left)",
      (bool(stamp.match(summary["started"])), bool(stamp.match(summary["ended"])), summary["started"] <= summary["ended"],
       os.path.exists(summary_file + ".new")), (True, True, True, False))
asked = open(os.path.join(tests, "asked.txt")).read().strip().split("|")
check("S8: run.sh gets the night's groups, the app, release 7, the test folder and the frame's photos; no FRAME_ONLY",
      asked, ["night night2 battery barline wallclock quick", app, os.path.join(home, ".local", "share", "picture-frame-tests", "r7", "tablet"),
              cache, os.path.join(home, "Pictures", "frame"), ""])
text = open(log).read()
check("S9: the log holds run.sh's whole output under a line naming the run", (text.count("==== frame-selftest "),
      CANNED in text, "release 261204162926.0.0" in text), (1, True, True))
trash = os.path.join(home, ".local", "share", "Trash", "files")
trashed = sorted(os.listdir(trash)) if os.path.isdir(trash) else []
check("S10: to the trash: the three oldest of ten logs, and the tests' own folders older than three days",
      trashed, sorted(["nightly-20261101.log", "nightly-20261102.log", "nightly-20261103.log",
                       "num-111", "battery-222-90", "hidesync-333", "r7-444", "selftestdry-555"]))
check("S11: and nothing else: a newer folder, other names, a file and the seven newest logs stay",
      sorted(os.listdir(cache)), sorted(["num-666", "keepme-1", "pictures", "logs", "num-abc", "num-111x", "night-777"]
                                        + ["nightly-202611%02d.log" % day for day in range(4, 10)] + ["nightly-%s.log" % today]))

env.update(FRAME_SELFTEST_DRY="1", CANNED_EXIT="0")
done = run()
summary = json.load(open(summary_file))
asked = open(os.path.join(tests, "asked.txt")).read().strip().split("|")
check("S12: the dry run: the group quick, FRAME_ONLY number-test.sh, marked dry, exit 0 passed on",
      (asked[0], asked[5], summary["dry"], summary["exit"], done.returncode), ("quick", "number-test.sh", True, 0, 0))
check("S13: a second run on the same day goes on in the same log", open(log).read().count("==== frame-selftest "), 2)
del env["FRAME_SELFTEST_DRY"], env["CANNED_EXIT"]

env["FRAME_SELFTEST_TESTS"] = os.path.join(base, "none")
done = run()
summary = json.load(open(summary_file))
check("S14: no tests there: exit 2, told as a FAIL line", (done.returncode, summary["exit"], summary["failed"][:1]),
      (2, 2, ["no tests at %s (install.sh copies them there)" % env["FRAME_SELFTEST_TESTS"]]))
env["FRAME_SELFTEST_TESTS"] = tests


# ---- install.sh's --place ----
def tar_of(name, text):
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode="w") as tar:
        body = text.encode()
        info = tarfile.TarInfo("./" + name)
        info.size = len(body)
        tar.addfile(info, io.BytesIO(body))
    return data.getvalue()


place_home = os.path.join(home, ".local", "share", "picture-frame-tests")
for number in (1, 2, 3):
    done = run(["--place", "tests"], tar_of("run%d.sh" % number, "copy %d" % number))
check("S15: --place three times: the newest copy whole, the one before as tests.before, the first in the trash",
      (sorted(os.listdir(os.path.join(place_home, "tests"))), sorted(os.listdir(os.path.join(place_home, "tests.before"))),
       "tests.before" in os.listdir(trash), done.returncode), (["run3.sh"], ["run2.sh"], True, 0))
done = run(["--place", "../x"], b"")
check("S16: --place refuses a name that is not plain", (done.returncode != 0, os.path.exists(os.path.join(home, ".local", "share", "x"))),
      (True, False))

# ---- the folders it may take: every one a test of the night makes ----
plan = subprocess.run(["sed", "-n", "/^plan()/,/^PLAN$/p", os.path.join(here, "run.sh")], stdout=subprocess.PIPE,
                      text=True).stdout
scripts = sorted({line.split()[3] for line in plan.splitlines()
                  if line.split() and line.split()[0] in selftest.NIGHT_GROUPS and line.split()[3].endswith(".sh")})
made = {}
for script in scripts:
    found = re.findall(r'R=\$T/([a-z0-9]+)-\$\$', open(os.path.join(here, script)).read())
    made[script] = found and all(name in selftest.FOLDERS for name in found)
check("S17: every test of the night's groups names its folder with a name the wrapper knows (%d tests)" % len(scripts),
      [script for script, fine in made.items() if not fine], [])

print("test folder: %s" % base)
sys.exit(1 if failed else 0)
