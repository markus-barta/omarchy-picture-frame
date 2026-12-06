#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The nightly self-test's wrapper without Qt and without its sandbox (the
sandbox itself: sandbox-test.sh, on the tablet).

- Its summary of a canned run.sh output: the table, the FAIL lines, a test
  that timed out or did not start.
- Whole runs against a stand-in run.sh, with FRAME_SELFTEST_UNSANDBOXED=1:
  - the exit code passed on, the summary line on stdout, the log;
  - the environment run.sh gets (the tests' own HOME and XDG folders);
  - the dry run;
  - a log that is already there, or a link in its place;
  - the hours a timer's run may start in (a stand-in clock);
  - the power, before the start and during a run (a stand-in power folder,
    flipped while a stand-in run.sh sleeps with children in process groups
    of their own, one deaf to SIGTERM);
  - the room (stand-in limits and /proc/meminfo);
  - the refusal where HOME is writable.
- A lint: no call in frame-selftest.py that could delete, rename or overwrite.
- quiesce.sh with a stand-in systemctl, and install.sh with a stand-in ssh:
  the self-test is stopped before anything on the tablet changes.
- archive-check.sh on archives cut short.

All in folders of its own; HOME is one of them. The power during a run needs
Linux (/proc).

usage: selftest-test.py <frame-selftest.py>"""
import ast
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
home, tests, app = (os.path.join(base, name) for name in ("home", "tests", "app"))
for folder in (home, tests, os.path.join(app, "version")):
    os.makedirs(folder)
with open(os.path.join(app, "version", "release.json"), "w") as handle:
    json.dump({"version": "261204162926.0.0"}, handle)
with open(os.path.join(tests, "canned.txt"), "w") as handle:
    handle.write(CANNED)
with open(os.path.join(tests, "run.sh"), "w") as handle:
    handle.write('#!/bin/bash\nprintf "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\\n" "$*" "$FRAME_APP" "$FRAME_R7" "$FRAME_TEST_DIR" '
                 '"$FRAME_PHOTOS" "${FRAME_ONLY:-}" "$HOME" "$XDG_CACHE_HOME" "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME" '
                 '> "$(dirname "$0")/asked.txt"\necho started >> "$(dirname "$0")/starts.txt"\n'
                 'cat "$(dirname "$0")/canned.txt"\nexit "${CANNED_EXIT:-1}"\n')
lock_file = os.path.join(base, "lock")
open(lock_file, "w").close()
meminfo = os.path.join(base, "meminfo")


def mem(text):
    with open(meminfo, "w") as handle:
        handle.write(text)


mem("MemTotal:        1973000 kB\nMemFree:          100000 kB\nMemAvailable:    1500000 kB\n")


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
env.update(HOME=home, FRAME_APP=app, FRAME_SELFTEST_TESTS=tests, FRAME_SELFTEST_POWER=on_cable,
           FRAME_SELFTEST_CLOCK="02:00", FRAME_SELFTEST_FREE="1", FRAME_SELFTEST_MEMINFO=meminfo,
           FRAME_SELFTEST_LOCKFILE=lock_file, FRAME_SELFTEST_UNSANDBOXED="1")
runs = [0]


def fresh():
    """A test folder of its own for the next run, as the unit's tmpfs is."""
    runs[0] += 1
    folder = os.path.join(base, "run-%d" % runs[0])
    env["FRAME_TEST_DIR"] = folder
    return folder


def run(extra=None, folder=None):
    """A run: (the finished process, its stdout, its summary or None)."""
    if folder is None:
        fresh()
    done = subprocess.run([sys.executable, wrapper] + (extra or []), env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=60)
    out = done.stdout.decode("utf-8", "replace")
    found = re.findall(r"^self-test summary: (.*)$", out, re.M)
    return done, out, (json.loads(found[-1]) if found else None)


done, out, summary = run()
test_dir = env["FRAME_TEST_DIR"]
log = os.path.join(test_dir, "selftest.log")
check("S5: the run ends with run.sh's exit code, and the summary line tells it",
      (done.returncode, (summary or {}).get("exit")), (1, 1))
check("S6: the summary: form 2, the release, the tests and FAIL lines as parsed, not a dry run, the log in the test folder",
      (summary["form"], summary["release"], summary["groups"], summary["failed"], summary["dry"], summary["log"]),
      (2, "261204162926.0.0", selftest.summarize(CANNED.splitlines(True))[0],
       selftest.summarize(CANNED.splitlines(True))[1], False, log))
stamp = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d$")
check("S7: started and ended as times with their offset, in order; the room it read is told",
      (bool(stamp.match(summary["started"])), bool(stamp.match(summary["ended"])), summary["started"] <= summary["ended"],
       summary["room"]["mem_available"], summary["room"]["free"] > 0), (True, True, True, 1500000 * 1024, True))
asked = open(os.path.join(tests, "asked.txt")).read().strip().split("|")
private = os.path.join(test_dir, "private")
check("S8: run.sh gets the night's groups, the app, release 7 in the app's selftest/, the test folder, the photos and no "
      "FRAME_ONLY; HOME and the XDG folders of its own inside the test folder",
      asked, ["night night2 battery barline wallclock quick", app, os.path.join(app, "selftest", "r7", "tablet"),
              test_dir, os.path.join(home, "Pictures", "frame"), "", os.path.join(private, "home"),
              os.path.join(private, "cache"), os.path.join(private, "runtime"), os.path.join(private, "config")])
text = open(log).read()
check("S9: the log and stdout both hold run.sh's whole output under a line naming the run",
      (text.count("==== frame-selftest "), CANNED in text, "release 261204162926.0.0" in text, CANNED in out),
      (1, True, True, True))
check("S10: the runtime folder is 0700, and nothing is written outside the test folder: HOME still empty",
      (oct(os.stat(os.path.join(private, "runtime")).st_mode & 0o777), os.listdir(home)), ("0o700", []))

env.update(FRAME_SELFTEST_DRY="1", CANNED_EXIT="0")
done, out, summary = run()
asked = open(os.path.join(tests, "asked.txt")).read().strip().split("|")
check("S12: the dry run: the group quick, FRAME_ONLY number-test.sh, marked dry, exit 0 passed on",
      (asked[0], asked[5], summary["dry"], summary["exit"], done.returncode), ("quick", "number-test.sh", True, 0, 0))
del env["FRAME_SELFTEST_DRY"], env["CANNED_EXIT"]

env["FRAME_SELFTEST_TESTS"] = os.path.join(base, "none")
done, out, summary = run()
check("S14: no tests there: exit 2, told as a FAIL line", (done.returncode, summary["exit"], summary["failed"][:1]),
      (2, 2, ["no tests at %s (install.sh puts them there with the app)" % env["FRAME_SELFTEST_TESTS"]]))
env["FRAME_SELFTEST_TESTS"] = tests

# A log already in the test folder, and a link where the log goes: neither
# is written to; the run does not start.
folder = fresh()
os.makedirs(folder)
with open(os.path.join(folder, "selftest.log"), "w") as handle:
    handle.write("someone's text\n")
done, out, summary = run(folder=folder)
check("S15: a file already where the log goes: not started (exit 2, no summary), the file unchanged",
      (done.returncode, summary, open(os.path.join(folder, "selftest.log")).read()), (2, None, "someone's text\n"))
folder = fresh()
os.makedirs(folder)
target = os.path.join(base, "precious.txt")
with open(target, "w") as handle:
    handle.write("precious\n")
os.symlink(target, os.path.join(folder, "selftest.log"))
done, out, summary = run(folder=folder)
check("S16: a link where the log goes: not followed, not started (exit 2), the link and its target unchanged",
      (done.returncode, os.readlink(os.path.join(folder, "selftest.log")), open(target).read()), (2, target, "precious\n"))


def starts():
    path = os.path.join(tests, "starts.txt")
    return len(open(path).readlines()) if os.path.exists(path) else 0


def skipped(extra=None):
    """A run: (exit, stopped, whether run.sh started, the summary)."""
    before = starts()
    done, out, summary = run(extra)
    return done.returncode, (summary or {}).get("stopped"), starts() > before, summary or {}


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
      (got[:3], got[3].get("power"), got[3].get("failed", [])[:1]),
      ((3, "power", False), "lightning online 0; battery Discharging",
       ["not started: no mains power (lightning online 0; battery Discharging)"]))
env["FRAME_SELFTEST_POWER"] = on_cable

# ---- the room: each reading alone, both fine, unreadable, malformed ----
for name, text, free, want in (
        ("R1: MemAvailable 700 MB (below 800): not started, exit 4, stopped: room",
         "MemAvailable:     700000 kB\n", "1", (4, "room", False)),
        ("R2: free space in the test folder below what is asked: not started, stopped: room",
         "MemAvailable:    1500000 kB\n", "1e18", (4, "room", False)),
        ("R3: no MemAvailable line: counts as too little", "MemTotal:        1973000 kB\n", "1", (4, "room", False)),
        ("R4: MemAvailable malformed: counts as too little", "MemAvailable:    lots kB\n", "1", (4, "room", False)),
        ("R5: both fine: it runs", "MemAvailable:     900000 kB\n", "1", (0, None, True))):
    mem(text)
    env["FRAME_SELFTEST_FREE"] = free
    check(name, skipped()[:3], want)
env["FRAME_SELFTEST_MEMINFO"] = os.path.join(base, "no-meminfo")
check("R6: /proc/meminfo unreadable: counts as too little", skipped()[:3], (4, "room", False))
env["FRAME_SELFTEST_MEMINFO"] = meminfo
mem("MemAvailable:    1500000 kB\n")
env["FRAME_SELFTEST_FREE"] = "1"

# ---- where HOME is writable it refuses, and writes nothing ----
del env["FRAME_SELFTEST_UNSANDBOXED"]
before = sorted(os.listdir(base)), sorted(os.listdir(home))
folder = fresh()
done = subprocess.run([sys.executable, wrapper, "--now"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
check("X1: HOME writable and no FRAME_SELFTEST_UNSANDBOXED: exit 7, it says why, no test folder, nothing new in HOME",
      (done.returncode, b"HOME is writable" in done.stdout, os.path.exists(folder),
       (sorted(os.listdir(base)), sorted(os.listdir(home))) == before), (7, True, False, True))
env["FRAME_SELFTEST_UNSANDBOXED"] = "1"
del env["CANNED_EXIT"]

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
fresh()
process = subprocess.Popen([sys.executable, wrapper], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
end = time.monotonic() + 20
while time.monotonic() < end and not (os.path.exists(pids_file) and len(open(pids_file).read().split()) >= 4):
    time.sleep(0.2)
pids = [int(pid) for pid in open(pids_file).read().split()] if os.path.exists(pids_file) else []
session = pids[-1] if pids else -1
# While this run goes on, a second one (by hand) ends at once and writes nothing.
second_dir = fresh()
second = subprocess.Popen([sys.executable, wrapper, "--now"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          start_new_session=True)
try:
    second.wait(timeout=15)
except subprocess.TimeoutExpired:
    # It ran instead of ending: its whole session goes, by its own id.
    os.killpg(second.pid, signal.SIGKILL)
    second.wait()
check("L1: a second run while one goes on: it ends at once (exit 5) and makes no test folder",
      (second.returncode, os.path.exists(second_dir)), (5, False))
with open(os.path.join(live, "lightning", "online"), "w") as handle:
    handle.write("0\n")
with open(os.path.join(live, "battery", "status"), "w") as handle:
    handle.write("Discharging\n")
pulled = time.monotonic()
try:
    process.wait(timeout=60)
except subprocess.TimeoutExpired:
    process.kill()
    process.wait()
took = time.monotonic() - pulled
found = re.findall(r"^self-test summary: (.*)$", process.stdout.read().decode("utf-8", "replace"), re.M)
summary = json.loads(found[-1]) if found else {}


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


if not os.path.isdir("/proc"):
    print("FAIL P5, P6: need Linux: without /proc the processes of a run cannot be told")
check("P5: the cable pulled during a run: stopped after the next reading, exit 3, stopped: power, told as a FAIL line",
      (process.returncode, summary.get("stopped"), [line[:31] for line in summary.get("failed", [])], took < 20),
      (3, "power", ["stopped: mains power gone (ligh"], True))
check("P6: every process of the run ended: run.sh, a timeout in its own group, an orphan, and one deaf to SIGTERM "
      "(SIGKILL after 10 s)", (len(pids), [pid for pid in pids if alive(pid)], in_session(session), took >= 9.5,
                               os.path.isdir("/proc")), (4, [], [], True, True))
for pid in in_session(session):     # never leave them behind, whatever the checks said
    os.kill(pid, 9)
env.update(FRAME_SELFTEST_TESTS=tests, FRAME_SELFTEST_POWER=on_cable)
del env["FRAME_SELFTEST_EVERY"], env["PIDS"]

# ---- the lint: nothing in frame-selftest.py that could delete, rename or overwrite ----
FORBIDDEN = {"remove", "unlink", "rmdir", "removedirs", "rename", "renames", "replace", "rmtree", "move", "truncate",
             "ftruncate", "write_text", "write_bytes", "symlink", "link", "copy", "copy2", "copyfile", "copytree",
             "chmod", "chown", "utime", "mkfifo", "system", "popen", "run", "call", "check_call", "check_output"}


def lint(source):
    """(forbidden calls, os.open calls with their flags, open() calls in a writing mode, Popen calls)."""
    tree = ast.parse(source)
    bad, opens, writes, popens = [], [], [], []
    for node in ast.walk(tree):
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            names = [alias.name for alias in node.names]
            if any(name.split(".")[0] in ("shutil", "tempfile", "pathlib", "tarfile") for name in names) or \
                    (isinstance(node, ast.ImportFrom) and (node.module or "").split(".")[0] in ("shutil", "tempfile", "pathlib", "tarfile", "os")):
                bad.append("import %s" % ",".join(names))
        if not isinstance(node, ast.Call):
            continue
        func = node.func
        name = func.attr if isinstance(func, ast.Attribute) else func.id if isinstance(func, ast.Name) else ""
        owner = func.value.id if isinstance(func, ast.Attribute) and isinstance(func.value, ast.Name) else ""
        if name in FORBIDDEN and owner in ("os", "shutil", "subprocess", ""):
            bad.append("%s.%s" % (owner, name))
        if owner == "os" and name == "open":
            opens.append(ast.unparse(node.args[1]) if len(node.args) > 1 else "")
        if name == "open" and owner == "":
            mode = node.args[1] if len(node.args) > 1 else next((k.value for k in node.keywords if k.arg == "mode"), None)
            text = mode.value if isinstance(mode, ast.Constant) else "r"
            if any(letter in str(text) for letter in "wax+"):
                writes.append(text)
        if name == "fdopen":
            mode = node.args[1] if len(node.args) > 1 else None
            if not (isinstance(mode, ast.Constant) and mode.value == "w"):
                writes.append("fdopen %s" % (ast.unparse(mode) if mode else "?"))
        if name == "Popen":
            popens.append(ast.unparse(node.args[0]) if node.args else "")
    return bad, opens, writes, popens


source = open(wrapper).read()
want_opens = ["os.O_RDONLY | os.O_NOFOLLOW", "os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW"]
check("N1: frame-selftest.py calls nothing that deletes, renames, replaces, truncates, copies or runs other programs; "
      "it opens for writing only its new log (O_CREAT|O_EXCL|O_NOFOLLOW) and its lock read-only; it starts only run.sh",
      lint(source), ([], want_opens, [], ["['bash', run_sh] + groups"]))
mutants = {
    "os.replace": source.replace("    return code\n\n\nif __name__", "    os.replace(log_path, log_path + '.x')\n    return code\n\n\nif __name__"),
    "open w": source.replace("    return code\n\n\nif __name__", "    open(log_path, 'w').close()\n    return code\n\n\nif __name__"),
    "no O_EXCL": source.replace("os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW", "os.O_WRONLY | os.O_CREAT | os.O_TRUNC"),
    "shutil": source.replace("import fcntl\n", "import fcntl\nimport shutil\n"),
}
check("N2: the lint fails each of its mutants (a replace, an open for writing, the log without O_EXCL, an import of shutil)",
      [name for name, text in mutants.items() if lint(text) == lint(source)], [])

# ---- quiesce.sh: the self-test stopped before an install, as the user manager knows it ----
quiesce = os.path.join(here, "..", "tablet", "quiesce.sh")
fake = os.path.join(base, "systemctl")
with open(fake, "w") as handle:
    handle.write('#!/bin/bash\n'
                 '# a stand-in: states in $UNITS as "unit LoadState ActiveState", calls in $CALLS\n'
                 'echo "$*" >> "$CALLS"\n'
                 'if [ "$2" = show ]; then\n'
                 '  [ -n "${DEAF:-}" ] && exit 1\n'
                 '  prop=$4 unit=$6\n'
                 '  line=$(grep "^$unit " "$UNITS") || line="$unit not-found inactive"\n'
                 '  set -- $line\n'
                 '  [ "$prop" = LoadState ] && echo "$2" || echo "$3"; exit 0\n'
                 'fi\n'
                 '[ "$2" = stop ] && [ "${FAIL_STOP:-}" = "$3" ] && exit 1\n'
                 'exit 0\n')
os.chmod(fake, 0o755)


def quiesced(states, **extra):
    units, calls = os.path.join(base, "units.txt"), os.path.join(base, "calls.txt")
    with open(units, "w") as handle:
        handle.write("".join("%s %s %s\n" % row for row in states))
    open(calls, "w").close()
    done = subprocess.run(["bash", quiesce], env=dict(env, SYSTEMCTL=fake, UNITS=units, CALLS=calls, **extra),
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=30)
    stops = [line.split()[2] for line in open(calls).read().splitlines() if line.split()[1:2] == ["stop"]]
    return done.returncode, stops


TIMER, NIGHT, NOW = "picture-frame-selftest.timer", "picture-frame-selftest.service", "picture-frame-selftest-now.service"
check("Q1: a first install (the user manager knows none of them): exit 0, nothing stopped", quiesced([]), (0, []))
check("Q2: all three known, the night run active: all three stopped, exit 0",
      quiesced([(TIMER, "loaded", "active"), (NIGHT, "loaded", "active"), (NOW, "loaded", "inactive")]),
      (0, [TIMER, NIGHT, NOW]))
check("Q3: a service still running after its unit file went (not-found, active): stopped",
      quiesced([(NIGHT, "not-found", "active")]), (0, [NIGHT]))
check("Q4: a stop that fails: exit 1", quiesced([(NIGHT, "loaded", "active")], FAIL_STOP=NIGHT)[0], 1)
check("Q5: a user manager that does not answer: exit 1, nothing stopped", quiesced([], DEAF="1"), (1, []))


# ---- install.sh: nothing on the tablet changes before the self-test is stopped ----
def installed(quiesce_exit):
    """install.sh against a stand-in ssh that notes each remote command:
    (exit, the remote commands in order)."""
    calls = os.path.join(base, "ssh-calls.txt")
    open(calls, "w").close()
    bindir = os.path.join(base, "ssh-bin")
    os.makedirs(bindir, exist_ok=True)
    with open(os.path.join(bindir, "ssh"), "w") as handle:
        handle.write('#!/bin/bash\nwhile [ "${1#-}" != "$1" ]; do shift; [ "$1" ] && shift; done\nshift\n'
                     'printf "%%s\\n" "$*" >> "%s"\ncat > /dev/null\n'
                     'case "$*" in "bash -s") exit %d ;; esac\nexit 0\n' % (calls, quiesce_exit))
    os.chmod(os.path.join(bindir, "ssh"), 0o755)
    # install.sh runs on a Mac: its packer takes bsdtar's --no-mac-metadata,
    # which GNU tar (Linux, CI) does not know. There a stand-in drops it.
    real_tar = subprocess.run(["sh", "-c", "command -v tar"], stdout=subprocess.PIPE, text=True).stdout.strip()
    if subprocess.run([real_tar, "--version"], stdout=subprocess.PIPE, text=True).stdout.startswith("tar (GNU tar)"):
        with open(os.path.join(bindir, "tar"), "w") as handle:
            handle.write('#!/bin/bash\nargs=()\nfor a in "$@"; do [ "$a" = --no-mac-metadata ] || args+=("$a"); done\n'
                         'exec %s "${args[@]}"\n' % real_tar)
        os.chmod(os.path.join(bindir, "tar"), 0o755)
    # The caller's own HOME and environment (git's safe.directory lives there,
    # on CI's checkout), not the test's.
    caller = {key: value for key, value in os.environ.items() if not key.startswith("FRAME_")}
    done = subprocess.run(["bash", os.path.join(here, "..", "install.sh"), "tablet@stand-in"],
                          env=dict(caller, PATH=bindir + os.pathsep + caller.get("PATH", ""), FRAME_SSH_OPTS=""),
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=120)
    return done.returncode, open(calls).read().splitlines(), done.stdout


repo_ready = os.path.exists(os.path.join(here, "..", ".git")) and os.path.isfile(os.path.join(here, "..", "install.sh"))
if repo_ready:
    code, calls, said = installed(1)
    check("Q6: install.sh, the self-test not stoppable: exit 3, and the only remote command was quiesce.sh",
          (code, calls), (3, ["bash -s"]))
    code, calls, said = installed(0)
    check("Q7: install.sh, all well: quiesce.sh first, then the app, the tests and release 7 into selftest/, then setup.sh",
          (code, [call.split("&&")[-1].strip() for call in calls]),
          (0, ["bash -s", 'tar -C "$HOME/.local/share/picture-frame" -xf -',
               'tar -C "$HOME/.local/share/picture-frame/selftest/tests" -xf -',
               'tar -C "$HOME/.local/share/picture-frame/selftest/r7" -xf -',
               'FRAME_FACES=0 sh "$HOME/.local/share/picture-frame/setup.sh"']))
else:
    print("     (no checkout around these tests: Q6 and Q7 need install.sh and git; they run in the repository and CI)")


# ---- archive-check.sh, install.sh's check of the copies ----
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


if os.path.isfile(checker):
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
        found = re.search(r'archive-check\.sh" "\$work/%s\.tar" ([^>|]*)>' % name, install)
        named[name] = sorted(found.group(1).split()) if found else None
    check("I4: install.sh asks archive-check.sh for what the self-test needs in selftest/",
          named, {name: sorted(files) for name, files in selftest.NEEDED.items()})
else:
    print("     (no checkout around these tests: I1-I4 need tools/archive-check.sh; they run in the repository and CI)")

print("test folder: %s" % base)
sys.exit(1 if failed else 0)
