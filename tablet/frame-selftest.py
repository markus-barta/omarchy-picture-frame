#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The frame's own long tests, at night on the tablet (picture-frame-selftest.timer).

  frame-selftest.py               runs tests/run.sh night night2 battery barline
                                  wallclock quick against the installed app
  frame-selftest.py --place NAME  install.sh: a tar on stdin becomes
                                  ~/.local/share/picture-frame-tests/NAME

A run writes run.sh's whole output to ~/.cache/frame-tests/nightly-YYYYMMDD.log
(a second run on the same day goes on in the same file; the last seven files
are kept), and a summary to ~/.local/state/picture-frame/selftest.json, put in
place whole:
  {"form": 1, "started", "ended", "release", "exit", "dry", "log",
   "groups": [{"group", "test", "ok", "fail", "seconds", "result"}],
   "failed": ["F4: ...", ...]}
from run.sh's summary table and the FAIL lines of its tests. It ends with
run.sh's exit code. The tests' own folders in ~/.cache/frame-tests that are
older than three days go to the trash (gio trash), and only those: the names
the tests give them (num-1234, battery-1234-90, ...). The live frame is not
touched: each test runs the app with settings, state, battery and backlight
folders of its own.

FRAME_SELFTEST_DRY=1 runs one quick test only (FRAME_ONLY, by default
number-test.sh), to see the whole of this run end to end. Where things are
can be set: FRAME_APP, FRAME_R7, FRAME_TEST_DIR, FRAME_PHOTOS (as for run.sh),
FRAME_SELFTEST_TESTS (the folder with run.sh), XDG_STATE_HOME.
"""
import datetime
import json
import os
import re
import signal
import subprocess
import sys
import tarfile
import time

HOME = os.path.expanduser("~")
TESTS_HOME = os.path.join(HOME, ".local", "share", "picture-frame-tests")
NIGHT_GROUPS = ["night", "night2", "battery", "barline", "wallclock", "quick"]
# The folders the tests of those groups make in the test folder: <name>-<pid>,
# or <name>-<pid>-<rotation>; r7-<pid> is run.sh's own copy of release 7.
FOLDERS = ["night", "night2", "battery", "barline", "wall", "num", "choices", "settings", "sheet", "keep",
           "fields", "redate", "photolayer", "hidescope", "hidesync", "selftestdry", "r7"]
FOLDER = re.compile(r"^(%s)-\d+(-\d+)?$" % "|".join(re.escape(name) for name in FOLDERS))
FOLDER_DAYS = 3
LOGS_KEPT = 7
LINE_MAX = 300      # a FAIL line in the summary is cut there
FAILED_MAX = 60     # and there are no more of them than this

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


def trash(path):
    """Into the trash with gio; False (and the path left as it is) if that fails."""
    try:
        return subprocess.run(["gio", "trash", "--", path], stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, check=False).returncode == 0
    except OSError:
        return False


def tidy(test_dir):
    """The last seven nightly logs stay; the tests' own folders older than
    three days go to the trash. Returns what went, and what could not."""
    gone, kept = [], []
    try:
        names = sorted(os.listdir(test_dir))
    except OSError:
        return gone, kept
    logs = [name for name in names if re.match(r"^nightly-\d{8}\.log$", name)]
    old_logs = logs[:-LOGS_KEPT] if len(logs) > LOGS_KEPT else []
    limit = time.time() - FOLDER_DAYS * 86400
    old_folders = []
    for name in names:
        path = os.path.join(test_dir, name)
        if FOLDER.match(name) and os.path.isdir(path) and not os.path.islink(path):
            try:
                if os.lstat(path).st_mtime < limit:
                    old_folders.append(name)
            except OSError:
                pass
    for name in old_logs + old_folders:
        (gone if trash(os.path.join(test_dir, name)) else kept).append(name)
    return gone, kept


def place(name, source):
    """A tar on stdin as TESTS_HOME/<name>, whole: the copy before is kept as
    <name>.before, the one before that goes to the trash (or, without a trash,
    aside with the time in its name)."""
    if not re.match(r"^[a-z0-9]+$", name):
        sys.exit("frame-selftest: --place takes a plain name, like tests or r7")
    os.makedirs(TESTS_HOME, exist_ok=True)
    final = os.path.join(TESTS_HOME, name)
    new, before = final + ".new", final + ".before"
    for old in (new, before):
        if os.path.lexists(old) and not trash(old):
            os.rename(old, "%s.%s" % (old, time.strftime("%Y%m%d%H%M%S")))
    os.mkdir(new)
    with tarfile.open(fileobj=source, mode="r|") as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(new, filter="data")
        else:
            tar.extractall(new)
    if os.path.lexists(final):
        os.rename(final, before)
    os.rename(new, final)
    print("self-test: %s placed in %s" % (name, final))


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--place":
        place(sys.argv[2], sys.stdin.buffer)
        return 0
    env = dict(os.environ)
    app = env.setdefault("FRAME_APP", os.path.join(HOME, ".local", "share", "picture-frame"))
    env.setdefault("FRAME_R7", os.path.join(TESTS_HOME, "r7", "tablet"))
    test_dir = env.setdefault("FRAME_TEST_DIR", os.path.join(HOME, ".cache", "frame-tests"))
    env.setdefault("FRAME_PHOTOS", os.path.join(HOME, "Pictures", "frame"))
    tests = env.get("FRAME_SELFTEST_TESTS") or os.path.join(TESTS_HOME, "tests")
    state = os.path.join(env.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state"), "picture-frame")
    dry = env.get("FRAME_SELFTEST_DRY") == "1"
    groups = ["quick"] if dry else NIGHT_GROUPS
    if dry:
        env["FRAME_ONLY"] = env.get("FRAME_ONLY") or "number-test.sh"
    os.makedirs(test_dir, exist_ok=True)

    started = now()
    log_path = os.path.join(test_dir, "nightly-%s.log" % time.strftime("%Y%m%d"))
    release = release_of(app)
    lines = []
    stopped = []
    with open(log_path, "a", encoding="utf-8", errors="replace") as log:
        log.write("==== frame-selftest %s: release %s, groups %s%s\n" % (
            started, release or "?", " ".join(groups), " (dry run: %s)" % env["FRAME_ONLY"] if dry else ""))
        log.flush()
        run_sh = os.path.join(tests, "run.sh")
        if not os.path.isfile(run_sh):
            lines = ["FAIL no tests at %s (install.sh copies them there)\n" % tests]
            log.writelines(lines)
            code = 2
        else:
            process = subprocess.Popen(["bash", run_sh] + groups, cwd=tests, env=env, stdin=subprocess.DEVNULL,
                                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")

            def stop(number, _frame):
                # Stopped from outside (systemd's time is up): what ran is still told.
                stopped.append(number)
                process.terminate()
            signal.signal(signal.SIGTERM, stop)
            for line in process.stdout:
                log.write(line)
                lines.append(line)
            code = process.wait()
            if code < 0:
                code = 128 - code       # ended by a signal: as a shell tells it
            if stopped:
                lines.append("FAIL stopped from outside (signal %d) before the tests were through\n" % stopped[0])
                log.write(lines[-1])
                code = 128 + stopped[0]
    found, failed = summarize(lines)
    summary = {"form": 1, "started": started, "ended": now(), "release": release, "exit": code, "dry": dry,
               "log": log_path, "groups": found, "failed": failed}
    write_whole(os.path.join(state, "selftest.json"), json.dumps(summary, ensure_ascii=False, indent=1) + "\n")
    gone, kept = tidy(test_dir)
    print("self-test: exit %d, %d of %d tests ok, %d FAIL lines; log %s" % (
        code, sum(1 for entry in found if entry["result"] == "ok"), len(found), len(failed), log_path))
    if gone or kept:
        print("self-test: to the trash %s%s" % (" ".join(gone) or "nothing",
                                                 "; could not: " + " ".join(kept) if kept else ""))
    return code


if __name__ == "__main__":
    sys.exit(main())
