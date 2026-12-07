#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The launcher (picture-frame run) keeps Omarchy's shell awake while the
# frame runs and lets it idle again when the frame ends: it sets the
# stay-awake mark, a checker tells the shell to stay awake whenever it allows
# idle with the mark set, and on the way out the checker is ended (a call
# under way included) before idle is allowed through the shell (by hand when
# the shell does not answer), only if this launcher set the mark. Stand-ins
# for qml6, qs and omarchy-toggle-idle come first on the PATH; the stand-in
# shell sets and takes away the mark as the real one does, and can answer
# "stay awake" slowly. timeout is the system's own (GNU), as on the tablet.
# HOME and the XDG folders are the test's own, so the real shell cannot be
# reached. Every process group the stand-in shell was asked from is ended by
# the test itself at the end, whatever the launcher left. Linux only.
# usage: launcher-awake-test.sh <app folder>
app=$(cd "${1:?usage: launcher-awake-test.sh <app folder>}" && pwd) || exit 1
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/launcher-awake.XXXXXX") || exit 1
mkdir -p "$T/bin"
: > "$T/groups"
cat > "$T/bin/qml6" <<'STUB'
#!/bin/sh
[ -n "$T_QUICK" ] && exit 0
exec sleep 600
STUB
cat > "$T/bin/qs" <<'STUB'
#!/bin/sh
PATH=/usr/bin:/bin
echo "qs $*" >> "$T_CALLS"
ps -o pgid= -p $$ | tr -d ' ' >> "$T_GROUPS"
[ -e "$T_NOSHELL" ] && exit 1
mark="$HOME/.local/state/omarchy/indicators/stay-awake"
case "$*" in
*"ipc call idle status") cat "$T_STATUS" ;;
*"ipc call idle disable")
    [ -n "$T_SLOW" ] && sleep "$T_SLOW"
    mkdir -p "${mark%/*}" && : > "$mark"
    echo "disable written" >> "$T_CALLS"
    echo disabled
    ;;
*"ipc call idle enable") rm -f "$mark"; echo enabled ;;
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
# In L7 the checker takes a moment before it has its group (the real setsid,
# by its full path, so that the PATH with the stand-ins stays as it is).
real_setsid=$(PATH=/usr/bin:/bin command -v setsid) || { echo "FAIL no setsid"; exit 1; }
cat > "$T/bin/setsid" <<STUB
#!/bin/sh
[ -n "\$T_QUICK" ] && sleep 1
exec $real_setsid "\$@"
STUB
chmod +x "$T/bin/"*

# The test's own clean-up: every group the stand-in shell was asked from,
# except the test's own, that still holds a process of this test or of the app
# under test. The groups are chosen once, then sent TERM, then KILL.
own=$(ps -o pgid= -p $$ | tr -d ' ')
ours() { ps -eo pgid=,args= | awk -v group="$1" '$1 == group' | grep -q -F -e "$T/" -e "$app"; }
teardown() {
    local group groups=()
    [ -n "${pid:-}" ] && kill -TERM "$pid" 2>/dev/null
    for group in $(sort -u "$T/groups"); do
        [ "$group" != "$own" ] && ours "$group" && groups+=("$group")
    done
    for group in "${groups[@]}"; do kill -TERM -- "-$group" 2>/dev/null; done
    sleep 0.5
    for group in "${groups[@]}"; do kill -KILL -- "-$group" 2>/dev/null; done
}
trap teardown EXIT
trap 'exit 1' INT TERM

# start <case> [mark: yes|no] [shell: yes|no] [slow "stay awake": seconds] [quick: the app ends at once]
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
        XDG_RUNTIME_DIR="$C/run" PATH="$T/bin:/usr/bin:/bin" FRAME_AWAKE_FIRST=1 FRAME_AWAKE_EVERY=1 \
        T_CALLS="$C/calls" T_GROUPS="$T/groups" T_STATUS="$C/status" T_NOSHELL="$C/noshell" T_SLOW="${4:-}" T_QUICK="${5:-}" \
        sh "$app/picture-frame" run > "$C/out" 2>&1 &
    pid=$!
}
# stop: TERM to the launcher, as systemd sends it; waits for it to end
stop() {
    kill -TERM "$pid" 2>/dev/null
    wait "$pid"
    code=$?
    pid=
}
count() { grep -c -F "$1" "$C/calls"; }
# until_or <seconds> <condition>: waits for it to hold, at most that long
until_or() { local end=$((SECONDS + $1)); until eval "$2"; do [ $SECONDS -ge $end ] && return 1; sleep 0.2; done; }
check() {
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1  | exit ${code:-?}, calls: $(tr '\n' ';' < "$C/calls") out: $(tr '\n' ';' < "$C/out" | cut -c1-300)"; fi
}
marked() { [ -f "$C/home/.local/state/omarchy/indicators/stay-awake" ]; }
# gone <pid>: ended (an ended child stays a zombie until it is waited for)
gone() { local state; state=$(ps -o stat= -p "$1" 2>/dev/null); [ -z "$state" ] || [ "${state:0:1}" = Z ]; }
checker_left() { ps -eo args= | grep -F 'shell-awake" check' | grep -q -F "$app"; }
last_idle() { grep -F "ipc call idle" "$C/calls" | tail -1 | sed 's/.* idle //'; }

start l1
until_or 8 '[ $(count "idle disable") -ge 3 ]'
check "L1: the launcher sets the mark, and its checker keeps telling the shell to stay awake, round after round" \
      'marked && [ $(count "toggle stay-awake") = 1 ] && [ $(count "idle disable") -ge 3 ]'
stop
calls_at_end=$(wc -l < "$C/calls")
sleep 2.5
check "L2: on TERM the checker is ended first and idle is allowed through the shell; the mark is gone and stays gone, nothing asks after" \
      '[ $code = 0 ] && [ "$(last_idle)" = enable ] && ! marked && [ $(wc -l < "$C/calls") = $calls_at_end ] && [ $(count "toggle allow-idle") = 0 ]'

start l3 no no
until_or 6 '[ $(count "idle status") -ge 1 ]'
stop
check "L3: the shell not answering: the checker does nothing to it, and on TERM the mark is taken away by hand" \
      '[ $code = 0 ] && [ $(count "idle disable") = 0 ] && [ $(count "toggle allow-idle") = 1 ] && ! marked'

start l4 yes
until_or 6 '[ $(count "idle disable") -ge 1 ]'
stop
check "L4: the mark there before the frame: it is kept up while the frame runs and left as it was when it ends" \
      '[ $code = 0 ] && [ $(count "toggle stay-awake") = 0 ] && [ $(count "idle disable") -ge 1 ] && [ $(count "idle enable") = 0 ] && [ $(count "toggle allow-idle") = 0 ] && marked'

start l5
until_or 6 '[ $(count "idle status") -ge 1 ]'
sleep 0.5
rm -f "$C/home/.local/state/omarchy/indicators/stay-awake"
asked=$(count "ipc call idle")
sleep 2.5
asked_after=$(count "ipc call idle")
stop
check "L5: idle allowed meanwhile (the mark taken away): the checker leaves the shell alone from then on" \
      '[ $code = 0 ] && ! marked && [ "$asked_after" = "$asked" ]'

# The shell answers "stay awake" in 4 s; TERM comes while that call is under way.
start l6 no yes 4
until_or 6 '[ $(count "idle disable") -ge 1 ]' && under_way=yes || under_way=no
stop
sleep 5
check "L6: TERM while a \"stay awake\" is on its way: that call is ended before idle is allowed, so the mark does not come back" \
      '[ $under_way = yes ] && [ $(count "idle disable") -ge 1 ] && [ $code = 0 ] && [ "$(last_idle)" = enable ] && [ $(count "disable written") = 0 ] && ! marked'

# The app ends at once, while the checker has not made its group yet (it
# takes a second here): the launcher must still end the checker, allow idle
# and end by itself, within moments.
start l7 no yes "" quick
until_or 6 'gone $pid' && ended=yes || ended=no
[ $ended = yes ] && { wait "$pid"; code=$?; pid=; }
sleep 1.5
check "L7: the app ends at once: the launcher ends the checker, allows idle and ends by itself within 6 s, nothing left asking" \
      '[ $ended = yes ] && [ $code = 0 ] && ! marked && [ "$(last_idle)" = enable ] && ! checker_left'
