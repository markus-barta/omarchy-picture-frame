#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# shell-awake: with the stay-awake mark set and Omarchy's shell allowing
# idle, it tells the shell to stay awake; in every other case it leaves the
# shell alone. A stand-in qs answers the shell's status and writes down each
# call; the PATH holds only the stand-ins, so the real shell is never asked.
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
*"ipc call idle status") [ -s "$T_STATUS" ] || exit 1; cat "$T_STATUS" ;;
*"ipc call idle disable") echo disabled ;;
esac
QS
cat > "$T/bin/timeout" <<'TIMEOUT'
#!/bin/sh
shift
exec "$@"
TIMEOUT
chmod +x "$T/bin/qs" "$T/bin/timeout"
cp "$T/bin/timeout" "$T/nobin/timeout"

# run <mark: yes|no> <the shell's status, "" for none> [<PATH>]: sets code, out, calls
run() {
    : > "$T/calls"
    rm -rf "$T/home/.local"
    if [ "$1" = yes ]; then
        mkdir -p "$T/home/.local/state/omarchy/indicators" && : > "$T/home/.local/state/omarchy/indicators/stay-awake"
    fi
    printf '%s' "$2" > "$T/status"
    out=$(HOME="$T/home" PATH="${3:-$T/bin}" T_CALLS="$T/calls" T_STATUS="$T/status" /bin/sh "$tool" 2>&1)
    code=$?
    calls=$(cat "$T/calls")
}
check() {
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1  | exit $code, said [$out], calls [$calls]"; fi
}
allowing='{"enabled":true,"stayAwake":false,"stayAwakeStateLoaded":true,"idle":false}'
awake='{"enabled":false,"stayAwake":true,"stayAwakeStateLoaded":true,"idle":false}'
shell="-p /usr/share/omarchy/shell/shell.qml ipc call idle"

run yes "$allowing"
check "S1: the mark set, the shell allowing idle: it asks the shell, then tells it to stay awake, and says so" \
      '[ $code = 0 ] && [ "$calls" = "$shell status
$shell disable" ] && [[ $out == *"told it again"* ]]'
run yes "$awake"
check "S2: the mark set, the shell already staying awake: it only asks" \
      '[ $code = 0 ] && [ "$calls" = "$shell status" ] && [ -z "$out" ]'
run no "$allowing"
check "S3: no mark: the shell is left alone, not even asked" \
      '[ $code = 0 ] && [ -z "$calls" ] && [ -z "$out" ]'
run yes "$allowing" "$T/nobin"
check "S4: no qs at all (no Omarchy shell): nothing happens, it ends well" \
      '[ $code = 0 ] && [ -z "$out" ]'
run yes ""
check "S5: the shell gives no answer (not running): it does not tell it anything" \
      '[ $code = 0 ] && [ "$calls" = "$shell status" ] && [ -z "$out" ]'
