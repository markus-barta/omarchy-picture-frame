#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Mirror the photos of one public iCloud shared album into a local folder.

No Apple login is involved: a shared album with "Public Website" switched on
can be read through the web interface behind
https://www.icloud.com/sharedalbum/#<token>. That interface is not documented
by Apple and may change.

Videos are skipped. Photos are stored as <photoGuid>.jpg (or .png). Only files
with such names are ever deleted, and only after a listing that returned
photos, so a failed or empty answer never empties the folder.

For the album overview of the slideshow a small square copy of every photo is
kept in ~/.cache/picture-frame/thumbs, made with vipsthumbnail where that is
installed. Without it the overview shows the photos themselves, more slowly.

Exit status: 0 in sync, 1 the album could not be listed, 2 some downloads failed.
"""
import argparse
import datetime
import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request

ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
GUID = re.compile(r"^[0-9A-Za-z-]{16,64}$")
OURS = re.compile(r"^[0-9A-Za-z-]{16,64}\.(jpg|png)$")
HEADERS = {"Content-Type": "text/plain", "Origin": "https://www.icloud.com", "User-Agent": "Mozilla/5.0"}
BATCH = 25
THUMB = 384             # the side of the small square copies, in pixels


def say(*parts):
    print(*parts, flush=True)


def config_home():
    return os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")


def cache_home():
    return os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")


def state_home():
    return os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")


def token_of(album):
    """The album token from a share link, or the token itself."""
    token = album.split("#", 1)[1] if "#" in album else album
    token = token.strip().strip("/")
    if len(token) < 10 or not re.fullmatch(r"[0-9A-Za-z_;-]+", token):
        raise ValueError("the album link has no usable token after '#'")
    return token


def first_host(token):
    digits = token[1] if token[0] == "A" else token[1:3]
    partition = 0
    for char in digits:
        partition = partition * 62 + ALPHABET.index(char)
    return "p%02d-sharedstreams.icloud.com" % partition


def post(url, body, tries=3):
    """POST JSON; returns (status, parsed body). Retries on network errors and 5xx."""
    data = json.dumps(body).encode()
    wait = 2
    for attempt in range(1, tries + 1):
        try:
            request = urllib.request.Request(url, data=data, headers=HEADERS, method="POST")
            with urllib.request.urlopen(request, timeout=40) as response:
                return response.status, json.loads(response.read() or b"{}")
        except urllib.error.HTTPError as error:
            payload = error.read()
            if error.code < 500:
                try:
                    return error.code, json.loads(payload or b"{}")
                except ValueError:
                    return error.code, {}
            problem = "HTTP %d" % error.code
        except (urllib.error.URLError, TimeoutError, OSError, ValueError) as error:
            problem = type(error).__name__
        if attempt == tries:
            raise ConnectionError(problem)
        time.sleep(wait)
        wait *= 3


def list_album(token):
    """(host, items) of the album; follows Apple's move to another host."""
    host = first_host(token)
    for _ in range(3):
        status, data = post("https://%s/%s/sharedstreams/webstream" % (host, token), {"streamCtag": None})
        if status == 330 and data.get("X-Apple-MMe-Host"):
            host = data["X-Apple-MMe-Host"]
            continue
        if status != 200:
            raise ConnectionError("album listing answered %d" % status)
        return host, data.get("photos", [])
    raise ConnectionError("album listing kept redirecting")


def best_derivative(item):
    """The largest still image the album offers for this item."""
    best, best_area = None, -1
    for derivative in item.get("derivatives", {}).values():
        try:
            area = int(derivative.get("width", 0)) * int(derivative.get("height", 0))
        except (TypeError, ValueError):
            area = 0
        if derivative.get("checksum") and area > best_area:
            best, best_area = derivative, area
    return best


def created_at(item):
    """When the photo was taken: dateCreated, else batchDateCreated, the first
    that can be read (as the server counts the photos for the e-ink frame, so
    both frames number a photo alike); None if neither can."""
    for key in ("dateCreated", "batchDateCreated"):
        stamp = item.get(key)
        if not isinstance(stamp, str) or not stamp:
            continue
        try:
            return datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()
        except ValueError:
            continue
    return None


def fetch(url, part, tries=3):
    wait = 2
    for attempt in range(1, tries + 1):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": HEADERS["User-Agent"]})
            with urllib.request.urlopen(request, timeout=120) as response, open(part, "wb") as out:
                while True:
                    chunk = response.read(1 << 16)
                    if not chunk:
                        break
                    out.write(chunk)
            return
        except (urllib.error.URLError, TimeoutError, OSError) as error:
            if attempt == tries:
                raise ConnectionError(type(error).__name__)
            time.sleep(wait)
            wait *= 3


def kind_of(path):
    with open(path, "rb") as handle:
        head = handle.read(8)
    if head.startswith(b"\xff\xd8\xff"):
        return "jpg"
    if head.startswith(b"\x89PNG\r\n\x1a\n"):
        return "png"
    return None


def make_thumbs(folder, thumbs):
    """Keep a small square copy <photoGuid>.jpg of every photo in `thumbs`, and
    none of a photo that is gone. Returns how many were made."""
    photos = {name.rsplit(".", 1)[0]: name for name in os.listdir(folder) if OURS.match(name)}
    os.makedirs(thumbs, exist_ok=True)
    have = set()
    for name in os.listdir(thumbs):
        if not OURS.match(name):
            continue
        if name.rsplit(".", 1)[0] in photos:
            have.add(name.rsplit(".", 1)[0])
        else:
            try:
                os.unlink(os.path.join(thumbs, name))
            except OSError:
                pass
    tool = shutil.which("vipsthumbnail")
    todo = [photos[guid] for guid in sorted(photos) if guid not in have]
    # Made in a folder beside and moved in whole, so a copy is never half there.
    # The folder is there only while copies are made.
    fresh = os.path.join(thumbs, "new")
    if not tool or not todo:
        leave(fresh)
        return 0
    os.makedirs(fresh, exist_ok=True)
    made = 0
    for start in range(0, len(todo), 20):
        batch = todo[start:start + 20]
        try:
            subprocess.run([tool, "--size", "%dx%d" % (THUMB, THUMB), "--smartcrop", "centre",
                            "-o", os.path.join(fresh, "%s.jpg[Q=82,strip]")]
                           + [os.path.join(folder, name) for name in batch],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600,
                           preexec_fn=lambda: os.nice(10))
        except (OSError, subprocess.SubprocessError) as error:
            say("small copies: %s" % error)
            break
        for name in batch:
            copy = name.rsplit(".", 1)[0] + ".jpg"
            try:
                if os.path.getsize(os.path.join(fresh, copy)) > 0:
                    os.replace(os.path.join(fresh, copy), os.path.join(thumbs, copy))
                    made += 1
            except OSError:
                pass
    for name in os.listdir(fresh):
        try:
            os.unlink(os.path.join(fresh, name))
        except OSError:
            pass
    leave(fresh)
    return made


def leave(fresh):
    """Take the folder the small copies are made in away, if it is empty."""
    try:
        os.rmdir(fresh)
    except OSError:
        pass


def sync(config, dry_run=False):
    token = token_of(config["album"])
    folder = os.path.expanduser(config.get("photos_dir", "~/Pictures/frame"))
    os.makedirs(folder, exist_ok=True)

    host, items = list_album(token)
    wanted, videos, unusable = {}, 0, 0
    for item in items:
        if item.get("mediaAssetType") == "video":
            videos += 1
            continue
        guid, derivative = item.get("photoGuid", ""), best_derivative(item)
        if not GUID.match(guid) or not derivative:
            unusable += 1
            continue
        wanted[guid] = (derivative, created_at(item))
    say("album: %d items, %d photos, %d videos skipped, %d unusable" % (len(items), len(wanted), videos, unusable))

    # A photo set aside to be dated (see below) by a run that ended right
    # then goes back first, before anything is counted or fetched.
    for name in os.listdir(folder) if not dry_run else []:
        guid = name[:-len(".redate")] if name.endswith(".redate") else ""
        if not OURS.match(guid + ".jpg"):
            continue
        aside = os.path.join(folder, name)
        try:
            kind = kind_of(aside)
            back = os.path.join(folder, "%s.%s" % (guid, kind)) if kind else ""
            if back and not os.path.exists(back):
                os.replace(aside, back)
            elif back:
                os.unlink(aside)    # the photo is there again: this copy is the same one, older
        except OSError as error:
            say("could not put back one photo set aside (%s)" % error)

    present = {}
    for name in os.listdir(folder):
        if OURS.match(name) and os.path.getsize(os.path.join(folder, name)) > 0:
            present[name.rsplit(".", 1)[0]] = name
    missing = [guid for guid in wanted if guid not in present]
    stale = [name for guid, name in present.items() if guid not in wanted] if wanted else []
    say("folder: %d present, %d to download, %d to remove" % (len(present), len(missing), len(stale)))
    result = {"album_items": len(items), "photos": len(wanted), "videos_skipped": videos,
              "downloaded": 0, "removed": 0, "failed": 0, "redated": 0}
    if dry_run:
        return result

    for start in range(0, len(missing), BATCH):
        batch = missing[start:start + BATCH]
        try:
            status, answer = post("https://%s/%s/sharedstreams/webasseturls" % (host, token), {"photoGuids": batch})
        except ConnectionError as error:
            status, answer = 0, {}
            say("download links not available (%s)" % error)
        links = answer.get("items", {}) if status == 200 else {}
        for guid in batch:
            derivative, created = wanted[guid]
            link = links.get(derivative["checksum"])
            part = os.path.join(folder, guid + ".part")
            try:
                if not link:
                    raise ConnectionError("no link")
                fetch("https://%s%s" % (link["url_location"], link["url_path"]), part)
                kind = kind_of(part)
                if not kind:
                    raise ValueError("not a JPEG or PNG")
                if created:
                    os.utime(part, (created, created))
                os.replace(part, os.path.join(folder, "%s.%s" % (guid, kind)))
                result["downloaded"] += 1
            except (ConnectionError, ValueError, OSError, KeyError) as error:
                result["failed"] += 1
                say("skipped one photo (%s)" % error)
                try:
                    os.unlink(part)
                except OSError:
                    pass
        say("downloaded %d of %d" % (result["downloaded"], len(missing)))

    # A photo already here whose file date is not the one chosen above (an
    # earlier version took dateCreated even where it could not be read) gets
    # it now. The slideshow notices files coming and going, not a changed
    # date: so the photo is taken out of the folder for a moment and put back.
    for guid, name in present.items():
        created = wanted[guid][1] if guid in wanted else None
        if created is None:
            continue
        path = os.path.join(folder, name)
        try:
            if abs(os.stat(path).st_mtime - created) <= 1:
                continue
            os.utime(path, (created, created))
            aside = os.path.join(folder, guid + ".redate")
            os.replace(path, aside)
            try:
                time.sleep(1.5)     # long enough for the slideshow to see it gone
            finally:
                os.replace(aside, path)
            result["redated"] += 1
        except OSError as error:
            say("could not set the date of one photo (%s)" % error)

    for name in stale:
        try:
            os.unlink(os.path.join(folder, name))
            result["removed"] += 1
        except OSError:
            pass
    for name in os.listdir(folder):
        if name.endswith(".part"):
            try:
                os.unlink(os.path.join(folder, name))
            except OSError:
                pass
    result["small_copies"] = make_thumbs(folder, os.path.join(cache_home(), "picture-frame", "thumbs"))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--config", default=os.path.join(config_home(), "picture-frame", "config.json"))
    parser.add_argument("--dry-run", action="store_true", help="list what would change, download and delete nothing")
    args = parser.parse_args()

    try:
        with open(args.config) as handle:
            config = json.load(handle)
        if not config.get("album"):
            raise ValueError("no album link in the config")
    except (OSError, ValueError) as error:
        say("config %s: %s" % (args.config, error))
        return 1

    state_dir = os.path.join(state_home(), "picture-frame")
    os.makedirs(state_dir, exist_ok=True)
    # While the frame's night is dark the album rests: the frame writes the
    # moment its night ends (seconds of the wall clock) into this file.
    try:
        with open(os.path.join(state_dir, "night")) as handle:
            until = int(handle.read(32).strip() or 0)
    except (OSError, ValueError):
        until = 0
    if until > time.time() and not args.dry_run:
        say("night: the album rests until %s" % time.strftime("%H:%M", time.localtime(until)))
        return 0
    lock = open(os.path.join(state_dir, "sync.lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        say("another sync is running")
        return 0

    record = {"at": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "ok": False}
    status = 1
    try:
        record.update(sync(config, args.dry_run))
        record["ok"] = record["failed"] == 0
        status = 0 if record["ok"] else 2
    except (ConnectionError, ValueError) as error:
        record["error"] = str(error)
        say("sync failed: %s" % error)
    if not args.dry_run:
        with open(os.path.join(state_dir, "last-sync.json"), "w") as handle:
            json.dump(record, handle, indent=1)
            handle.write("\n")
    say("done: " + ", ".join("%s=%s" % pair for pair in record.items() if pair[0] != "at"))
    return status


if __name__ == "__main__":
    sys.exit(main())
