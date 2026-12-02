#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Reserve a version for a release of the picture frame, and check the version files.

A release is what install.sh puts on a tablet from the main branch. Its
version is an INSPR calendar version, YYMMDDhhmmss.0.0: the second, in UTC,
at which it was reserved. It is reserved once, here, and written to the
files below; nothing derives it from a clock again.

  tools/release.py reserve <draft.json>   reserve now, write the files
  tools/release.py check                  fail if the files disagree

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
                                           from release-notes/, newest first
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
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCHEME = "inspr-calver-3"
EARLIER_SCHEME = "inspr-calendar-v2"    # the same coordinate; valid in history only
GRAMMAR = re.compile(r"^([1-9][0-9])(0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])([01][0-9]|2[0-3])([0-5][0-9])([0-5][0-9])\.0\.0$")
MONTHS_DE = ["Jänner", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
DISPLAY = "tablet/version/calendar-version-display.json"
DISPLAY_PIN = "tablet/version/display-pin.json"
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


def build_notes():
    notes = []
    for version, data in reversed(snapshots()):
        at = moment_of(version)
        notes.append({
            "version": version,
            "scheme": data["version_scheme"],
            "date": "%d. %s %d" % (at.day, MONTHS_DE[at.month - 1], at.year),
            "kind": data["kind"],
            "headline": data["headline_de"],
            "intro": "",
            "items": [{"label": item["pill_de"], "text": item["benefit_de"]} for item in data["items"]],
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


def check_draft(draft):
    problems = []
    if draft.get("kind") not in ("feature", "fix", "maintenance"):
        problems.append("kind must be feature, fix or maintenance")
    for key in ("headline_de", "headline_en"):
        if not str(draft.get(key, "")).strip():
            problems.append("no %s" % key)
    items = draft.get("items") or []
    if not 1 <= len(items) <= 5:
        problems.append("a release has one to five items, this has %d" % len(items))
    for item in items:
        for key in ("pill_de", "pill_en", "benefit_de", "benefit_en"):
            if not str(item.get(key, "")).strip():
                problems.append("an item has no %s" % key)
        if item.get("group") not in ("features", "fixes"):
            problems.append("group must be features or fixes")
    if TICKET.search(json.dumps(draft, ensure_ascii=False)):
        problems.append("something that looks like a ticket key")
    return problems


def reserve(draft_path):
    with open(draft_path, encoding="utf-8") as handle:
        draft = json.load(handle)
    problems = check_draft(draft) + display_problems()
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
    before = None
    for name, data in every:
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
    if notes != build_notes():
        problems.append("tablet/version/notes.json is not what release-notes/ gives")
    problems += display_problems()
    try:
        pin = read(DISPLAY_PIN)
        noted = release.get("presentation", {}).get("display", {})
        if any(noted.get(key) != pin.get(key) for key in ("source_repository", "source_path", "source_revision", "sha256")):
            problems.append("release.json names another display file than %s; it changes with the next reservation" % DISPLAY_PIN)
    except (OSError, ValueError):
        pass
    return problems


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "reserve":
        problems = reserve(sys.argv[2])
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
