#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The sync's dating of photos already in the folder, against a stand-in album.
usage: sync-redate-test.py <path to tablet/frame-sync.py>"""
import importlib.util
import os
import sys
import tempfile
import time

spec = importlib.util.spec_from_file_location("fs", sys.argv[1])
fs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fs)

A = "0A1B2C3D-0000-4000-8000-00000000000A"   # dateCreated not readable, batchDateCreated is
B = "0A1B2C3D-0000-4000-8000-00000000000B"   # dateCreated fine, file already right
C = "0A1B2C3D-0000-4000-8000-00000000000C"   # no date at all: left alone
items = [
    {"photoGuid": A, "dateCreated": "not a date", "batchDateCreated": "2021-05-06T07:08:09Z"},
    {"photoGuid": B, "dateCreated": "2022-01-02T03:04:05Z"},
    {"photoGuid": C},
]
for item in items:
    item["derivatives"] = {"1": {"checksum": "x" + item["photoGuid"], "width": "10", "height": "10"}}
fs.list_album = lambda token: ("host", items)
fs.token_of = lambda album: "token"
fs.make_thumbs = lambda *arguments: 0
fs.post = lambda *arguments: (500, {})          # nothing to download in this test
seen_aside = []
real_sleep = time.sleep
fs.time.sleep = lambda seconds: seen_aside.append(sorted(os.listdir(folder)))

ok_all = True
def check(label, got, want):
    global ok_all
    ok = got == want
    ok_all &= ok
    print("%s %s%s" % ("ok  " if ok else "FAIL", label, "" if ok else "  got %r, wanted %r" % (got, want)))

with tempfile.TemporaryDirectory() as folder, tempfile.TemporaryDirectory() as state:
    fs.state_home = lambda: state
    download_time = time.time() - 3600
    for guid in (A, B, C):
        path = os.path.join(folder, guid + ".jpg")
        open(path, "wb").write(b"\xff\xd8\xff" + b"0" * 64)
        os.utime(path, (download_time, download_time))
    b_time = fs.created_at(items[1])
    os.utime(os.path.join(folder, B + ".jpg"), (b_time, b_time))
    result = fs.sync({"album": "x", "photos_dir": folder})
    a_time = fs.created_at(items[0])
    check("the photo with an unreadable dateCreated takes batchDateCreated", round(os.stat(os.path.join(folder, A + ".jpg")).st_mtime), round(a_time))
    check("the photo already right is not touched", round(os.stat(os.path.join(folder, B + ".jpg")).st_mtime), round(b_time))
    check("a photo with no date keeps its file date", round(os.stat(os.path.join(folder, C + ".jpg")).st_mtime), round(download_time))
    check("one photo re-dated, and said so", result.get("redated"), 1)
    check("nothing was set aside: no wait, the folder as it was", (seen_aside, sorted(os.listdir(folder))), ([], sorted(g + ".jpg" for g in (A, B, C))))
    result = fs.sync({"album": "x", "photos_dir": folder})
    check("a second sync re-dates nothing", result.get("redated"), 0)
    # with the album listing failing, nothing in the folder is touched
    def failing(token):
        raise ConnectionError("no answer")
    fs.list_album = failing
    try:
        fs.sync({"album": "x", "photos_dir": folder})
    except ConnectionError:
        pass
    check("an album listing that fails leaves the folder alone", sorted(os.listdir(folder)), sorted(g + ".jpg" for g in (A, B, C)))
print("all passed" if ok_all else "FAILED")
