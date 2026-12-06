#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Leaving out with the server: a photo left out here goes into the queue of
# requests in state.json (hide_queue) with its place; the photos left out
# before there was a choice go in once, as "all devices", every one of them
# (Q2, F3); the inbox's hide_done takes requests out of the queue, and its
# hidden lists, at a new revision, set what is left out here, a request not
# yet taken going over them, worked out anew from both (Q4-Q8, F1). Taking a
# leaving-out back adds a request to show it again once the client may have
# seen the first, with that request's place (U1, F2), and else drops the
# first (U2). The queue keeps every request (F3); the album's files are
# matched by id, whatever their ending and whenever they come (F4).
# Without lists from a server, a request taken back before it was seen
# leaves nothing behind (G1), and one the server has taken stays in force
# (G2). The
# test plays the client through the hand-over files. Own settings, state,
# stand-in backlight; the photos are only read (F4 has an album of its own:
# links to some of them, and PNGs it writes).
# usage: hide-sync-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: hide-sync-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/hidesync-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
# two photos left out by an earlier version, with no place kept
a=$(ls "$P" | grep -E '\.jpg$' | sed -n 3p); b=$(ls "$P" | grep -E '\.jpg$' | sed -n 4p)
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\nhidden="[\\"%s\\",\\"%s\\"]"\n' "$a" "$b" > $R/config/picture-frame/frame.conf
conf=$R/config/picture-frame/frame.conf
# The client's part, played here: python3 - <phase>; what it learns stays in $R/learned.json.
client() {  # phase [settings folder] [hand-over folder]
    python3 - "$1" "$R" "$P" "$a" "$b" "$(photo_count)" "${2:-$R/config}" "${3:-$R/remote}" <<'PY'
import json, os, re, struct, sys, time, zlib
phase, R, P, a, b, total = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5], int(sys.argv[6])
conf, remote = sys.argv[7] + "/picture-frame/frame.conf", sys.argv[8]
state_path, inbox_path, learned_path = remote + "/state.json", remote + "/inbox.json", R + "/learned.json"
learned = json.load(open(learned_path)) if os.path.exists(learned_path) else {"seq": 0}
stem = lambda name: os.path.splitext(name)[0]
photos = sorted(name for name in os.listdir(P) if name.endswith(".jpg"))

def kept(key):
    try:
        t = open(conf).read()
    except OSError:
        return None
    found = re.search(r"^%s=(.*)$" % key, t, re.M)
    if not found:
        return None
    # Qt's ini form: quoted only where the text needs it (a comma), but its
    # quotes always escaped, as in [\"one.jpg\"]
    value = found.group(1)
    if value.startswith('"') and value.endswith('"'):
        value = value[1:-1]
    value = value.replace('\\"', '"')
    try:
        return json.loads(value)
    except ValueError:
        return value

def state():
    """The frame's state; it writes the file in place, so a read may catch half of it and is tried again."""
    for _ in range(20):
        try:
            return json.load(open(state_path))
        except (OSError, ValueError):
            time.sleep(0.05)
    return {}

def until(test, limit=10):
    """Waits until test() is true, at most `limit` s; its last value."""
    end = time.monotonic() + limit
    while True:
        value = test()
        if value or time.monotonic() > end:
            return value
        time.sleep(0.2)

def hand(**fields):
    """Writes an inbox as the client does, whole; waits until the frame has taken it (its state names its seq)."""
    learned["seq"] += 1
    inbox = dict({"form": 3, "for": "", "seq": learned["seq"], "commands": [], "pair": "", "away": 0}, **fields)
    with open(inbox_path + ".new", "w") as handle:
        json.dump(inbox, handle)
    os.replace(inbox_path + ".new", inbox_path)
    return until(lambda: state().get("seq") == learned["seq"])

def say(ok, label, detail):
    print("%s %s  | %s" % ("ok  " if ok else "FAIL", label, detail))

def queue():
    return [(entry.get("photo"), entry.get("scope"), entry.get("on")) for entry in state().get("hide_queue") or []]

def shows(count, limit=10):
    """The show has this many photos (the state tells none while the photo on screen has just left it)."""
    return until(lambda: (state().get("position") or {}).get("of") == count, limit)

def of():
    return (state().get("position") or {}).get("of")

def png(path, colour):
    """A small PNG of one colour, written beside and moved in whole."""
    width, height = 64, 48
    rows = b"".join(b"\x00" + bytes(colour) * width for _ in range(height))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    with open(path + ".new", "wb") as handle:
        handle.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
    os.replace(path + ".new", path)

if phase == "first":
    # Q1, Q2: the earlier two, once as all devices, then the new one with the place chosen (all)
    got = until(lambda: queue() if len(queue()) >= 3 else None, 30) or queue()
    hidden = until(lambda: kept("hidden") if len(kept("hidden") or []) == 3 else None) or []
    new = [name for name in hidden if name not in (a, b)]
    x = stem(new[0]) if len(new) == 1 else None
    say(x is not None and got[2:] == [(x, "all", True)],
        "Q1: a photo left out, its place chosen (all devices): its request stands in state.json's hide_queue", "queue %s" % got[2:])
    say(got[:2] == [(stem(a), "all", True), (stem(b), "all", True)] and len(got) == 3,
        "Q2: the two left out before there was a choice are queued first, as all devices", "queue %s" % got)
    ids = [entry.get("id") for entry in state().get("hide_queue") or []] + [None] * 3
    # Q3: the client says the server has the new one
    hand(hide_done=[ids[2]])
    ok = until(lambda: queue() == got[:2])
    hand(hide_done=ids[:2])
    ok = until(lambda: queue() == [] and kept("hideQueue") == []) and ok
    say(ok, "Q3: an inbox's hide_done takes its requests out of the queue, in state.json and in the settings", "queue %s, kept %s" % (queue(), kept("hideQueue")))
    # Q4: the server's lists, revision 1: exactly those are left out here now
    others = [name for name in photos if name not in (a, b) and stem(name) != x]
    g1, g2 = others[9], others[10]
    learned.update(g1=g1, g2=g2, x=x)
    hand(hidden={"rev": 1, "all": [stem(g1)], "device": [stem(g2)]})
    ok = shows(total - 2)
    ok = until(lambda: sorted(kept("hidden") or []) == sorted([g1, g2]) and kept("hiddenScope") == [g1]) and ok
    say(ok, "Q4: the server's lists at revision 1 (all: one, this device: one) are what is left out here; the first stays all devices",
        "show %s of %s, hidden %s, all devices %s" % ((state().get("position") or {}).get("of"), total, len(kept("hidden") or []), kept("hiddenScope")))
    # Q5: revision 2 without the first: it comes back
    hand(hidden={"rev": 2, "all": [], "device": [stem(g2)]})
    ok = shows(total - 1)
    ok = until(lambda: kept("hidden") == [g2] and kept("hiddenScope") == []) and ok
    say(ok, "Q5: at revision 2 the one shown again at the server comes back here", "show %s of %s, hidden %s" % (
        (state().get("position") or {}).get("of"), total, kept("hidden")))
    # Q6: the same revision with other lists is not taken again
    hand(hidden={"rev": 2, "all": [stem(g1)], "device": []})
    time.sleep(2.5)
    say((state().get("position") or {}).get("of") == total - 1 and kept("hidden") == [g2],
        "Q6: lists under a revision already taken change nothing", "show %s of %s, hidden %s" % (
            (state().get("position") or {}).get("of"), total, kept("hidden")))
elif phase == "second":
    # Q7: started again: one photo left out, no choice (this device after 5 s); nothing from before queued again
    got = until(lambda: queue() if len(queue()) == 1 and queue()[0][1] == "device" else None, 30) or queue()
    hidden = until(lambda: kept("hidden") if len(kept("hidden") or []) == 2 else None) or []
    y = [stem(name) for name in hidden if name != learned["g2"]]
    learned["y"] = y[0] if len(y) == 1 else None
    say(len(y) == 1 and got == [(y[0], "device", True)],
        "Q7: started again, a photo left out with no choice made: queued for this device; nothing from before is queued again",
        "queue %s" % got)
    # Q8: the server's lists without it (it does not have the request yet): it stays out; g2 comes back
    hand(hidden={"rev": 3, "all": [], "device": []})
    ok = shows(total - 1)
    ok = until(lambda: [stem(name) for name in kept("hidden") or []] == [learned["y"]]) and ok
    say(ok, "Q8: a request the server does not have yet goes over its lists", "show %s of %s, hidden %s" % (
        (state().get("position") or {}).get("of"), total, kept("hidden")))
    # F1: the server has the request, and someone shows the photo again at once:
    # one inbox brings the request as taken and newer lists without the photo
    ids = [entry.get("id") for entry in state().get("hide_queue") or []]
    hand(hide_done=ids, hidden={"rev": 4, "all": [], "device": []})
    ok = shows(total)
    ok = until(lambda: kept("hidden") == [] and kept("hideQueue") == []) and ok
    say(ok, "F1: a request taken and newer lists without its photo in one inbox: the photo shows again",
        "show %s of %s, hidden %s, queue %s" % (of(), total, kept("hidden"), kept("hideQueue")))
elif phase == "third":
    # U1: taken back after the client may have seen it: a request to show it again follows
    got = until(lambda: queue() if len(queue()) == 2 else None, 30) or queue()
    z = got[0][0] if len(got) == 2 else None
    # The settings file is written a moment after the state file, at the
    # settings' own pace (on the tablet after it): waited for, as in Q4 and Q5.
    back = z is not None and until(lambda: z + ".jpg" not in (kept("hidden") or []))
    say(len(got) == 2 and got == [(z, "all", True), (z, "all", False)] and back,
        "U1: a leaving-out taken back once the client may have seen it: the server is asked to show it again",
        "queue %s, shown again in the settings %s" % (got, back))
    learned["kept"] = until(lambda: kept("hideQueue") if len(kept("hideQueue") or []) == 2 else None)
    learned["hidden"] = kept("hidden")
elif phase == "fourth":
    # U2: without a client nothing was seen: the request is dropped, none added
    after = kept("hideQueue")
    say(after == learned["kept"] and len(after or []) == 2 and kept("hidden") == learned["hidden"],
        "U2: a leaving-out taken back before any client could see it: its request is dropped, none is added",
        "queue %s, before %s; hidden %s, before %s" % (len(after or []), len(learned["kept"] or []), kept("hidden"), learned["hidden"]))
elif phase == "undo":
    # F2: left out on this device only; within the undo's seconds the
    # server's lists come with the photo left out on all devices (another
    # frame did so); then the undo. The inbox file is ready before the steps reach it.
    # What is still queued from U1 (on this same photo) the server has had for
    # long: a show-again still queued would rightly go over the lists.
    before = [entry.get("id") for entry in state().get("hide_queue") or []]
    hand(hide_done=before)
    # The photo is the one this run's request names: the state file may still
    # be the last run's when this starts (on the tablet it was), so the photo
    # on screen is not read from it.
    fresh = lambda: [entry for entry in state().get("hide_queue") or [] if entry.get("id") not in before
                     and entry.get("scope") == "device" and entry.get("on") is True]
    photo = (until(lambda: fresh(), 40) or [{}])[0].get("photo")
    learned["seq"] += 1
    with open(R + "/undo-inbox.json", "w") as handle:
        json.dump({"form": 3, "for": "", "seq": learned["seq"], "commands": [], "pair": "", "away": 0,
                   "hidden": {"rev": 5, "all": [photo], "device": []}}, handle)
    got = until(lambda: queue() if len(queue()) >= 2 else None, 30) or queue()
    out = until(lambda: photo + ".jpg" in (kept("hidden") or []) and photo + ".jpg" in (kept("hiddenScope") or []))
    say(got[-2:] == [(photo, "device", True), (photo, "device", False)] and out,
        "F2: an undo after the photo was left out on all devices meanwhile asks to show it again on this device only; it stays out",
        "queue %s, still out (all devices) %s" % (got[-2:], out))
elif phase == "many":
    # F3: 300 photos left out before there was a choice: all 300 queued, as
    # all devices, in their order; the state lists the oldest 64
    legacy = learned["legacy"]
    listed = until(lambda: queue() if len(queue()) == 64 else None, 30) or queue()
    queued = until(lambda: kept("hideQueue") if len(kept("hideQueue") or []) == 300 else None, 20) or kept("hideQueue") or []
    say(len(queued) == 300 and [(entry["photo"], entry["scope"], entry["on"]) for entry in queued] == [(one, "all", True) for one in legacy]
        and listed == [(one, "all", True) for one in legacy[:64]],
        "F3: 300 photos left out before there was a choice: every one is queued (none dropped at 256), the state lists the oldest 64",
        "queued %s, listed %s, the first listed %s" % (len(queued), len(listed), listed[0][0][:8] if listed else None))
    ids = [entry.get("id") for entry in state().get("hide_queue") or []]
    hand(hide_done=ids)
    listed = until(lambda: queue() if queue() and queue()[0][0] == legacy[64] else None) or queue()
    queued = until(lambda: kept("hideQueue") if len(kept("hideQueue") or []) == 236 else None) or kept("hideQueue") or []
    say(len(queued) == 236 and listed == [(one, "all", True) for one in legacy[64:128]],
        "F3: once the server has those 64, the next 64 follow; the rest stay queued",
        "queued %s, the first listed %s" % (len(queued), listed[0][0][:8] if listed else None))
elif phase == "png":
    # F4: the lists name a photo whose file is a PNG, and one not in the album yet
    album = R + "/album"
    g1, g2, g3 = "F4F4F4F4-0001-4000-8000-000000000001", "F4F4F4F4-0002-4000-8000-000000000002", "F4F4F4F4-0003-4000-8000-000000000003"
    ok = shows(11, 20)
    hand(hidden={"rev": 1, "all": [g1, g2], "device": []})
    ok = shows(10) and ok
    ok = until(lambda: sorted(kept("hidden") or []) == [g1 + ".png", g2 + ".jpg"]) and ok
    say(ok, "F4: a photo id in the lists whose file is a PNG is left out", "show %s of 11, hidden %s" % (of(), kept("hidden")))
    png(album + "/" + g2 + ".png", (200, 120, 60))
    png(album + "/" + g3 + ".png", (60, 200, 120))
    # The album read anew shows in the settings (the PNG's file name); the
    # state follows within a second. Until then the show still counts 11.
    seen = until(lambda: sorted(kept("hidden") or []) == [g1 + ".png", g2 + ".png"], 20)
    # The count follows once the show is arranged anew and the state written:
    # on the tablet that took more than 2.5 s now and then.
    counted = until(lambda: of() == 11, 10)
    say(seen and counted, "F4: one that comes later as a PNG is left out too, and kept by its file name",
        "show %s of 11 (13 files), hidden %s" % (of(), kept("hidden")))
elif phase == "nolists":
    # G1: no lists from a server ever, one photo left out before on this
    # device; a photo left out, its place chosen, and taken back at once
    # (no client could see it): nothing of it stays, after the run as well
    c = learned["c"]
    left = kept("hidden")
    say(left == [c] and kept("hideQueue") == [] and kept("hiddenServer") in (None, ""),
        "G1: without lists from a server, a leaving-out taken back before it was seen leaves nothing: only the earlier one stays out",
        "hidden %s, queue %s" % (left, kept("hideQueue")))
elif phase == "nolists-ack":
    # G2: still no lists; a photo left out on this device, and the server
    # takes the request (hide_done, no lists): it stays out, kept as such
    c = learned["c"]
    fresh = until(lambda: [entry for entry in state().get("hide_queue") or [] if entry.get("on") is True], 40) or [{}]
    photo = fresh[0].get("photo")
    hand(hide_done=[fresh[0].get("id")])
    # The count follows once the show is arranged anew and the state written
    # (on the tablet not always at once).
    counted = until(lambda: of() == total - 2, 10)
    settled = until(lambda: kept("hideQueue") == [] and sorted(kept("hidden") or []) == sorted([c, photo + ".jpg"]))
    # The kept baseline is a setting of its own, written as the others are:
    # waited for as well (on the tablet it came a moment later).
    until(lambda: photo in ((kept("hiddenBase") or {}).get("device") or []))
    base = kept("hiddenBase") or {}
    say(counted and settled and photo in (base.get("device") or []) and stem(c) in (base.get("device") or []),
        "G2: without lists, a request the server has taken keeps its photo out, and what is left out here keeps it",
        "show %s of %s, hidden %s, kept here %s" % (of(), total, kept("hidden"), base))
json.dump(learned, open(learned_path, "w"))
PY
}
run() {  # name, steps, "held" (with the hand-over folder, until the test ends it) or "local" (without, ends by itself);
         # then the settings folder, the hand-over folder and the photos, if not the usual ones
    local config=${4:-$R/config} remote=${5:-$R/remote} photos=${6:-$P}
    if [ "$3" = local ]; then
        CONFIG=$config app_run "$1" $R/run-$1.log 60 app=$app out=$R/out size=1024x768 shots=0 steps="$2" \
            photos=$photos backlight=$R/backlight names=A,B state=$R/state
    else
        CONFIG=$config app_hold "$1" $R/run-$1.log 120 app=$app out=$R/out size=1024x768 shots=0 steps="$2" \
            photos=$photos backlight=$R/backlight names=A,B remote=$remote state=$R/state
    fi
}
held_run() {  # name, steps, [settings folder, hand-over folder, photos]: the client's part played while the app runs
    run "$1" "$2" held "${@:3}"
    client "$1" "${3:-$R/config}" "${4:-$R/remote}"
    app_stop "the client's part is played"
    app_wait
}
held_run first "photo,call:hideCurrent,call:chooseHideScope:all"
held_run second "photo,call:hideCurrent,photo,photo,photo,photo,photo"
held_run third "photo,call:hideCurrent,call:chooseHideScope:all,call:undoHide"
run fourth "photo,call:hideCurrent,call:chooseHideScope:device,call:undoHide" local
client fourth
# F2: the inbox step hands the lists in between the choice and the undo, at once
held_run undo "photo,call:hideCurrent,call:chooseHideScope:device,inbox:$R/undo-inbox.json,call:undoHide"
# F3: settings of its own: 300 photos left out by an earlier version (none of them in the album)
mkdir -p "$R/config-many/picture-frame" "$R/remote-many"
python3 - "$R/config-many/picture-frame/frame.conf" "$R/learned.json" <<'MANY'
import json, sys
legacy = ["%08X-0000-4000-8000-%012X" % (n, n) for n in range(1, 301)]
names = json.dumps([one + ".jpg" for one in legacy], separators=(",", ":")).replace('"', '\\"')
open(sys.argv[1], "w").write('[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\nhidden="%s"\n' % names)
learned = json.load(open(sys.argv[2]))
learned["legacy"] = legacy
json.dump(learned, open(sys.argv[2], "w"))
MANY
held_run many "photo,photo" "$R/config-many" "$R/remote-many"
# F4: an album of its own: ten of the photos, and a PNG of the id the lists will name
mkdir -p "$R/config-png/picture-frame" "$R/remote-png" "$R/album"
ls "$P" | grep -E '\.jpg$' | head -10 | while read -r name; do ln -s "$P/$name" "$R/album/$name"; done
python3 - "$R/album/F4F4F4F4-0001-4000-8000-000000000001.png" <<'PNG'
import struct, sys, zlib
rows = b"".join(b"\x00" + bytes((120, 60, 200)) * 64 for _ in range(48))
chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 48, 8, 2, 0, 0, 0))
                              + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
PNG
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\nhiddenScope="[]"\n' > "$R/config-png/picture-frame/frame.conf"
held_run png "photo,photo" "$R/config-png" "$R/remote-png" "$R/album"
# G1, G2: settings of their own, with no lists from a server: one photo left
# out before, on this device
mkdir -p "$R/config-nolists/picture-frame" "$R/remote-nolists"
python3 - "$R/config-nolists/picture-frame/frame.conf" "$R/learned.json" "$P" <<'NOLISTS'
import json, os, sys
c = sorted(name for name in os.listdir(sys.argv[3]) if name.endswith(".jpg"))[4]
open(sys.argv[1], "w").write('[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\n'
                             'hidden=[\\"%s\\"]\nhiddenScope=[]\n' % c)
learned = json.load(open(sys.argv[2]))
learned["c"] = c
json.dump(learned, open(sys.argv[2], "w"))
NOLISTS
run nolists "photo,call:hideCurrent,call:chooseHideScope:device,call:undoHide" local "$R/config-nolists"
client nolists "$R/config-nolists" "$R/remote-nolists"
held_run nolists-ack "photo,call:hideCurrent,call:chooseHideScope:device" "$R/config-nolists" "$R/remote-nolists"
echo "test folder: $R"
