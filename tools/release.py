#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Reserve a version for a release of the picture frame, and check the version files.

A release is what install.sh puts on a tablet from the main branch. Its
version is an INSPR calendar version, YYMMDDhhmmss.0.0: the second, in UTC,
at which it was reserved. It is reserved once, here, and written to the
files below; nothing derives it from a clock again.

  tools/release.py reserve <draft.json>   reserve now, write the files
  tools/release.py check                  fail if the files disagree
  tools/release.py notes                  write the history the frame shows
                                          anew from the frozen files; reserves
                                          nothing

The draft says what the release brings, for the person using the frame:

  { "kind": "feature",                       (or "fix", "maintenance")
    "headline_de": "...", "headline_en": "...",
    "items": [ { "pill_de": "...", "pill_en": "...",
                 "benefit_de": "...", "benefit_en": "...",
                 "group": "features" } ] }   (or "fixes")

Files, all in the repository:
  VERSION                                  the version, one line
  release-notes/<version>.json             what that release brought, frozen
  tablet/version/release.json              the release in force
  tablet/version/notes.json                the history the frame shows, built
                                           from release-notes/, newest first,
                                           and after them the milestones
  history/before-the-first-release.json    what was built before the first
                                           release, frozen. Milestones of the
                                           main branch, each with its commit
                                           and that commit's second. They are
                                           not releases: they carry no
                                           version, and none is given to them
                                           after the fact.
  tablet/version/calendar-version-display.json
                                           how a version is drawn; a copy of
                                           lib/calendar-version-display.json
                                           of inspr-modules
  tablet/version/display-pin.json          which copy that is: the source
                                           revision and the sha256 it must
                                           have. A new copy needs this file
                                           changed by hand, and reviewed.
After `reserve`: commit, merge, and tag the merged commit v<version>.

The scheme declared is inspr-calver-3 (label INSPR-CalVer3), as the INSPR
versioning doctrine asks of every new reservation. inspr-calendar-v2, the
same coordinate under its earlier name, is accepted in what is already
written, never written anew.
"""
import datetime
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCHEME = "inspr-calver-3"
EARLIER_SCHEME = "inspr-calendar-v2"    # the same coordinate; valid in history only
GRAMMAR = re.compile(r"^([1-9][0-9])(0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])([01][0-9]|2[0-3])([0-5][0-9])([0-5][0-9])\.0\.0$")
MONTHS_DE = ["Jänner", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
DISPLAY = "tablet/version/calendar-version-display.json"
DISPLAY_PIN = "tablet/version/display-pin.json"
MILESTONES = "history/before-the-first-release.json"
MILESTONE_SECOND = "%Y-%m-%dT%H:%M:%SZ"
COMMIT = re.compile(r"^[0-9a-f]{40}$")
# Nothing of a private tracker belongs into what the frame shows.
TICKET = re.compile(r"\b[A-Z][A-Z0-9]{1,9}-[0-9]+\b")


def path(*parts):
    return os.path.join(ROOT, *parts)


def read(name):
    with open(path(name), encoding="utf-8") as handle:
        return json.load(handle)


def write(name, data):
    os.makedirs(os.path.dirname(path(name)), exist_ok=True)
    with open(path(name) + ".new", "w", encoding="utf-8") as handle:
        json.dump(data, handle, indent=2, ensure_ascii=False)
        handle.write("\n")
    os.replace(path(name) + ".new", path(name))


def write_new(name, data):
    """Write a file that must not be there yet; False if it is."""
    os.makedirs(os.path.dirname(path(name)), exist_ok=True)
    try:
        with open(path(name), "x", encoding="utf-8") as handle:
            json.dump(data, handle, indent=2, ensure_ascii=False)
            handle.write("\n")
    except FileExistsError:
        return False
    return True


def moment_of(version):
    """The UTC second a version stands for; ValueError if it is not one."""
    found = GRAMMAR.match(version)
    if not found:
        raise ValueError("not a calendar version: %r" % version)
    year, month, day, hour, minute, second = (int(part) for part in found.groups())
    return datetime.datetime(2000 + year, month, day, hour, minute, second, tzinfo=datetime.timezone.utc)


def snapshots():
    """Every frozen release, oldest first, as (version, data)."""
    folder = path("release-notes")
    names = sorted(name for name in os.listdir(folder) if name.endswith(".json")) if os.path.isdir(folder) else []
    return [(name[:-5], read(os.path.join("release-notes", name))) for name in names]


def milestones():
    """What was built before the first release, oldest first; none where the file is not there."""
    if not os.path.exists(path(MILESTONES)):
        return []
    return read(MILESTONES)["milestones"]


def milestone_moment(entry):
    """The UTC second a milestone names; ValueError if it names none."""
    return datetime.datetime.strptime(str(entry.get("at", "")), MILESTONE_SECOND).replace(tzinfo=datetime.timezone.utc)


def date_de(at):
    return "%d. %s %d" % (at.day, MONTHS_DE[at.month - 1], at.year)


def build_notes():
    """The history the frame shows: the releases, newest first, then the
    milestones of before the first release, newest first. A milestone has the
    kind "milestone" and neither a version nor a scheme."""
    notes = []
    for version, data in reversed(snapshots()):
        notes.append({
            "version": version,
            "scheme": data["version_scheme"],
            "date": date_de(moment_of(version)),
            "kind": data["kind"],
            "headline": data["headline_de"],
            "intro": "",
            "items": [{"label": item["pill_de"], "text": item["benefit_de"]} for item in data["items"]],
        })
    for entry in reversed(milestones()):
        notes.append({
            "kind": "milestone",
            "date": date_de(milestone_moment(entry)),
            "headline": entry["headline_de"],
            "intro": "",
            "items": [{"label": item["pill_de"], "text": item["benefit_de"]} for item in entry["items"]],
        })
    return notes


def display_digest():
    with open(path(DISPLAY), "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()


def display_problems():
    """The copy of the display file must be the one the pin names."""
    try:
        pin = read(DISPLAY_PIN)
    except (OSError, ValueError) as error:
        return ["cannot read %s: %s" % (DISPLAY_PIN, error)]
    problems = []
    if not re.match(r"^[0-9a-f]{40}$", str(pin.get("source_revision", ""))):
        problems.append("%s names no source revision" % DISPLAY_PIN)
    if not pin.get("source_repository") or not pin.get("source_path"):
        problems.append("%s does not say where the file comes from" % DISPLAY_PIN)
    try:
        if pin.get("sha256") != display_digest():
            problems.append("%s is not the copy %s names; a new copy needs the pin changed and reviewed" % (DISPLAY, DISPLAY_PIN))
        if read(DISPLAY).get("schema") != "inspr.calendar-version-display.v1":
            problems.append("%s has another schema" % DISPLAY)
    except (OSError, ValueError) as error:
        problems.append("cannot read %s: %s" % (DISPLAY, error))
    return problems


def check_texts(entry, grouped):
    """A headline and one to five items, each in both languages, and nothing
    that looks like a ticket key. The items of a release also name a group."""
    problems = []
    for key in ("headline_de", "headline_en"):
        if not str(entry.get(key, "")).strip():
            problems.append("no %s" % key)
    items = entry.get("items")
    if not isinstance(items, list) or not all(isinstance(item, dict) for item in items):
        return problems + ["items must be a list of entries"]
    if not 1 <= len(items) <= 5:
        problems.append("one to five items are wanted, this has %d" % len(items))
    for item in items:
        for key in ("pill_de", "pill_en", "benefit_de", "benefit_en"):
            if not str(item.get(key, "")).strip():
                problems.append("an item has no %s" % key)
        if grouped and item.get("group") not in ("features", "fixes"):
            problems.append("group must be features or fixes")
    if TICKET.search(json.dumps(entry, ensure_ascii=False)):
        problems.append("something that looks like a ticket key")
    return problems


def check_draft(draft):
    problems = []
    if draft.get("kind") not in ("feature", "fix", "maintenance"):
        problems.append("kind must be feature, fix or maintenance")
    return problems + check_texts(draft, True)


def snapshot_problems(every):
    """Every frozen release names its version and a scheme that is known, is
    frozen, and comes later than the one before."""
    problems = []
    before = None
    for name, data in every:
        if not isinstance(data, dict):
            problems.append("release-notes/%s.json is not a release" % name)
            continue
        try:
            at = moment_of(name)
        except ValueError as error:
            problems.append(str(error))
            continue
        if before and at <= before:
            problems.append("%s is not later than the release before" % name)
        before = at
        if data.get("version") != name or data.get("frozen") is not True:
            problems.append("release-notes/%s.json does not name its version or is not frozen" % name)
        if data.get("version_scheme") not in (SCHEME, EARLIER_SCHEME):
            problems.append("release-notes/%s.json declares the scheme %r" % (name, data.get("version_scheme")))
        problems += ["release-notes/%s.json: %s" % (name, problem) for problem in check_draft(data)]
    return problems


def history_problems(every):
    """What the history the frame shows is built from, the frozen releases
    `every` and the milestones, must be sound before anything is built."""
    return snapshot_problems(every) + milestone_problems(every[0][0] if every else None)


def milestone_problems(first_version):
    """The milestones are frozen history of before the first release (the
    version `first_version`, None while there is none): in order, earlier than
    it, each with its commit on the main branch, and none with a version."""
    if not os.path.exists(path(MILESTONES)):
        return []
    first = None
    if first_version:
        try:
            first = moment_of(first_version)
        except ValueError:
            pass        # said with the releases
    # The main branch as it was at the first release, where its tag is here;
    # before there is one, as it is now.
    anchor = "HEAD"
    if first and git("rev-parse", "--verify", "--quiet", "refs/tags/v%s^{commit}" % first_version):
        anchor = "v%s" % first_version
    try:
        data = read(MILESTONES)
    except (OSError, ValueError) as error:
        return ["cannot read %s: %s" % (MILESTONES, error)]
    if not isinstance(data, dict):
        return ["%s is not a milestone file" % MILESTONES]
    problems = []
    if data.get("schema") != "picture-frame.milestones.v1" or data.get("frozen") is not True:
        problems.append("%s has another schema or is not frozen" % MILESTONES)
    entries = data.get("milestones")
    if not isinstance(entries, list) or not entries or not all(isinstance(entry, dict) for entry in entries):
        return problems + ["%s must list its milestones" % MILESTONES]
    before = None
    for number, entry in enumerate(entries, 1):
        where = "%s, milestone %d" % (MILESTONES, number)
        if "version" in entry or "version_scheme" in entry:
            problems.append("%s carries a version; a milestone has none" % where)
        problems += ["%s: %s" % (where, problem) for problem in check_texts(entry, False)]
        commit = str(entry.get("commit", ""))
        if not COMMIT.match(commit):
            problems.append("%s names no commit (40 hex digits)" % where)
        try:
            at = milestone_moment(entry)
        except ValueError:
            problems.append("%s: at must be a UTC second like 2026-12-01T22:18:29Z" % where)
            continue
        if before and at <= before:
            problems.append("%s is not later than the one before" % where)
        before = at
        if first and at >= first:
            problems.append("%s is not earlier than the first release" % where)
        if COMMIT.match(commit):
            problems += ["%s: %s" % (where, problem) for problem in commit_problems(commit, at, anchor)]
    return problems


def git(*arguments):
    """What git says in this checkout, or None where it cannot be asked or says no."""
    try:
        said = subprocess.run(("git", "-C", ROOT) + arguments, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None
    return said.stdout.strip() if said.returncode == 0 else None


def commit_problems(commit, at, anchor):
    """In a git checkout with its whole history, a milestone's commit must be
    there, its second must be the commit's, and it must lie on the main
    branch: among the first parents of `anchor`. Work that was never merged,
    and the commits a merge brought in from its branch, are not milestones of
    main. Elsewhere (an unpacked archive, a shallow clone) there is nothing to
    hold it against."""
    if git("rev-parse", "--is-shallow-repository") != "false":
        return []
    second = git("show", "-s", "--format=%ct", commit + "^{commit}")
    if second is None:
        return ["the commit %s is not in this repository" % commit[:7]]
    if second != str(int(at.timestamp())):
        return ["at is not the second of the commit %s" % commit[:7]]
    line = git("rev-list", "--first-parent", anchor + "^{commit}")
    if line is None:
        return ["cannot hold the commit %s against the main branch: git does not list %s" % (commit[:7], anchor)]
    if commit not in line.split():
        return ["the commit %s is not on the main branch (the first parents of %s)" % (commit[:7], anchor)]
    return []


def reserve(draft_path):
    with open(draft_path, encoding="utf-8") as handle:
        draft = json.load(handle)
    problems = check_draft(draft) + display_problems() + history_problems(snapshots())
    if problems:
        return problems
    # One reservation at a time in this checkout: the history is read and the
    # second is chosen under a lock on the repository folder.
    folder = os.open(ROOT, os.O_RDONLY)
    try:
        fcntl.flock(folder, fcntl.LOCK_EX)
        return reserve_locked(draft)
    finally:
        os.close(folder)


def reserve_locked(draft):
    earlier = snapshots()
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    # A version is later than the one before; in the same second it waits for the next.
    while earlier and now <= moment_of(earlier[-1][0]):
        if moment_of(earlier[-1][0]) - now > datetime.timedelta(seconds=5):
            return ["the last version lies in the future: %s" % earlier[-1][0]]
        time.sleep(0.25)
        now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    version = now.strftime("%y%m%d%H%M%S") + ".0.0"
    stamp = now.strftime("%Y-%m-%dT%H:%M:%SZ")
    if not write_new("release-notes/%s.json" % version, {
        "schema": "inspr.release-note-snapshot.v1",
        "version": version,
        "version_scheme": SCHEME,
        "captured_at": stamp,
        "membership_source": "release-draft",
        "field_source": "release-draft",
        "frozen": True,
        "kind": draft["kind"],
        "headline_en": draft["headline_en"].strip(),
        "headline_de": draft["headline_de"].strip(),
        "items": [{key: item[key].strip() for key in ("pill_en", "pill_de", "benefit_en", "benefit_de", "group")}
                  for item in draft["items"]],
        "hidden": 0,
        "gaps": [],
    }):
        return ["release-notes/%s.json is there already; a frozen release is never written over" % version]
    pin = read(DISPLAY_PIN)
    write("tablet/version/release.json", {
        "version_scheme": SCHEME,
        "version": version,
        "release_channel": "stable",
        "release_sequence": len(earlier) + 1,
        "reserved_at": stamp,
        "legacy": {
            "present": False,
            "note": "This project has no legacy releases. There is no last_legacy_version, "
                    "first_calendar_version, or mixed-era compatibility window.",
        },
        "presentation": {
            "own": True,
            "renderer": "tablet/VersionStamp.qml",
            "display": {
                "file": DISPLAY,
                "source_repository": pin["source_repository"],
                "source_path": pin["source_path"],
                "source_revision": pin["source_revision"],
                "sha256": pin["sha256"],
            },
            "active_surfaces": ["settings sheet version stamp", "version history sheet"],
            "runtime_editor_fetch": False,
        },
    })
    write("tablet/version/notes.json", build_notes())
    with open(path("VERSION"), "w", encoding="utf-8") as handle:
        handle.write(version + "\n")
    print("reserved %s (release %d)" % (version, len(earlier) + 1))
    print("next: commit, merge, then tag the merged commit v%s" % version)
    return []


def check():
    problems = []
    try:
        with open(path("VERSION"), encoding="utf-8") as handle:
            version = handle.read().strip()
        moment_of(version)
        release = read("tablet/version/release.json")
        notes = read("tablet/version/notes.json")
        every = snapshots()
    except (OSError, ValueError) as error:
        return ["cannot read the version files: %s" % error]
    if release.get("version") != version:
        problems.append("release.json says %s, VERSION says %s" % (release.get("version"), version))
    if release.get("version_scheme") != SCHEME:
        problems.append("release.json has another scheme")
    if release.get("reserved_at") != moment_of(version).strftime("%Y-%m-%dT%H:%M:%SZ"):
        problems.append("reserved_at is not the second the version stands for")
    if not every or every[-1][0] != version:
        problems.append("the newest file in release-notes/ is not the one of VERSION")
    if release.get("release_sequence") != len(every):
        problems.append("release_sequence is %s, there are %d releases" % (release.get("release_sequence"), len(every)))
    sources = history_problems(every)
    problems += sources
    if not sources:
        try:
            if notes != build_notes():
                problems.append("tablet/version/notes.json is not what release-notes/ and %s give" % MILESTONES)
        except (KeyError, TypeError, ValueError) as error:
            problems.append("cannot build the history the frame shows: %r" % error)
    problems += display_problems()
    try:
        pin = read(DISPLAY_PIN)
        noted = release.get("presentation", {}).get("display", {})
        if any(noted.get(key) != pin.get(key) for key in ("source_repository", "source_path", "source_revision", "sha256")):
            problems.append("release.json names another display file than %s; it changes with the next reservation" % DISPLAY_PIN)
    except (OSError, ValueError):
        pass
    return problems


def notes():
    """Write tablet/version/notes.json anew. It is built from frozen files
    only, so this changes no release; it is for a change to what is built
    from them (the milestones, the form of the file). Nothing is written
    while a frozen release or a milestone is not sound."""
    try:
        problems = history_problems(snapshots())
        if not problems:
            write("tablet/version/notes.json", build_notes())
            print("wrote tablet/version/notes.json")
    except (OSError, KeyError, TypeError, ValueError) as error:
        return ["cannot build the history the frame shows: %r" % error]
    return problems


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "reserve":
        problems = reserve(sys.argv[2])
    elif len(sys.argv) == 2 and sys.argv[1] == "notes":
        problems = notes()
    elif len(sys.argv) == 2 and sys.argv[1] == "check":
        problems = check()
        if not problems:
            print("version files agree: %s" % open(path("VERSION")).read().strip())
    else:
        print(__doc__.strip())
        return 2
    for problem in problems:
        print("problem: " + problem)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
