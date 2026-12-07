#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# shell-awake hold, verify and allow against a stand-in qs. For each call the
# stand-in answers what the case sets: the exit code, what it prints on
# stdout and on stderr, and what it does to the mark file. It writes down
# every call. The PATH holds the stand-in and the real coreutils (timeout),
# HOME is the test's own: the real shell is never asked.
# Results: 0 done, 3 no shell running (exit 255 AND "No running instances
# for", on either stream), 1 anything else.
# usage: shell-awake-test.sh <shell-awake>
tool=$(cd "$(dirname "${1:?usage: shell-awake-test.sh <shell-awake>}")" && pwd)/$(basename "$1")
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/shell-awake.XXXXXX") || exit 1
mkdir -p "$T/bin" "$T/home"
cat > "$T/bin/qs" <<'QS'
#!/bin/bash
fn=${@: -1}
echo "$fn" >> "$T_SPEC/calls"
mark="$HOME/.local/state/omarchy/indicators/stay-awake"
case "$(cat "$T_SPEC/$fn.mark" 2>/dev/null)" in
create) mkdir -p "${mark%/*}" && : > "$mark" ;;
remove) rm -f "$mark" ;;
esac
[ -f "$T_SPEC/$fn.out" ] && cat "$T_SPEC/$fn.out"
[ -f "$T_SPEC/$fn.err" ] && cat "$T_SPEC/$fn.err" >&2
exit "$(cat "$T_SPEC/$fn.code" 2>/dev/null || echo 0)"
QS
chmod +x "$T/bin/qs"
real_timeout=$(PATH=/usr/bin:/bin command -v timeout) || { echo "FAIL no timeout"; exit 1; }
ln -s "$real_timeout" "$T/bin/timeout"
for tool_name in sleep grep cat mkdir rm; do
    ln -s "$(PATH=/usr/bin:/bin command -v $tool_name)" "$T/bin/$tool_name"
done

absent='No running instances for "/usr/share/omarchy/shell/shell.qml"  present on the current display "wayland/wayland-0"'
noconfig='Could not open config file at "/usr/share/omarchy/shell/shell.qml"'
awake='{"enabled":false,"stayAwake":true,"stayAwakeStateLoaded":true}'
idle='{"enabled":true,"stayAwake":false,"stayAwakeStateLoaded":true}'
n=0
# case <mode> <mark before: yes|no> then per call: <fn>=<code>|<stdout>|<stderr>|<mark effect>
run() {
    local mode=$1 before=$2 spec fn rest; shift 2
    n=$((n + 1))
    S="$T/case$n"; mkdir -p "$S"; : > "$S/calls"
    rm -rf "$T/home/.local"
    [ "$before" = yes ] && mkdir -p "$T/home/.local/state/omarchy/indicators" && : > "$T/home/.local/state/omarchy/indicators/stay-awake"
    for spec in "$@"; do
        fn=${spec%%=*}; rest=${spec#*=}
        IFS='|' read -r c o e m <<< "$rest"
        echo "$c" > "$S/$fn.code"
        [ -n "$o" ] && printf '%s\n' "$o" > "$S/$fn.out"
        [ -n "$e" ] && printf '%s\n' "$e" > "$S/$fn.err"
        [ -n "$m" ] && echo "$m" > "$S/$fn.mark"
    done
    HOME="$T/home" PATH="$T/bin" T_SPEC="$S" /bin/sh "$tool" "$mode" > "$S/out" 2>&1
    code=$?
    calls=$(tr '\n' ' ' < "$S/calls")
}
check() {
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1  | exit $code, calls [$calls], said [$(tr '\n' ' ' < "$S/out")]"; fi
}
marked() { [ -f "$T/home/.local/state/omarchy/indicators/stay-awake" ]; }

# hold
run hold no "disable=0|disabled||create" "status=0|$awake||"
check "H1: hold: the shell says disabled, writes the mark, says it stays awake: 0" '[ $code = 0 ] && [ "$calls" = "disable status " ]'
run hold no "disable=0|disabled||" "status=0|$awake||"
check "T19a: hold: the mark never appears (state reads true): 1 after the 3 s wait, no status call" '[ $code = 1 ] && [ "$calls" = "disable " ]'
run hold no "disable=0|disabled||create" "status=0|$idle||"
check "T19b: hold: the mark appears but the state reads false: 1" '[ $code = 1 ] && [ "$calls" = "disable status " ]'
run hold no "disable=255|$absent||"
check "T9a: hold: no shell running (exit 255, the message on stdout): 3" '[ $code = 3 ]'
run hold no "disable=255||$absent|"
check "T9c: hold: no shell running, the message on stderr only: 3" '[ $code = 3 ]'
run hold no "disable=255|$noconfig||"
check "T25a: hold: exit 255 with another message: 1, the mark as it was" '[ $code = 1 ] && ! marked'
run hold no "disable=0|Function not found.||"
check "T25b: hold: \"Function not found.\": 1" '[ $code = 1 ] && ! marked'
run hold no "disable=124|||"
check "T25c: hold: the call timed out (124): 1" '[ $code = 1 ] && ! marked'
run hold no "disable=1||$absent|"
check "T25j: hold: the no-shell message with exit 1: 1" '[ $code = 1 ] && ! marked'
run hold no "disable=0|$absent||"
check "T25k: hold: the no-shell message with exit 0: 1" '[ $code = 1 ] && ! marked'
run hold no "disable=1|disabled||create" "status=0|$awake||"
check "T34a: hold: \"disabled\" but exit 1: 1, no further call" '[ $code = 1 ] && [ "$calls" = "disable " ]'
run hold no "disable=0|disabled||create" "status=1|$awake||"
check "T34b: hold: the status says awake but exits 1: 1" '[ $code = 1 ] && [ "$calls" = "disable status " ]'
run hold no "disable=0|disabled||create" "status=255|$absent||"
check "H2: hold: the shell goes away before the status call: 3" '[ $code = 3 ]'

# verify
run verify yes "status=0|$awake||"
check "V1: verify: awake and the mark there: 0" '[ $code = 0 ] && [ "$calls" = "status " ]'
run verify no "status=0|$awake||"
check "T33a: verify: the mark missing, the state awake: 1" '[ $code = 1 ]'
run verify yes "status=0|$idle||"
check "T33b: verify: the mark there, the state idle: 1" '[ $code = 1 ]'
run verify yes "status=255||$absent|"
check "V2: verify: no shell running: 3" '[ $code = 3 ]'
run verify yes "status=255|$noconfig||"
check "T25d: verify: exit 255 with another message: 1" '[ $code = 1 ] && marked'
run verify yes "status=0|Function not found.||"
check "T25e: verify: \"Function not found.\": 1" '[ $code = 1 ] && marked'
run verify yes "status=137|||"
check "T25f: verify: the call was killed (137): 1" '[ $code = 1 ] && marked'
run verify yes "status=1||$absent|"
check "T25l: verify: the no-shell message with exit 1: 1" '[ $code = 1 ] && marked'
run verify yes "status=0|$absent||"
check "T25m: verify: the no-shell message with exit 0: 1" '[ $code = 1 ] && marked'
run verify yes "status=1|$awake||"
check "T34c: verify: awake and the mark there, but exit 1: 1" '[ $code = 1 ]'

# allow
run allow yes "enable=0|enabled||remove"
check "A1: allow: the shell says enabled: 0" '[ $code = 0 ] && [ "$calls" = "enable " ]'
run allow yes "enable=255|$absent||"
check "T9b: allow: no shell running: 3" '[ $code = 3 ]'
run allow yes "enable=255|$noconfig||"
check "T25g: allow: exit 255 with another message: 1" '[ $code = 1 ] && marked'
run allow yes "enable=0|Function not found.||"
check "T25h: allow: \"Function not found.\": 1" '[ $code = 1 ] && marked'
run allow yes "enable=124|||"
check "T25i: allow: the call timed out (124): 1" '[ $code = 1 ] && marked'
run allow yes "enable=1||$absent|"
check "T25n: allow: the no-shell message with exit 1: 1" '[ $code = 1 ] && marked'
run allow yes "enable=0|$absent||"
check "T25o: allow: the no-shell message with exit 0: 1" '[ $code = 1 ] && marked'
run allow yes "enable=1|enabled||remove"
check "T34d: allow: \"enabled\" but exit 1: 1" '[ $code = 1 ]'

# usage
run nonsense no
check "U: an unknown mode: 2 and no call" '[ $code = 2 ] && [ -z "$calls" ]'
