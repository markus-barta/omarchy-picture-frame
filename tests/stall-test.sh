#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Files that wait on hardware never stall the slideshow. On the tablet the
# battery's uevent takes 0.2 to 0.3 s to read and a light sensor that has gone
# to sleep 0.5 s; read on the app's own thread, each froze taps and fades that
# long. Here both are named pipes that nobody writes until the test lets
# them answer: a read of either waits for as long as the test wants. The app
# must still take taps meanwhile (harness touch:, look:stageTouch), before
# the sensor is found and after: while a sweep of the found sensor, a
# battery read and the history's live reads all wait. Once the pipes answer,
# the battery, the light and the live reads come through.
# Own settings, state, stand-in backlight, battery and sensor; the photos are only read.
# usage: stall-test.sh <app folder>     (folders: see frame-env.sh)
app=$(cd "${1:?usage: stall-test.sh <app folder>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/stall-$$
mkdir -p "$R/remote" "$R/state" "$R/config/picture-frame" "$R/backlight" "$R/battery" "$R/light/iio:device0" "$R/out"
echo 1465 > "$R/backlight/brightness"; echo 2047 > "$R/backlight/max_brightness"
printf '[General]\nauto=false\nrotation=0\nshuffle=false\ndate=day\nseconds=120\nfill=false\nbrightnessScale=2\n' \
    > $R/config/picture-frame/frame.conf
mkfifo "$R/battery/uevent" "$R/light/iio:device0/in_illuminance_input"
printf 'OF_FULLNAME=/soc/i2c@0/light@29\n' > "$R/light/iio:device0/uevent"
echo 4321 > "$R/light/iio:device0/in_illuminance_both_raw"; echo 123 > "$R/light/iio:device0/in_illuminance_ir_raw"
: > "$R/more"
step() { printf '%s\n' "$@" >> "$R/more"; }
looks() { local n; n=$(grep -c 'harness: look ' "$R/run.log" 2>/dev/null); echo "${n:-0}"; }
# answer: from now on both files answer at once. A read already waiting on
# a pipe gets its text from the pipe (written before the pipe is swapped for
# a plain file with that text, so it is there when the read wakes); every
# read after that finds the plain file. hush: both are silent pipes again.
answer() {  # [<file> <text>]...   (default: the battery and the light)
    [ $# -gt 0 ] || set -- "$R/battery/uevent" 'POWER_SUPPLY_STATUS=Discharging
POWER_SUPPLY_CAPACITY=64
' "$R/light/iio:device0/in_illuminance_input" '182
'
    python3 - "$@" <<'PY2'
import os, stat, sys, time
held = []
for path, text in zip(sys.argv[1::2], sys.argv[2::2]):
    if stat.S_ISFIFO(os.stat(path).st_mode):
        fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)   # wakes a waiting read
        os.write(fd, text.encode())
        held.append(fd)
    with open(path + ".new", "w") as handle:
        handle.write(text)
    os.replace(path + ".new", path)
time.sleep(0.5)
for fd in held:
    os.close(fd)        # the waiting read ends here, with its text
PY2
}
hush() {  # [<file>]...   (default: the battery and the light)
    [ $# -gt 0 ] || set -- "$R/battery/uevent" "$R/light/iio:device0/in_illuminance_input"
    for path in "$@"; do
        mkfifo "$path.new" && mv "$path.new" "$path"
    done
}
# answer_one <pipe> <text>: the one read waiting on that pipe gets the text;
# the pipe stays as it is, so every read after it waits again.
answer_one() {
    python3 - "$1" "$2" <<'PY3'
import errno, os, sys, time
path, text = sys.argv[1], sys.argv[2]
end = time.monotonic() + 10
while True:
    try:
        fd = os.open(path, os.O_WRONLY | os.O_NONBLOCK)   # only with a read waiting on it
        break
    except OSError as error:
        if error.errno != errno.ENXIO or time.monotonic() > end:
            sys.exit("answer_one: no read waiting on %s" % path)
        time.sleep(0.05)
os.write(fd, text.encode())
os.close(fd)
PY3
}
# check <name> <python expression>: waits up to 20 s for it to hold. In it:
#   lk   label -> what look:<item>@label showed since the mark
check() {
    python3 - "$R/run.log" "$mark" "$1" "$2" <<'PY'
import json, sys, time
log, mark, name, expr = sys.argv[1:5]
mark = int(mark)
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

app_hold stall $R/run.log 90 app=$app out=$R/out size=1024x768 shots=0 steps=photo more=$R/more \
    photos=$P battery=$R/battery backlight=$R/backlight light=$R/light remote=$R/remote state=$R/state

# The app reads the battery as it starts and looks for the sensor every
# minute and whenever the bar opens: from here on, reads of both pipes wait.
mark=$(looks); step wait:2 look:stageTouch@start touch:stageTouch:0.5:0.5:0:0 wait:0.5 look:stageTouch@t1 \
                    touch:stageTouch:0.5:0.5:0:0 wait:0.5 look:stageTouch@t2
check "W1: with the battery and the light sensor not answering, a tap opens the bar and the next closes it" \
      'lk["start"]["osd"] == "" and lk["t1"]["osd"] == "bar" and lk["t2"]["osd"] == ""'
mark=$(looks); step touch:stageTouch:0.85:0.5:0:0 wait:1.5 look:stageTouch@t3
check "W2: still not answering: a tap on the right quarter brings the next photo" \
      'lk["t3"]["at"] == 2'
# Now they answer; the bar opens again and shows what they said.
answer
mark=$(looks); step wait:1 touch:stageTouch:0.5:0.5:0:0 wait:3 look:barNote@note
check "W3: once they answer, the bar shows the battery (64 %) and the light (182 lx)" \
      '"Licht 182 lx" in lk["note"]["text"] and lk["note"]["meters"] == ["battery 0.64", "light 0.57"]'
# Silent again, with the sensor known: the bar's opening sweeps it and reads
# the battery, the history reads it live every half second; all of that waits.
mark=$(looks); step touch:stageTouch:0.5:0.5:0:0 wait:2 look:stageTouch@quiet
check "W4a: the bar closed again (the step before the pipes go silent)" 'lk["quiet"]["osd"] == ""'
hush
mark=$(looks); step touch:stageTouch:0.5:0.5:0:0 wait:1 look:stageTouch@b1 touch:stageTouch:0.5:0.5:0:0 wait:0.5 look:stageTouch@b2
check "W4: the sensor found and the pipes silent again: with a sweep and a battery read waiting, a tap opens the bar and the next closes it" \
      'lk["b1"]["osd"] == "bar" and lk["b2"]["osd"] == ""'
mark=$(looks); step call:open:history wait:2 look:historySheet@h1 touch:stageTouch:0.05:0.05:0:0 wait:0.5 look:stageTouch@h2
check "W5: the history open 2 s with its live reads waiting: it shows no live value yet, and a tap beside it closes it" \
      'lk["h1"]["shown"] and lk["h1"]["sensors"] == ["0x29 -"] and lk["h2"]["osd"] == ""'
# The pipes answer and everything that waited comes through. Then only the
# history's own live read is made to wait: the counts (both_raw, which only
# the history reads; the sweeps read the light) become a silent pipe, and the
# history opens. Exactly that one read gets its answer, every read after it
# waits for good: the history can show the counts only by taking the answer
# of the read that waited, never from a fresh one.
answer
mark=$(looks); step wait:2 look:stageTouch@drained
check "W6-: everything that waited has come through (the step before the counts go silent)" 'lk["drained"]["osd"] == ""'
hush "$R/light/iio:device0/in_illuminance_both_raw"
mark=$(looks); step call:open:history wait:2 look:historySheet@h3
check "W6a: the history open, its live read waiting on the counts: no live value yet" \
      'lk["h3"]["shown"] and lk["h3"]["sensors"] == ["0x29 -"]'
answer_one "$R/light/iio:device0/in_illuminance_both_raw" '4321
'
mark=$(looks); step wait:2 look:historySheet@h4
check "W6: the read that waited is answered: the history, still open, shows the sensor live (4321 counts)" \
      'lk["h4"]["shown"] and lk["h4"]["sensors"] == ["0x29 4321"]'
# Reads after it still wait on the counts; they are let through, so the app can end.
answer "$R/light/iio:device0/in_illuminance_both_raw" '4321
'
app_stop "the checks are done"
app_wait
