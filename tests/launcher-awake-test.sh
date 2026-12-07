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
# How this test treats processes (one rule, checked by
# supervise-inventory-test.py where it can be):
# - A process is known by "<pid> <starttime> <tag>", written by the process
#   itself while it runs (rec), never read from /proc by number from outside.
# - Everything about a process is read while holding a pidfd for it, and
#   counts only if the pidfd shows it still alive after the reads (so the
#   number was not reused in between): ids.py hold.
# - Every signal goes through that pidfd (ids.py signal), after the start
#   time matches. Stand-ins signal no other process; the app waits without a
#   child (read -t on a fifo of its own). Only a process signalling itself
#   ($$) is left as it is.
# - Every process of a case carries T_CASE=<its folder> in its environment:
#   leftovers are found by that, written down or not, and the clean-up scans
#   again until a scan finds none (a child forked during it is caught).
# - No check races a deadline or a queued write: "still running" is probed
#   at least 1.5 s before the deadline, in one probe; "gone" or "done" is
#   polled with a bound; a state that queued writes may still change is read
#   only after every queued write is applied (writes_done).
# Linux only (pidfd).
# usage: launcher-awake-test.sh <app folder>
# CASES="T1 T5 …" runs only those cases (the guard-removal sweep uses it).
app=$(cd "${1:?usage: launcher-awake-test.sh <app folder>}" && pwd) || exit 1
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/supervise.XXXXXX") || exit 1
B="$T/bin"; mkdir -p "$B"
SLEEP=$(PATH=/usr/bin:/bin command -v sleep) || { echo "FAIL no sleep"; exit 1; }

# rec: the identity of the process that runs it, for leftovers and the clean-up
REC='rec() { local line rest; read -r line < /proc/$$/stat; rest=${line##*) }; set -- $rest; echo "$$ ${20} ${TAG:-x}" >> "$T_IDS"; }'

cat > "$B/qml6" <<STUB
#!/bin/bash
$REC
TAG=app rec
echo "app start \$EPOCHREALTIME \$*" >> "\$T_CALLS"
if [ -n "\$T_APP_IGNORE_TERM" ]; then trap '' TERM; echo "app ignoring TERM" >> "\$T_CALLS"; exec $SLEEP 600; fi
s=
trap 'echo "app got TERM \$EPOCHREALTIME" >> "\$T_CALLS"; exit 0' TERM
echo "app ready" >> "\$T_CALLS"
if [ -n "\$T_APP_QUICK" ]; then echo "app exit \$EPOCHREALTIME" >> "\$T_CALLS"; exit "\${T_APP_CODE:-0}"; fi
# it waits without a child: bash runs the TERM trap during read -t
mkfifo "\$T_CALLS.app-wait.\$\$"; exec 3<> "\$T_CALLS.app-wait.\$\$"
read -t "\${T_APP_LIFE:-600}" -u 3
echo "app exit \$EPOCHREALTIME" >> "\$T_CALLS"
[ -n "\$T_APP_SEGV" ] && kill -SEGV \$\$  # itself only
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
    TAG=writer rec; $SLEEP "\$3"; apply "\$2"; exit 0
fi
TAG=qs rec
queue() {
    echo "queue \$1 \$EPOCHREALTIME" >> "\$T_CALLS"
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
TAG=helper rec
mode=\$1
behaviour=\$(cat "\$T_HELPERDIR/\$mode" 2>/dev/null || echo real)
descendant() { bash -c '$REC; TAG=desc rec; exec $SLEEP 600' & }
case \$behaviour in
real) exec "\$T_REAL_HELPER" "\$@" ;;
stall) descendant; echo "helper \$mode stall \$EPOCHREALTIME" >> "\$T_CALLS"; exec $SLEEP 600 ;;
quick) descendant; echo "helper \$mode quick \$EPOCHREALTIME" >> "\$T_CALLS"; $SLEEP 0.2; exit 0 ;;
esac
STUB
# The old fallback must never be used any more: the stand-in only writes down a call.
cat > "$B/omarchy-toggle-idle" <<'STUB'
#!/bin/sh
echo "toggle $*" >> "$T_CALLS"
exit 1
STUB
chmod +x "$B/qml6" "$B/qs" "$B/helper" "$B/omarchy-toggle-idle"

# The identity tools (ids.py), every one through ids.py hold:
#   left <case folder>          processes of that case still alive (by T_CASE)
#   alive <ids file> <tag>...   how many written-down processes of each tag are alive
#   is <pid> <start>            exit 0 if that process is alive
#   comm <pid> <start>          its command name
#   signal <pid> <start> <SIG>  the signal through the pidfd, if it is that process
#   clean <folder>              KILL every process whose T_CASE is that folder or
#                               lies in it, scanning again until a scan finds none
cat > "$T/ids.py" <<'PY'
import os, select, signal, sys, time
def case_of(pid):
    try:
        with open("/proc/%s/environ" % pid, "rb") as handle:
            for item in handle.read().split(b"\0"):
                if item.startswith(b"T_CASE="):
                    return item[7:].decode(errors="replace")
    except OSError:
        pass
    return None
def hold(pid):
    """(pidfd, start, case) for pid, read while holding the pidfd and only if
    it is still alive afterwards; None if gone, exited or unreadable."""
    try:
        fd = os.pidfd_open(int(pid))
    except (OSError, ValueError):
        return None
    try:
        with open("/proc/%s/stat" % pid) as handle:
            start = handle.read().rsplit(")", 1)[1].split()[19]
        case = case_of(pid)
        if select.select([fd], [], [], 0)[0]:
            raise OSError("exited")
        return fd, start, case
    except (OSError, IndexError, ValueError):
        os.close(fd)
        return None
def scan(match):
    for pid in os.listdir("/proc"):
        if not pid.isdigit() or int(pid) == os.getpid():
            continue
        first = case_of(pid)
        if first is None or not match(first):
            continue
        held = hold(pid)
        if held and held[2] is not None and match(held[2]):
            yield pid, held[0]
        elif held:
            os.close(held[0])
mode = sys.argv[1]
if mode == "left":
    left = []
    for pid, fd in scan(lambda case: case == sys.argv[2]):
        left.append(pid)
        os.close(fd)
    print(" ".join(left))
    sys.exit(1 if left else 0)
if mode == "alive":
    records = [line.split() for line in open(sys.argv[2]).read().split("\n")]
    counts = []
    for tag in sys.argv[3:]:
        count = 0
        for parts in records:
            if len(parts) == 3 and parts[2] == tag:
                held = hold(parts[0])
                if held:
                    count += held[1] == parts[1]
                    os.close(held[0])
        counts.append(str(count))
    print(" ".join(counts))
if mode in ("is", "signal", "comm"):
    held = hold(sys.argv[2])
    if not held or held[1] != sys.argv[3]:
        sys.exit(1)
    try:
        if mode == "comm":
            with open("/proc/%s/comm" % sys.argv[2]) as handle:
                name = handle.read().strip()
            if select.select([held[0]], [], [], 0)[0]:
                sys.exit(1)
            print(name)
        if mode == "signal":
            signal.pidfd_send_signal(held[0], getattr(signal, "SIG" + sys.argv[4]))
    except OSError:
        sys.exit(1)
    finally:
        os.close(held[0])
if mode == "clean":
    root = sys.argv[2]
    for round in range(200):
        found = list(scan(lambda case: case == root or case.startswith(root + "/")))
        for pid, fd in found:
            try:
                signal.pidfd_send_signal(fd, signal.SIGKILL)
            except OSError:
                pass
            os.close(fd)
        if not found:
            break
        time.sleep(0.02)
PY
cleanup() { python3 "$T/ids.py" clean "$T" 2>/dev/null; }
trap cleanup EXIT
trap 'exit 1' INT TERM

now() { echo "$EPOCHREALTIME"; }
# within <from> <to> <seconds>: to - from <= seconds
within() { awk -v a="$1" -v b="$2" -v s="$3" 'BEGIN { exit !(b - a <= s) }'; }
at_least() { awk -v a="$1" -v b="$2" -v s="$3" 'BEGIN { exit !(b - a >= s) }'; }
until_or() { local end=$((SECONDS + $1)); until eval "$2"; do [ $SECONDS -ge $end ] && return 1; "$SLEEP" 0.05; done; }
gone() { ! python3 "$T/ids.py" is "$pid" "$pid_start"; }

# begin <case>: a fresh case folder; the case's settings are reset
begin() {
    C="$T/$1"; mkdir -p "$C/home" "$C/state/picture-frame" "$C/config/picture-frame" "$C/shell" "$C/helper" "$C/run"
    chmod 700 "$C/run"; : > "$C/calls"; : > "$C/ids"; echo false > "$C/shell/state"
    verify_at="100,200"; grace=3; hold_dl=30; verify_dl=15; allow_dl=15; backlight=""; helper="$B/helper"
    app_env=(); hooks=(); code=; pid=; ended=; gate_missed=no
}
# launch: the supervisor in the background, the app being the qml6 stand-in
launch() {
    env -i T_CASE="$C" HOME="$C/home" PATH="$B:/usr/bin:/bin" XDG_STATE_HOME="$C/state" XDG_CONFIG_HOME="$C/config" \
        XDG_RUNTIME_DIR="$C/run" T_CALLS="$C/calls" T_IDS="$C/ids" T_SHELLDIR="$C/shell" T_HELPERDIR="$C/helper" \
        T_REAL_HELPER="$app/shell-awake" FRAME_AWAKE_HELPER="$helper" FRAME_VERIFY_AT="$verify_at" \
        FRAME_TERM_GRACE="$grace" FRAME_HOLD_DEADLINE="$hold_dl" FRAME_VERIFY_DEADLINE="$verify_dl" \
        FRAME_ALLOW_DEADLINE="$allow_dl" "${app_env[@]}" "${hooks[@]}" \
        bash -c "$REC"'; TAG=supervisor rec; exec "$@"' supervisor \
        python3 "$app/frame-supervise.py" --backlight "$backlight" --settings "$C/config/picture-frame/frame.conf" \
        -- "$B/qml6" "photos=$C/photos" > "$C/out" 2> "$C/err" &
    pid=$!
    t0=$(now)
    known supervisor
}
# known <tag>: pid_start from the record the process $pid wrote itself
# (the pattern is built here: until_or's eval would read $1 as its own argument)
known() {
    local pattern="^$pid [0-9]* $1\$"
    until_or 5 "grep -q '$pattern' '$C/ids'" || { echo "FAIL $1 $pid wrote no record"; pid_start=none; return 1; }
    pid_start=$(grep "$pattern" "$C/ids" | head -1 | awk '{ print $2 }')
}
# send <SIG>: to the supervisor, through a pidfd (ids.py signal)
send() { python3 "$T/ids.py" signal "$pid" "$pid_start" "$1"; }
term() { send TERM; t_term=$(now); }
# finish <seconds>: waits for the supervisor to end; ended=yes|no, code, t_end
finish() {
    if [ "$pid_start" = none ]; then
        python3 "$T/ids.py" clean "$C"; ended=no; t_end=$(now); wait "$pid"; code=$?; return
    fi
    if until_or "$1" gone; then ended=yes; else ended=no; send KILL; fi
    t_end=$(now)
    wait "$pid"; code=$?
}
calls() { tr '\n' ';' < "$C/calls"; }
count() { grep -c -F -- "$1" "$C/calls"; }
first() { grep -F -- "$1" "$C/calls" | head -1 | awk '{ print $NF }'; }
marked() { [ -f "$C/home/.local/state/omarchy/indicators/stay-awake" ]; }
state() { cat "$C/shell/state"; }
none_left() { python3 "$T/ids.py" left "$C" > "$C/left"; }
alive() { python3 "$T/ids.py" alive "$C/ids" "$@"; }
# writes_done: every write the qs stand-in queued has been applied (or failed)
writes_done() { [ "$(count "queue ")" = "$(grep -c '^write ' "$C/calls")" ]; }
# at_gate: the supervisor waits at its test gate (FRAME_TEST_GATE*)
at_gate() { until_or 5 "[ -e '$C/gate.reached' ]"; }
# gate_then_term: TERM while the supervisor waits at the gate, then open the
# gate (its handler has run before the gate's open is retried). If it never
# reaches the gate, the case is ended by its marker: writing to a fifo nobody
# opens would block for ever.
gate_then_term() {
    if at_gate; then term; echo go > "$C/gate"; else gate_missed=yes; python3 "$T/ids.py" clean "$C"; fi
}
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
      '[ $ended = yes ] && [ $code = 0 ] && [ $(count "qs disable") = 1 ] && [ $(count "qs enable") = 1 ] && [ "$(state)" = false ] && ! marked && [ $(count "toggle") = 0 ] && none_left'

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
"$SLEEP" 1.5; still=$(alive app)
finish 6
check "T5: the app ignores TERM: still there 1.5 s after it, KILLed by 4 s (grace 3 s); exit 0" \
      '[ "$still" = 1 ] && [ $ended = yes ] && [ $code = 0 ] && within $t_term $t_end 4 && at_least $t_term $t_end 2.9 && none_left'

fi
if want T6; then
begin T6; with_ready; app_env=(T_APP_IGNORE_TERM=1); launch; ready; until_or 5 '[ $(count "app ignoring TERM") = 1 ]'; term; t_first=$t_term
"$SLEEP" 1.5; send TERM
finish 8
check "T6: a second TERM at 1.5 s: KILL still by 4 s after the first TERM (the grace is not restarted)" \
      '[ $ended = yes ] && [ $code = 0 ] && within $t_first $t_end 4 && none_left'

fi
if want T7; then
begin T7; echo stall > "$C/helper/hold"; hold_dl=3; verify_at="1"; with_ready; launch
"$SLEEP" 1.5; both_15=$(alive helper desc)
ready; t_ready=$(now)
# (the verification at 1 s is due as the app starts, the hold having taken 3 s;
# then no helper and no descendant of either group may stay alive)
until_or 10 '[ $(count "helper hold stall") -ge 2 ]'; until_or 8 '[ "$(alive helper desc)" = "0 0" ]'
check "T7: a stalling hold helper (with a descendant) runs until its deadline (3 s), then its whole group is KILLed; the app starts; the due verification fails and its repair hold is KILLed too; no file write" \
      '[ "$both_15" = "1 1" ] && started && ! within $t0 $t_ready 2.9 && within $t0 $t_ready 4.5 && [ $(count "helper hold stall") = 2 ] && [ $(alive helper) = 0 ] && [ $(alive desc) = 0 ] && ! marked && [ $(count "app got TERM") = 0 ]'
term; finish 6

fi
if want T8; then
begin T8; echo stall > "$C/helper/allow"; allow_dl=3; app_env=(T_APP_LIFE=1); launch
until_or 5 '[ $(count "helper allow stall") = 1 ]'; t_allow=$(first "helper allow stall")
"$SLEEP" 1.5; both_allow=$(alive helper desc)
finish 8
check "T8: a stalling allow helper at a quit is KILLed at its deadline (3 s): mark kept, stderr says so, exit 0, nothing left" \
      '[ "$both_allow" = "1 1" ] && [ $ended = yes ] && [ $code = 0 ] && within $t_allow $t_end 4 && marked && grep -q "allow failed" "$C/err" && none_left'

fi
if want T9a; then
begin T9a; : > "$C/shell/absent"; with_ready; launch; ready
check "T9a: no shell running at the start: the frame creates the mark file itself (not through the old fallback)" 'marked && started && [ $(count "toggle") = 0 ]'
term; finish 6

fi
if want T9b; then
begin T9b; app_env=(T_APP_LIFE=2); launch
until_or 5 'marked'; : > "$C/shell/absent"
finish 8
check "T9b: no shell running at a quit on purpose: the frame removes the mark file itself; exit 0" \
      '[ $code = 0 ] && ! marked && [ $(count "qs enable") = 1 ] && [ $(count "toggle") = 0 ] && none_left'

fi
if want T11; then
begin T11; app_env=(T_APP_QUICK=1); hooks=(FRAME_TEST_P2_AFTER_EXIT=1); launch; finish 10
check "T11: the app ends before its pidfd is taken (a zombie then): ended by itself, status 0, idle allowed" \
      '[ $code = 0 ] && [ $(count "qs enable") = 1 ] && ! marked'

fi
if want T12; then
begin T12; echo x > "$C/state/picture-frame/night"
env -i T_CASE="$C" HOME="$C/home" PATH="$B:/usr/bin:/bin" XDG_STATE_HOME="$C/state" XDG_CONFIG_HOME="$C/config" T_CALLS="$C/calls" \
    T_IDS="$C/ids" T_SHELLDIR="$C/shell" T_HELPERDIR="$C/helper" T_REAL_HELPER="$app/shell-awake" FRAME_AWAKE_HELPER="$B/helper" \
    python3 "$app/frame-supervise.py" --backlight "" --settings "$C/none" -- "$C/no-such-app" > "$C/out" 2> "$C/err"
code=$?; ended=yes
check "T12: the app cannot be started: exit 127, the night marker emptied, the mark kept from the hold" \
      '[ $code = 127 ] && [ ! -s "$C/state/picture-frame/night" ] && marked'

fi
if want T14a; then
begin T14a; mkfifo "$C/gate"; hooks=(FRAME_TEST_GATE="$C/gate"); app_env=(T_APP_LIFE=1); launch
gate_then_term; finish 6
check "T14a: a stop known at the commit point: no allow, mark kept, exit 0" \
      '[ $gate_missed = no ] && [ $code = 0 ] && [ $(count "qs enable") = 0 ] && marked && none_left'

fi
if want T14b; then
begin T14b; mkfifo "$C/gate"; hooks=(FRAME_TEST_GATE_F="$C/gate"); app_env=(T_APP_LIFE=1 T_APP_CODE=3); launch
gate_then_term; finish 6
check "T14b: the app ends with 3 and a stop comes before f's check: exit 0, not 3; mark kept" \
      '[ $gate_missed = no ] && [ $code = 0 ] && marked && none_left'

fi
if want T15; then
begin T15; echo 2 > "$C/shell/slow-enable"; app_env=(T_APP_LIFE=1); launch
until_or 5 '[ $(count "qs enable") = 1 ]'; term; finish 8
check "T15: TERM during the allow (after the commit point): the allow completes, mark removed, exit 0" \
      '[ $code = 0 ] && [ $(count "write remove") = 1 ] && ! marked && none_left'

fi
if want T16; then
begin T16; echo quick > "$C/helper/hold"; with_ready; launch; ready; until_or 3 '[ "$(alive helper desc)" = "0 0" ]'
check "T16: a hold helper that ends at once leaving a descendant: the descendant is gone (its group KILLed on every exit)" \
      '[ $(count "helper hold quick") = 1 ] && [ "$(alive helper desc)" = "0 0" ]'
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
begin T17d; echo stall > "$C/helper/hold"; hooks=(FRAME_TEST_FAIL=helper-after-H1f); with_ready; launch; ready; until_or 3 '[ "$(alive helper desc)" = "0 0" ]'
check "T17d: injected failure after the helper's pidfd: helper and descendant gone, the app runs on" \
      'started && [ $(count "app got TERM") = 0 ] && [ "$(alive helper desc)" = "0 0" ]'
term; finish 6

fi
if want T17e; then
begin T17e; echo stall > "$C/helper/hold"; hooks=(FRAME_TEST_FAIL=helper-pidfd); with_ready; launch; ready; until_or 3 '[ "$(alive helper desc)" = "0 0" ]'
check "T17e: injected failure at the helper's pidfd: helper and descendant gone, the app runs on" \
      'started && [ "$(alive helper desc)" = "0 0" ]'
term; finish 6

fi
if want T17f; then
begin T17f; echo x > "$C/state/picture-frame/night"; hooks=(FRAME_TEST_FAIL=hold); launch; finish 6
check "T17f: injected failure in the hold: night marker emptied, exit 1, the app never started" \
      '[ $code = 1 ] && [ ! -s "$C/state/picture-frame/night" ] && ! started'

fi
if want T18; then
begin T18; echo 1 > "$C/shell/delay"; app_env=(T_APP_LIFE=1); launch; finish 8; first_code=$code
app_env=(); with_ready; launch; ready; until_or 8 writes_done
check "T18: a quit, then a start at once, the shell writing 1 s late: after the second start the mark is there and the shell stays awake" \
      '[ $first_code = 0 ] && marked && [ "$(state)" = true ]'
term; finish 6

fi
if want T20; then
begin T20; : > "$C/shell/refuse-disable"; verify_at="1,2"; with_ready; launch; ready; until_or 10 '[ $(count "qs disable") -ge 3 ]'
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
begin T23; echo 3 > "$C/shell/slow-disable"; with_ready; launch; until_or 5 '[ $(count "qs disable") = 1 ]'; term; finish 8
check "T23: a stop during a slow hold: the hold completes, the app never starts (the supervisor never reaches RUN), exit 0" \
      '[ $code = 0 ] && [ ! -e "$C/ready" ] && ! started && [ $(count "write create") = 1 ] && none_left'

fi
if want T24; then
begin T24; echo 1 > "$C/shell/delay"; mkdir -p "$C/home/.local/state/omarchy/indicators"; : > "$C/home/.local/state/omarchy/indicators/stay-awake"
env T_CASE="$C" HOME="$C/home" T_CALLS="$C/calls" T_IDS="$C/ids" T_SHELLDIR="$C/shell" "$B/qs" -p x ipc call idle enable > /dev/null
: > "$C/shell/fail-create-once"; verify_at="2,30"; with_ready; launch; ready
until_or 10 '[ $(count "qs disable") -ge 2 ] && writes_done'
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
begin T31a; helper="$C/no-such-helper"; verify_at="1"; with_ready; launch; ready
until_or 8 '[ $(grep -c "hold: the helper could not be started" "$C/err") -ge 2 ]'
check "T31a: the helper cannot be started at the hold, nor for the verification and its repair: the app still starts and runs on, stderr says so for each" \
      'started && [ $(count "app got TERM") = 0 ] && grep -q "hold: the helper could not be started" "$C/err" && grep -q "verify: the helper could not be started" "$C/err" && [ $(grep -c "hold: the helper could not be started" "$C/err") = 2 ]'
term; finish 6

fi
if want T31b; then
begin T31b; cp "$B/helper" "$C/helper-exe"; helper="$C/helper-exe"; app_env=(T_APP_LIFE=2); with_ready; launch; ready; chmod -x "$C/helper-exe"; finish 8
check "T31b: the helper cannot be started at a quit's allow: exit 0, mark kept, stderr" \
      '[ $code = 0 ] && marked && grep -q "could not be started" "$C/err" && none_left'

fi
if want T32; then
begin T32; verify_at="1.5,30"; with_ready; launch; ready; : > "$C/shell/absent"; rm -f "$C/home/.local/state/omarchy/indicators/stay-awake"; until_or 8 marked
check "T32: no shell while the app runs, the mark gone: the next verification creates the file; the app runs on" \
      'marked && [ $(count "app got TERM") = 0 ] && [ $(count "app exit") = 0 ]'
term; finish 6

fi
if want T35; then
begin T35; verify_at="1.5"; with_ready; launch; ready; rm -f "$C/home/.local/state/omarchy/indicators/stay-awake"
: > "$C/shell/status-says-false"; : > "$C/shell/absent-after-status"; until_or 8 'marked && [ $(count "qs disable") -ge 2 ]'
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
if want N1c2; then
begin N1c2; nightfold; mkdir -p "$C/config/picture-frame/frame.conf"; with_ready; launch; ready; term; finish 6
check "N1c2: settings that cannot be read: a stop still finishes, the night marker emptied" '[ $ended = yes ] && [ $code = 0 ] && [ ! -s "$C/state/picture-frame/night" ]'
fi
if want N1d; then
begin N1d; nightfold; printf '[General]\nnightBlackAt=0.3\n' > "$C/config/picture-frame/frame.conf"; with_ready; launch; ready; term; finish 6
check "N1d: nightBlackAt 0.3: brightness to the floor, 55 %" '[ "$(cat "$C/bl/brightness")" = 550 ]'

fi
# the launcher's run mode execs the supervisor
if want T0; then
begin T0; with_ready
env -i T_CASE="$C" HOME="$C/home" PATH="$B:/usr/bin:/bin" XDG_STATE_HOME="$C/state" XDG_CONFIG_HOME="$C/config" XDG_RUNTIME_DIR="$C/run" \
    T_CALLS="$C/calls" T_IDS="$C/ids" T_SHELLDIR="$C/shell" T_HELPERDIR="$C/helper" T_REAL_HELPER="$app/shell-awake" \
    FRAME_AWAKE_HELPER="$B/helper" FRAME_VERIFY_AT="100,200" FRAME_TERM_GRACE=3 FRAME_TEST_READY="$C/ready" \
    bash -c "$REC"'; TAG=supervisor rec; exec "$@"' supervisor "$app/picture-frame" run > "$C/out" 2> "$C/err" &
pid=$!; known supervisor
ready; comm=$(python3 "$T/ids.py" comm "$pid" "$pid_start"); term; finish 6
check "T0: picture-frame run execs the supervisor (same process), which starts the app with its arguments and stops it on TERM" \
      '[ "$comm" = python3 ] && grep -q "app start .*photos=" "$C/calls" && [ $code = 0 ] && [ $(count "app got TERM") = 1 ] && none_left'

fi
# the unit
if want U0; then
unit="$app/units/picture-frame.service"
check "U0: the shipped unit stops with KillMode=mixed and TimeoutStopSec=90" \
      'grep -qx "KillMode=mixed" "$unit" && grep -qx "TimeoutStopSec=90" "$unit"'
fi

# the harness itself: the leftover scan finds a process that wrote nothing
# down (only its environment carries the case), and the signal path ends it
if want Z1; then
begin Z1
env T_CASE="$C" "$SLEEP" 30 &
z=$!
if until_or 3 '! none_left'; then seen_left=yes; else seen_left=no; fi
python3 "$T/ids.py" clean "$C"; wait "$z" 2>/dev/null
check "Z1: the leftover scan sees a process that wrote nothing down, and the clean-up ends it" \
      '[ $seen_left = yes ] && none_left'
fi
if want Z2; then
# a case process that keeps forking: the clean-up scans again until none is left
begin Z2
env T_CASE="$C" bash -c 'for i in $(seq 1 400); do '"$SLEEP"' 30 & '"$SLEEP"' 0.01; done; wait' &
z=$!
until_or 3 '[ $(python3 "$T/ids.py" left "$C" | wc -w) -ge 10 ]'; forked=$(python3 "$T/ids.py" left "$C" | wc -w)
python3 "$T/ids.py" clean "$C"; wait "$z" 2>/dev/null
check "Z2: a process forking during the clean-up: the clean-up scans again until none of the case is left" \
      '[ "$forked" -ge 10 ] && none_left'
fi
