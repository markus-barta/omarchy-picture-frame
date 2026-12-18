#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Both album protocols against synthetic answers; no live network or album data.
usage: sync-album-test.py <path to tablet/frame-sync.py>
"""
import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import struct
import sys
import tempfile
import unittest
import urllib.error
import urllib.parse
import zlib
from unittest.mock import patch

app = os.path.abspath(sys.argv.pop(1))
spec = importlib.util.spec_from_file_location("frame_sync", app)
fs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fs)
remote_spec = importlib.util.spec_from_file_location("frame_remote", os.path.join(os.path.dirname(app), "frame-remote.py"))
fr = importlib.util.module_from_spec(remote_spec)
remote_spec.loader.exec_module(fr)

KEY = "SyntheticAlbumKey"
LINK = "https://photos.icloud.com/shared/album/" + KEY
LEGACY = "https://www.icloud.com/sharedalbum/#B0SyntheticKey"
OLD = "00000000-0000-4000-8000-000000000000"
WHEN = 1704240000000


def wrapped(**values):
    return {key: {"value": value} for key, value in values.items()}


def resource(slot, kind="public.jpeg", width=4000, height=3000, path="original"):
    return wrapped(**{"res" + slot + "Width": width, "res" + slot + "Height": height,
                      "res" + slot + "FileType": kind,
                      "res" + slot + "Res": {"downloadURL": "https://fixture.icloud-content.com/" + path + "/${f}?q=a%2Bb&e=123"}})


def pair(index, kind=1):
    name = "synthetic-asset-%d" % index
    master_name = "synthetic-master-%d" % index
    master = {"recordName": master_name, "recordType": "CPLMaster", "fields": wrapped(dataClassType=kind)}
    master["fields"].update(resource("Original", path="original/%d" % index))
    asset = {"recordName": name, "recordType": "CPLAsset",
             "fields": wrapped(masterRef={"recordName": master_name}, assetDate=WHEN + index * 86400000)}
    return asset, master


def guid(index):
    return hashlib.sha256(("CPLAsset:synthetic-asset-%d" % index).encode()).hexdigest()[:32].upper()


def png():
    # One synthetic pixel, generated without image libraries or photographs.
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"\x00\x40\x80\xc0")) + chunk(b"IEND", b""))


def jpeg():
    # A baseline 1 x 1 grey JPEG: DC zero, EOB, then padding. No photo data.
    def segment(marker, data):
        return b"\xff" + bytes([marker]) + struct.pack(">H", len(data) + 2) + data
    counts = b"\x01" + b"\x00" * 15
    return (b"\xff\xd8" + segment(0xdb, b"\x00" + b"\x01" * 64)
            + segment(0xc0, b"\x08\x00\x01\x00\x01\x01\x01\x11\x00")
            + segment(0xc4, b"\x00" + counts + b"\x00")
            + segment(0xc4, b"\x10" + counts + b"\x00")
            + segment(0xda, b"\x01\x01\x00\x00\x3f\x00") + b"\x3f\xff\xd9")


class Answer(io.BytesIO):
    status = 200


class AlbumTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = os.path.join(self.temp.name, "photos")
        os.mkdir(self.folder)
        self.config = {"album": LINK, "photos_dir": self.folder}
        self.key = KEY
        self.pairs = [pair(0), pair(1), pair(2, 2)]
        self.pairs[1][1]["fields"].update(resource("Original", "public.heic", path="heic/1"))
        self.pairs[1][1]["fields"].update(resource("JPEGMed", width=1000, height=800, path="medium/1"))
        self.resolve = {"results": [{"containerIdentifier": "com.apple.photos.cloud", "databaseScope": "SHARED",
            "zoneID": {"zoneName": "SharedCollectionSynthetic", "ownerRecordName": "synthetic-owner"},
            "anonymousPublicAccess": {"databasePartition": "https://p12-ckdatabasews.icloud.com:443",
                                      "token": "synthetic+access/=key"}}]}
        self.ranks, self.gets, self.requests = [], [], []
        self.resolves = 0
        self.broken = None
        self.expire_query = self.expire_download = None
        self.image = png()
        self.observe = lambda: None
        self.output = io.StringIO()
        self.enter(contextlib.redirect_stdout(self.output))
        self.enter(patch.object(fs, "state_home", lambda: self.temp.name))
        self.enter(patch.object(fs, "cache_home", lambda: os.path.join(self.temp.name, "cache")))
        self.enter(patch.object(fs.SIGNED_OPENER, "open", self.open))
        self.enter(patch.object(fs.urllib.request, "urlopen", side_effect=AssertionError("live network forbidden")))
        self.enter(patch.object(fs.time, "sleep"))

    def enter(self, manager):
        value = manager.__enter__()
        self.addCleanup(manager.__exit__, None, None, None)
        return value

    def error(self, request, status):
        raise urllib.error.HTTPError(request.full_url, status, "synthetic error", {}, io.BytesIO(b"{}"))

    def open(self, request, timeout):
        self.requests.append(request)
        url = urllib.parse.urlsplit(request.full_url)
        if request.get_method() == "GET":
            self.observe()
            self.gets.append(url.path)
            if self.expire_download and "/1/" in url.path:
                code, self.expire_download = self.expire_download, None
                self.error(request, code)
            if self.broken == "download" and "/1/" in url.path:
                self.error(request, 404)
            if self.broken == "bad-image" and url.path.startswith("/original/"):
                return Answer(b"\xff\xd8\xfftruncated")
            return Answer(self.image)
        body = json.loads(request.data)
        params = urllib.parse.parse_qs(url.query)
        self.assertEqual(params["sharing_url_key"], [self.key])
        self.assertEqual(url.hostname, "ckdatabasews.icloud.com")
        self.assertEqual(request.get_header("Origin"), "https://photos.icloud.com")
        self.assertEqual(request.get_header("Content-type"), "text/plain")
        if url.path.endswith("/resolve"):
            self.resolves += 1
            self.assertEqual(body, {"shortGUIDs": [{"value": self.key}]})
            return Answer(json.dumps(self.resolve).encode())
        self.assertEqual(params["publicAccessAuthToken"], ["synthetic+access/=key"])
        if body["query"]["recordType"] == "HyperionIndexCountLookup":
            count = 0 if self.broken == "empty" else len(self.pairs)
            return Answer(json.dumps({"records": [{"fields": wrapped(itemCount=count)}]}).encode())
        self.assertEqual(body["resultsLimit"], 50)
        self.assertIn("resJPEGMedRes", body["desiredKeys"])
        self.assertNotIn("location", body["desiredKeys"])
        rank = body["query"]["filterBy"][1]["fieldValue"]["value"]
        self.ranks.append(rank)
        if rank and self.expire_query:
            code, self.expire_query = self.expire_query, None
            self.error(request, code)
        if rank and self.broken == "listing":
            self.error(request, 500)
        page = self.pairs[rank:rank + 2]
        records = [master for asset, master in page] + [asset for asset, master in page]
        if rank and self.broken == "truncated":
            records = []
        if rank and self.broken == "duplicate":
            records = list(self.pairs[0])
        if self.broken == "master":
            records = [record for record in records if record["recordType"] != "CPLMaster"]
        if self.broken == "record":
            records.append({"serverErrorCode": "SYNTHETIC_FAILURE", "reason": "never-echo-server-reason"})
        return Answer(json.dumps({"records": records, "continuationMarker": "ignored"}).encode())

    def old_photo(self):
        path = os.path.join(self.folder, OLD + ".jpg")
        with open(path, "wb") as handle:
            handle.write(png())
        return path

    def source(self):
        path = os.path.join(self.temp.name, "picture-frame", "album-source.json")
        if not os.path.exists(path):
            return None
        with open(path) as handle:
            state = json.load(handle)
        # Protocol is public; the mirror identity stays local to the sync.
        mirror = state.get("mirror")
        if mirror is not None:
            self.assertRegex(mirror, r"^[0-9a-f]{64}$")
            self.assertNotIn(KEY, json.dumps(state))
        return {"album_source": state["album_source"]}

    def test_links(self):
        for legacy in (LEGACY, "B0SyntheticKey", "#B0SyntheticKey", "/B0SyntheticKey/",
                       LEGACY.replace("/sharedalbum/", "/sharedalbum/de-de/"),
                       LEGACY.replace("https:", "http:"), LEGACY.replace("www.", ""),
                       LEGACY.replace("/#", "/?lang=de#"),
                       "https://[invalid]/#B0SyntheticKey",
                       "https://invalid.example/#B0SyntheticKey", "https://www.icloud.com/other/#B0SyntheticKey"):
            with self.subTest(legacy=legacy):
                self.assertEqual(fs.album_source(legacy), ("sharedstreams", "B0SyntheticKey"))
        self.assertEqual(fs.album_source(LINK + "/?ignored=1#ignored"), ("photos-shared-album", KEY))
        for bad in (None, {}, "short", "http://" + LINK[8:], LINK + "/extra", LINK.replace(".com", ".com.invalid"),
                    LINK.replace("photos.", "user@photos."), LINK.replace(".com/", ".com:8443/")):
            with self.subTest(bad=bad), self.assertRaises(ValueError) as caught:
                fs.album_source(bad)
            self.assertNotIn(KEY, str(caught.exception))

    def test_pages_slots_dates_and_stability(self):
        result = fs.sync(self.config)
        self.assertEqual((result["photos"], result["videos_skipped"], result["downloaded"]), (2, 1, 2))
        self.assertEqual(self.ranks, [0, 2])
        self.assertEqual(self.gets, ["/original/0/photo.jpg", "/medium/1/photo.jpg"])
        self.assertEqual(sorted(os.listdir(self.folder)), sorted(guid(i) + ".png" for i in (0, 1)))
        self.assertEqual(os.stat(os.path.join(self.folder, guid(0) + ".png")).st_mtime, WHEN / 1000)
        self.assertEqual(fs.sync(self.config)["downloaded"], 0)
        self.assertEqual(len(self.gets), 2)
        self.assertEqual(self.source(), {"album_source": "photos-shared-album"})
        self.assertNotIn(KEY, self.output.getvalue())
        self.assertNotIn("synthetic+access", self.output.getvalue())
        self.assertNotIn("icloud-content.com", self.output.getvalue())

    def test_failed_or_malformed_listing_keeps_old(self):
        old = self.old_photo()
        for broken in ("listing", "truncated", "duplicate", "master", "record"):
            with self.subTest(broken=broken):
                self.broken = broken
                with self.assertRaises(ConnectionError):
                    fs.sync(self.config)
                self.assertEqual(os.listdir(self.folder), [OLD + ".jpg"])
                self.assertTrue(os.path.getsize(old))
                self.assertIsNone(self.source())
        self.assertNotIn("never-echo-server-reason", self.output.getvalue())

    def test_link_switch_partial_download_restart_then_cleanup(self):
        old = self.old_photo()
        unrelated = os.path.join(self.folder, "keep.txt")
        with open(unrelated, "w") as handle:
            handle.write("synthetic unrelated file")
        self.observe = lambda: self.assertTrue(os.path.exists(old))
        self.broken = "download"
        result = fs.sync(self.config)
        self.assertEqual((result["downloaded"], result["removed"], result["failed"]), (1, 0, 1))
        self.assertTrue(os.path.exists(old))
        self.assertEqual(self.source(), {"album_source": "sharedstreams"})
        self.broken = None
        self.gets.clear()
        result = fs.sync(self.config)  # all state is loaded anew from files
        self.assertEqual((result["downloaded"], result["removed"], result["failed"]), (1, 1, 0))
        self.assertEqual(self.gets, ["/medium/1/photo.jpg"])
        self.assertTrue(os.path.exists(unrelated))

    def test_empty_and_video_only_keep_old(self):
        old = self.old_photo()
        self.broken = "empty"
        self.assertEqual(fs.sync(self.config)["removed"], 0)
        self.broken = None
        self.pairs = [pair(0, 2)]
        self.assertEqual(fs.sync(self.config)["removed"], 0)
        self.assertTrue(os.path.exists(old))
        self.assertIsNone(self.source())

    def test_unknown_type_does_not_block_usable_switch(self):
        old = self.old_photo()
        self.pairs.append(pair(3, 99))
        self.assertEqual(fs.sync(self.config)["removed"], 1)
        self.assertFalse(os.path.exists(old))
        self.assertEqual(self.source(), {"album_source": "photos-shared-album"})

    def test_steady_photos_cleanup_with_failed_and_unusable_items(self):
        fs.sync(self.config)
        self.pairs = [pair(1), pair(3), pair(4, 99)]
        with patch.object(fs, "fetch", side_effect=ConnectionError("synthetic offline")):
            result = fs.sync(self.config)
        self.assertEqual((result["removed"], result["failed"]), (1, 1))
        self.assertFalse(os.path.exists(os.path.join(self.folder, guid(0) + ".png")))
        self.assertTrue(os.path.exists(os.path.join(self.folder, guid(1) + ".png")))

    def test_steady_legacy_cleanup_and_real_failure_reason(self):
        self.config["album"] = LEGACY
        def item(index):
            return {"photoGuid": "11111111-0000-4000-8000-%012d" % index,
                    "derivatives": {"1": {"checksum": "synthetic", "width": 1, "height": 1}}}
        def download(url, path):
            with open(path, "wb") as handle:
                handle.write(png())
        items = [item(0), item(1)]
        with patch.object(fs, "list_album", return_value=("synthetic-host", items)), \
                patch.object(fs, "post", return_value=(200, {"items": {"synthetic": {"url_location": "synthetic", "url_path": "/photo"}}})), \
                patch.object(fs, "fetch", side_effect=download):
            fs.sync(self.config)
            items[:] = [item(1), item(3), {}]
            with patch.object(fs, "fetch", side_effect=ConnectionError("synthetic offline reason")):
                result = fs.sync(self.config)
        self.assertEqual((result["removed"], result["failed"]), (1, 1))
        self.assertIn("skipped one photo (synthetic offline reason)", self.output.getvalue())
        self.assertFalse(os.path.exists(os.path.join(self.folder, item(0)["photoGuid"] + ".png")))
        self.assertTrue(os.path.exists(os.path.join(self.folder, item(1)["photoGuid"] + ".png")))

    def test_same_protocol_switch_requires_90_percent_of_usable_photos(self):
        fs.sync(self.config)
        old = [os.path.join(self.folder, guid(i) + ".png") for i in (0, 1)]
        # A different album using the same protocol must still be guarded.
        self.key = KEY + "Different"
        self.config["album"] = LINK + "Different"
        self.pairs = [pair(i) for i in range(10, 20)] + [pair(20, 99)]
        failures = {11, 19}
        real_fetch = fs.fetch
        def download(url, path, **kwargs):
            self.assertEqual(self.source(), {"album_source": "sharedstreams"})
            self.assertTrue(all(os.path.exists(path) for path in old))
            if any("/%d/" % i in url for i in failures):
                raise ConnectionError("synthetic offline")
            return real_fetch(url, path, **kwargs)
        with patch.object(fs, "fetch", side_effect=download):
            result = fs.sync(self.config)
            self.assertEqual((result["downloaded"], result["failed"], result["removed"]), (8, 2, 0))
            failures.remove(19)
            result = fs.sync(self.config)
        self.assertEqual((result["downloaded"], result["failed"], result["removed"]), (1, 1, 2))
        self.assertTrue(all(not os.path.exists(path) for path in old))
        self.assertEqual(self.source(), {"album_source": "photos-shared-album"})

    def test_mostly_unusable_switch_keeps_the_old_photos(self):
        fs.sync(self.config)
        old = [os.path.join(self.folder, guid(i) + ".png") for i in (0, 1)]
        self.key = KEY + "Different"
        self.config["album"] = LINK + "Different"
        # One usable photo, four Apple lists but the frame cannot use.
        self.pairs = [pair(10)] + [pair(i, 99) for i in range(11, 15)]
        result = fs.sync(self.config)
        self.assertEqual((result["downloaded"], result["removed"]), (1, 0))
        self.assertTrue(all(os.path.exists(path) for path in old))
        self.assertEqual(self.source(), {"album_source": "sharedstreams"})

    def test_switch_retry_counts_only_old_photos(self):
        fs.sync(self.config)
        old = [os.path.join(self.folder, guid(i) + ".png") for i in (0, 1)]
        self.key = KEY + "Different"
        self.config["album"] = LINK + "Different"
        # Two usable photos and one unusable item; the second download fails
        # once, so the retry finds one new photo already in the folder.
        self.pairs = [pair(10), pair(11), pair(12, 99)]
        failures = {11}
        real_fetch = fs.fetch
        def download(url, path, **kwargs):
            if any("/%d/" % i in url for i in failures):
                raise ConnectionError("synthetic offline")
            return real_fetch(url, path, **kwargs)
        with patch.object(fs, "fetch", side_effect=download):
            self.assertEqual(fs.sync(self.config)["removed"], 0)
            failures.clear()
            result = fs.sync(self.config)
        self.assertEqual((result["downloaded"], result["removed"]), (1, 2))
        self.assertTrue(all(not os.path.exists(path) for path in old))
        self.assertEqual(self.source(), {"album_source": "photos-shared-album"})

    def test_switch_counts_photos_both_albums_share(self):
        fs.sync(self.config)
        kept, gone = (os.path.join(self.folder, guid(i) + ".png") for i in (0, 1))
        self.key = KEY + "Different"
        self.config["album"] = LINK + "Different"
        # The new album shares one photo and lists one item the frame cannot use.
        self.pairs = [pair(0), pair(12, 99)]
        result = fs.sync(self.config)
        self.assertEqual(result["removed"], 0)
        self.assertTrue(os.path.exists(kept) and os.path.exists(gone))
        self.assertEqual(self.source(), {"album_source": "sharedstreams"})

    def test_complete_download_with_spent_length_is_published(self):
        class FullAnswer:
            def __init__(self):
                self.data = io.BytesIO(jpeg())
                self.length = len(jpeg())
            def __enter__(self):
                return self
            def __exit__(self, *args):
                pass
            def read(self, size):
                chunk = self.data.read(size)
                self.length -= len(chunk)
                return chunk
        part = os.path.join(self.folder, "synthetic.part")
        with patch.object(fs.SIGNED_OPENER, "open", side_effect=lambda request, timeout: FullAnswer()):
            fs.fetch("https://fixture.icloud-content.com/full", part, signed=True)
        with open(part, "rb") as handle:
            self.assertEqual(handle.read(), jpeg())

    def test_download_cut_short_is_retried_and_not_published(self):
        class ShortAnswer:
            def __init__(self):
                self.data = io.BytesIO(jpeg()[:40])
                self.length = len(jpeg()) - 40
            def __enter__(self):
                return self
            def __exit__(self, *args):
                pass
            def read(self, size):
                return self.data.read(size)
        answers = []
        def opened(request, timeout):
            answers.append(ShortAnswer())
            return answers[-1]
        part = os.path.join(self.folder, "synthetic.part")
        with patch.object(fs.SIGNED_OPENER, "open", side_effect=opened):
            with self.assertRaisesRegex(ConnectionError, "IncompleteRead"):
                fs.fetch("https://fixture.icloud-content.com/short", part, signed=True)
        self.assertEqual(len(answers), 3)

    def test_failed_or_empty_listing_preserves_completed_mirror_state(self):
        fs.sync(self.config)
        state = fs.read_album_state()
        before = sorted(os.listdir(self.folder))
        self.config["album"] = LINK + "Different"
        self.key = KEY + "Different"
        for broken in ("listing", "empty"):
            self.broken = broken
            if broken == "listing":
                with self.assertRaises(ConnectionError):
                    fs.sync(self.config)
            else:
                self.assertEqual(fs.sync(self.config)["removed"], 0)
            self.assertEqual(fs.read_album_state(), state)
            self.assertEqual(sorted(os.listdir(self.folder)), before)

    def test_dry_run_changes_nothing(self):
        old = self.old_photo()
        result = fs.sync(self.config, dry_run=True)
        self.assertEqual((result["downloaded"], result["removed"]), (0, 0))
        self.assertTrue(os.path.exists(old))
        self.assertEqual(self.gets, [])
        self.assertIsNone(self.source())

    def test_private_missing_or_unsafe_resolution(self):
        original = copy.deepcopy(self.resolve)
        variants = [[], None, {"results": []}, {"results": [{"serverErrorCode": "NOT_FOUND", "reason": "private-reason"}]}]
        for key in ("requireAppleLogin", "minimallyResolved"):
            variant = copy.deepcopy(original)
            variant["results"][0][key] = True
            variants.append(variant)
        for access in (None, [], {}, {"token": [], "databasePartition": "https://ckdatabasews.icloud.com"},
                       {"token": "synthetic", "databasePartition": "https://ckdatabasews.icloud.com.invalid"}):
            variant = copy.deepcopy(original)
            variant["results"][0]["anonymousPublicAccess"] = access
            variants.append(variant)
        old = self.old_photo()
        for variant in variants:
            with self.subTest(variant=variant):
                self.resolve = variant
                with self.assertRaises(ConnectionError) as caught:
                    fs.sync(self.config)
                self.assertNotIn("private-reason", str(caught.exception))
                self.assertTrue(os.path.exists(old))
        self.assertEqual(self.ranks, [])

    def test_expired_query_refreshes_once(self):
        for code in (401, 403, 410):
            with self.subTest(code=code):
                self.resolves = 0
                self.ranks.clear()
                self.expire_query = code
                result = fs.sync(self.config, dry_run=True)
                self.assertEqual(result["photos"], 2)
                self.assertEqual(self.resolves, 2)
                self.assertEqual(self.ranks, [0, 2, 0, 2])

    def test_expired_download_reuses_completed_files(self):
        self.expire_download = 403
        result = fs.sync(self.config)
        self.assertEqual(result["downloaded"], 2)
        self.assertEqual(self.resolves, 2)
        self.assertEqual(self.gets, ["/original/0/photo.jpg", "/medium/1/photo.jpg", "/medium/1/photo.jpg"])

    def test_persistent_download_expiry_skips_photo_and_continues(self):
        self.pairs = [pair(i) for i in range(10)]
        original_open = self.open
        def expires(request, timeout):
            if request.get_method() == "GET" and "/1/" in request.full_url:
                self.gets.append("expired")
                self.error(request, code)
            return original_open(request, timeout)
        for code in (401, 403, 410):
            with self.subTest(code=code):
                self.old_photo()
                # Reuse completed files; the rejected photo still needs a refresh.
                missing = os.path.join(self.folder, guid(0) + ".png")
                if os.path.exists(missing):
                    os.unlink(missing)
                self.resolves = 0
                self.gets.clear()
                with patch.object(fs.SIGNED_OPENER, "open", side_effect=expires):
                    result = fs.sync(self.config)
                self.assertEqual(self.resolves, 2)
                self.assertEqual(self.gets.count("expired"), 2)
                self.assertEqual(result["failed"], 1)
                self.assertEqual(result["removed"], 1)
                self.assertTrue(os.path.exists(os.path.join(self.folder, guid(9) + ".png")))
                self.assertFalse(os.path.exists(os.path.join(self.folder, guid(1) + ".png")))
                self.assertEqual(self.source(), {"album_source": "photos-shared-album"})
                self.assertFalse(any(name.endswith(".part") for name in os.listdir(self.folder)))

    def test_repeated_expiry_is_bounded_and_keeps_old(self):
        old = self.old_photo()
        def expired(*args, **kwargs):
            raise fs.ExpiredAccess("synthetic expiry")
        with patch.object(fs, "list_photos_album", side_effect=expired) as listing:
            with self.assertRaises(ConnectionError):
                fs.sync(self.config)
            self.assertEqual(listing.call_count, 2)
        self.assertTrue(os.path.exists(old))

    def test_corrupt_primary_falls_back_to_derivative(self):
        self.pairs[0][1]["fields"].update(resource("JPEGMed", width=100, height=100, path="fallback"))
        self.broken = "bad-image"
        self.assertEqual(fs.sync(self.config)["failed"], 0)
        self.assertEqual(self.gets[:2], ["/original/0/photo.jpg", "/fallback/photo.jpg"])

    def test_edited_asset_and_largest_renderable_slot(self):
        asset, master = self.pairs[0]
        asset["fields"].update(resource("JPEGMed", width=200, height=200, path="edited"))
        self.assertEqual(fs.photos_candidates(asset, master)[0]["url"].split("/")[3], "edited")
        asset["fields"].update(resource("JPEGFull", width=300, height=300, path="edited-full"))
        self.assertIn("/edited-full/", fs.photos_candidates(asset, master)[0]["url"])
        asset["fields"] = wrapped(masterRef={"recordName": master["recordName"]})
        master["pluginFields"] = wrapped(dynamic_resJPEGFullResScaledTemplate="https://fixture.icloud-content.com/${m}/${f}")
        master["fields"].update(wrapped(resJPEGFullWidth=5000, resJPEGFullHeight=4000))
        self.assertIn("/4096/photo.jpg", fs.photos_candidates(asset, master)[0]["url"])

    def test_numeric_date_priority_ignores_encrypted_or_invalid_values(self):
        asset, master = pair(0)
        asset["fields"].update(wrapped(assetDateEnc="opaque", assetDate=float("nan"), addedDate=WHEN))
        master["fields"].update(wrapped(originalCreationDateEnc=True, originalCreationDate=1e30))
        self.assertEqual(fs.photos_created(asset, master), WHEN / 1000)
        asset["fields"].update(wrapped(assetDateEnc=0))
        self.assertEqual(fs.photos_created(asset, master), 0)
        for width in (True, [], float("inf"), 10 ** 1000):
            master["fields"].update(wrapped(resOriginalWidth=width))
            self.assertEqual(fs.photos_candidates(asset, master), [])

    def test_download_url_validation_preserves_signed_bytes(self):
        good = "https://fixture.icloud-content.com/photo.jpg?x=a%2Bb&z=%2F"
        self.assertTrue(fs.signed_image_url(good))
        for bad in (good.replace("https:", "http:"), good.replace(".com/", ".com.invalid/"),
                    good.replace("fixture.", "user@fixture."), good.replace(".com/", ".com:8443/"),
                    good + "#fragment", good + "\n", "https://icloud-content.com/photo.jpg"):
            self.assertFalse(fs.signed_image_url(bad))
        fs.sync(self.config)
        self.assertIn("?q=a%2Bb&e=123", [request.full_url for request in self.requests if request.get_method() == "GET"][0])
        self.assertIsNone(fs.NoRedirect().redirect_request(None, None, 302, "", {}, "https://invalid.example"))

    def test_post_retries_and_redacts_malformed_json(self):
        with patch.object(fs.SIGNED_OPENER, "open", side_effect=[Answer(b"invalid"), Answer(b"[]")]) as opened:
            self.assertEqual(fs.post("https://invalid.example", {}, signed=True), (200, []))
            self.assertEqual(opened.call_count, 2)
        with patch.object(fs.SIGNED_OPENER, "open", side_effect=TimeoutError("do-not-echo-capability")) as opened:
            with self.assertRaises(ConnectionError) as caught:
                fs.post("https://invalid.example", {}, signed=True)
            self.assertEqual(opened.call_count, 3)
            self.assertNotIn("do-not-echo", str(caught.exception))
        with patch.object(fs.SIGNED_OPENER, "open", side_effect=fs.http.client.IncompleteRead(b"synthetic-private")) as opened:
            with self.assertRaises(ConnectionError) as caught:
                fs.post("https://invalid.example", {}, signed=True)
            self.assertEqual(opened.call_count, 3)
            self.assertNotIn("synthetic-private", str(caught.exception))

    def test_count_overflow_and_missing_records_fail_closed(self):
        for answer in ({"records": []}, {"records": [{"fields": wrapped(itemCount=True)}]},
                       {"records": [{"fields": wrapped(itemCount=100001)}]}, {"records": None}):
            old = self.old_photo()
            with patch.object(fs, "post", side_effect=[(200, self.resolve), (200, answer)]):
                with self.assertRaises(ConnectionError):
                    fs.sync(self.config)
            self.assertTrue(os.path.exists(old))
        self.pairs = [pair(0)]
        with patch.object(fs, "post", side_effect=[(200, self.resolve),
                (200, {"records": [{"fields": wrapped(itemCount=1)}]}),
                (200, {"records": list(pair(0)) + list(pair(1))})]):
            with self.assertRaises(ConnectionError):
                fs.sync(self.config)

    def test_throttle_does_not_retry(self):
        with patch.object(fs.SIGNED_OPENER, "open", side_effect=lambda request, timeout: self.error(request, 429)) as opened:
            with self.assertRaises(ConnectionError):
                fs.sync(self.config)
            self.assertEqual(opened.call_count, 1)

    def test_download_limit_and_redirect_are_not_published(self):
        old = self.old_photo()
        with patch.object(fs, "MAX_DOWNLOAD", 8):
            self.assertEqual(fs.sync(self.config)["failed"], 2)
        self.assertTrue(os.path.exists(old))
        with patch.object(fs.SIGNED_OPENER, "open", side_effect=lambda request, timeout: self.error(request, 302)) as opened:
            with self.assertRaises(ConnectionError):
                fs.sync(self.config)
            self.assertEqual(opened.call_count, 1)

    def test_streaming_cap_stops_before_reading_the_whole_photo(self):
        self.assertEqual(fs.MAX_DOWNLOAD, 64 << 20)
        class LargeAnswer:
            reads = 0
            def __enter__(self):
                return self
            def __exit__(self, *args):
                pass
            def read(self, size):
                self.reads += 1
                # Finite stream: without the streaming guard fetch returns.
                return b"x" * size if self.reads <= (64 << 20) // size + 2 else b""
        answer = LargeAnswer()
        part = os.path.join(self.folder, "synthetic.part")
        with patch.object(fs.SIGNED_OPENER, "open", return_value=answer):
            with self.assertRaisesRegex(ValueError, "download limit"):
                fs.fetch("https://fixture.icloud-content.com/large", part, signed=True)
        self.assertEqual(answer.reads, (64 << 20) // (1 << 16) + 1)
        self.assertEqual(os.path.getsize(part), 64 << 20)

    def test_real_signed_opener_refuses_download_redirect(self):
        requests = []
        def transport(handler, request):
            requests.append(request.full_url)
            headers = fs.http.client.HTTPMessage()
            headers["Location"] = "https://outside.invalid/redirected"
            response = fs.urllib.response.addinfourl(Answer(png()), headers, request.full_url, 302)
            response.msg = "Found"
            return response
        # Restore the actual opener method, replacing only the HTTPS transport.
        # A default redirect handler would attempt another request and fail here.
        real_open = fs.urllib.request.OpenerDirector.open.__get__(fs.SIGNED_OPENER)
        with patch.object(fs.SIGNED_OPENER, "open", real_open), \
                patch.object(fs.urllib.request.HTTPSHandler, "https_open", transport):
            with self.assertRaisesRegex(ConnectionError, "HTTP 302"):
                fs.fetch("https://fixture.icloud-content.com/photo", os.path.join(self.folder, "image.part"), signed=True)
        self.assertEqual(requests, ["https://fixture.icloud-content.com/photo"])

    def test_legacy_download_and_return_switch(self):
        fs.sync(self.config)
        fresh = sorted(os.listdir(self.folder))
        self.config["album"] = LEGACY
        items = [{"photoGuid": OLD, "dateCreated": "2024-01-03T00:00:00Z",
                  "derivatives": {"1": {"checksum": "synthetic", "width": 1, "height": 1}}}]
        with patch.object(fs, "list_album", return_value=("synthetic-host", items)), \
                patch.object(fs, "post", return_value=(200, {"items": {"synthetic": {"url_location": "synthetic", "url_path": "/photo"}}})), \
                patch.object(fs, "fetch", side_effect=ConnectionError("offline")):
            self.assertEqual(fs.sync(self.config)["removed"], 0)
            self.assertEqual(sorted(os.listdir(self.folder)), fresh)
            self.assertEqual(self.source(), {"album_source": "sharedstreams"})
        def legacy_fetch(url, path):
            with open(path, "wb") as handle:
                handle.write(png())
        with patch.object(fs, "list_album", return_value=("synthetic-host", items)), \
                patch.object(fs, "post", return_value=(200, {"items": {"synthetic": {"url_location": "synthetic", "url_path": "/photo"}}})), \
                patch.object(fs, "fetch", side_effect=legacy_fetch):
            self.assertEqual(fs.sync(self.config)["removed"], 2)
            self.assertEqual(self.source(), {"album_source": "sharedstreams"})

    def test_remote_reports_dual_ids_during_switch(self):
        with patch.object(fr, "FOLDER", os.path.join(self.temp.name, "picture-frame", "remote")):
            wire = fr.Wire("http://synthetic.invalid", "synthetic")
            wire.call = lambda method, path, body: (200, body)
            self.assertNotIn("album_source", wire.report({"playing": True}))
            self.broken = "download"
            self.old_photo()
            fs.sync(self.config)
            self.assertEqual(wire.report({"playing": True})["album_source"], "sharedstreams")
            self.broken = None
            fs.sync(self.config)
            self.assertEqual(wire.report({"playing": True})["album_source"], "photos-shared-album")
            self.config["album"] = LEGACY
            legacy = [{"photoGuid": OLD, "derivatives": {"1": {"checksum": "synthetic", "width": 1, "height": 1}}}]
            def unavailable(*args):
                # The reverse switch must request both lists before the first
                # legacy file can be published, even if its download fails.
                self.assertEqual(wire.report({"playing": True})["album_source"], "sharedstreams")
                raise ConnectionError("synthetic offline")
            with patch.object(fs, "list_album", return_value=("synthetic-host", legacy)), \
                    patch.object(fs, "post", return_value=(200, {"items": {"synthetic": {"url_location": "synthetic", "url_path": "/photo"}}})), \
                    patch.object(fs, "fetch", side_effect=unavailable):
                self.assertEqual(fs.sync(self.config)["failed"], 1)
            self.assertEqual(wire.report({"playing": True})["album_source"], "sharedstreams")


    def test_jpeg_and_optional_decoder_rejection(self):
        self.image = jpeg()
        result = fs.sync(self.config)
        self.assertEqual(result["downloaded"], 2)
        self.assertEqual(sorted(os.listdir(self.folder)), sorted(guid(i) + ".jpg" for i in (0, 1)))
        path = os.path.join(self.folder, guid(0) + ".jpg")
        calls = []
        def decoder(arguments, **kwargs):
            check = arguments[arguments.index("-o") + 1]
            self.assertNotEqual(os.path.dirname(check), self.folder)
            calls.append(check)
            return type("Decoded", (), {"returncode": 1})()
        with patch.object(fs.shutil, "which", return_value="synthetic-decoder"), \
                patch.object(fs.subprocess, "run", side_effect=decoder):
            with self.assertRaises(ValueError):
                fs.checked_kind(path)
        self.assertEqual(len(calls), 1)
        self.assertFalse(os.path.exists(calls[0]))

    def test_jpeg_trailers_accepted_but_truncation_rejected(self):
        self.image = jpeg() + b"synthetic camera trailer"
        self.assertEqual(fs.sync(self.config)["downloaded"], 2)
        path = os.path.join(self.folder, "truncated.jpg")
        with open(path, "wb") as handle:
            handle.write(jpeg()[:-2])
        with self.assertRaisesRegex(ValueError, "complete JPEG"):
            fs.checked_kind(path)

    def test_thumbnails_and_source_stay_on_incomplete_switch(self):
        old = self.old_photo()
        thumbs = os.path.join(self.temp.name, "cache", "picture-frame", "thumbs")
        os.makedirs(thumbs)
        old_thumb = os.path.join(thumbs, OLD + ".jpg")
        with open(old_thumb, "wb") as handle:
            handle.write(jpeg())
        self.broken = "download"
        fs.sync(self.config)
        self.assertTrue(os.path.exists(old))
        self.assertTrue(os.path.exists(old_thumb))
        self.broken = None
        fs.sync(self.config)
        self.assertFalse(os.path.exists(old_thumb))

    def test_removal_failure_keeps_dual_source_report(self):
        self.old_photo()
        real_unlink = fs.os.unlink
        def cannot_remove(path, *args, **kwargs):
            if path == os.path.join(self.folder, OLD + ".jpg"):
                raise PermissionError("synthetic refusal")
            return real_unlink(path, *args, **kwargs)
        with patch.object(fs.os, "unlink", side_effect=cannot_remove):
            result = fs.sync(self.config)
        self.assertEqual(result["removed"], 0)
        self.assertEqual(self.source(), {"album_source": "sharedstreams"})


class Results(unittest.TextTestResult):
    def addSuccess(self, test):
        super().addSuccess(test)
        self.stream.writeln("ok   " + test._testMethodName)


suite = unittest.defaultTestLoader.loadTestsFromTestCase(AlbumTests)
result = unittest.TextTestRunner(resultclass=Results, verbosity=0).run(suite)
sys.exit(0 if result.wasSuccessful() else 1)
