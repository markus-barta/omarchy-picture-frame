#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The frame's own long tests, at night on the tablet (picture-frame-selftest.timer).

  frame-selftest.py             runs tests/run.sh night night2 battery barline
                                wallclock quick against the installed app, if
                                it is between 01:00 and 04:00
  frame-selftest.py --now       the same at any hour (started by hand:
                                picture-frame-selftest-now.service)

It runs only inside its systemd unit, which makes HOME read-only for the run
and gives it private tmpfs for /tmp, /var/tmp and /dev/shm, a memory limit
without swap, and no core files (see the units). So a run cannot write,
change or delete anything that lasts: its output lives in /tmp and goes with
the service, and its log and summary go to stdout, into the journal. Started
with a writable HOME it refuses (exit 7), unless FRAME_SELFTEST_UNSANDBOXED=1
(only the tests set it, with folders of their own). It deletes nothing.

Before a run, in this order (each a summary with "stopped", and no tests):
  - the hour: a run that is not --now starts only from 01:00 to 04:00 (a
    timer that elapsed during a sleep fires at the wake): "window", exit 0;
  - mains power, read from /sys/class/power_supply: a supply of type USB or
    Mains online, else a battery whose status is not Discharging; what cannot
    be read counts as no power: "power", exit 3;
  - room: at least 250 MB free in the test folder (/tmp) and 800 MB of
    MemAvailable, each read on its own, what cannot be read counting as too
    little: "room", exit 4.
During a run the power is read every 20 s. Without it, or stopped from
outside, every process of the run (run.sh's session: its tests, harnesses
and apps) gets SIGTERM, and SIGKILL 10 s later: "power" (exit 3) or
"signal" (128 + its number).

The tests get a HOME and XDG folders of their own inside the test folder,
so what Qt or a test writes lands in the tmpfs. run.sh's whole output goes to
stdout and to the log in the test folder; at the end one line
  self-test summary: {"form": 2, "started", "ended", "release", "exit", "dry",
   "log", "stopped", "power", "room": {"free", "mem_available"},
   "groups": [{"group", "test", "ok", "fail", "seconds", "result"}],
   "failed": ["F4: ...", ...]}
from run.sh's summary table and the FAIL lines of its tests. Read it with
  journalctl --user -u picture-frame-selftest.service -g "self-test summary"
It ends with run.sh's exit code.

FRAME_SELFTEST_DRY=1 runs one quick test only (FRAME_ONLY, by default
number-test.sh), to see the whole of this run end to end. Where things are
can be set: FRAME_APP, FRAME_R7, FRAME_TEST_DIR (default /tmp/frame-selftest),
FRAME_PHOTOS (as for run.sh), FRAME_SELFTEST_TESTS (the folder with run.sh),
FRAME_SELFTEST_POWER (the power supplies' folder), FRAME_SELFTEST_LOCKFILE (a
file to lock instead of this one). For the tests: FRAME_SELFTEST_CLOCK (the
time of day, HH:MM), FRAME_SELFTEST_EVERY (seconds between power readings),
FRAME_SELFTEST_FREE and FRAME_SELFTEST_MEM (bytes), FRAME_SELFTEST_MEMINFO (a
stand-in for /proc/meminfo).
"""
import datetime
import fcntl
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time

HOME = os.path.expanduser("~")
TEST_DIR = "/tmp/frame-selftest"        # a tmpfs of the unit's own (TemporaryFileSystem=)
NIGHT_GROUPS = ["night", "night2", "battery", "barline", "wallclock", "quick"]
LINE_MAX = 300      # a FAIL line in the summary is cut there
FAILED_MAX = 60     # and there are no more of them than this
WINDOW = (1 * 60, 4 * 60)       # a scheduled run starts from 01:00 to before 04:00 (minutes of the day)
POWER_EVERY = 20                # seconds between two readings of the power during a run
GRACE = 10                      # seconds from SIGTERM to SIGKILL
FREE = 250e6                    # bytes that must be free in the test folder
MEM = 800e6                     # MemAvailable needed: the unit's MemoryMax (500 MB) and 300 MB kept for the frame
# What the copies in the app's selftest/ folder must hold (install.sh names the
# same to tools/archive-check.sh).
NEEDED = {"tests": ["run.sh", "frame-env.sh", "harness.qml"], "r7": ["tablet/Main.qml"]}

# run.sh's table: "ok    quick  number-test.sh @app: 4 ok, 13 s",
# "FAIL  quick  sheet-test.sh @app: 21 ok, 1 FAIL, 21 of 22 ok, 82 s",
# "FAIL  quick  keep-chain-test.sh: release 7's app not found"
ROW = re.compile(r"^(ok|FAIL)\s+(\S+)\s+([^:]+?): (.*)$")
# and the header of each test's output: "=== quick: number-test.sh @app  (at most 90 s, 4 checks)"
HEADER = re.compile(r"^=== (\S+): (.+?)  \(at most ")


def summarize(lines):
    """run.sh's output as (groups, failed): a row of its summary table each,
    and the FAIL lines its tests printed (without "FAIL"), in their order and
    each once. A test that failed without a FAIL line of its own (timed out,
    too few checks) is told by its row."""
    groups, failed, seen, rows = [], [], set(), []
    in_table = False
    section = None      # the test whose output this is: from its header to the blank line after it
    said = {}           # (group, test) -> whether that test printed a FAIL line

    def add(text):
        text = text.strip()
        if len(text) > LINE_MAX:
            text = text[:LINE_MAX - 1] + "…"
        if text and text not in seen and len(failed) < FAILED_MAX:
            seen.add(text)
            failed.append(text)

    for raw in lines:
        line = raw.rstrip("\n")
        if line == "=== summary":
            in_table = True
            continue
        if in_table:
            row = ROW.match(line)
            if row:
                result, group, test, rest = row.groups()
                ok = re.match(r"(\d+) ok", rest)
                fail = re.search(r", (\d+) FAIL", rest)
                seconds = re.search(r", (\d+) s$", rest)
                entry = {"group": group, "test": test, "ok": int(ok.group(1)) if ok else 0,
                         "fail": int(fail.group(1)) if fail else 0,
                         "seconds": int(seconds.group(1)) if seconds else None, "result": result}
                groups.append(entry)
                rows.append((entry, "%s %s: %s" % (group, test, rest)))
            continue
        header = HEADER.match(line)
        if header:
            section = header.groups()
            said.setdefault(section, False)
        elif line.strip() == "":
            section = None
        elif re.match(r"^FAIL\b", line):
            add(re.sub(r"^FAIL\s*", "", line))
            if section:
                said[section] = True
    for entry, text in rows:
        key = (entry["group"], entry["test"])
        if entry["result"] != "FAIL" or said.get(key):
            continue
        # A test that did not start: run.sh said why in a FAIL line of its own.
        if key not in said and any(line.startswith(entry["test"].split()[0] + ":") for line in failed):
            continue
        add(text)
    return groups, failed


def now():
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def release_of(app):
    try:
        with open(os.path.join(app, "version", "release.json"), encoding="utf-8") as handle:
            return str(json.load(handle).get("version", ""))
    except (OSError, ValueError, AttributeError):
        return ""


# ---- before a run: the hour, the power, the room ----

def minute_of_day(env):
    clock = env.get("FRAME_SELFTEST_CLOCK", "")
    match = re.match(r"^(\d\d):(\d\d)$", clock)
    if match:
        return int(match.group(1)) * 60 + int(match.group(2))
    here = time.localtime()
    return here.tm_hour * 60 + here.tm_min


def in_window(minute):
    return WINDOW[0] <= minute < WINDOW[1]


def read(path):
    try:
        with open(path, encoding="ascii", errors="replace") as handle:
            return handle.read().strip()
    except OSError:
        return None


def on_mains(folder):
    """(True or False, what was read). On mains: a supply of type USB or
    Mains online; else a battery that says so (Charging, Full, Not charging).
    Anything else, Unknown, Discharging or nothing readable, counts as not on
    mains: the tablet boots tethered and must never run empty."""
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return False, "%s cannot be read" % folder
    seen = []
    batteries = []
    for name in names:
        kind = read(os.path.join(folder, name, "type"))
        if kind in ("USB", "Mains", "USB_C", "USB_PD", "USB_DCP", "USB_CDP", "USB_ACA"):
            online = read(os.path.join(folder, name, "online"))
            seen.append("%s online %s" % (name, online if online is not None else "unreadable"))
            if online == "1":
                return True, "; ".join(seen)
        elif kind == "Battery":
            batteries.append(name)
    for name in batteries:
        status = read(os.path.join(folder, name, "status"))
        seen.append("%s %s" % (name, status if status is not None else "unreadable"))
        if status in ("Charging", "Full", "Not charging"):
            return True, "; ".join(seen)
    return False, "; ".join(seen) or "no power supply"


def mem_available(path):
    """MemAvailable in bytes from /proc/meminfo (or a stand-in), None if it
    cannot be read or makes no sense."""
    text = read(path) or ""
    match = re.search(r"^MemAvailable:\s+(\d+) kB$", text, re.M)
    return int(match.group(1)) * 1024 if match else None


def room(test_dir, meminfo):
    """Free bytes on the test folder's filesystem and MemAvailable; None for
    what cannot be read."""
    try:
        info = os.statvfs(test_dir)
        free = info.f_bavail * info.f_frsize
    except OSError:
        free = None
    return {"free": free, "mem_available": mem_available(meminfo)}


def sandboxed(home):
    """Whether HOME is read-only for this process (systemd ProtectHome=read-only),
    read without writing anything."""
    try:
        return bool(os.statvfs(home).f_flag & os.ST_RDONLY)
    except OSError:
        return False


# ---- during a run: every process of it ----

def session_members(session):
    """The processes of run.sh's session that still run: its tests, their
    harnesses and apps, also those in process groups of their own (timeout
    makes one) and those whose parent ended. None where /proc cannot be read."""
    found = []
    try:
        entries = os.listdir("/proc")
    except OSError:
        return None
    for entry in entries:
        if not entry.isdigit():
            continue
        try:
            with open("/proc/%s/stat" % entry) as handle:
                stat = handle.read()
            fields = stat[stat.rindex(")") + 2:].split()
        except (OSError, ValueError):
            continue
        if len(fields) > 3 and fields[3] == str(session) and fields[0] != "Z" and int(entry) != os.getpid():
            found.append(int(entry))
    return found


def signal_all(session, number):
    for pid in session_members(session) or []:
        try:
            os.kill(pid, number)
        except OSError:
            pass
    try:
        os.killpg(session, number)
    except OSError:
        pass


def stop_run(process, grace=GRACE):
    """SIGTERM to every process of the run, SIGKILL to those left after the grace."""
    session = process.pid
    signal_all(session, signal.SIGTERM)
    deadline = time.monotonic() + grace
    while time.monotonic() < deadline:
        left = session_members(session)
        # Without /proc nothing tells what is left: the whole grace, then SIGKILL.
        if left is not None and not left and process.poll() is not None:
            return
        time.sleep(0.2)
    signal_all(session, signal.SIGKILL)


# ---- a run ----

def main():
    args = sys.argv[1:]
    if args not in ([], ["--now"]):
        sys.exit(__doc__)
    by_hand = args == ["--now"]
    env = dict(os.environ)
    if env.get("FRAME_SELFTEST_UNSANDBOXED") != "1" and not sandboxed(HOME):
        print("self-test: HOME is writable here; run me through picture-frame-selftest.service or "
              "picture-frame-selftest-now.service, which make it read-only. Nothing was run or written.", flush=True)
        return 7
    # One run at a time: the timer's and one by hand. The lock is this file,
    # opened read-only (HOME is read-only in the unit); nothing is written.
    lock_path = env.get("FRAME_SELFTEST_LOCKFILE") or os.path.abspath(__file__)
    try:
        lock = os.open(lock_path, os.O_RDONLY | os.O_NOFOLLOW)
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("self-test: another run is going on (or %s cannot be locked); this one ends without a run" % lock_path,
              flush=True)
        return 5
    # Where things are, read before the tests get a HOME of their own.
    app = os.path.abspath(env.get("FRAME_APP") or os.path.join(HOME, ".local", "share", "picture-frame"))
    r7 = os.path.abspath(env.get("FRAME_R7") or os.path.join(app, "selftest", "r7", "tablet"))
    tests = os.path.abspath(env.get("FRAME_SELFTEST_TESTS") or os.path.join(app, "selftest", "tests"))
    photos = os.path.abspath(env.get("FRAME_PHOTOS") or os.path.join(HOME, "Pictures", "frame"))
    test_dir = os.path.abspath(env.get("FRAME_TEST_DIR") or TEST_DIR)
    power_dir = env.get("FRAME_SELFTEST_POWER") or "/sys/class/power_supply"
    meminfo = env.get("FRAME_SELFTEST_MEMINFO") or "/proc/meminfo"
    every = float(env.get("FRAME_SELFTEST_EVERY") or POWER_EVERY)
    free_least = float(env.get("FRAME_SELFTEST_FREE") or FREE)
    mem_least = float(env.get("FRAME_SELFTEST_MEM") or MEM)
    dry = env.get("FRAME_SELFTEST_DRY") == "1"
    groups = ["quick"] if dry else NIGHT_GROUPS
    if dry:
        env["FRAME_ONLY"] = env.get("FRAME_ONLY") or "number-test.sh"
    env.update(FRAME_APP=app, FRAME_R7=r7, FRAME_PHOTOS=photos, FRAME_TEST_DIR=test_dir)
    # The tests run offscreen: no desktop, no display, no platform theme (a
    # GTK theme would try the desktop's display and end the app), and a HOME
    # and XDG folders of their own, inside the test folder.
    for key in ("WAYLAND_DISPLAY", "DISPLAY", "QT_QPA_PLATFORMTHEME", "QT_STYLE_OVERRIDE", "GDK_BACKEND"):
        env.pop(key, None)
    os.makedirs(test_dir, mode=0o700, exist_ok=True)
    private = os.path.join(test_dir, "private")
    for key, name in (("HOME", "home"), ("XDG_CACHE_HOME", "cache"), ("XDG_CONFIG_HOME", "config"),
                      ("XDG_DATA_HOME", "data"), ("XDG_STATE_HOME", "state"), ("XDG_RUNTIME_DIR", "runtime")):
        os.makedirs(os.path.join(private, name), mode=0o700, exist_ok=True)
        env[key] = os.path.join(private, name)

    started = now()
    log_path = os.path.join(test_dir, "selftest.log")
    release = release_of(app)
    lines = []
    stopped = None
    code = 0
    power = ""
    space = None
    try:
        log_fd = os.open(log_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    except OSError as error:
        print("self-test: FAIL not started: no log of its own in %s (%s)" % (test_dir, error), flush=True)
        return 2
    with os.fdopen(log_fd, "w", encoding="utf-8", errors="replace") as log:
        def out(text):
            log.write(text)
            log.flush()
            sys.stdout.write(text)
            sys.stdout.flush()

        def say(text):
            lines.append(text + "\n")
            out(text + "\n")
        out("==== frame-selftest %s: release %s, groups %s%s%s\n" % (
            started, release or "?", " ".join(groups), " (dry run: %s)" % env["FRAME_ONLY"] if dry else "",
            " (by hand)" if by_hand else ""))
        minute = minute_of_day(env)
        mains, power = on_mains(power_dir)
        run_sh = os.path.join(tests, "run.sh")
        if not by_hand and not in_window(minute):
            stopped = "window"
            out("skipped: %02d:%02d is outside 01:00 to 04:00 (by hand: --now)\n" % divmod(minute, 60))
        elif not mains:
            stopped, code = "power", 3
            say("FAIL not started: no mains power (%s)" % power)
        else:
            space = room(test_dir, meminfo)
            short = []
            if space["free"] is None or space["free"] < free_least:
                short.append("free in %s: %s (at least %d MB)" % (
                    test_dir, "unreadable" if space["free"] is None else "%d MB" % (space["free"] // 1000000),
                    free_least // 1e6))
            if space["mem_available"] is None or space["mem_available"] < mem_least:
                short.append("MemAvailable: %s (at least %d MB)" % (
                    "unreadable" if space["mem_available"] is None else "%d MB" % (space["mem_available"] // 1000000),
                    mem_least // 1e6))
            if short:
                stopped, code = "room", 4
                say("FAIL not started: too little room; %s" % "; ".join(short))
            elif not os.path.isfile(run_sh):
                code = 2
                say("FAIL no tests at %s (install.sh puts them there with the app)" % tests)
        if stopped is None and code == 0:
            process = subprocess.Popen(["bash", run_sh] + groups, cwd=tests, env=env, stdin=subprocess.DEVNULL,
                                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
                                       start_new_session=True)
            why = []
            through = threading.Event()

            def stop(reason):
                if not why:
                    why.append(reason)
                    threading.Thread(target=stop_run, args=(process,), daemon=True).start()

            def watch():
                # The power, every few seconds until the run is through.
                while not through.wait(every):
                    fine, seen = on_mains(power_dir)
                    if not fine:
                        why_power.append(seen)
                        stop("power")
                        return
            why_power = []
            signal.signal(signal.SIGTERM, lambda number, _frame: stop("signal %d" % number))
            watcher = threading.Thread(target=watch, daemon=True)
            watcher.start()
            for line in process.stdout:
                out(line)
                lines.append(line)
            code = process.wait()
            through.set()
            if code < 0:
                code = 128 - code       # ended by a signal: as a shell tells it
            if why and why[0] == "power":
                stopped, code = "power", 3
                say("FAIL stopped: mains power gone (%s); every process of the run was ended" % why_power[0])
            elif why:
                number = int(why[0].split()[1])
                stopped, code = "signal", 128 + number
                say("FAIL stopped from outside (signal %d) before the tests were through" % number)
            # Whatever a test left behind in the run's session goes too.
            if session_members(process.pid):
                stop_run(process)
    found, failed = summarize(lines)
    summary = {"form": 2, "started": started, "ended": now(), "release": release, "exit": code, "dry": dry,
               "log": log_path, "stopped": stopped, "power": power, "room": space, "groups": found, "failed": failed}
    print("self-test summary: %s" % json.dumps(summary, ensure_ascii=False), flush=True)
    print("self-test: exit %d%s, %d of %d tests ok, %d FAIL lines" % (
        code, ", stopped: %s" % stopped if stopped else "", sum(1 for entry in found if entry["result"] == "ok"),
        len(found), len(failed)), flush=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
