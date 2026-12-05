#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The nightly self-test's wrapper without Qt: its summary of a canned run.sh
output (the table, the FAIL lines, a test that timed out or did not start),
and whole runs against a stand-in run.sh: the exit code passed on, the
summary file, the log, the environment run.sh gets, the dry run, what is
deleted for good and what stays (and that nothing goes to a trash); the
hours a timer's run may start in (a stand-in clock); the power, before the
start and during a run (a stand-in power folder, flipped while a stand-in
run.sh sleeps with children in process groups of their own, one deaf to
SIGTERM); the room (small stand-in limits); and the copies install.sh sends
(archive-check.sh and --place, with archives cut short). All in folders of
its own; HOME is one of them. The power during a run needs Linux (/proc). A
stand-in gio, first on the PATH, notes any call and fails: the self-test must
not use it (or any trash) any more.

usage: selftest-test.py <frame-selftest.py>"""
import hashlib
import importlib.util
import io
import json
import signal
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
home, tests, app, state = (os.path.join(base, name) for name in ("home", "tests", "app", "state"))
cache = os.path.join(home, ".cache", "frame-tests")     # the wrapper tidies only its own folder, under HOME
for folder in (home, tests, os.path.join(app, "version"), cache, state):
    os.makedirs(folder)
with open(os.path.join(app, "version", "release.json"), "w") as handle:
    json.dump({"version": "261204162926.0.0"}, handle)
with open(os.path.join(tests, "canned.txt"), "w") as handle:
    handle.write(CANNED)
with open(os.path.join(tests, "run.sh"), "w") as handle:
    handle.write('#!/bin/bash\nprintf "%s|%s|%s|%s|%s|%s\\n" "$*" "$FRAME_APP" "$FRAME_R7" "$FRAME_TEST_DIR" "$FRAME_PHOTOS" '
                 '"${FRAME_ONLY:-}" > "$(dirname "$0")/asked.txt"\necho started >> "$(dirname "$0")/starts.txt"\n'
                 'cat "$(dirname "$0")/canned.txt"\nexit "${CANNED_EXIT:-1}"\n')


def power_folder(name, online, status):
    """A stand-in for /sys/class/power_supply: the cable's supply and the battery."""
    folder = os.path.join(base, name)
    for supply, kind, field, value in (("lightning", "USB", "online", online), ("battery", "Battery", "status", status)):
        os.makedirs(os.path.join(folder, supply), exist_ok=True)
        with open(os.path.join(folder, supply, "type"), "w") as handle:
            handle.write(kind + "\n")
        if value is not None:
            with open(os.path.join(folder, supply, field), "w") as handle:
                handle.write(value + "\n")
    return folder


on_cable = power_folder("power-cable", "1", "Charging")
env = {key: value for key, value in os.environ.items() if not key.startswith(("FRAME_", "XDG_"))}
env.update(HOME=home, FRAME_APP=app, FRAME_TEST_DIR=cache, FRAME_SELFTEST_TESTS=tests, XDG_STATE_HOME=state,
           XDG_DATA_HOME=os.path.join(home, ".local", "share"), FRAME_SELFTEST_POWER=on_cable,
           FRAME_SELFTEST_CLOCK="02:00", FRAME_SELFTEST_FREE="1")
gio_calls = os.path.join(base, "gio-calls.txt")
stand_in = os.path.join(base, "bin")
os.makedirs(stand_in)
with open(os.path.join(stand_in, "gio"), "w") as handle:
    handle.write('#!/bin/sh\necho "$*" >> "%s"\nexit 1\n' % gio_calls)
os.chmod(os.path.join(stand_in, "gio"), 0o755)
env["PATH"] = stand_in + os.pathsep + env.get("PATH", "")


def gio_called():
    return open(gio_calls).read().splitlines() if os.path.exists(gio_calls) else []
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
for name in ("num-111", "battery-222-90", "hidesync-333", "r7-444", "selftestdry-555", "smoke-888",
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
trash = os.path.join(home, ".local", "share", "Trash")
check("S10: deleted for good: the three oldest of ten logs, and the tests' own folders older than three days "
      "(smoke-888 too); the run says which; nothing went to a trash and gio was never called",
      (sorted(re.search(r"self-test: deleted (.*)", done.stdout.decode()).group(1).split()), os.path.exists(trash), gio_called()),
      (sorted(["nightly-20261101.log", "nightly-20261102.log", "nightly-20261103.log", "num-111", "battery-222-90",
               "hidesync-333", "r7-444", "selftestdry-555", "smoke-888"]), False, []))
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

# A FRAME_TEST_DIR elsewhere (say by mistake the photos), and a link to the
# tests' own folder: names the tests give, old enough, yet nothing is deleted.
elsewhere = os.path.join(base, "Pictures")
for name in ("night-2024", "smoke-2026-12"):
    os.makedirs(os.path.join(elsewhere, name, "album"))
    os.utime(os.path.join(elsewhere, name), (old, old))
for day in range(1, 10):
    open(os.path.join(elsewhere, "nightly-202611%02d.log" % day), "w").close()
env["FRAME_TEST_DIR"] = elsewhere
done = run()
check("S15: FRAME_TEST_DIR at another folder: its old night-2024 and smoke-2026-12 and its nine logs all stay; "
      "the run says nothing was deleted",
      (sorted(name for name in os.listdir(elsewhere) if not name.startswith("nightly-")),
       len([name for name in os.listdir(elsewhere) if name.startswith("nightly-2026110")]),
       "is not %s: nothing deleted" % cache in done.stdout.decode()),
      (["night-2024", "smoke-2026-12"], 9, True))
os.makedirs(os.path.join(cache, "num-999"))
os.utime(os.path.join(cache, "num-999"), (old, old))
link = os.path.join(base, "cache-link")
os.symlink(cache, link)
env["FRAME_TEST_DIR"] = link
done = run()
check("S16: FRAME_TEST_DIR a link to the tests' own folder: its old num-999 stays",
      (os.path.isdir(os.path.join(cache, "num-999")), "nothing deleted" in done.stdout.decode()), (True, True))
env["FRAME_TEST_DIR"] = cache
os.rmdir(os.path.join(cache, "num-999"))

# The tests' own folder itself a link (here to the other folder), given as
# written and with a trailing slash: nothing is deleted there.
os.rename(cache, cache + ".real")
os.symlink(elsewhere, cache)
for given in (cache, cache + "/"):
    env["FRAME_TEST_DIR"] = given
    done = run()
    check("S18: ~/.cache/frame-tests itself a link to another folder, FRAME_TEST_DIR %s: its old night-2024 and "
          "smoke-2026-12 stay" % ("as written" if given == cache else "with a trailing slash"),
          (sorted(name for name in os.listdir(elsewhere) if not name.startswith("nightly-")),
           "nothing deleted" in done.stdout.decode()), (["night-2024", "smoke-2026-12"], True))
os.unlink(cache)
os.rename(cache + ".real", cache)

# The real folder with a trailing slash is the tests' own: an old folder
# goes. A folder that only has a log's name stays, and is not one of the
# seven logs kept: of eight files, the oldest goes.
os.makedirs(os.path.join(cache, "num-998"))
os.utime(os.path.join(cache, "num-998"), (old, old))
os.makedirs(os.path.join(cache, "nightly-20261130.log", "saved"))
os.utime(os.path.join(cache, "nightly-20261130.log"), (old, old))
open(os.path.join(cache, "nightly-20261102.log"), "w").close()
logs_before = sorted(name for name in os.listdir(cache) if name.startswith("nightly-") and
                     os.path.isfile(os.path.join(cache, name)))
env["FRAME_TEST_DIR"] = cache + "/"
done = run()
check("S19: FRAME_TEST_DIR the real folder with a trailing slash: its old num-998 goes",
      os.path.exists(os.path.join(cache, "num-998")), False)
check("S20: a folder named nightly-20261130.log stays whole and takes no log's place: of %d log files only the "
      "oldest, nightly-20261102.log, goes, and nothing failed to go" % len(logs_before),
      (os.listdir(os.path.join(cache, "nightly-20261130.log")), os.path.exists(os.path.join(cache, "nightly-20261102.log")),
       len([name for name in os.listdir(cache) if name.startswith("nightly-") and os.path.isfile(os.path.join(cache, name))]),
       "could not" in done.stdout.decode()),
      (["saved"], False, 7, False))
env["FRAME_TEST_DIR"] = cache
os.rmdir(os.path.join(cache, "nightly-20261130.log", "saved"))
os.rmdir(os.path.join(cache, "nightly-20261130.log"))

env["FRAME_SELFTEST_TESTS"] = os.path.join(base, "none")
done = run()
summary = json.load(open(summary_file))
check("S14: no tests there: exit 2, told as a FAIL line", (done.returncode, summary["exit"], summary["failed"][:1]),
      (2, 2, ["no tests at %s (install.sh copies them there)" % env["FRAME_SELFTEST_TESTS"]]))
env["FRAME_SELFTEST_TESTS"] = tests


def starts():
    path = os.path.join(tests, "starts.txt")
    return len(open(path).readlines()) if os.path.exists(path) else 0


def skipped(extra=None):
    """A run: (exit, stopped, whether run.sh started, the summary)."""
    before = starts()
    done = run(extra)
    summary = json.load(open(summary_file))
    return done.returncode, summary["stopped"], starts() > before, summary


# ---- the hours a run of the timer may start in ----
env["CANNED_EXIT"] = "0"
for clock, want in (("00:59", (0, "window", False)), ("01:00", (0, None, True)), ("03:59", (0, None, True)),
                    ("04:00", (0, "window", False)), ("07:30", (0, "window", False))):
    env["FRAME_SELFTEST_CLOCK"] = clock
    check("W1 %s: a run of the timer %s" % (clock, "starts" if want[2] else "is skipped, exit 0, stopped: window"),
          skipped()[:3], want)
check("W2: started by hand (--now) at 07:30 it runs", skipped(["--now"])[:3], (0, None, True))
env["FRAME_SELFTEST_CLOCK"] = "02:00"

# ---- the power before the start ----
for name, folder, want in (
        ("P1: off the cable and discharging: not started, exit 3, stopped: power",
         power_folder("power-battery", "0", "Discharging"), (3, "power", False)),
        ("P2: nothing readable counts as no power: not started", power_folder("power-unreadable", None, None),
         (3, "power", False)),
        ("P3: the cable's supply reads 0 but the battery is full: on mains, it runs",
         power_folder("power-full", "0", "Full"), (0, None, True)),
        ("P7: the cable's supply reads 0 and the battery says Unknown: not on mains, not started",
         power_folder("power-unknown", "0", "Unknown"), (3, "power", False))):
    env["FRAME_SELFTEST_POWER"] = folder
    check(name, skipped()[:3], want)
env["FRAME_SELFTEST_POWER"] = power_folder("power-battery", "0", "Discharging")
got = skipped(["--now"])
check("P4: --now never skips the power: not started, and the summary tells what was read",
      (got[:3], got[3]["power"], got[3]["failed"][:1]),
      ((3, "power", False), "lightning online 0; battery Discharging",
       ["not started: no mains power (lightning online 0; battery Discharging)"]))
env["FRAME_SELFTEST_POWER"] = on_cable

# ---- the power during a run: every process of it ends ----
sleepy = os.path.join(base, "sleepy")
os.makedirs(sleepy)
pids_file = os.path.join(base, "pids.txt")
with open(os.path.join(sleepy, "run.sh"), "w") as handle:
    handle.write("""#!/bin/bash
echo "=== night: night-test.sh @app  (at most 330 s, 9 checks)"
echo "ok   N1: started"
timeout 300 sleep 300 &                     # a process group of its own, as run.sh's timeout makes
echo $! >> "$PIDS"
( trap '' TERM; sleep 300 ) &               # deaf to SIGTERM, and so is its sleep
echo $! >> "$PIDS"
( sleep 300 & echo $! >> "$PIDS" )          # its parent ends at once
echo $$ >> "$PIDS"
sleep 300
""")
live = power_folder("power-live", "1", "Charging")
env.update(FRAME_SELFTEST_TESTS=sleepy, FRAME_SELFTEST_POWER=live, FRAME_SELFTEST_EVERY="1", PIDS=pids_file)
process = subprocess.Popen([sys.executable, wrapper], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
end = time.time() + 20
while time.time() < end and not (os.path.exists(pids_file) and len(open(pids_file).read().split()) >= 4):
    time.sleep(0.2)
pids = [int(pid) for pid in open(pids_file).read().split()] if os.path.exists(pids_file) else []
session = pids[-1] if pids else -1
# While this run goes on, a second one (by hand) ends at once and writes nothing.
summary_before = open(summary_file).read()
log_before = open(log).read().count("==== frame-selftest ")
second = subprocess.Popen([sys.executable, wrapper, "--now"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          start_new_session=True)
try:
    second.wait(timeout=15)
except subprocess.TimeoutExpired:
    # It ran instead of ending: its whole session goes, by its own id.
    os.killpg(second.pid, signal.SIGKILL)
    second.wait()
check("L1: a second run while one goes on: it ends at once (exit 5), the summary and the log as they were",
      (second.returncode, open(summary_file).read() == summary_before, open(log).read().count("==== frame-selftest ")),
      (5, True, log_before))
with open(os.path.join(live, "lightning", "online"), "w") as handle:
    handle.write("0\n")
with open(os.path.join(live, "battery", "status"), "w") as handle:
    handle.write("Discharging\n")
pulled = time.time()
try:
    process.wait(timeout=60)
except subprocess.TimeoutExpired:
    process.kill()
    process.wait()
took = time.time() - pulled


def alive(pid):
    try:
        with open("/proc/%d/stat" % pid) as handle:
            return handle.read().rsplit(")", 1)[1].split()[0] != "Z"
    except OSError:
        return False


def in_session(sid):
    found = []
    for entry in os.listdir("/proc") if os.path.isdir("/proc") else []:
        if entry.isdigit() and alive(int(entry)):
            try:
                with open("/proc/%s/stat" % entry) as handle:
                    fields = handle.read().rsplit(")", 1)[1].split()
            except OSError:
                continue
            if fields[3] == str(sid):
                found.append(int(entry))
    return found


summary = json.load(open(summary_file))
if not os.path.isdir("/proc"):
    print("FAIL P5, P6: need Linux: without /proc the processes of a run cannot be told")
check("P5: the cable pulled during a run: stopped after the next reading, exit 3, stopped: power, told as a FAIL line",
      (process.returncode, summary["stopped"], [line[:31] for line in summary["failed"]], took < 20),
      (3, "power", ["stopped: mains power gone (ligh"], True))
check("P6: every process of the run ended: run.sh, a timeout in its own group, an orphan, and one deaf to SIGTERM "
      "(SIGKILL after 10 s)", (len(pids), [pid for pid in pids if alive(pid)], in_session(session), took >= 9.5,
                               os.path.isdir("/proc")), (4, [], [], True, True))
for pid in in_session(session):     # never leave them behind, whatever the checks said
    os.kill(pid, 9)
env.update(FRAME_SELFTEST_TESTS=tests, FRAME_SELFTEST_POWER=on_cable)
del env["FRAME_SELFTEST_EVERY"], env["PIDS"]

# ---- the room ----
trash_dir = os.path.join(home, ".local", "share", "Trash")
for folder in (os.path.join(trash_dir, "files"), cache, os.path.join(home, ".local", "share", "picture-frame-tests")):
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "room-100k"), "wb") as handle:
        handle.write(b"r" * 100000)
env["FRAME_SELFTEST_CAP"] = "250000"
got = skipped()
sizes = got[3]["storage"] or {}
check("C1: the tests' folder, their copies and the trash, 100 kB each, added up over a cap of 250 kB: "
      "not started, exit 4, stopped: storage, the sizes told",
      (got[:3], all(sizes.get(key, 0) >= 100000 for key in ("cache", "tests", "trash")),
       sizes.get("total", 0) == sum(sizes.get(key, 0) for key in ("cache", "tests", "trash"))),
      ((4, "storage", False), True, True))
env["FRAME_SELFTEST_CAP"] = "100000000"
env["FRAME_SELFTEST_FREE"] = "1e18"
check("C2: less free room than asked for: not started, exit 4, stopped: storage", skipped()[:3], (4, "storage", False))
env["FRAME_SELFTEST_FREE"] = "1"
check("C3: within both: it runs", skipped()[:3], (0, None, True))
del env["FRAME_SELFTEST_CAP"], env["CANNED_EXIT"]


# ---- the copies install.sh sends ----
def tests_tar(marker, cut=None):
    """A tar of the tests: frame-env.sh, harness.qml, a marker, run.sh last.
    cut "member": it ends inside run.sh; "boundary": it ends right before run.sh."""
    data = io.BytesIO()
    boundary = 0
    with tarfile.open(fileobj=data, mode="w") as tar:
        for name, body in (("frame-env.sh", b"# env\n"), ("harness.qml", b"// harness\n"),
                           ("marker-%s.txt" % marker, marker.encode()), ("run.sh", b"#" * 2000)):
            if name == "run.sh":
                boundary = tar.offset
            info = tarfile.TarInfo("./" + name)
            info.size = len(body)
            tar.addfile(info, io.BytesIO(body))
    whole = data.getvalue()
    return whole if cut is None else whole[:boundary + 512 + 700] if cut == "member" else whole[:boundary]


def sha(data):
    return hashlib.sha256(data).hexdigest()


checker = os.path.join(here, "..", "tools", "archive-check.sh")


def archive_check(data, *needed):
    path = os.path.join(base, "check.tar")
    with open(path, "wb") as handle:
        handle.write(data)
    done = subprocess.run(["sh", checker, path] + list(needed), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return done.returncode, done.stdout.strip()


whole = tests_tar("one")
check("I1: archive-check.sh on a whole tar: exit 0, its sha256",
      archive_check(whole, "run.sh", "frame-env.sh", "harness.qml"), (0, sha(whole)))
check("I2: archive-check.sh on a tar cut inside its last file: refused",
      archive_check(tests_tar("one", "member"), "run.sh")[0] != 0, True)
check("I3: archive-check.sh on a tar cut right before run.sh (whole as far as it goes): refused, run.sh missing",
      archive_check(tests_tar("one", "boundary"), "run.sh", "frame-env.sh", "harness.qml"),
      (1, "archive-check: %s lacks run.sh" % os.path.join(base, "check.tar")))
install = open(os.path.join(here, "..", "install.sh")).read()
named = {}
for name in ("tests", "r7"):
    found = re.search(r'archive-check\.sh" "\$work/%s\.tar" ([^)]*)\)' % name, install)
    named[name] = sorted(found.group(1).split()) if found else None
check("I4: install.sh asks archive-check.sh for what the tablet's --place needs",
      named, {name: sorted(files) for name, files in selftest.NEEDED.items()})

place_home = os.path.join(home, ".local", "share", "picture-frame-tests")


def placed():
    folder = os.path.join(place_home, "tests")
    return sorted(os.listdir(folder)) if os.path.isdir(folder) else []


for marker in ("one", "two", "three"):
    done = run(["--place", "tests", sha(tests_tar(marker))], tests_tar(marker))
check("I5: --place three times: the newest copy whole, the one before as tests.before, the first deleted for good "
      "(not in the trash, not put aside; gio never called)",
      (placed(), sorted(os.listdir(os.path.join(place_home, "tests.before"))),
       sorted(os.listdir(os.path.join(trash_dir, "files"))),
       sorted(name for name in os.listdir(place_home) if name.startswith("tests")), gio_called(), done.returncode),
      (["frame-env.sh", "harness.qml", "marker-three.txt", "run.sh"],
       ["frame-env.sh", "harness.qml", "marker-two.txt", "run.sh"], ["room-100k"],
       ["tests", "tests.before", "tests.tar"], [], 0))
before = placed()
done = run(["--place", "tests", sha(tests_tar("four"))], tests_tar("four", "member"))
check("I6: a tar cut on the way (its sha256 is not the one sent): refused, the copy in place stays",
      (done.returncode != 0, placed()), (True, before))
cut = tests_tar("four", "boundary")
done = run(["--place", "tests", sha(cut)], cut)
check("I7: a tar cut before run.sh, sent with its own sha256: refused for what it lacks, the copy in place stays",
      (done.returncode != 0, "lacks run.sh" in done.stdout.decode(), placed()), (True, True, before))
done = run(["--place", "tests", "0" * 64], tests_tar("four"))
check("I8: a whole tar with another sha256: refused, the copy in place stays", (done.returncode != 0, placed()),
      (True, before))
done = run(["--place", "../x", sha(whole)], whole)
check("I9: --place refuses a name that is not tests or r7",
      (done.returncode != 0, os.path.exists(os.path.join(home, ".local", "share", "x"))), (True, False))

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
