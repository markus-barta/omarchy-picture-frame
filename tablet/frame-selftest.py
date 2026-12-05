#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The frame's own long tests, at night on the tablet (picture-frame-selftest.timer).

  frame-selftest.py             runs tests/run.sh night night2 battery barline
                                wallclock quick against the installed app, if
                                it is between 01:00 and 04:00
  frame-selftest.py --now       the same at any hour (started by hand:
                                picture-frame-selftest-now.service)
  frame-selftest.py --place NAME SHA256
                                install.sh: a tar on stdin, checked (that sha256,
                                whole, what NAME needs: NEEDED), becomes
                                ~/.local/share/picture-frame-tests/NAME; install.sh
                                checks it the same way before sending
                                (tools/archive-check.sh)

Before a run, in this order (each a summary with "stopped", and no tests):
  - the hour: a run that is not --now starts only from 01:00 to 04:00 (a
    timer that elapsed during a sleep fires at the wake): "window", exit 0;
  - mains power, read from /sys/class/power_supply: a supply of type USB or
    Mains online, else a battery whose status is not Discharging; what cannot
    be read counts as no power: "power", exit 3;
  - room: ~/.cache/frame-tests, ~/.local/share/picture-frame-tests and the
    trash together over 1.5 GB, or less than 2 GB free: "storage", exit 4
    (nothing is deleted to make room, and nothing that is not the tests' own
    is ever deleted).
During a run the power is read every 20 s. Without it, or stopped from
outside, every process of the run (run.sh's session: its tests, harnesses
and apps) gets SIGTERM, and SIGKILL 10 s later: "power" (exit 3) or
"signal" (128 + its number).

A run writes run.sh's whole output to ~/.cache/frame-tests/nightly-YYYYMMDD.log
(a second run on the same day goes on in the same file; the last seven files
are kept), and a summary to ~/.local/state/picture-frame/selftest.json, put in
place whole:
  {"form": 1, "started", "ended", "release", "exit", "dry", "log", "stopped",
   "power", "storage": {"cache", "tests", "trash", "total", "free"},
   "groups": [{"group", "test", "ok", "fail", "seconds", "result"}],
   "failed": ["F4: ...", ...]}
from run.sh's summary table and the FAIL lines of its tests. It ends with
run.sh's exit code. The tests' own folders in ~/.cache/frame-tests that are
older than three days are deleted for good, and only those: the names the
tests give them (num-1234, battery-1234-90, ...), real folders of this user;
logs only as files of this user. And only when the run's folder is
~/.cache/frame-tests as written, and that is a real folder of this user, not a
link: a FRAME_TEST_DIR anywhere else, or another path to the same place (a
test's own folder, by mistake the photos), is never tidied, since a name
alone does not make a folder the tests'. Not into the trash: there
they would count against the room for ever, and the self-test would stop
itself within a week (decided 2026-12-05). The live frame is not
touched: each test runs the app with settings, state, battery and backlight
folders of its own.

FRAME_SELFTEST_DRY=1 runs one quick test only (FRAME_ONLY, by default
number-test.sh), to see the whole of this run end to end. Where things are
can be set: FRAME_APP, FRAME_R7, FRAME_TEST_DIR, FRAME_PHOTOS (as for run.sh),
FRAME_SELFTEST_TESTS (the folder with run.sh), XDG_STATE_HOME, XDG_DATA_HOME
(the trash), FRAME_SELFTEST_POWER (the power supplies' folder). For the
tests: FRAME_SELFTEST_CLOCK (the time of day, HH:MM), FRAME_SELFTEST_EVERY
(seconds between power readings), FRAME_SELFTEST_CAP and FRAME_SELFTEST_FREE
(bytes).
"""
import datetime
import hashlib
import fcntl
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tarfile
import threading
import time

HOME = os.path.expanduser("~")
TESTS_HOME = os.path.join(HOME, ".local", "share", "picture-frame-tests")
OWN_TEST_DIR = os.path.join(HOME, ".cache", "frame-tests")     # the only folder tidy() deletes in
NIGHT_GROUPS = ["night", "night2", "battery", "barline", "wallclock", "quick"]
# The folders the tests of those groups make in the test folder: <name>-<pid>,
# or <name>-<pid>-<rotation>; r7-<pid> is run.sh's own copy of release 7, and
# smoke-<pid> the smoke test's, run by hand before an install.
FOLDERS = ["night", "night2", "battery", "barline", "wall", "num", "choices", "settings", "sheet", "keep",
           "fields", "redate", "photolayer", "hidescope", "hidesync", "hold", "selftestdry", "r7", "smoke"]
FOLDER = re.compile(r"^(%s)-\d+(-\d+)?$" % "|".join(re.escape(name) for name in FOLDERS))
FOLDER_DAYS = 3
LOGS_KEPT = 7
LINE_MAX = 300      # a FAIL line in the summary is cut there
FAILED_MAX = 60     # and there are no more of them than this
WINDOW = (1 * 60, 4 * 60)       # a scheduled run starts from 01:00 to before 04:00 (minutes of the day)
POWER_EVERY = 20                # seconds between two readings of the power during a run
GRACE = 10                      # seconds from SIGTERM to SIGKILL
CAP = 1.5e9                     # bytes the tests, their copies and the trash may take together
FREE = 2e9                      # bytes that must stay free
# What a copy must hold (--place here; install.sh names the same to tools/archive-check.sh).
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


def write_whole(path, text):
    """The file is either as it was or as written, never half."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    new = path + ".new"
    with open(new, "w", encoding="utf-8") as handle:
        handle.write(text)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(new, path)


def mine(path):
    """What lstat says of path, if it is this user's; else None (also when it
    is gone or cannot be read). A link is a link here, never what it points to."""
    try:
        info = os.lstat(path)
    except OSError:
        return None
    return info if info.st_uid == os.getuid() else None


def remove(path):
    """Gone for good, only if it is this user's: a real folder with all in it
    (rmtree removes a link inside, never follows it, and refuses a link given
    to it), or a file or a link itself. False if not this user's or if that
    fails (what is left stays). Only for what the tests and install.sh made:
    their own folders and copies, never the frame's or anyone else's."""
    info = mine(path)
    if info is None:
        return False
    try:
        if stat.S_ISDIR(info.st_mode):
            shutil.rmtree(path)
        else:
            os.unlink(path)
        return True
    except OSError:
        return False


def own_test_dir(test_dir):
    """Whether test_dir is ~/.cache/frame-tests as written (only a trailing
    slash or the like is evened out; no link is resolved, so another path to
    the same place does not count), and that is a real folder of this user,
    not a link."""
    if os.path.normpath(test_dir) != os.path.normpath(OWN_TEST_DIR):
        return False
    info = mine(OWN_TEST_DIR)
    return info is not None and stat.S_ISDIR(info.st_mode)


def tidy(test_dir):
    """The last seven nightly logs stay (files of this user; older ones are
    unlinked, never anything else of that name); the tests' own folders older
    than three days are deleted for good (real folders of this user with a
    name the tests give). Only when test_dir is ~/.cache/frame-tests as
    written and a real folder of this user (own_test_dir); anywhere else
    nothing is deleted. Returns what went, and what could not."""
    gone, kept = [], []
    if not own_test_dir(test_dir):
        return gone, kept
    test_dir = OWN_TEST_DIR     # from here on the folder checked, not the path given
    try:
        names = sorted(os.listdir(test_dir))
    except OSError:
        return gone, kept
    limit = time.time() - FOLDER_DAYS * 86400
    logs, old_folders = [], []
    for name in names:
        info = mine(os.path.join(test_dir, name))
        if info is None:
            continue
        if re.match(r"^nightly-\d{8}\.log$", name) and stat.S_ISREG(info.st_mode):
            logs.append(name)
        elif FOLDER.match(name) and stat.S_ISDIR(info.st_mode) and info.st_mtime < limit:
            old_folders.append(name)
    for name in (logs[:-LOGS_KEPT] if len(logs) > LOGS_KEPT else []):
        try:
            os.unlink(os.path.join(test_dir, name))     # a folder of that name would refuse
            gone.append(name)
        except OSError:
            kept.append(name)
    for name in old_folders:
        (gone if remove(os.path.join(test_dir, name)) else kept).append(name)
    return gone, kept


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


def size_of(path):
    """Bytes on disk below a path (as du counts them), links not followed."""
    total = 0
    for root, folders, files in os.walk(path, onerror=lambda error: None):
        for name in folders + files:
            try:
                info = os.lstat(os.path.join(root, name))
            except OSError:
                continue
            total += info.st_blocks * 512 if hasattr(info, "st_blocks") else info.st_size
    return total


def storage(test_dir, trash_dir):
    sizes = {"cache": size_of(test_dir), "tests": size_of(TESTS_HOME), "trash": size_of(trash_dir)}
    sizes["total"] = sizes["cache"] + sizes["tests"] + sizes["trash"]
    try:
        info = os.statvfs(test_dir)
        sizes["free"] = info.f_bavail * info.f_frsize
    except OSError:
        sizes["free"] = 0
    return sizes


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
    deadline = time.time() + grace
    while time.time() < deadline:
        left = session_members(session)
        # Without /proc nothing tells what is left: the whole grace, then SIGKILL.
        if left is not None and not left and process.poll() is not None:
            return
        time.sleep(0.2)
    signal_all(session, signal.SIGKILL)


# ---- install.sh's copies ----

def check_archive(name, path):
    """The sha256 of a tar that is whole (read to its end) and holds what NAME
    needs; exits with the reason otherwise."""
    if name not in NEEDED:
        sys.exit("frame-selftest: no such copy: %r (tests or r7)" % name)
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    try:
        with tarfile.open(path, mode="r:") as tar:
            names = set()
            for member in tar:              # read to the end: a cut inside a member fails here
                names.add(os.path.normpath(member.name))
                if member.isfile():
                    tar.extractfile(member).read()
    except (tarfile.TarError, OSError, EOFError) as error:
        sys.exit("frame-selftest: %s is not a whole tar: %s" % (path, error))
    missing = [needed for needed in NEEDED[name] if os.path.normpath(needed) not in names]
    if missing:
        sys.exit("frame-selftest: %s lacks %s" % (path, ", ".join(missing)))
    return digest.hexdigest()


def place(name, sha256, source):
    """A tar on stdin as TESTS_HOME/<name>, whole and checked: the sha256
    install.sh sent, a whole tar, what <name> needs. Only then the copy before
    is kept as <name>.before, and the one before that is deleted for good (or,
    where that fails, put aside with the time in its name). On any mismatch the
    installed copy stays as it is."""
    if name not in NEEDED or not re.match(r"^[0-9a-f]{64}$", sha256 or ""):
        sys.exit("frame-selftest: --place takes tests or r7, and the archive's sha256")
    os.makedirs(TESTS_HOME, exist_ok=True)
    final = os.path.join(TESTS_HOME, name)
    new, before, incoming = final + ".new", final + ".before", final + ".incoming.tar"
    with open(incoming, "wb") as handle:
        for block in iter(lambda: source.read(1 << 20), b""):
            handle.write(block)
    got = check_archive(name, incoming)
    if got != sha256:
        sys.exit("frame-selftest: %s arrived with sha256 %s, not %s: the copy in place stays" % (name, got, sha256))
    for old in (new, before):
        if os.path.lexists(old) and not remove(old):
            os.rename(old, "%s.%s" % (old, time.strftime("%Y%m%d%H%M%S")))
    os.mkdir(new)
    with tarfile.open(incoming, mode="r:") as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(new, filter="data")
        else:
            tar.extractall(new)
    if os.path.lexists(final):
        os.rename(final, before)
    os.rename(new, final)
    os.replace(incoming, final + ".tar")        # the archive of the copy in place, for a look
    print("self-test: %s placed in %s (sha256 %s)" % (name, final, sha256[:12]))


# ---- a run ----

def main():
    args = sys.argv[1:]
    if len(args) == 3 and args[0] == "--place":
        place(args[1], args[2], sys.stdin.buffer)
        return 0
    if args not in ([], ["--now"]):
        sys.exit(__doc__)
    by_hand = args == ["--now"]
    env = dict(os.environ)
    # One run at a time: one by hand and the timer's share the logs, the test
    # folders and the summary. A second one ends at once and writes nothing.
    lock_dir = os.path.join(env.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state"), "picture-frame")
    os.makedirs(lock_dir, exist_ok=True)
    lock = open(os.path.join(lock_dir, "selftest.lock"), "a")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        print("self-test: another run is going on; this one ends without a run", flush=True)
        return 5
    app = env.setdefault("FRAME_APP", os.path.join(HOME, ".local", "share", "picture-frame"))
    env.setdefault("FRAME_R7", os.path.join(TESTS_HOME, "r7", "tablet"))
    test_dir = env.setdefault("FRAME_TEST_DIR", os.path.join(HOME, ".cache", "frame-tests"))
    env.setdefault("FRAME_PHOTOS", os.path.join(HOME, "Pictures", "frame"))
    tests = env.get("FRAME_SELFTEST_TESTS") or os.path.join(TESTS_HOME, "tests")
    state = os.path.join(env.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state"), "picture-frame")
    trash_dir = os.path.join(env.get("XDG_DATA_HOME") or os.path.join(HOME, ".local", "share"), "Trash")
    power_dir = env.get("FRAME_SELFTEST_POWER") or "/sys/class/power_supply"
    every = float(env.get("FRAME_SELFTEST_EVERY") or POWER_EVERY)
    cap = float(env.get("FRAME_SELFTEST_CAP") or CAP)
    free_least = float(env.get("FRAME_SELFTEST_FREE") or FREE)
    dry = env.get("FRAME_SELFTEST_DRY") == "1"
    groups = ["quick"] if dry else NIGHT_GROUPS
    if dry:
        env["FRAME_ONLY"] = env.get("FRAME_ONLY") or "number-test.sh"
    os.makedirs(test_dir, exist_ok=True)

    started = now()
    log_path = os.path.join(test_dir, "nightly-%s.log" % time.strftime("%Y%m%d"))
    release = release_of(app)
    lines = []
    stopped = None
    code = 0
    power = ""
    sizes = None
    with open(log_path, "a", encoding="utf-8", errors="replace") as log:
        def say(text):
            lines.append(text + "\n")
            log.write(text + "\n")
            log.flush()
        log.write("==== frame-selftest %s: release %s, groups %s%s%s\n" % (
            started, release or "?", " ".join(groups), " (dry run: %s)" % env["FRAME_ONLY"] if dry else "",
            " (by hand)" if by_hand else ""))
        log.flush()
        minute = minute_of_day(env)
        mains, power = on_mains(power_dir)
        run_sh = os.path.join(tests, "run.sh")
        if not by_hand and not in_window(minute):
            stopped = "window"
            log.write("skipped: %02d:%02d is outside 01:00 to 04:00 (by hand: --now)\n" % divmod(minute, 60))
        elif not mains:
            stopped, code = "power", 3
            say("FAIL not started: no mains power (%s)" % power)
        else:
            sizes = storage(test_dir, trash_dir)
            if sizes["total"] > cap or sizes["free"] < free_least:
                stopped, code = "storage", 4
                say("FAIL not started: the tests, their copies and the trash take %.2f GB (at most %.2f), %.2f GB free "
                    "(at least %.2f)" % (sizes["total"] / 1e9, cap / 1e9, sizes["free"] / 1e9, free_least / 1e9))
            elif not os.path.isfile(run_sh):
                code = 2
                say("FAIL no tests at %s (install.sh copies them there)" % tests)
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
                log.write(line)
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
    summary = {"form": 1, "started": started, "ended": now(), "release": release, "exit": code, "dry": dry,
               "log": log_path, "stopped": stopped, "power": power, "storage": sizes, "groups": found, "failed": failed}
    write_whole(os.path.join(state, "selftest.json"), json.dumps(summary, ensure_ascii=False, indent=1) + "\n")
    gone, kept = [], []
    if stopped is None and code != 2:
        if own_test_dir(test_dir):
            gone, kept = tidy(test_dir)
        else:
            print("self-test: %s is not %s: nothing deleted" % (test_dir, OWN_TEST_DIR))
    print("self-test: exit %d%s, %d of %d tests ok, %d FAIL lines; log %s" % (
        code, ", stopped: %s" % stopped if stopped else "", sum(1 for entry in found if entry["result"] == "ok"),
        len(found), len(failed), log_path))
    if gone or kept:
        print("self-test: deleted %s%s" % (" ".join(gone) or "nothing",
                                           "; could not: " + " ".join(kept) if kept else ""))
    return code


if __name__ == "__main__":
    sys.exit(main())
