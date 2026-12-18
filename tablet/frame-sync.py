#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Mirror the photos of one public iCloud shared album into a local folder.

No Apple login is involved: public shared albums use either the legacy
sharedstreams interface or the Photos CloudKit interface, selected by their
link. These interfaces are not documented by Apple and may change.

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
import hashlib
import http.client
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
GUID = re.compile(r"^[0-9A-Za-z-]{16,64}$")
OURS = re.compile(r"^[0-9A-Za-z-]{16,64}\.(jpg|png)$")
HEADERS = {"Content-Type": "text/plain", "Origin": "https://www.icloud.com", "User-Agent": "Mozilla/5.0"}
BATCH = 25
THUMB = 384             # the side of the small square copies, in pixels
PHOTOS_ROOT = "https://ckdatabasews.icloud.com/database/1/com.apple.photos.cloud/production/"
PHOTOS_HEADERS = dict(HEADERS, Origin="https://photos.icloud.com")
SLOTS = ("JPEGFull", "Original", "JPEGLarge", "JPEGMed", "JPEGThumb")
MAX_ASSETS = 100000
MAX_DOWNLOAD = 64 << 20
LOGIN_HINT = "Album verlangt Anmeldung – in den Freigabeoptionen ‚Alle mit dem Link‘ wählen"
DESIRED_KEYS = ["masterRef", "dataClassType", "assetDate", "assetDateEnc", "addedDate",
                "originalCreationDate", "originalCreationDateEnc"]
for _slot in SLOTS:
    DESIRED_KEYS.extend("res" + _slot + suffix for suffix in ("Width", "Height", "FileType", "Res"))
    DESIRED_KEYS.append("dynamic_res" + _slot + "ResScaledTemplate")


class ExpiredAccess(ConnectionError):
    """Resolve afresh once, rather than retrying an expired signed request."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


SIGNED_OPENER = urllib.request.build_opener(NoRedirect())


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
    if not isinstance(album, str):
        raise ValueError("unsupported album link")
    album = album.strip()
    # Legacy parsing accepted any page with a fragment, including locale
    # paths, queries and HTTP links. The page itself is never requested.
    token = album.split("#", 1)[-1].strip().strip("/")
    if len(token) < 10 or not re.fullmatch(r"[0-9A-Za-z_;-]+", token):
        raise ValueError("the album link has no usable token after '#'")
    return token


def album_source(album):
    """Return the protocol and its case-sensitive key, without logging either."""
    if isinstance(album, str):
        try:
            link = urllib.parse.urlsplit(album.strip())
        except ValueError:
            return "sharedstreams", token_of(album)
        if (link.scheme == "https" and link.netloc in ("photos.icloud.com", "photos.icloud.com:443")):
            match = re.fullmatch(r"/shared/album/([A-Za-z0-9_-]{10,128})/?", link.path)
            if match:
                return "photos-shared-album", match[1]
    return "sharedstreams", token_of(album)


def first_host(token):
    digits = token[1] if token[0] == "A" else token[1:3]
    partition = 0
    for char in digits:
        partition = partition * 62 + ALPHABET.index(char)
    return "p%02d-sharedstreams.icloud.com" % partition


def post(url, body, tries=3, signed=False):
    """POST JSON; returns (status, parsed body). Retries on network errors and 5xx."""
    data = json.dumps(body).encode()
    wait = 2
    for attempt in range(1, tries + 1):
        try:
            request = urllib.request.Request(url, data=data, headers=PHOTOS_HEADERS if signed else HEADERS, method="POST")
            open_url = SIGNED_OPENER.open if signed else urllib.request.urlopen
            with open_url(request, timeout=40) as response:
                payload = response.read((8 << 20) + 1) if signed else response.read()
                if signed and len(payload) > (8 << 20):
                    raise ConnectionError("iCloud answer too large")
                return response.status, json.loads(payload or b"{}")
        except urllib.error.HTTPError as error:
            payload = error.read(8 << 20) if signed else error.read()
            error.close()
            if error.code < 500:
                try:
                    return error.code, json.loads(payload or b"{}")
                except (ValueError, RecursionError):
                    return error.code, {}
            problem = "HTTP %d" % error.code
        except (urllib.error.URLError, TimeoutError, OSError, ValueError, RecursionError, http.client.HTTPException) as error:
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


def field(record, key):
    fields = record.get("pluginFields" if key.startswith("dynamic_") else "fields") if isinstance(record, dict) else None
    entry = fields.get(key) if isinstance(fields, dict) else None
    return entry.get("value") if isinstance(entry, dict) else None


def photos_failure(code, resolving=False):
    # Never include server reasons, owner data or capability URLs in errors.
    if resolving and code in ("NOT_FOUND", "AUTHENTICATION_REQUIRED", "ACCESS_DENIED"):
        raise ConnectionError(LOGIN_HINT + ". Auch den Link prüfen.")
    if code in ("AUTHENTICATION_REQUIRED", "ACCESS_DENIED"):
        raise ExpiredAccess(LOGIN_HINT)
    if code == "THROTTLED":
        raise ConnectionError("iCloud rate limit reached; try again later")
    raise ConnectionError("iCloud could not read this shared album; check its public link")


def photos_created(asset, master):
    for record, key in ((asset, "assetDateEnc"), (asset, "assetDate"),
                        (master, "originalCreationDateEnc"), (master, "originalCreationDate"),
                        (asset, "addedDate")):
        stamp = field(record, key)
        if type(stamp) not in (int, float):
            continue
        try:
            if math.isfinite(stamp):
                seconds = stamp / 1000
                datetime.datetime.fromtimestamp(seconds, datetime.timezone.utc)
                return seconds
        except (ValueError, OverflowError, OSError):
            pass
    return None


def finite_number(value):
    if type(value) not in (int, float):
        return False
    try:
        return math.isfinite(value)
    except OverflowError:
        return False


def signed_image_url(value):
    if not isinstance(value, str) or re.search(r"[\s\x00-\x1f\x7f]", value):
        return False
    try:
        url = urllib.parse.urlsplit(value)
        return (url.scheme == "https" and url.hostname is not None
                and re.fullmatch(r"[A-Za-z0-9.-]+\.icloud-content\.com", url.hostname) is not None
                and url.username is None and url.password is None and url.port in (None, 443)
                and not url.fragment)
    except ValueError:
        return False


def photos_candidates(asset, master):
    for record in (asset, master):
        candidates = []
        for slot in SLOTS:
            prefix = "res" + slot
            kind, width, height = (field(record, prefix + suffix) for suffix in ("FileType", "Width", "Height"))
            if not all(finite_number(side) and side > 0 for side in (width, height)):
                continue
            raw = field(record, prefix + "Res")
            native = kind in ("public.jpeg", "public.png") or (not kind and slot != "Original")
            direct = raw.get("downloadURL") if native and isinstance(raw, dict) else None
            value = direct if direct is not None else field(record, "dynamic_" + prefix + "ResScaledTemplate")
            if not isinstance(value, str):
                continue
            value = value.replace("${f}", "photo.png" if direct and kind == "public.png" else "photo.jpg")
            value = value.replace("${m}", str(int(min(4096, max(width, height)))))
            if signed_image_url(value):
                candidates.append({"url": value, "width": width, "height": height, "checksum": slot})
        if candidates:       # edited resources win over their master
            return sorted(candidates, key=lambda candidate: candidate["width"] * candidate["height"], reverse=True)
    return []


def list_photos_album(token):
    """List the entire public CloudKit collection, or fail before any deletion."""
    params = {"remapEnums": "true", "getCurrentSyncToken": "true", "sharing_url_key": token}

    def request(path, body):
        status, answer = post(PHOTOS_ROOT + path + "?" + urllib.parse.urlencode(params), body, signed=True)
        if status in (401, 403, 410):
            raise ExpiredAccess("iCloud access expired (HTTP %d)" % status)
        if status == 429:
            photos_failure("THROTTLED")
        if status != 200:
            raise ConnectionError("iCloud album answered HTTP %d" % status)
        if not isinstance(answer, dict):
            raise ConnectionError("Malformed iCloud album answer")
        if answer.get("serverErrorCode"):
            photos_failure(answer["serverErrorCode"], path == "public/records/resolve")
        return answer

    answer = request("public/records/resolve", {"shortGUIDs": [{"value": token}]})
    results = answer.get("results")
    if not isinstance(results, list) or len(results) != 1 or not isinstance(results[0], dict):
        photos_failure(None)
    resolved = results[0]
    if resolved.get("serverErrorCode"):
        photos_failure(resolved["serverErrorCode"], True)
    access = resolved.get("anonymousPublicAccess")
    if resolved.get("requireAppleLogin") or resolved.get("minimallyResolved") or not access:
        raise ConnectionError(LOGIN_HINT)
    zone = resolved.get("zoneID")
    scope = resolved.get("databaseScope")
    if (resolved.get("containerIdentifier") != "com.apple.photos.cloud"
            or not isinstance(zone, dict) or not isinstance(zone.get("zoneName"), str)
            or not zone["zoneName"].startswith("SharedCollection")
            or scope not in ("SHARED", "PUBLIC", "PRIVATE", "shared", "public", "private")
            or not isinstance(access, dict) or not isinstance(access.get("token"), str) or not access["token"]):
        photos_failure(None)
    partition = access.get("databasePartition")
    if not isinstance(partition, str) or not re.fullmatch(r"https://(?:p\d+-)?ckdatabasews\.icloud\.com(?::443)?/?", partition):
        raise ConnectionError("Unexpected iCloud database partition")
    params["publicAccessAuthToken"] = access["token"]

    def query(record_type, filters, page=False):
        body = {"zoneID": zone, "query": {"recordType": record_type, "filterBy": filters}}
        if page:
            body.update(resultsLimit=50, desiredKeys=DESIRED_KEYS)
        records = request(scope.lower() + "/records/query", body).get("records")
        if not isinstance(records, list):
            raise ConnectionError("Missing iCloud record list")
        for record in records:
            if not isinstance(record, dict) or record.get("serverErrorCode"):
                photos_failure(record.get("serverErrorCode") if isinstance(record, dict) else None)
        return records

    counts = query("HyperionIndexCountLookup", [{"fieldName": "indexCountID", "comparator": "IN",
                    "fieldValue": {"value": ["CPLAssetByAddedDate"], "type": "STRING_LIST"}}])
    count = field(counts[0], "itemCount") if counts else None
    if type(count) is not int or not 0 <= count <= MAX_ASSETS:
        raise ConnectionError("Invalid iCloud album count")
    items, seen = [], set()
    while len(items) < count:    # every successful page advances; count is bounded
        records = query("CPLAssetAndMasterByAddedDate", [
            {"fieldName": "direction", "comparator": "EQUALS", "fieldValue": {"value": "ASCENDING", "type": "STRING"}},
            {"fieldName": "startRank", "comparator": "EQUALS", "fieldValue": {"value": len(items), "type": "INT64"}}], True)
        masters = {}
        for record in records:
            if record.get("recordType") == "CPLMaster":
                name = record.get("recordName")
                if not isinstance(name, str) or not name or name in masters:
                    raise ConnectionError("Missing or repeated iCloud master ID")
                masters[name] = record
        assets = [record for record in records if record.get("recordType") == "CPLAsset"]
        if not assets or len(items) + len(assets) > count:
            raise ConnectionError("Incomplete iCloud album listing")
        for asset in assets:
            name, ref = asset.get("recordName"), field(asset, "masterRef")
            if not isinstance(name, str) or not name or name in seen:
                raise ConnectionError("Missing or repeated iCloud asset ID")
            seen.add(name)
            ref_name = ref.get("recordName") if isinstance(ref, dict) else None
            master = masters.get(ref_name) if isinstance(ref_name, str) else None
            if master is None:
                raise ConnectionError("Incomplete iCloud asset and master pair")
            if field(master, "dataClassType") == 2:
                items.append({"mediaAssetType": "video"})
                continue
            candidates = photos_candidates(asset, master) if field(master, "dataClassType") == 1 else []
            guid = hashlib.sha256(("CPLAsset:" + name).encode("utf-8")).hexdigest()[:32].upper()
            items.append({"photoGuid": guid, "downloadCandidates": candidates,
                          "derivatives": {str(i): candidate for i, candidate in enumerate(candidates)},
                          "created": photos_created(asset, master)})
    return None, items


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
    if "created" in item:
        return item["created"]
    for key in ("dateCreated", "batchDateCreated"):
        stamp = item.get(key)
        if not isinstance(stamp, str) or not stamp:
            continue
        try:
            return datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()
        except ValueError:
            continue
    return None


def fetch(url, part, tries=3, signed=False):
    wait = 2
    for attempt in range(1, tries + 1):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": HEADERS["User-Agent"]})
            open_url = SIGNED_OPENER.open if signed else urllib.request.urlopen
            with open_url(request, timeout=120) as response, open(part, "wb") as out:
                size = 0
                while True:
                    chunk = response.read(1 << 16)
                    if not chunk:
                        break
                    size += len(chunk)
                    if signed and size > MAX_DOWNLOAD:
                        raise ValueError("photo exceeds download limit")
                    out.write(chunk)
                # http.client ends a response cut short by a clean close with an
                # empty read instead of an error: a declared length still owed
                # means the photo is incomplete.
                if getattr(response, "length", None):
                    raise http.client.IncompleteRead(b"", response.length)
            return
        except urllib.error.HTTPError as error:
            error.close()
            if signed and error.code in (401, 403, 410):
                raise ExpiredAccess("iCloud download access expired (HTTP %d)" % error.code) from None
            if signed and error.code < 500:
                raise ConnectionError("photo download answered HTTP %d" % error.code) from None
            if attempt == tries:
                raise ConnectionError("HTTP %d" % error.code) from None
            time.sleep(wait)
            wait *= 3
        except (urllib.error.URLError, TimeoutError, OSError, http.client.HTTPException) as error:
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


def checked_kind(path):
    """Reject truncated files; where installed, ask the thumbnail decoder too."""
    kind = kind_of(path)
    with open(path, "rb") as handle:
        data = handle.read(MAX_DOWNLOAD + 1)
    if (kind is None or len(data) > MAX_DOWNLOAD
            or (kind == "jpg" and b"\xff\xd9" not in data[3:])
            or (kind == "png" and not data.endswith(b"IEND\xaeB`\x82"))):
        raise ValueError("not a complete JPEG or PNG")
    tool = shutil.which("vipsthumbnail")
    if tool:
        try:
            with tempfile.TemporaryDirectory(prefix="frame-decode-") as temporary:
                check = os.path.join(temporary, "check.jpg")
                answer = subprocess.run([tool, "--size", "1", "-o", check, path],
                                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
                if answer.returncode or not os.path.exists(check) or os.path.getsize(check) == 0:
                    raise ValueError("photo could not be decoded")
        except subprocess.SubprocessError:
            raise ValueError("photo decoder timed out") from None
    return kind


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
    source, token = album_source(config["album"])
    result = {"downloaded": 0, "redated": 0}
    for attempt in range(2):
        try:
            return sync_once(config, dry_run, source, token, result, can_refresh=not attempt)
        except ExpiredAccess:
            if source != "photos-shared-album" or attempt:
                raise ConnectionError("iCloud access expired again; keeping the existing photos") from None
            say("iCloud access expired; resolving the album once more")


def read_album_state():
    try:
        with open(os.path.join(state_home(), "picture-frame", "album-source.json")) as handle:
            state = json.load(handle)
        return state if isinstance(state, dict) else {}
    except (OSError, ValueError):
        return {}


def save_album_state(state):
    # The mirror hash distinguishes album changes without persisting the key.
    state_dir = os.path.join(state_home(), "picture-frame")
    try:
        os.makedirs(state_dir, exist_ok=True)
        path = os.path.join(state_dir, "album-source.json")
        with open(path + ".new", "w") as handle:
            json.dump(state, handle)
            handle.write("\n")
        os.replace(path + ".new", path)
    except OSError:
        raise ConnectionError("could not save the album source; retry sync") from None


def sync_once(config, dry_run, source, token, result, can_refresh=True):
    folder = os.path.expanduser(config.get("photos_dir", "~/Pictures/frame"))
    os.makedirs(folder, exist_ok=True)

    signed = source == "photos-shared-album"
    host, items = list_photos_album(token) if signed else list_album(token)
    wanted, videos, unusable = {}, 0, 0
    for item in items:
        if item.get("mediaAssetType") == "video":
            videos += 1
            continue
        guid, derivative = item.get("photoGuid", ""), best_derivative(item)
        if not GUID.match(guid) or not derivative:
            unusable += 1
            continue
        wanted[guid] = (item.get("downloadCandidates") or [derivative], created_at(item))
    say("album: %d items, %d photos, %d videos skipped, %d unusable" % (len(items), len(wanted), videos, unusable))

    present = {}
    for name in os.listdir(folder):
        if OURS.match(name) and os.path.getsize(os.path.join(folder, name)) > 0:
            present[name.rsplit(".", 1)[0]] = name
    missing = [guid for guid in wanted if guid not in present]
    stale = [name for guid, name in present.items() if guid not in wanted] if wanted else []
    say("folder: %d present, %d to download, %d to remove" % (len(present), len(missing), len(stale)))
    result.update(album_items=len(items), photos=len(wanted), videos_skipped=videos,
                  removed=0, failed=0)
    if dry_run:
        return result

    state = read_album_state()
    mirror = hashlib.sha256((source + ":" + token).encode()).hexdigest()
    switching = state.get("mirror") != mirror
    previous = len(present)
    if wanted and switching:
        # The old album's size is counted once, when this switch begins: photos
        # that earlier attempts of the same switch downloaded must not inflate
        # it, and photos both albums share must still count.
        if state.get("switch_to") != mirror or not isinstance(state.get("switch_old"), int):
            state["switch_to"], state["switch_old"] = mirror, len(present)
        previous = state["switch_old"]
    if wanted and (not signed or switching):
        # pixdcon sends both hidden-ID forms for sharedstreams. Keep both
        # while files coexist, in either direction, before publishing files.
        state["album_source"] = "sharedstreams"
        save_album_state(state)

    for start in range(0, len(missing), BATCH):
        batch = missing[start:start + BATCH]
        links = {}
        if not signed:
            try:
                status, answer = post("https://%s/%s/sharedstreams/webasseturls" % (host, token), {"photoGuids": batch})
            except ConnectionError as error:
                status, answer = 0, {}
                say("download links not available (%s)" % error)
            links = answer.get("items", {}) if status == 200 else {}
        for guid in batch:
            candidates, created = wanted[guid]
            part = os.path.join(folder, guid + ".part")
            try:
                kind = None
                for derivative in candidates:
                    try:
                        if signed:
                            fetch(derivative["url"], part, signed=True)
                            kind = checked_kind(part)
                        else:
                            link = links.get(derivative["checksum"])
                            if not link:
                                raise ConnectionError("no link")
                            fetch("https://%s%s" % (link["url_location"], link["url_path"]), part)
                            kind = kind_of(part)
                            if not kind:
                                raise ValueError("not a JPEG or PNG")
                        break
                    except ExpiredAccess:
                        raise
                    except (ConnectionError, ValueError, OSError, KeyError):
                        if not signed:
                            raise       # keep the legacy per-photo reason
                        kind = None
                if not kind:
                    raise ValueError("no usable JPEG or PNG download")
                if created is not None:
                    os.utime(part, (created, created))
                name = "%s.%s" % (guid, kind)
                os.replace(part, os.path.join(folder, name))
                present[guid] = name
                result["downloaded"] += 1
            except (ConnectionError, ValueError, OSError, KeyError) as error:
                if isinstance(error, ExpiredAccess) and can_refresh:
                    raise
                result["failed"] += 1
                say("skipped one photo (%s)" % (type(error).__name__ if signed else error))
            finally:
                try:
                    os.unlink(part)
                except OSError:
                    pass
        say("downloaded %d of %d" % (result["downloaded"], len(missing)))

    # A photo already here whose file date is not the one chosen above (an
    # earlier version took dateCreated even where it could not be read) gets
    # it now. The slideshow reads it the next time it reads the folder (a
    # photo added or removed, or its next start).
    for guid, name in present.items():
        created = wanted[guid][1] if guid in wanted else None
        if created is None:
            continue
        path = os.path.join(folder, name)
        try:
            if abs(os.stat(path).st_mtime - created) > 1:
                os.utime(path, (created, created))
                result["redated"] += 1
        except OSError as error:
            say("could not set the date of one photo (%s)" % error)

    # Steady-state cleanup is independent of download failures. A new album
    # must have at least 90% of its usable photos before retiring old files.
    # Failed listings never get here; empty/video-only listings keep files.
    # On a switch, items Apple lists but that cannot be used still count
    # towards the album's size, up to the number of old photos (as
    # pixdcon does), so a listing that is mostly unusable never retires a
    # full folder.
    ready = sum(guid in present for guid in wanted)
    expected = max(len(wanted), min(previous, len(wanted) + unusable))
    cleanup = bool(wanted) and (not switching or ready * 10 >= expected * 9)
    retired = True
    for name in stale if cleanup else []:
        try:
            os.unlink(os.path.join(folder, name))
            result["removed"] += 1
        except OSError:
            retired = False
    for name in os.listdir(folder):
        if name.endswith(".part"):
            try:
                os.unlink(os.path.join(folder, name))
            except OSError:
                pass
    result["small_copies"] = make_thumbs(folder, os.path.join(cache_home(), "picture-frame", "thumbs"))
    if cleanup and retired:
        save_album_state({"album_source": source, "mirror": mirror})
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
