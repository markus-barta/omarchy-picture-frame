#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The launcher (picture-frame run) keeps Omarchy's shell awake while the
# frame runs and lets it idle again when the frame ends: it sets the
# stay-awake mark; while it waits for the app it tells the shell to stay
# awake whenever the shell allows idle with the mark set; on the way out it
# allows idle through the shell (by hand when the shell does not answer),
# only if it set the mark, and never before a "stay awake" still on its way.
# Stand-ins for qml6, qs, sleep and omarchy-toggle-idle come first on the
# PATH: the stand-in shell sets and takes away the mark as the real one does
# and can answer "stay awake" slowly; the stand-in sleep (the launcher's
# pause) writes down its process and runs the real sleep under a name of this
# test. timeout is the system's own (GNU), as on the tablet. HOME and the XDG
# folders are the test's own, so the real shell cannot be reached. Whatever
# the launcher leaves behind is ended by the test itself at the end. Linux only.
# usage: launcher-awake-test.sh <app folder>
app=$(cd "${1:?usage: launcher-awake-test.sh <app folder>}" && pwd) || exit 1
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/launcher-awake.XXXXXX") || exit 1
mkdir -p "$T/bin"
: > "$T/groups"
: > "$T/sleeps"
: > "$T/launchers"
real_sleep=$(PATH=/usr/bin:/bin command -v sleep) || { echo "FAIL no sleep"; exit 1; }
cat > "$T/bin/qml6" <<STUB
#!/bin/sh
[ -n "\$T_QUICK" ] && exit 0
# an app that ends by itself after T_LIFE seconds, with exit status 3
[ -n "\$T_LIFE" ] && { $real_sleep "\$T_LIFE"; exit 3; }
exec $real_sleep 600
STUB
cat > "$T/bin/sleep" <<STUB
#!/bin/bash
echo \$\$ >> "$T/sleeps"
exec -a "launcher-awake-sleep $T" $real_sleep "\$@"
STUB
cat > "$T/bin/qs" <<'STUB'
#!/bin/sh
PATH=/usr/bin:/bin
echo "qs $*" >> "$T_CALLS"
ps -o pgid= -p $$ | tr -d ' ' >> "$T_GROUPS"
[ -e "$T_NOSHELL" ] && exit 1
mark="$HOME/.local/state/omarchy/indicators/stay-awake"
case "$*" in
*"ipc call idle status") [ -n "$T_SLOWSTATUS" ] && sleep "$T_SLOWSTATUS"; cat "$T_STATUS" ;;
*"ipc call idle disable")
    [ -n "$T_SLOW" ] && sleep "$T_SLOW"
    mkdir -p "${mark%/*}" && : > "$mark"
    echo "disable written" >> "$T_CALLS"
    echo disabled
    ;;
*"ipc call idle enable") rm -f "$mark"; echo "enable written" >> "$T_CALLS"; echo enabled ;;
esac
STUB
cat > "$T/bin/omarchy-toggle-idle" <<'STUB'
#!/bin/sh
PATH=/usr/bin:/bin
echo "toggle $*" >> "$T_CALLS"
mark="$HOME/.local/state/omarchy/indicators/stay-awake"
case "$1" in
stay-awake) mkdir -p "${mark%/*}" && : > "$mark" ;;
allow-idle) rm -f "$mark" ;;
esac
STUB
chmod +x "$T/bin/"*

# The test's own clean-up, whatever the launcher left: the launcher, every
# process group the stand-in shell was asked from (but the test's own) that
# still holds a process of this test or of the app, and every pause the
# stand-in sleep wrote down that still runs under this test's name. Chosen
# once, then sent TERM, then KILL.
own=$(ps -o pgid= -p $$ | tr -d ' ')
ours_group() { ps -eo pgid=,args= | awk -v group="$1" '$1 == group' | grep -q -F -e "$T/" -e "$app"; }
ours_sleep() { ps -o args= -p "$1" 2>/dev/null | grep -q -F "launcher-awake-sleep $T"; }
ours_launcher() { ps -o args= -p "$1" 2>/dev/null | grep -q -F "$app/picture-frame run"; }
sleeps_left() { local one; for one in $(sort -u "$T/sleeps"); do ours_sleep "$one" && return 0; done; return 1; }
teardown() {
    local one groups=() pauses=() launchers=()
    for one in $(sort -u "$T/launchers"); do ours_launcher "$one" && launchers+=("$one"); done
    for one in "${launchers[@]}"; do kill -TERM "$one" 2>/dev/null; done
    for one in $(sort -u "$T/groups"); do [ "$one" != "$own" ] && ours_group "$one" && groups+=("$one"); done
    for one in $(sort -u "$T/sleeps"); do ours_sleep "$one" && pauses+=("$one"); done
    for one in "${groups[@]}"; do kill -TERM -- "-$one" 2>/dev/null; done
    for one in "${pauses[@]}"; do kill -TERM "$one" 2>/dev/null; done
    "$real_sleep" 0.5
    for one in "${groups[@]}"; do kill -KILL -- "-$one" 2>/dev/null; done
    for one in "${pauses[@]}"; do ours_sleep "$one" && kill -KILL "$one" 2>/dev/null; done
    for one in "${launchers[@]}"; do ours_launcher "$one" && kill -KILL "$one" 2>/dev/null; done
}
trap teardown EXIT
trap 'exit 1' INT TERM

# start <case> [mark: yes|no] [shell: yes|no] [slow "stay awake": seconds] [quick: the app ends at once]
# (the pauses: 1 s, or $first and $every when set)
start() {
    C="$T/$1"
    rm -rf "$C"; mkdir -p "$C/home" "$C/config" "$C/state" "$C/cache" "$C/run"
    chmod 700 "$C/run"
    : > "$C/calls"
    printf '{"enabled":true,"stayAwake":false,"stayAwakeStateLoaded":true}' > "$C/status"
    if [ "${2:-no}" = yes ]; then
        mkdir -p "$C/home/.local/state/omarchy/indicators" && : > "$C/home/.local/state/omarchy/indicators/stay-awake"
    fi
    [ "${3:-yes}" = no ] && : > "$C/noshell"
    HOME="$C/home" XDG_CONFIG_HOME="$C/config" XDG_STATE_HOME="$C/state" XDG_CACHE_HOME="$C/cache" \
        XDG_RUNTIME_DIR="$C/run" PATH="$T/bin:/usr/bin:/bin" FRAME_AWAKE_FIRST="${first:-1}" FRAME_AWAKE_EVERY="${every:-1}" \
        T_CALLS="$C/calls" T_GROUPS="$T/groups" T_STATUS="$C/status" T_NOSHELL="$C/noshell" T_SLOW="${4:-}" T_QUICK="${5:-}" T_LIFE="${life:-}" T_SLOWSTATUS="${slowstatus:-}" \
        "$app/picture-frame" run > "$C/out" 2>&1 &
    pid=$!
    echo "$pid" >> "$T/launchers"
}
# stop: TERM to the launcher, as systemd sends it; waits for it to end
stop() {
    kill -TERM "$pid" 2>/dev/null
    until_or 20 'gone $pid' || { echo "     (the launcher did not end within 20 s of TERM; killed)"; kill -KILL "$pid" 2>/dev/null; }
    wait "$pid"
    code=$?
    pid=
}
count() { grep -c -F "$1" "$C/calls"; }
# until_or <seconds> <condition>: waits for it to hold, at most that long
until_or() { local end=$((SECONDS + $1)); until eval "$2"; do [ $SECONDS -ge $end ] && return 1; "$real_sleep" 0.2; done; }
check() {
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1  | exit ${code:-?}, calls: $(tr '\n' ';' < "$C/calls") out: $(tr '\n' ';' < "$C/out" | cut -c1-300)"; fi
}
marked() { [ -f "$C/home/.local/state/omarchy/indicators/stay-awake" ]; }
# gone <pid>: ended (an ended child stays a zombie until it is waited for)
gone() { local state; state=$(ps -o stat= -p "$1" 2>/dev/null); [ -z "$state" ] || [ "${state:0:1}" = Z ]; }
last_idle() { grep -F "ipc call idle" "$C/calls" | tail -1 | sed 's/.* idle //'; }
# no "stay awake" written after the last "allow idle" was
in_order() { awk '/disable written/ { d = NR } /enable written/ { e = NR } END { exit !(d > 0 && e > d) }' "$C/calls"; }

start l1
until_or 8 '[ $(count "idle disable") -ge 3 ]'
check "L1: the launcher sets the mark and keeps telling the shell to stay awake, round after round" \
      'marked && [ $(count "toggle stay-awake") = 1 ] && [ $(count "idle disable") -ge 3 ]'
stop
calls_at_end=$(wc -l < "$C/calls")
"$real_sleep" 2.5
check "L2: on TERM idle is allowed through the shell; the mark is gone and stays gone, nothing asks after" \
      '[ $code = 0 ] && [ "$(last_idle)" = enable ] && ! marked && [ $(wc -l < "$C/calls") = $calls_at_end ] && [ $(count "toggle allow-idle") = 0 ]'

start l3 no no
until_or 6 '[ $(count "idle status") -ge 1 ]'
stop
check "L3: the shell not answering: nothing is told to it, and on TERM the mark is taken away by hand" \
      '[ $code = 0 ] && [ $(count "idle disable") = 0 ] && [ $(count "toggle allow-idle") = 1 ] && ! marked'

start l4 yes
until_or 6 '[ $(count "idle disable") -ge 1 ]'
stop
check "L4: the mark there before the frame: it is kept up while the frame runs and left as it was when it ends" \
      '[ $code = 0 ] && [ $(count "toggle stay-awake") = 0 ] && [ $(count "idle disable") -ge 1 ] && [ $(count "idle enable") = 0 ] && [ $(count "toggle allow-idle") = 0 ] && marked'

start l5
until_or 6 '[ $(count "idle status") -ge 1 ]'
"$real_sleep" 0.5
rm -f "$C/home/.local/state/omarchy/indicators/stay-awake"
asked=$(count "ipc call idle")
"$real_sleep" 2.5
asked_after=$(count "ipc call idle")
stop
check "L5: idle allowed meanwhile (the mark taken away): the shell is left alone from then on" \
      '[ $code = 0 ] && ! marked && [ "$asked_after" = "$asked" ]'

# The shell answers "stay awake" in 4 s; TERM comes while that call is under way.
start l6 no yes 4
until_or 6 '[ $(count "idle disable") -ge 1 ]' && under_way=yes || under_way=no
stop
"$real_sleep" 5
check "L6: TERM while a \"stay awake\" is on its way: idle is allowed only after it, so the mark does not come back" \
      '[ $under_way = yes ] && [ $code = 0 ] && [ "$(last_idle)" = enable ] && in_order && ! marked'

# The app ends at once, during the first pause (30 s here): the launcher
# ends the pause, allows idle and ends by itself.
first=30 start l7 no yes "" quick
until_or 6 'gone $pid' && ended=yes || ended=no
[ $ended = yes ] && { wait "$pid"; code=$?; pid=; }
check "L7: the app ends at once: the launcher ends its pause, allows idle and ends by itself within 6 s with the app's exit status" \
      '[ $ended = yes ] && [ $code = 0 ] && ! sleeps_left && ! marked && [ "$(last_idle)" = enable ]'

# TERM during a long pause (30 s): the pause is ended with the launcher.
first=30 every=30 start l8
until_or 6 '[ -s "$T/sleeps" ] && sleeps_left'
stop
check "L8: TERM during a pause: the launcher ends the pause too, nothing of it is left" \
      '[ $code = 0 ] && ! sleeps_left && ! marked'

# The app ends by itself (exit status 3) while a slow check (2 s) is under
# way, the next pause would be 30 s: the launcher must see it at once after
# the check, not after the pause, and end with the app's status.
first=1 every=30 life=2 slowstatus=2 start l9
until_or 8 'gone $pid' && ended=yes || ended=no
[ $ended = yes ] && { wait "$pid"; code=$?; pid=; }
check "L9: the app ends during a check: the launcher ends right after it with the app's exit status (3), idle allowed, no pause left" \
      '[ $ended = yes ] && [ $code = 3 ] && ! sleeps_left && ! marked && [ "$(last_idle)" = enable ]'
