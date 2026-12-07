#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The launcher (picture-frame run) keeps Omarchy's shell awake while the
# frame runs and lets it idle again when the frame ends: it sets the
# stay-awake mark, a checker tells the shell to stay awake whenever it allows
# idle with the mark set, and on the way out the checker is ended first and
# idle is allowed through the shell (by hand when the shell does not answer),
# only if this launcher set the mark. Stand-ins for qml6, qs, timeout and
# omarchy-toggle-idle come first on the PATH; HOME and the XDG folders are the
# test's own, so the real shell cannot be reached. Linux only (setsid).
# usage: launcher-awake-test.sh <app folder>
app=$(cd "${1:?usage: launcher-awake-test.sh <app folder>}" && pwd) || exit 1
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/launcher-awake.XXXXXX") || exit 1
mkdir -p "$T/bin"
cat > "$T/bin/qml6" <<'STUB'
#!/bin/sh
exec sleep 600
STUB
cat > "$T/bin/qs" <<'STUB'
#!/bin/sh
PATH=/usr/bin:/bin
echo "qs $*" >> "$T_CALLS"
[ -e "$T_NOSHELL" ] && exit 1
case "$*" in
*"ipc call idle status") cat "$T_STATUS" ;;
*"ipc call idle disable") echo disabled ;;
*"ipc call idle enable") echo enabled ;;
esac
STUB
cat > "$T/bin/timeout" <<'STUB'
#!/bin/sh
[ "$1" = -k ] && shift 2
shift
exec "$@"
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

# start <case> [mark: yes|no] [shell: yes|no]: the launcher runs in the background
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
        T_CALLS="$C/calls" T_STATUS="$C/status" T_NOSHELL="$C/noshell" \
        sh "$app/picture-frame" run > "$C/out" 2>&1 &
    pid=$!
}
# stop: TERM to the launcher, as systemd sends it; waits for it to end
stop() {
    kill -TERM "$pid" 2>/dev/null
    wait "$pid"
    code=$?
}
count() { grep -c -F "$1" "$C/calls"; }
# until_or <seconds> <condition>: waits for it to hold, at most that long
until_or() { local end=$((SECONDS + $1)); until eval "$2"; do [ $SECONDS -ge $end ] && return 1; sleep 0.2; done; }
check() {
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1  | exit ${code:-?}, calls: $(tr '\n' ';' < "$C/calls") out: $(tr '\n' ';' < "$C/out" | cut -c1-300)"; fi
}
marked() { [ -f "$C/home/.local/state/omarchy/indicators/stay-awake" ]; }

start l1
until_or 6 '[ $(count "idle disable") -ge 2 ]'
check "L1: the launcher sets the mark, and its checker tells the shell to stay awake, again on the next round" \
      'marked && [ $(count "toggle stay-awake") = 1 ] && [ $(count "idle disable") -ge 2 ]'
stop
calls_at_end=$(wc -l < "$C/calls")
sleep 2.5
check "L2: on TERM the checker ends first and idle is allowed through the shell; the mark is gone, nothing asks after" \
      '[ $code = 0 ] && [ "$(grep -F "idle" "$C/calls" | tail -1)" = "qs -p /usr/share/omarchy/shell/shell.qml ipc call idle enable" ] && [ $(wc -l < "$C/calls") = $calls_at_end ] && [ $(count "toggle allow-idle") = 0 ]'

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
