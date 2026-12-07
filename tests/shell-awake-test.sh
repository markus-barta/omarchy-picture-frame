#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# shell-awake check: with the stay-awake mark set and Omarchy's shell
# allowing idle, it tells the shell to stay awake; in every other case it
# leaves the shell alone. shell-awake allow: tells the shell to allow idle
# and says whether it answered. A stand-in qs answers the shell's status and
# writes down each call, a stand-in timeout writes down its limits; the PATH
# holds only the stand-ins, so the real shell is never asked.
# usage: shell-awake-test.sh <shell-awake>
tool=$(cd "$(dirname "${1:?usage: shell-awake-test.sh <shell-awake>}")" && pwd)/$(basename "$1")
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/shell-awake.XXXXXX") || exit 1
mkdir -p "$T/bin" "$T/nobin" "$T/home"
cat > "$T/bin/qs" <<'QS'
#!/bin/sh
PATH=/usr/bin:/bin
echo "$*" >> "$T_CALLS"
case "$*" in
*"ipc call idle status")
    [ -s "$T_STATUS" ] || exit 1
    cat "$T_STATUS"
    # the user allows idle while the shell answers
    [ -e "$T_DROP" ] && rm -f "$HOME/.local/state/omarchy/indicators/stay-awake"
    ;;
*"ipc call idle disable") echo disabled ;;
*"ipc call idle enable") [ -s "$T_STATUS" ] || exit 1; echo enabled ;;
esac
QS
cat > "$T/bin/timeout" <<'TIMEOUT'
#!/bin/sh
# keeps the PATH: the qs it starts must be the stand-in
echo "timeout $1 $2 $3 $4" >> "$T_CALLS"
[ "$1" = --foreground ] && shift
[ "$1" = -k ] && shift 2
shift
exec "$@"
TIMEOUT
chmod +x "$T/bin/qs" "$T/bin/timeout"
cp "$T/bin/timeout" "$T/nobin/timeout"

# run <mark: yes|no> <the shell's status, "" for none> [<mode>] [<PATH>] [drop]: sets code, out, calls
run() {
    : > "$T/calls"
    rm -rf "$T/home/.local" "$T/drop"
    if [ "$1" = yes ]; then
        mkdir -p "$T/home/.local/state/omarchy/indicators" && : > "$T/home/.local/state/omarchy/indicators/stay-awake"
    fi
    printf '%s' "$2" > "$T/status"
    [ "${5:-}" = drop ] && : > "$T/drop"
    out=$(HOME="$T/home" PATH="${4:-$T/bin}" T_CALLS="$T/calls" T_STATUS="$T/status" T_DROP="$T/drop" \
          /bin/sh "$tool" ${3:+"$3"} 2>&1)
    code=$?
    calls=$(cat "$T/calls")
}
check() {
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1  | exit $code, said [$out], calls [$calls]"; fi
}
allowing='{"enabled":true,"stayAwake":false,"stayAwakeStateLoaded":true,"idle":false}'
awake='{"enabled":false,"stayAwake":true,"stayAwakeStateLoaded":true,"idle":false}'
shell="-p /usr/share/omarchy/shell/shell.qml ipc call idle"
limit="timeout --foreground -k 2 10"

run yes "$allowing"
check "S1: the mark set, the shell allowing idle: it asks the shell, then tells it to stay awake, and says so; each call has a time limit that ends in a kill and stays in the caller's process group" \
      '[ $code = 0 ] && [ "$calls" = "$limit
$shell status
$limit
$shell disable" ] && [[ $out == *"told it again"* ]]'
run yes "$awake"
check "S2: the mark set, the shell already staying awake: it only asks" \
      '[ $code = 0 ] && [ "$calls" = "$limit
$shell status" ] && [ -z "$out" ]'
run no "$allowing"
check "S3: no mark: the shell is left alone, not even asked" \
      '[ $code = 0 ] && [ -z "$calls" ] && [ -z "$out" ]'
run yes "$allowing" check "$T/nobin"
check "S4: no qs at all (no Omarchy shell): nothing happens, it ends well" \
      '[ $code = 0 ] && [ -z "$out" ]'
run yes ""
check "S5: the shell gives no answer (not running): it does not tell it anything" \
      '[ $code = 0 ] && [ "$calls" = "$limit
$shell status" ] && [ -z "$out" ]'
run yes "$allowing" check "" drop
check "S6: idle allowed while the shell answers (the mark gone by then): it does not tell the shell to stay awake" \
      '[ $code = 0 ] && [[ $calls != *disable* ]] && [ -z "$out" ] && [ ! -e "$T/home/.local/state/omarchy/indicators/stay-awake" ]'
run yes "$awake" allow
check "S7: allow: it tells the shell to allow idle and ends 0" \
      '[ $code = 0 ] && [ "$calls" = "$limit
$shell enable" ]'
run yes "" allow
check "S8: allow, the shell not answering: it ends 1, so that the mark is taken away by hand" \
      '[ $code = 1 ]'
run yes "$awake" allow "$T/nobin"
check "S9: allow with no qs at all: it ends 1" \
      '[ $code = 1 ]'
