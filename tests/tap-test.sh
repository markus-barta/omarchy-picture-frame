#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# A touch on the photo: a quick tap on this screen often slides a few
# millimetres before the finger lifts (measured on the frame: 1 to 40 px),
# and such a tap must still count. The test touches as a finger would (real
# presses, moves and releases through QtTest, harness touch:), with the
# slides measured on the frame, and reads what is open and which photo is
# on screen (look:stageTouch).
# Own settings, state, stand-in backlight; the photos are only read.
# usage: tap-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: tap-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/tap-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\n' \
    > $R/config/picture-frame/frame.conf
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
looks() { local n; n=$(grep -c 'harness: look ' "$R/run.log" 2>/dev/null); echo "${n:-0}"; }
# check <name> <python expression>: waits up to 20 s for it to hold. In it:
#   lk   label -> what look:stageTouch@label showed since the mark:
#        {"osd": what is open ("" or "bar"), "at": where the photo on
#        screen is in the play order (1 to "of")}
#   fwd(l), back(l)  where the photo after or before l's is
check() {
    python3 - "$R/run.log" "$mark" "$1" "$2" <<'PY'
import json, sys, time
log, mark, name, expr = sys.argv[1:5]
mark = int(mark)
def fwd(l):
    assert l["of"] >= 2, "fewer than two photos: forward and back cannot be told from staying"
    return l["at"] % l["of"] + 1
def back(l):
    assert l["of"] >= 2, "fewer than two photos: forward and back cannot be told from staying"
    return (l["at"] - 2) % l["of"] + 1
end = time.monotonic() + 20
ok, lk, why = False, {}, ""
while True:
    try:
        text = open(log, errors="replace").read()
        lk = {}
        seen = [line for line in text.splitlines() if "harness: look " in line]
        for line in seen[mark:]:
            item, shown = line.split("harness: look ", 1)[1].split(" ", 1)
            lk[item.split("@", 1)[-1]] = None if shown == "none" else json.loads(shown)
        ok = bool(eval(expr))
        why = ""
    except Exception as error:
        ok, why = False, " | %s: %s" % (type(error).__name__, error)
    if ok or time.monotonic() > end:
        break
    time.sleep(0.25)
print("%s %s  | looks %s%s" % ("ok  " if ok else "FAIL", name, json.dumps(lk), why))
PY
}

app_hold tap $R/run.log 150 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P backlight=$R/backlight remote=$R/remote state=$R/state

# Each touch is followed by 1.5 s for a new photo to come in, then a look.
touch() { step "touch:stageTouch:${1/,/:}:${2/,/:}" wait:1.5 "look:stageTouch@$3"; }

mark=$(looks); step wait:2 look:stageTouch@start
touch 0.5,0.5 14.5,0 t1
check "P1: a tap in the middle that slid 14.5 px sideways (measured on the frame) opens the bar; the photo stays" \
      'lk["start"]["of"] >= 2 and lk["t1"]["osd"] == "bar" and lk["t1"]["at"] == lk["start"]["at"] > 0'
mark=$(looks); step look:stageTouch@before; touch 0.5,0.4 -5.5,-27.5 t2
check "P2: a tap in the middle that slid 28 px up (measured on the frame) closes the bar; the photo stays" \
      'lk["before"]["osd"] == "bar" and lk["t2"]["osd"] == "" and lk["t2"]["at"] == lk["before"]["at"]'
mark=$(looks); step look:stageTouch@before; touch 0.5,0.4 0,1 t3
check "P3: a still tap in the middle opens the bar" \
      'lk["before"]["osd"] == "" and lk["t3"]["osd"] == "bar" and lk["t3"]["at"] == lk["before"]["at"]'
mark=$(looks); step look:stageTouch@before; touch 0.5,0.4 -40,2 t4
check "P4: a tap in the middle that slid 40 px sideways (measured on the frame), short of a swipe, closes the bar; the photo stays" \
      'lk["before"]["osd"] == "bar" and lk["t4"]["osd"] == "" and lk["t4"]["at"] == lk["before"]["at"]'
mark=$(looks); step touch:stageTouch:0.5:0.4:0:0 wait:1.5 look:stageTouch@before; touch 0.5,0.3 0,80 t5
check "P5: a drag of 80 px down: nothing, the bar stays open on the same photo" \
      'lk["before"]["osd"] == "bar" and lk["t5"]["osd"] == "bar" and lk["t5"]["at"] == lk["before"]["at"]'
mark=$(looks); step look:stageTouch@before; touch 0.6,0.4 -60,5 t6
check "P6: a swipe of 60 px to the left: the next photo" \
      'lk["t6"]["at"] == fwd(lk["before"])'
mark=$(looks); step look:stageTouch@before; touch 0.85,0.15 -20,10 t7
check "P7: a tap on the right quarter that slid 22 px: the next photo" \
      'lk["t7"]["at"] == fwd(lk["before"])'
mark=$(looks); step look:stageTouch@before; touch 0.24,0.15 35,0 t8
check "P8: a tap that went down on the left quarter and slid 35 px into the middle counts where it went down: the photo before" \
      'lk["t8"]["at"] == back(lk["before"])'
mark=$(looks); step look:stageTouch@before; touch 0.85,0.15 0,0 t9
step touch:stageTouch:0.24:0.15:0:0 wait:1.5 look:stageTouch@back
check "P9: a still tap on the right quarter and one on the left: forward one photo and back to the same one" \
      'lk["t9"]["at"] == fwd(lk["before"]) and lk["back"]["at"] == lk["before"]["at"]'
# The harness itself: a touch step with a blank or an endless number is
# refused, not read as 0 (which would tap the middle and open the bar).
huge=$(printf '9%.0s' $(seq 400))
mark=$(looks); step look:stageTouch@before touch:stageTouch:0.5::0:0 touch:stageTouch:0.5:0.5:Infinity:0 \
                    "touch:stageTouch:0.5:0.5:$huge:0" wait:1.5 look:stageTouch@after
check "P10: touch steps with a blank field, Infinity or a 400-digit number are not understood and touch nothing" \
      'text.count("not understood") == 3 and lk["after"] == lk["before"]'
app_stop "the checks are done"
app_wait
