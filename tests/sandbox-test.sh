#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The self-test's sandbox, on the tablet only (it needs the user's systemd;
# not in the night's groups and not in CI). Probes run with `systemd-run
# --user` under exactly the [Service] lines of the app's own unit files
# (units/picture-frame-selftest*.service), and under mutants of them that
# must fail:
#   U1  HOME and /run/user read-only, every mount under them too; /tmp,
#       /var/tmp, /dev/shm private tmpfs of their sizes; memory.max,
#       memory.swap.max 0, oom_score_adj 500, no core files; nothing else
#       writable (both units; seven mutants)
#   U2  a dry self-test passes inside, its summary in the journal, a write
#       into the real HOME fails, HOME as it was (mutant: without ProtectHome)
#   U3  SIGKILL to the main process only, and a stop: every child ends, one
#       deaf to SIGTERM too (mutant: KillMode=process leaves one)
#   U4  frame-selftest.py outside the sandbox: exit 7, nothing written
#   U5  a crash leaves no stored core (--calibrate also shows that without
#       LimitCORE=0 one would be stored; that stores one core, which
#       systemd-coredump keeps by its own rules)
# The tablet must be on mains power (U2 runs the self-test).
# usage: sandbox-test.sh <app folder> [--calibrate]
app=$(cd "${1:?usage: sandbox-test.sh <app folder> [--calibrate]}" && pwd) || exit 1
calibrate=${2:-}
here=$(cd "$(dirname "$0")" && pwd)
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
night=$app/units/picture-frame-selftest.service
now_unit=$app/units/picture-frame-selftest-now.service
tag=sbx-$$
probe_home="$HOME/.cache/frame-sandbox-probe-$$"      # the only place in HOME a probe may try to write
mkdir -p "$probe_home"

ok() { echo "ok   $*"; }
fail() { echo "FAIL $*"; }

# The [Service] lines of a unit file as -p arguments, without ExecStart and
# Type (systemd-run sets its own); "drop:Key" leaves one key out, "add:K=V"
# adds one line.
props() {
    local file=$1 change=${2:-}
    python3 - "$file" "$change" <<'PY'
import sys
path, change = sys.argv[1], sys.argv[2]
section, out = None, []
for raw in open(path):
    line = raw.strip()
    if line.startswith("["):
        section = line
        continue
    if section != "[Service]" or not line or line.startswith("#") or "=" not in line:
        continue
    key = line.split("=", 1)[0]
    if key in ("ExecStart", "Type") or change == "drop:" + key:
        continue
    out.append(line)
if change.startswith("add:"):
    out.append(change[4:])
print("\0".join("-p\0" + line for line in out), end="")
PY
}

# Runs a command under the properties: its stdout, then "EXIT=<code>".
under() {
    local file=$1 change=$2; shift 2
    local args=()
    while IFS= read -r -d '' item; do args+=("$item"); done < <(props "$file" "$change"; printf '\0')
    systemd-run --user --quiet --wait --pipe --collect "${args[@]}" -E "PROBE_HOME=$probe_home" "$@" 2>&1
    echo "EXIT=$?"
}

# ---- U1: what the run can write and what bounds it ----
# Every name a probe writes is this run's own ($tag), written with noclobber:
# a probe never overwrites anything, and the cleanup removes only these names.
marker=frame-sandbox-$tag
u1_check() {  # output → "" when all holds, else what does not
    python3 - "$1" <<'PY'
import sys
out = sys.argv[1]
values = dict(line.split("=", 1) for line in out.splitlines() if "=" in line and not line.startswith("MOUNT"))
mounts = {line.split()[1]: " ".join(line.split()[2:]) for line in out.splitlines() if line.startswith("MOUNT ")}
want = {"HOME_WRITE": "no", "RUN_WRITE": "no", "TMP_WRITE": "yes", "WRITABLE": "", "RW_UNDER_HOME": "",
        "MEMORY_MAX": str(500 * 1024 * 1024), "SWAP_MAX": "0", "OOM": "500", "CORE": "0", "EXIT": "0"}
wrong = ["%s=%r" % (key, values.get(key)) for key, value in want.items() if values.get(key) != value]
for path, size in (("/tmp", "300M"), ("/var/tmp", "16M"), ("/dev/shm", "64M")):
    if mounts.get(path) != "tmpfs " + size:
        wrong.append("%s %r" % (path, mounts.get(path)))
print("; ".join(wrong))
PY
}
for unit in "$night" "$now_unit"; do
    out=$(under "$unit" "" -E "MARKER=$marker" bash "$here/sandbox-probe.sh")
    wrong=$(u1_check "$out")
    [ -z "$wrong" ] && ok "U1 $(basename "$unit"): HOME and /run/user read-only (every mount under them ro), nothing else writable, /tmp 300M /var/tmp 16M /dev/shm 64M private tmpfs, memory.max 500M, swap 0, oom_score_adj 500, no cores" \
        || fail "U1 $(basename "$unit"): $wrong"
done
[ -e "/tmp/$marker-u1" ] && fail "U1: the probe's /tmp marker is on the host's /tmp" || ok "U1: the probes' /tmp markers never reached the host's /tmp"
missed=""
for change in drop:ProtectHome drop:TemporaryFileSystem drop:MemoryMax drop:MemorySwapMax drop:OOMScoreAdjust drop:LimitCORE \
    "add:ReadWritePaths=$HOME/Pictures/frame"; do
    out=$(under "$night" "$change" -E "MARKER=$marker" bash "$here/sandbox-probe.sh")
    [ -n "$(u1_check "$out")" ] || missed="$missed $change"
done
# what the mutants could write: only this run's own names
for made in "$probe_home/u1" "/tmp/$marker-u1" "/run/user/$(id -u)/$marker-u1"; do
    [ -f "$made" ] && [ ! -s "$made" ] && rm -f -- "$made"
done
[ -z "$missed" ] && ok "U1m: each of the seven mutants (six lines dropped, a ReadWritePaths= on the photos added) fails U1" \
    || fail "U1m: mutants that pass U1:$missed"

# ---- U2: a dry self-test inside; a write into the real HOME fails ----
# Run as a unit of its own, read back from the journal, and HOME listed
# before and after (paths and times), without what the live frame, its sync
# and the desktop change on their own.
home_listing() {
    find "$HOME" -xdev \( -path "$HOME/.cache" -o -path "$HOME/.config/picture-frame" -o -path "$HOME/.local/state" \
        -o -path "$HOME/Pictures/frame" -o -path "$HOME/.local/share/recently-used.xbel" -o -path "$HOME/.config/pulse" \) \
        -prune -o -printf '%p %T@\n' 2>/dev/null | LC_ALL=C sort
}
u2() {  # change → the unit's journal, then "RESULT=<result>"
    local unit=$tag-u2-$RANDOM args=()
    while IFS= read -r -d '' item; do args+=("$item"); done < <(props "$night" "$1"; printf '\0')
    systemd-run --user --quiet --wait --collect --unit="$unit" "${args[@]}" -E "PROBE_HOME=$probe_home" \
        -E FRAME_SELFTEST_DRY=1 -E "FRAME_APP=$app" -E "FRAME_SELFTEST_TESTS=$here" bash -c '
set -o noclobber
: > "$PROBE_HOME/u2" 2>/dev/null && echo U2_WRITE=yes || echo U2_WRITE=no
exec python3 "$0" --now' "$app/frame-selftest.py" > /dev/null 2>&1
    echo "RESULT=$?"
    sleep 1
    journalctl --user -u "$unit" -o cat --no-pager 2>/dev/null
}
before=$(home_listing)
out=$(u2 "")
after=$(home_listing)
python3 - "$out" <<'PY' && u2_ok=1 || u2_ok=0
import json, re, sys
out = sys.argv[1]
found = re.findall(r"^self-test summary: (.*)$", out, re.M)
s = json.loads(found[-1]) if found else {}
fine = ("U2_WRITE=no" in out and "RESULT=0" in out and s.get("exit") == 0 and s.get("dry") is True
        and [g.get("result") for g in s.get("groups", [])] == ["ok"] and s.get("log") == "/tmp/frame-selftest/selftest.log")
sys.exit(0 if fine else 1)
PY
changed=$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep '^[<>]' | head -5)
[ "$u2_ok" = 1 ] && [ -z "$changed" ] && [ ! -e /tmp/frame-selftest ] && ok "U2: a dry self-test passes inside, its summary is in the journal, its write into HOME failed, HOME is as it was, nothing of it in the host's /tmp" \
    || fail "U2: $(printf '%s' "$out" | grep -E 'U2_WRITE|RESULT=|self-test: exit' | tr '\n' ' ') HOME changed: $changed"
out=$(u2 "drop:ProtectHome")
[ -f "$probe_home/u2" ] && [ ! -s "$probe_home/u2" ] && rm -f -- "$probe_home/u2"
case "$out" in *U2_WRITE=yes*) ok "U2m: without ProtectHome the write gets through (and the self-test refuses: $(printf '%s' "$out" | grep -c 'HOME is writable') refusal), so U2 fails" ;;
*) fail "U2m: without ProtectHome the write still failed: $(printf '%s' "$out" | head -3 | tr '\n' ' ')" ;; esac

# ---- U3: the main process killed, or the unit stopped: every child ends ----
u3_script='
sleep 300 &
a=$!
( trap "" TERM; exec sleep 301 ) &
b=$!
setsid sleep 302 &
c=$!
echo "READY $$ $a $b $c"
sleep 303
'
u3() {  # change, how (kill or stop) → "" when every process ended, else what is left
    local change=$1 how=$2 unit=$tag-u3-$RANDOM args=()
    while IFS= read -r -d '' item; do args+=("$item"); done < <(props "$night" "$change"; printf '\0')
    systemd-run --user --quiet --unit="$unit" "${args[@]}" bash -c "$u3_script" > /dev/null 2>&1
    local pids="" i
    for i in $(seq 1 50); do
        pids=$(journalctl --user -u "$unit" -o cat --no-pager 2>/dev/null | sed -n 's/^READY //p' | tail -1)
        [ -n "$pids" ] && break
        sleep 0.2
    done
    [ -n "$pids" ] || { echo "no READY line"; systemctl --user stop "$unit" 2>/dev/null; return; }
    if [ "$how" = kill ]; then
        systemctl --user kill --kill-whom=main -s SIGKILL "$unit"
    else
        systemctl --user stop "$unit"
    fi
    # Until the unit is through: after SIGKILL to the main process systemd
    # stops the rest (SIGTERM, then SIGKILL after its stop timeout, 90 s).
    local state
    for i in $(seq 1 130); do
        state=$(systemctl --user show -p ActiveState --value "$unit" 2>/dev/null)
        case $state in inactive | failed | "") break ;; esac
        sleep 1
    done
    sleep 1
    local left="" pid
    for pid in $pids; do [ -d "/proc/$pid" ] && left="$left $pid"; done
    for pid in $left; do kill -9 "$pid" 2>/dev/null; done        # the test's own, by number
    systemctl --user reset-failed "$unit" 2>/dev/null
    echo "${left# }"
}
left=$(u3 "" kill)
[ -z "$left" ] && ok "U3: SIGKILL to the main process only: the unit ended and every child with it, also one deaf to SIGTERM and one in a session of its own" \
    || fail "U3 kill: left: $left"
left=$(u3 "" stop)
[ -z "$left" ] && ok "U3s: the unit stopped mid-run: every process of it ended" || fail "U3 stop: left: $left"
left=$(u3 "add:KillMode=process" kill)
[ -n "$left" ] && ok "U3m: with KillMode=process children are left (then ended by number), so U3 fails" || fail "U3m: KillMode=process left nothing"

# ---- U4: outside the sandbox it refuses and writes nothing ----
before=$(ls -A "$HOME" | sort)
out=$(env -u FRAME_SELFTEST_UNSANDBOXED FRAME_SELFTEST_TESTS="$here" FRAME_APP="$app" python3 "$app/frame-selftest.py" --now 2>&1)
code=$?
after=$(ls -A "$HOME" | sort)
[ "$code" = 7 ] && [ "$before" = "$after" ] && [ ! -e /tmp/frame-selftest ] && ok "U4: outside the sandbox: exit 7, nothing new in HOME or /tmp" \
    || fail "U4: exit $code; HOME changed: $([ "$before" = "$after" ] && echo no || echo yes); $(printf '%s' "$out" | head -1)"

# ---- U5: a crash stores no core ----
cores() { ls /var/lib/systemd/coredump 2>/dev/null | wc -l; }
u5() {  # change → the number of stored cores it added
    local was now
    was=$(cores)
    under "$night" "$1" python3 -c 'import os, signal; os.kill(os.getpid(), signal.SIGSEGV)' > /dev/null
    sleep 5
    now=$(cores)
    echo $((now - was))
}
added=$(u5 "")
[ "$added" = 0 ] && ok "U5: a crash under the sandbox stores no core" || fail "U5: $added core(s) stored"
if [ "$calibrate" = --calibrate ]; then
    added=$(u5 "drop:LimitCORE")
    [ "$added" -gt 0 ] && ok "U5c: without LimitCORE=0 the same crash stores a core (calibration), so U5 can fail" \
        || fail "U5c: without LimitCORE=0 still no core: U5 proves nothing here"
fi
rmdir "$probe_home" 2>/dev/null
echo "test folder: none (probes ran in their own tmpfs; $probe_home removed)"
