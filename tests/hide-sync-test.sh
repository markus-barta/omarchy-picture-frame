#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Leaving out with the server: a photo left out here goes into the queue of
# requests in state.json (hide_queue) with its place; the photos left out
# before there was a choice go in once, as "all devices"; the inbox's
# hide_done takes requests out of the queue, and its hidden lists, at a new
# revision, set what is left out here, a request not yet taken going over
# them. Taking a leaving-out back adds a request to show it again once the
# client may have seen the first, and else drops the first. The test plays
# the client through the hand-over files. Own settings, state, stand-in
# backlight; the photos are only read.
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
client() {
    python3 - "$1" "$R" "$P" "$a" "$b" "$(photo_count)" <<'PY'
import json, os, re, sys, time
phase, R, P, a, b, total = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5], int(sys.argv[6])
conf, state_path, inbox_path, learned_path = R + "/config/picture-frame/frame.conf", R + "/remote/state.json", R + "/remote/inbox.json", R + "/learned.json"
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
    end = time.time() + limit
    while True:
        value = test()
        if value or time.time() > end:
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

def shows(count):
    """The show has this many photos (the state tells none while the photo on screen has just left it)."""
    return until(lambda: (state().get("position") or {}).get("of") == count)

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
elif phase == "third":
    # U1: taken back after the client may have seen it: a request to show it again follows
    got = until(lambda: queue() if len(queue()) == 3 else None, 30) or queue()
    z = got[1][0] if len(got) == 3 else None
    # The settings file is written a moment after the state file, at the
    # settings' own pace (on the tablet after it): waited for, as in Q4 and Q5.
    back = z is not None and until(lambda: z + ".jpg" not in (kept("hidden") or []))
    say(len(got) == 3 and got[1:] == [(z, "all", True), (z, "all", False)] and back,
        "U1: a leaving-out taken back once the client may have seen it: the server is asked to show it again",
        "queue %s, shown again in the settings %s" % (got, back))
    learned["kept"] = until(lambda: kept("hideQueue") if len(kept("hideQueue") or []) == 3 else None)
    learned["hidden"] = kept("hidden")
elif phase == "fourth":
    # U2: without a client nothing was seen: the request is dropped, none added
    after = kept("hideQueue")
    say(after == learned["kept"] and len(after or []) == 3 and kept("hidden") == learned["hidden"],
        "U2: a leaving-out taken back before any client could see it: its request is dropped, none is added",
        "queue %s, before %s; hidden %s, before %s" % (len(after or []), len(learned["kept"] or []), kept("hidden"), learned["hidden"]))
json.dump(learned, open(learned_path, "w"))
PY
}
run() {  # name, steps, "held" (with the hand-over folder, until the test ends it) or "local" (without, ends by itself)
    if [ "$3" = local ]; then
        app_run "$1" $R/run-$1.log 60 app=$app out=$R/out size=1024x768 shots=0 steps="$2" \
            photos=$P backlight=$R/backlight names=A,B state=$R/state
    else
        app_hold "$1" $R/run-$1.log 120 app=$app out=$R/out size=1024x768 shots=0 steps="$2" \
            photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
    fi
}
run first "photo,call:hideCurrent,call:chooseHideScope:all" held
client first
app_stop "the client's part is played"
app_wait
run second "photo,call:hideCurrent,photo,photo,photo,photo,photo" held
client second
app_stop "the client's part is played"
app_wait
run third "photo,call:hideCurrent,call:chooseHideScope:all,call:undoHide" held
client third
app_stop "the client's part is played"
app_wait
run fourth "photo,call:hideCurrent,call:chooseHideScope:device,call:undoHide" local
client fourth
echo "test folder: $R"
