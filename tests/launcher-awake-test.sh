#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# frame-supervise.py, the frame's supervisor, against stand-ins: an app
# (qml6), Omarchy's shell (qs, with its own state, a writer that applies its
# file writes in order and can be slow, and answers that can be slow, refused,
# failing or absent) and, through FRAME_AWAKE_HELPER, helpers that stall or
# leave a descendant. The cases are the failure modes of the design note
# (OPS ticket; T1 to T35, N1, U0). One case (T0) goes through `picture-frame
# run`. HOME and the XDG folders are the test's own, the stand-ins come first
# on the PATH: the real shell and the real backlight are never touched.
# Every stand-in process writes "<pid> <starttime>"; leftovers are looked for
# before the clean-up, and the clean-up opens a pidfd, checks the start time,
# and only then signals through that same pidfd. Linux only (pidfd).
# usage: launcher-awake-test.sh <app folder>
# CASES="T1 T5 …" runs only those cases (the guard-removal sweep uses it).
app=$(cd "${1:?usage: launcher-awake-test.sh <app folder>}" && pwd) || exit 1
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/supervise.XXXXXX") || exit 1
B="$T/bin"; mkdir -p "$B"
SLEEP=$(PATH=/usr/bin:/bin command -v sleep) || { echo "FAIL no sleep"; exit 1; }

# rec: the identity of the process that runs it, for leftovers and the clean-up
REC='rec() { local line rest; read -r line < /proc/$$/stat; rest=${line##*) }; set -- $rest; echo "$$ ${20}" >> "$T_IDS"; }'

cat > "$B/qml6" <<STUB
#!/bin/bash
$REC
rec
echo "app start \$EPOCHREALTIME \$*" >> "\$T_CALLS"
if [ -n "\$T_APP_IGNORE_TERM" ]; then trap '' TERM; echo "app ignoring TERM" >> "\$T_CALLS"; exec $SLEEP 600; fi
s=
trap 'echo "app got TERM \$EPOCHREALTIME" >> "\$T_CALLS"; [ -n "\$s" ] && kill "\$s" 2>/dev/null; exit 0' TERM
echo "app ready" >> "\$T_CALLS"
if [ -n "\$T_APP_QUICK" ]; then echo "app exit \$EPOCHREALTIME" >> "\$T_CALLS"; exit "\${T_APP_CODE:-0}"; fi
$SLEEP "\${T_APP_LIFE:-600}" & s=\$!
wait "\$s"; s=
echo "app exit \$EPOCHREALTIME" >> "\$T_CALLS"
[ -n "\$T_APP_SEGV" ] && kill -SEGV \$\$
exit "\${T_APP_CODE:-0}"
STUB

cat > "$B/qs" <<STUB
#!/bin/bash
$REC
Sh=\$T_SHELLDIR
mark="\$HOME/.local/state/omarchy/indicators/stay-awake"
apply() {
    if [ "\$1" = create ] && [ -e "\$Sh/fail-create-once" ]; then
        rm -f "\$Sh/fail-create-once"; echo false > "\$Sh/state"
        echo "write create failed \$EPOCHREALTIME" >> "\$T_CALLS"; return
    fi
    if [ "\$1" = create ]; then mkdir -p "\${mark%/*}"; : > "\$mark"; else rm -f "\$mark"; fi
    echo "write \$1 \$EPOCHREALTIME" >> "\$T_CALLS"
}
if [ "\$1" = __writer ]; then
    rec; $SLEEP "\$3"; apply "\$2"; exit 0
fi
queue() {
    local delay; delay=\$(cat "\$Sh/delay" 2>/dev/null || echo 0)
    if [ "\$delay" = 0 ]; then apply "\$1"; return; fi
    # the shell's own writer: a process of the shell, not of the caller
    setsid "\$0" __writer "\$1" "\$delay" < /dev/null > /dev/null 2>&1 &
}
fn=\${@: -1}
echo "qs \$fn \$EPOCHREALTIME" >> "\$T_CALLS"
if [ -e "\$Sh/absent" ]; then echo "No running instances for \"/usr/share/omarchy/shell/shell.qml\"" >&2; exit 255; fi
[ -e "\$Sh/slow-\$fn" ] && $SLEEP "\$(cat "\$Sh/slow-\$fn")"
if [ -e "\$Sh/refuse-\$fn" ]; then exit 1; fi
case \$fn in
status)
    if [ -e "\$Sh/status-says-false" ]; then st=false; else st=\$(cat "\$Sh/state"); fi
    echo "{\"enabled\":true,\"stayAwake\":\$st,\"stayAwakeStateLoaded\":true}"
    [ -e "\$Sh/absent-after-status" ] && { rm -f "\$Sh/absent-after-status"; : > "\$Sh/absent"; } ;;
disable) echo true > "\$Sh/state"; queue create; echo disabled ;;
enable) echo false > "\$Sh/state"; queue remove; echo enabled ;;
*) echo "Function not found."; exit 0 ;;
esac
[ -e "\$Sh/fail-\$fn" ] && exit 1
exit 0
STUB

cat > "$B/helper" <<STUB
#!/bin/bash
$REC
rec
mode=\$1
behaviour=\$(cat "\$T_HELPERDIR/\$mode" 2>/dev/null || echo real)
descendant() { bash -c '$REC; rec; exec $SLEEP 600' & }
case \$behaviour in
real) exec "\$T_REAL_HELPER" "\$@" ;;
stall) descendant; echo "helper \$mode stall \$EPOCHREALTIME" >> "\$T_CALLS"; exec $SLEEP 600 ;;
quick) descendant; echo "helper \$mode quick \$EPOCHREALTIME" >> "\$T_CALLS"; $SLEEP 0.2; exit 0 ;;
esac
STUB
chmod +x "$B/qml6" "$B/qs" "$B/helper"

# The identity tools: alive <pid> <start> (running, not a zombie), and the
# clean-up in the note's order: pidfd, then the start time, then the signal.
cat > "$T/ids.py" <<'PY'
import os, signal, sys
def stat(pid):
    with open("/proc/%s/stat" % pid) as handle:
        fields = handle.read().rsplit(")", 1)[1].split()
    return fields[0], fields[19]
mode, files = sys.argv[1], sys.argv[2:]
left = []
for name in files:
    try:
        lines = open(name).read().split("\n")
    except OSError:
        continue
    for line in lines:
        if not line.strip():
            continue
        pid, start = line.split()
        if mode == "left":
            try:
                state, now = stat(pid)
            except (OSError, IndexError):
                continue
            if now == start and state != "Z":
                left.append(pid)
        else:  # clean
            try:
                fd = os.pidfd_open(int(pid))
            except OSError:
                continue
            try:
                state, now = stat(pid)
                if now == start:
                    signal.pidfd_send_signal(fd, signal.SIGKILL)
            except (OSError, IndexError):
                pass
            finally:
                os.close(fd)
if mode == "left" and left:
    print(" ".join(left)); sys.exit(1)
PY
cleanup() { python3 "$T/ids.py" clean "$T"/*/ids 2>/dev/null; }
trap cleanup EXIT
trap 'exit 1' INT TERM

now() { echo "$EPOCHREALTIME"; }
# within <from> <to> <seconds>: to - from <= seconds
within() { awk -v a="$1" -v b="$2" -v s="$3" 'BEGIN { exit !(b - a <= s) }'; }
at_least() { awk -v a="$1" -v b="$2" -v s="$3" 'BEGIN { exit !(b - a >= s) }'; }
until_or() { local end=$((SECONDS + $1)); until eval "$2"; do [ $SECONDS -ge $end ] && return 1; "$SLEEP" 0.05; done; }
gone() { local state; state=$(ps -o stat= -p "$1" 2>/dev/null); [ -z "$state" ] || [ "${state:0:1}" = Z ]; }

# begin <case>: a fresh case folder; the case's settings are reset
begin() {
    C="$T/$1"; mkdir -p "$C/home" "$C/state/picture-frame" "$C/config/picture-frame" "$C/shell" "$C/helper" "$C/run"
    chmod 700 "$C/run"; : > "$C/calls"; : > "$C/ids"; echo false > "$C/shell/state"
    verify_at="100,200"; grace=3; hold_dl=30; verify_dl=15; allow_dl=15; backlight=""; helper="$B/helper"
    app_env=(); hooks=(); code=; pid=; ended=
}
# launch: the supervisor in the background, the app being the qml6 stand-in
launch() {
    env -i HOME="$C/home" PATH="$B:/usr/bin:/bin" XDG_STATE_HOME="$C/state" XDG_CONFIG_HOME="$C/config" \
        XDG_RUNTIME_DIR="$C/run" T_CALLS="$C/calls" T_IDS="$C/ids" T_SHELLDIR="$C/shell" T_HELPERDIR="$C/helper" \
        T_REAL_HELPER="$app/shell-awake" FRAME_AWAKE_HELPER="$helper" FRAME_VERIFY_AT="$verify_at" \
        FRAME_TERM_GRACE="$grace" FRAME_HOLD_DEADLINE="$hold_dl" FRAME_VERIFY_DEADLINE="$verify_dl" \
        FRAME_ALLOW_DEADLINE="$allow_dl" "${app_env[@]}" "${hooks[@]}" \
        python3 "$app/frame-supervise.py" --backlight "$backlight" --settings "$C/config/picture-frame/frame.conf" \
        -- "$B/qml6" "photos=$C/photos" > "$C/out" 2> "$C/err" &
    pid=$!
    t0=$(now)
    local line rest; read -r line < /proc/$pid/stat; rest=${line##*) }; set -- $rest; echo "$pid ${20}" >> "$C/ids"
}
term() { kill -TERM "$pid"; t_term=$(now); }
# finish <seconds>: waits for the supervisor to end; ended=yes|no, code, t_end
finish() {
    if until_or "$1" 'gone $pid'; then ended=yes; else ended=no; kill -KILL "$pid" 2>/dev/null; fi
    t_end=$(now)
    wait "$pid"; code=$?
}
calls() { tr '\n' ';' < "$C/calls"; }
count() { grep -c -F -- "$1" "$C/calls"; }
first() { grep -F -- "$1" "$C/calls" | head -1 | awk '{ print $NF }'; }
marked() { [ -f "$C/home/.local/state/omarchy/indicators/stay-awake" ]; }
state() { cat "$C/shell/state"; }
none_left() { python3 "$T/ids.py" left "$C/ids" > "$C/left"; }
started() { [ "$(count 'app start')" -ge 1 ]; }
check() {
    if eval "$2"; then echo "ok   $1"
    else echo "FAIL $1  | ended ${ended:-?}, exit ${code:-?}, calls: $(calls | cut -c1-600) err: $(tr '\n' ';' < "$C/err" | cut -c1-300) left: $(cat "$C/left" 2>/dev/null)"; fi
}
ready() { until_or 10 "[ -e '$C/ready' ]"; }
with_ready() { hooks+=(FRAME_TEST_READY="$C/ready"); }

want() { [ -z "${CASES:-}" ] || [[ " $CASES " == *" $1 "* ]]; }

# ---- the cases ----

if want T1; then
begin T1; app_env=(T_APP_LIFE=1.5); launch; finish 10
check "T1: quit on purpose: held, then idle allowed through the shell; state false, mark removed, exit 0, nothing left" \
      '[ $ended = yes ] && [ $code = 0 ] && [ $(count "qs disable") = 1 ] && [ $(count "qs enable") = 1 ] && [ "$(state)" = false ] && ! marked && none_left'

fi
if want T2a; then
begin T2a; app_env=(T_APP_LIFE=1 T_APP_CODE=3); launch; finish 10
check "T2a: the app crashes with 3: mark kept, no allow, exit 3" \
      '[ $code = 3 ] && marked && [ $(count "qs enable") = 0 ] && none_left'

fi
if want T2b; then
begin T2b; app_env=(T_APP_LIFE=1 T_APP_SEGV=1); launch; finish 10
check "T2b: the app dies by SIGSEGV: mark kept, no allow, exit 139" \
      '[ $code = 139 ] && marked && [ $(count "qs enable") = 0 ] && none_left'

fi
if want T3; then
begin T3; with_ready; launch; ready; until_or 5 '[ $(count "app ready") = 1 ]'; term; finish 5
check "T3: TERM while waiting: the app gets TERM through its pidfd and is reaped; mark kept; exit 0 within 2 s" \
      '[ $ended = yes ] && [ $code = 0 ] && [ $(count "app got TERM") = 1 ] && within $t_term $t_end 2 && marked && [ $(count "qs enable") = 0 ] && none_left'

fi
if want T5; then
begin T5; with_ready; app_env=(T_APP_IGNORE_TERM=1); launch; ready; until_or 5 '[ $(count "app ignoring TERM") = 1 ]'; term
"$SLEEP" 2.5; still=$(python3 "$T/ids.py" left "$C/ids" | wc -w)
finish 6
check "T5: the app ignores TERM: still there 2.5 s after it, KILLed by 4 s (grace 3 s); exit 0" \
      '[ "$still" -ge 2 ] && [ $ended = yes ] && [ $code = 0 ] && within $t_term $t_end 4 && at_least $t_term $t_end 2.9 && none_left'

fi
if want T6; then
begin T6; with_ready; app_env=(T_APP_IGNORE_TERM=1); launch; ready; until_or 5 '[ $(count "app ignoring TERM") = 1 ]'; term; t_first=$t_term
"$SLEEP" 2.5; kill -TERM "$pid"
finish 8
check "T6: a second TERM at 2.5 s: KILL still by 4 s after the first TERM (the grace is not restarted)" \
      '[ $ended = yes ] && [ $code = 0 ] && within $t_first $t_end 4 && none_left'

fi
if want T7; then
begin T7; echo stall > "$C/helper/hold"; hold_dl=3; with_ready; launch
"$SLEEP" 2.5; alive_25=$(python3 "$T/ids.py" left "$C/ids" | wc -w)
ready; t_ready=$(now)
check "T7: a stalling hold helper (with a descendant) runs until its deadline (3 s), then its whole group is KILLed; the app starts, no file write" \
      '[ "$alive_25" -ge 3 ] && started && within $t0 $t_ready 4.5 && ! marked && [ $(python3 "$T/ids.py" left "$C/ids" | wc -w) -le 2 ]'
term; finish 6

fi
if want T8; then
begin T8; echo stall > "$C/helper/allow"; allow_dl=3; app_env=(T_APP_LIFE=1); launch
until_or 5 '[ $(count "helper allow stall") = 1 ]'; t_allow=$(first "helper allow stall")
"$SLEEP" 2.3; alive_allow=$(python3 "$T/ids.py" left "$C/ids" | wc -w)
finish 8
check "T8: a stalling allow helper at a quit is KILLed at its deadline (3 s): mark kept, stderr says so, exit 0, nothing left" \
      '[ "$alive_allow" -ge 3 ] && [ $ended = yes ] && [ $code = 0 ] && within $t_allow $t_end 4 && marked && grep -q "allow failed" "$C/err" && none_left'

fi
if want T9a; then
begin T9a; : > "$C/shell/absent"; with_ready; launch; ready
check "T9a: no shell running at the start: the frame creates the mark file itself" 'marked && started'
term; finish 6

fi
if want T9b; then
begin T9b; app_env=(T_APP_LIFE=2); launch
until_or 5 'marked'; : > "$C/shell/absent"
finish 8
check "T9b: no shell running at a quit on purpose: the frame removes the mark file itself; exit 0" \
      '[ $code = 0 ] && ! marked && [ $(count "qs enable") = 1 ] && none_left'

fi
if want T11; then
begin T11; app_env=(T_APP_QUICK=1); hooks=(FRAME_TEST_P2_AFTER_EXIT=1); launch; finish 10
check "T11: the app ends before its pidfd is taken (a zombie then): ended by itself, status 0, idle allowed" \
      '[ $code = 0 ] && [ $(count "qs enable") = 1 ] && ! marked'

fi
if want T12; then
begin T12; echo x > "$C/state/picture-frame/night"
env -i HOME="$C/home" PATH="$B:/usr/bin:/bin" XDG_STATE_HOME="$C/state" XDG_CONFIG_HOME="$C/config" T_CALLS="$C/calls" \
    T_IDS="$C/ids" T_SHELLDIR="$C/shell" T_HELPERDIR="$C/helper" T_REAL_HELPER="$app/shell-awake" FRAME_AWAKE_HELPER="$B/helper" \
    python3 "$app/frame-supervise.py" --backlight "" --settings "$C/none" -- "$C/no-such-app" > "$C/out" 2> "$C/err"
code=$?; ended=yes
check "T12: the app cannot be started: exit 127, the night marker emptied, the mark kept from the hold" \
      '[ $code = 127 ] && [ ! -s "$C/state/picture-frame/night" ] && marked'

fi
if want T14a; then
begin T14a; mkfifo "$C/gate"; hooks=(FRAME_TEST_GATE="$C/gate"); app_env=(T_APP_LIFE=1); launch
until_or 5 '[ $(count "app exit") = 1 ]'; "$SLEEP" 0.3; term; "$SLEEP" 0.2; echo go > "$C/gate"; finish 6
check "T14a: a stop known at the commit point: no allow, mark kept, exit 0" \
      '[ $code = 0 ] && [ $(count "qs enable") = 0 ] && marked && none_left'

fi
if want T14b; then
begin T14b; mkfifo "$C/gate"; hooks=(FRAME_TEST_GATE_F="$C/gate"); app_env=(T_APP_LIFE=1 T_APP_CODE=3); launch
until_or 5 '[ $(count "app exit") = 1 ]'; "$SLEEP" 0.3; term; "$SLEEP" 0.2; echo go > "$C/gate"; finish 6
check "T14b: the app ends with 3 and a stop comes before f's check: exit 0, not 3; mark kept" \
      '[ $code = 0 ] && marked && none_left'

fi
if want T15; then
begin T15; echo 2 > "$C/shell/slow-enable"; app_env=(T_APP_LIFE=1); launch
until_or 5 '[ $(count "qs enable") = 1 ]'; term; finish 8
check "T15: TERM during the allow (after the commit point): the allow completes, mark removed, exit 0" \
      '[ $code = 0 ] && [ $(count "write remove") = 1 ] && ! marked && none_left'

fi
if want T16; then
begin T16; echo quick > "$C/helper/hold"; with_ready; launch; ready; "$SLEEP" 0.3
check "T16: a hold helper that ends at once leaving a descendant: the descendant is gone (its group KILLed on every exit)" \
      '[ $(count "helper hold quick") = 1 ] && [ $(python3 "$T/ids.py" left "$C/ids" | wc -w) -le 2 ]'
term; finish 6

fi
if want T17a; then
begin T17a; hooks=(FRAME_TEST_FAIL=p2); launch; finish 8; "$SLEEP" 1
check "T17a: injected failure at the pidfd: the app is killed (P2k) and gone (one not killed would have shown itself by now), exit 1, mark kept" \
      '[ $code = 1 ] && grep -q "cannot be watched" "$C/err" && marked && none_left'

fi
if want T17b; then
begin T17b; echo x > "$C/state/picture-frame/night"; verify_at="1"; hooks=(FRAME_TEST_FAIL=run); launch; finish 8
check "T17b: injected failure in RUN: the app gets TERM through its pidfd and is gone, night marker emptied, exit 1" \
      '[ $code = 1 ] && [ $(count "app got TERM") = 1 ] && [ ! -s "$C/state/picture-frame/night" ] && none_left'

fi
if want T17c; then
begin T17c; echo x > "$C/state/picture-frame/night"; hooks=(FRAME_TEST_FAIL=ended); app_env=(T_APP_LIFE=1 T_APP_CODE=3); launch; finish 8
check "T17c: injected failure after the app ended: night marker emptied, exit 1, mark kept" \
      '[ $code = 1 ] && [ ! -s "$C/state/picture-frame/night" ] && marked && none_left'

fi
if want T17d; then
begin T17d; echo stall > "$C/helper/hold"; hooks=(FRAME_TEST_FAIL=helper-after-H1f); with_ready; launch; ready; "$SLEEP" 0.3
check "T17d: injected failure after the helper's pidfd: helper and descendant gone, the app runs on" \
      'started && [ $(count "app got TERM") = 0 ] && [ $(python3 "$T/ids.py" left "$C/ids" | wc -w) -le 2 ]'
term; finish 6

fi
if want T17e; then
begin T17e; echo stall > "$C/helper/hold"; hooks=(FRAME_TEST_FAIL=helper-pidfd); with_ready; launch; ready; "$SLEEP" 0.3
check "T17e: injected failure at the helper's pidfd: helper and descendant gone, the app runs on" \
      'started && [ $(python3 "$T/ids.py" left "$C/ids" | wc -w) -le 2 ]'
term; finish 6

fi
if want T17f; then
begin T17f; echo x > "$C/state/picture-frame/night"; hooks=(FRAME_TEST_FAIL=hold); launch; finish 6
check "T17f: injected failure in the hold: night marker emptied, exit 1, the app never started" \
      '[ $code = 1 ] && [ ! -s "$C/state/picture-frame/night" ] && ! started'

fi
if want T18; then
begin T18; echo 1 > "$C/shell/delay"; app_env=(T_APP_LIFE=1); launch; finish 8; first_code=$code
app_env=(); with_ready; launch; ready; "$SLEEP" 2.5
check "T18: a quit, then a start at once, the shell writing 1 s late: after the second start the mark is there and the shell stays awake" \
      '[ $first_code = 0 ] && marked && [ "$(state)" = true ]'
term; finish 6

fi
if want T20; then
begin T20; : > "$C/shell/refuse-disable"; verify_at="1,2"; with_ready; launch; ready; "$SLEEP" 3
check "T20: the hold refused for good with a running shell: the app runs; at 1 s and 2 s a verification then a hold each; stderr; no file written" \
      'started && [ $(count "qs disable") = 3 ] && [ $(count "qs status") -ge 2 ] && ! marked && grep -q "hold" "$C/err" && [ $(count "app got TERM") = 0 ]'
term; finish 6

fi
if want T21; then
begin T21; app_env=(T_APP_LIFE=1); launch; until_or 5 'marked'; : > "$C/shell/refuse-enable"; finish 8
check "T21: the allow refused with a running shell: mark kept, stderr, no file written, exit 0" \
      '[ $code = 0 ] && marked && grep -q "allow failed" "$C/err" && none_left'

fi
if want T22; then
begin T22; app_env=(T_APP_LIFE=1); launch; until_or 5 'marked'; : > "$C/shell/fail-enable"; finish 8
check "T22: the allow takes effect, then reports failure: mark removed, exit 0" \
      '[ $code = 0 ] && ! marked && none_left'

fi
if want T23; then
begin T23; echo 3 > "$C/shell/slow-disable"; with_ready; launch; "$SLEEP" 1; term; finish 8
check "T23: a stop during a slow hold: the hold completes, the app never starts (the supervisor never reaches RUN), exit 0" \
      '[ $code = 0 ] && [ ! -e "$C/ready" ] && ! started && [ $(count "write create") = 1 ] && none_left'

fi
if want T24; then
begin T24; echo 1 > "$C/shell/delay"; mkdir -p "$C/home/.local/state/omarchy/indicators"; : > "$C/home/.local/state/omarchy/indicators/stay-awake"
HOME="$C/home" T_CALLS="$C/calls" T_IDS="$C/ids" T_SHELLDIR="$C/shell" "$B/qs" -p x ipc call idle enable > /dev/null
: > "$C/shell/fail-create-once"; verify_at="2,30"; with_ready; launch; ready; "$SLEEP" 4.5
check "T24: an older mark confirmed too early (its removal still queued, the hold's write failing once): the verification at 2 s holds again; mark there, shell awake" \
      'marked && [ "$(state)" = true ] && [ $(count "qs disable") = 2 ] && [ $(count "write create failed") = 1 ]'
term; finish 6

fi
if want T26; then
begin T26; verify_at="1,30"; app_env=(T_APP_LIFE=2 T_APP_CODE=3); with_ready; launch; ready; echo 2 > "$C/shell/slow-status"; finish 10
t_exit=$(first "app exit")
check "T26: the app ends during a slow verification: noticed right after it (within 2.5 s of the app's exit), exit 3" \
      '[ $code = 3 ] && within $t_exit $t_end 2.5 && none_left'

fi
if want T27; then
begin T27; verify_at="1,30"; with_ready; launch; ready; echo 2 > "$C/shell/slow-status"
until_or 5 '[ $(count "qs status") -ge 2 ]'; "$SLEEP" 0.5; term; finish 10
check "T27: TERM during a slow verification: ends within its rest, plus the grace, plus 1 s; mark kept; no allow" \
      '[ $code = 0 ] && within $t_term $t_end 5.5 && marked && [ $(count "qs enable") = 0 ] && none_left'

fi
if want T28; then
begin T28; verify_at="1,30"; app_env=(T_APP_LIFE=2.5); with_ready; launch; ready
: > "$C/shell/status-says-false"; echo 2 > "$C/shell/slow-disable"; finish 12
t_exit=$(first "app exit")
check "T28: the app ends 0 during a repair hold: noticed right after it (within 2.5 s), then idle allowed, exit 0" \
      '[ $code = 0 ] && [ $(count "qs disable") = 2 ] && within $t_exit $t_end 2.5 && [ $(count "qs enable") = 1 ] && none_left'

fi
if want T29; then
begin T29; verify_at="1,30"; with_ready; launch; ready; : > "$C/shell/status-says-false"; echo 2 > "$C/shell/slow-disable"
until_or 6 '[ $(count "qs disable") = 2 ]'; "$SLEEP" 0.5; term; finish 10
check "T29: TERM during a repair hold: ends within its rest, plus the grace, plus 1 s; mark kept; no allow" \
      '[ $code = 0 ] && within $t_term $t_end 5.5 && marked && [ $(count "qs enable") = 0 ] && none_left'

fi
if want T30; then
begin T30; verify_at="1,30"; app_env=(T_APP_LIFE=2 T_APP_CODE=3); with_ready; launch; ready
: > "$C/shell/status-says-false"; echo 2 > "$C/shell/slow-status"; finish 10
check "T30: the app ends during a failing verification: no repair hold starts at all; exit 3" \
      '[ $code = 3 ] && [ $(count "qs disable") = 1 ] && none_left'

fi
if want T31a; then
begin T31a; helper="$C/no-such-helper"; with_ready; launch; ready
check "T31a: the helper cannot be started at the hold: the app still starts, stderr says so" \
      'started && grep -q "could not be started" "$C/err"'
term; finish 6

fi
if want T31b; then
begin T31b; cp "$B/helper" "$C/helper-exe"; helper="$C/helper-exe"; app_env=(T_APP_LIFE=2); with_ready; launch; ready; chmod -x "$C/helper-exe"; finish 8
check "T31b: the helper cannot be started at a quit's allow: exit 0, mark kept, stderr" \
      '[ $code = 0 ] && marked && grep -q "could not be started" "$C/err" && none_left'

fi
if want T32; then
begin T32; verify_at="1.5,30"; with_ready; launch; ready; : > "$C/shell/absent"; rm -f "$C/home/.local/state/omarchy/indicators/stay-awake"; "$SLEEP" 2
check "T32: no shell while the app runs, the mark gone: the next verification creates the file; the app runs on" \
      'marked && [ $(count "app got TERM") = 0 ] && [ $(count "app exit") = 0 ]'
term; finish 6

fi
if want T35; then
begin T35; verify_at="1.5"; with_ready; launch; ready; rm -f "$C/home/.local/state/omarchy/indicators/stay-awake"
: > "$C/shell/status-says-false"; : > "$C/shell/absent-after-status"; "$SLEEP" 2.5
check "T35: the shell goes away between a failed verification and the repair hold (the last verification): the frame creates the file; the app runs on" \
      'marked && [ $(count "app exit") = 0 ] && [ $(count "qs disable") = 2 ]'
term; finish 6

fi
# night_over
nightfold() { mkdir -p "$C/bl"; echo 1000 > "$C/bl/max_brightness"; echo 100 > "$C/bl/brightness"; backlight="$C/bl"; echo x > "$C/state/picture-frame/night"; }
if want N1a; then
begin N1a; nightfold; printf '[General]\nnightBlackAt=0.8\n' > "$C/config/picture-frame/frame.conf"; with_ready; launch; ready; term; finish 6
check "N1a: a stop ends the night: brightness from 10 % back to 80 %, night marker emptied" \
      '[ "$(cat "$C/bl/brightness")" = 800 ] && [ ! -s "$C/state/picture-frame/night" ]'
fi
if want N1b; then
begin N1b; echo x > "$C/state/picture-frame/night"; with_ready; launch; ready; term; finish 6
check "N1b: no backlight: the night marker is still emptied" '[ ! -s "$C/state/picture-frame/night" ]'
fi
if want N1c; then
begin N1c; nightfold; mkdir -p "$C/config/picture-frame/frame.conf"; app_env=(T_APP_LIFE=1); launch; finish 8
check "N1c: settings that cannot be read: a quit still finishes and allows idle" '[ $code = 0 ] && [ $(count "qs enable") = 1 ]'
fi
if want N1d; then
begin N1d; nightfold; printf '[General]\nnightBlackAt=0.3\n' > "$C/config/picture-frame/frame.conf"; with_ready; launch; ready; term; finish 6
check "N1d: nightBlackAt 0.3: brightness to the floor, 55 %" '[ "$(cat "$C/bl/brightness")" = 550 ]'

fi
# the launcher's run mode execs the supervisor
if want T0; then
begin T0; with_ready
env -i HOME="$C/home" PATH="$B:/usr/bin:/bin" XDG_STATE_HOME="$C/state" XDG_CONFIG_HOME="$C/config" XDG_RUNTIME_DIR="$C/run" \
    T_CALLS="$C/calls" T_IDS="$C/ids" T_SHELLDIR="$C/shell" T_HELPERDIR="$C/helper" T_REAL_HELPER="$app/shell-awake" \
    FRAME_AWAKE_HELPER="$B/helper" FRAME_VERIFY_AT="100,200" FRAME_TERM_GRACE=3 FRAME_TEST_READY="$C/ready" \
    "$app/picture-frame" run > "$C/out" 2> "$C/err" &
pid=$!; read -r line < /proc/$pid/stat; rest=${line##*) }; set -- $rest; echo "$pid ${20}" >> "$C/ids"
ready; comm=$(cat /proc/$pid/comm 2>/dev/null); term; finish 6
check "T0: picture-frame run execs the supervisor (same process), which starts the app with its arguments and stops it on TERM" \
      '[ "$comm" = python3 ] && grep -q "app start .*photos=" "$C/calls" && [ $code = 0 ] && [ $(count "app got TERM") = 1 ] && none_left'

fi
# the unit
if want U0; then
unit="$app/units/picture-frame.service"
check "U0: the shipped unit stops with KillMode=mixed and TimeoutStopSec=90" \
      'grep -qx "KillMode=mixed" "$unit" && grep -qx "TimeoutStopSec=90" "$unit"'
fi
