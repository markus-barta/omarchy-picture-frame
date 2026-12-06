#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# What a small hand should not do with a tap takes a hold of 2 s: ending the
# frame (the bar's button, and the row "Bilderrahmen beenden" in the
# settings) and showing a left-out photo again. A ring fills while it is held;
# let go sooner and only a hint shows; slid off, nothing at all. The test
# presses as a finger would (real presses through QtTest, harness press: /
# slide: / release:), reads what the controls show (look:, see:), the settings
# file and the frame's state; the frame's own quit ends two of its runs.
# Own settings, state, stand-in backlight; the photos are only read.
# usage: hold-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: hold-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/hold-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
# two photos left out before
a=$(ls "$P" | grep -E '\.jpg$' | sed -n 3p); b=$(ls "$P" | grep -E '\.jpg$' | sed -n 4p)
conf() {
    printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\nhidden="[\\"%s\\",\\"%s\\"]"\n' "$a" "$b" > $R/config/picture-frame/frame.conf
}
conf
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
looks() { local n; n=$(grep -c 'harness: look ' "$R/run.log" 2>/dev/null); echo "${n:-0}"; }
# check <name> <python expression>: waits up to 20 s for it to hold. In it:
#   lk        name -> what that item showed at its last look: since the mark
#             (a look at a name that is no item, as look:t2, only marks that
#             the steps before it are done)
#   hidden()  the photos left out, as kept in the settings file
#   s         state.json         quit  whether the frame has ended itself
check() {
    python3 - "$R/remote/state.json" "$R/config/picture-frame/frame.conf" "$R/run.log" "$mark" "$1" "$2" "$a" "$b" <<'PY'
import json, re, sys, time
state, conf_file, log, mark, name, expr, a, b = sys.argv[1:9]
mark = int(mark)
def hidden():
    found = re.search(r"^hidden=(.*)$", open(conf_file).read(), re.M)
    if not found:
        return None
    # Qt quotes the value only where it has a comma: a list of one is bare.
    value = found.group(1)
    if value.startswith('"') and value.endswith('"'):
        value = value[1:-1]
    return json.loads(value.replace('\\"', '"'))
def stem(name):
    return name.rsplit(".", 1)[0]
end = time.monotonic() + 20
ok, lk, why, s, quit = False, {}, "", {}, False
while True:
    try:
        text = open(log, errors="replace").read()
        quit = "frame: quit" in text
        lk = {}
        seen = [line for line in text.splitlines() if "harness: look " in line]
        for line in seen[mark:]:
            item, shown = line.split("harness: look ", 1)[1].split(" ", 1)
            lk[item] = None if shown == "none" else json.loads(shown)
        try:
            s = json.load(open(state))
        except (OSError, ValueError):
            s = {}
        ok = bool(eval(expr))
        why = ""
    except Exception as error:
        ok, why = False, " | %s: %s" % (type(error).__name__, error)
    if ok or time.monotonic() > end:
        break
    time.sleep(0.25)
try:
    left = hidden() or []
except ValueError:
    left = []
print("%s %s  | left out %s | looks %s | quit %s%s" % ("ok  " if ok else "FAIL", name, len(left), json.dumps(lk), quit, why))
PY
}

app_hold hold $R/run.log 150 app=$app out=$R/out size=1024x768 steps=photo more=$R/more \
    photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state

# ---- the bar's button that ends the frame ----
# One batch: the release comes after 1.2 s whatever the checks' pace.
mark=$(looks); step bar press:quitButton wait:0.6 look:quitButton@held see:quitButton@1 wait:0.6 see:quitButton@2 \
                    release:quitButton look:quitButton look:barNote shot:bar-hint
check "Q1: pressed on the bar's end button: a ring shows around it, centred on its icon within 0.5 px, and fills: a tenth to six tenths after 0.6 s, at least 0.15 more 0.6 s later, not full; the frame goes on" \
      'lk["quitButton@held"]["holding"] and lk["quitButton@held"]["ring"] and max(map(abs, lk["quitButton@held"]["ringOff"])) <= 0.5 and 0.1 <= lk["see:quitButton@1"]["progress"] <= 0.6 and lk["see:quitButton@1"]["progress"] + 0.15 <= lk["see:quitButton@2"]["progress"] < 1 and not quit'
check "Q2: let go after about 1.2 s: the line under the bar says \"Zum Beenden halten\"; the frame goes on" \
      'lk["quitButton"]["hinting"] and not lk["quitButton"]["holding"] and lk["barNote"]["text"] == "Zum Beenden halten" and not quit'
mark=$(looks); step wait:2.4 look:quitButton look:barNote
check "Q3: 2.4 s after letting go the frame still runs; the hint is gone and the line is back" \
      'not lk["quitButton"]["hinting"] and lk["barNote"]["text"] != "Zum Beenden halten" and not quit'
mark=$(looks); step bar press:quitButton wait:0.8 slide:quitButton wait:1.8 release:quitButton look:quitButton wait:0.4 look:q4
check "Q4: pressed, slid off after 0.8 s, let go 1.8 s later: nothing, no hint; the frame goes on" \
      '"q4" in lk and not lk["quitButton"]["holding"] and not lk["quitButton"]["hinting"] and not lk["quitButton"]["ring"] and not quit'
# a picture of the ring on the bar, about a third of the way
step bar press:quitButton wait:0.6 shot:bar-ring release:quitButton wait:2.4
# The bar hides by itself 6 s after it opened, but not while its button is
# held. The step "bar" waits 1.6 s and takes a picture before the next step:
# the press comes about 4.8 s after the bar opened, the look and the release
# 1.5 s later, so the hold spans the bar's 6 s and stays half a second short
# of the 2 s that would end the frame.
mark=$(looks); step bar wait:3.2 press:quitButton wait:1.5 see:quitButton@3 release:quitButton wait:0.6 see:quitButton@4
check "Q5: pressed about 4.8 s after the bar opened and held 1.5 s, past the bar's own 6 s: the bar stays up while held (ring over half) and after; the frame goes on" \
      'lk["see:quitButton@3"]["shown"] and lk["see:quitButton@3"]["progress"] >= 0.5 and lk["see:quitButton@4"]["shown"] and not quit'

# ---- showing a left-out photo again ----
mark=$(looks); step hidden press:leftOut0 wait:0.6 look:leftOut0 see:leftOut0
check "T1: pressed on a left-out photo: a ring fills on it, centred within 0.5 px; both stay left out" \
      'lk["leftOut0"]["holding"] and lk["leftOut0"]["ring"] and max(map(abs, lk["leftOut0"]["ringOff"])) <= 0.5 and 0.1 <= lk["see:leftOut0"]["progress"] < 1 and len(hidden()) == 2'
mark=$(looks); step release:leftOut0 look:leftOut0 shot:tile-hint wait:2.2 look:t2
check "T2: let go after about 0.6 s: it says \"Zum Zeigen halten\"; 3 s after the press both are still left out" \
      'lk["leftOut0"]["hinting"] and "t2" in lk and len(hidden()) == 2 and not quit'
mark=$(looks); step press:leftOut0 wait:0.8 slide:leftOut0 wait:1.8 release:leftOut0 wait:0.4 look:t3
check "T3: pressed, slid off after 0.8 s, let go 1.8 s later: both are still left out" \
      '"t3" in lk and len(hidden()) == 2'
mark=$(looks); step press:leftOut0 wait:0.6 shot:tile-ring wait:1.8 look:t4
check "T4: held 2 s: that photo is shown again, the other stays left out; the request to show it again is queued for the server" \
      '"t4" in lk and len(hidden()) == 1 and hidden()[0] in (a, b) and any(not one["on"] and one["photo"] == stem(x) for one in s.get("hide_queue", []) for x in (a, b) if x != hidden()[0])'
mark=$(looks); step release:leftOut0 wait:2.4 look:t5
check "T5: the finger let go over the next photo, which slid under it: that one stays left out" \
      '"t5" in lk and len(hidden()) == 1'

# ---- the row "Bilderrahmen beenden" in the settings ----
mark=$(looks); step settings scroll:end press:quitRow wait:0.6 shot:row-ring look:quitRow see:quitRow
check "S1: pressed on \"Bilderrahmen beenden\": a ring fills around its icon, centred within 0.5 px; the frame goes on" \
      'lk["quitRow"]["holding"] and lk["quitRow"]["ring"] and max(map(abs, lk["quitRow"]["ringOff"])) <= 0.5 and 0.1 <= lk["see:quitRow"]["progress"] < 1 and not quit'
mark=$(looks); step release:quitRow look:quitRow wait:2.4 look:s2
check "S2: let go after about 0.6 s: the row says \"Zum Beenden halten\"; 3 s after the press the frame still runs" \
      'lk["quitRow"]["hinting"] and lk["quitRow"]["note"] == "Zum Beenden halten" and "s2" in lk and not quit'
step press:quitRow wait:3 look:s3
app_wait_quit
grep -q 'frame: quit (settings)' "$R/run.log" && grep -q 'harness: press quitRow sent' "$R/run.log" \
    && ! grep -q 'harness: look s3' "$R/run.log" \
    && echo "ok   S3: held 2 s: the frame ends itself, from the settings" \
    || echo "FAIL S3: held 2 s on \"Bilderrahmen beenden\": the frame did not end itself  | $(grep -o 'frame: quit.*' "$R/run.log" | head -1)"

# ---- the bar's button, held to the end ----
conf
app_start bar $R/run2.log 40 app=$app out=$R/out size=1024x768 steps=bar,press:quitButton,wait:3,look:b1 \
    photos=$P backlight=$R/backlight names=A,B remote=$R/remote state=$R/state
app_wait_quit
grep -q 'frame: quit (bar)' "$R/run2.log" && grep -q 'harness: press quitButton sent' "$R/run2.log" \
    && ! grep -q 'harness: look b1' "$R/run2.log" \
    && echo "ok   Q6: held 2 s on the bar's button: the frame ends itself" \
    || echo "FAIL Q6: held 2 s on the bar's button: the frame did not end itself  | $(grep -o 'frame: quit.*' "$R/run2.log" | head -1)"
echo "pictures: $R/out"
