#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# The shipped unit under the real systemd (tablet only, user units): the
# frame's own unit file is copied under a test name with only ExecStart and
# EnvironmentFile replaced, so KillMode, the stop timeout and Restart are
# the shipped ones. The supervisor runs with a stand-in app and a stand-in
# helper that only waits (the real shell is never asked; HOME and the XDG
# folders are the test's own).
#   U1a stop while the app runs: the app gets TERM (from the supervisor) and
#       ends, the unit ends inactive, nothing is left in its cgroup
#   U1b stop during a slow hold: the hold runs to its end (systemd TERMs only
#       the supervisor, KillMode=mixed), the app never starts, inactive and
#       nothing left
# usage: unit-u1-test.sh <app folder>
app=$(cd "${1:?usage: unit-u1-test.sh <app folder>}" && pwd) || exit 1
unit_src="$app/units/picture-frame.service"
mkdir -p "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}"
T=$(mktemp -d "${FRAME_TEST_DIR:-${TMPDIR:-/tmp}}/unit-u1.XXXXXX") || exit 1
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
name="claude-u1-$$-$RANDOM"
units="$HOME/.config/systemd/user"
SLEEP=$(command -v sleep)

cat > "$T/app" <<STUB
#!/bin/bash
echo "app start" >> "$T/calls"
trap 'echo "app got TERM" >> "$T/calls"; exit 0' TERM
echo "app ready" >> "$T/calls"
# it waits without a child (bash runs the TERM trap during read -t)
mkfifo "$T/app-wait.\$\$"; exec 3<> "$T/app-wait.\$\$"
read -t 600 -u 3
STUB
cat > "$T/helper" <<STUB
#!/bin/bash
echo "helper \$1 start" >> "$T/calls"
[ "\$1" = hold ] && [ -e "$T/slow-hold" ] && $SLEEP 3
echo "helper \$1 done" >> "$T/calls"
exit 0
STUB
chmod +x "$T/app" "$T/helper"
mkdir -p "$T/home" "$T/state" "$T/config"
cat > "$T/env" <<ENV
HOME=$T/home
XDG_STATE_HOME=$T/state
XDG_CONFIG_HOME=$T/config
FRAME_AWAKE_HELPER=$T/helper
FRAME_VERIFY_AT=100,200
FRAME_TERM_GRACE=3
ENV
mkdir -p "$units"
sed -e "s|^ExecStart=.*|ExecStart=/usr/bin/python3 $app/frame-supervise.py --backlight \"\" --settings $T/none -- $T/app|" \
    -e "s|^EnvironmentFile=.*|EnvironmentFile=$T/env|" "$unit_src" > "$units/$name.service"

cleanup() {
    systemctl --user stop "$name.service" 2>/dev/null
    systemctl --user reset-failed "$name.service" 2>/dev/null
    local trash="$HOME/.local/share/Trash"
    mkdir -p "$trash/files" "$trash/info"
    if [ -f "$units/$name.service" ]; then
        mv "$units/$name.service" "$trash/files/$name.service" &&
            printf '[Trash Info]\nPath=%s\nDeletionDate=%s\n' "$units/$name.service" "$(date +%Y-%m-%dT%H:%M:%S)" \
                > "$trash/info/$name.service.trashinfo"
    fi
    systemctl --user daemon-reload
}
trap cleanup EXIT
systemctl --user daemon-reload

check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1  | calls: $(tr '\n' ';' < "$T/calls" 2>/dev/null) state: $(systemctl --user is-active "$name.service")"; fi; }
until_or() { local end=$((SECONDS + $1)); until eval "$2"; do [ $SECONDS -ge $end ] && return 1; "$SLEEP" 0.1; done; }
count() { grep -c -F -- "$1" "$T/calls" 2>/dev/null; }
# the unit's cgroup, as seen while it runs; empty_cgroup: no process left in it
# (cgroup.procs reads as size 0 even with processes in it: read what it holds)
cgroup=
seen_cgroup() { cgroup=$(systemctl --user show -p ControlGroup --value "$name.service"); [ -n "$cgroup" ]; }
empty_cgroup() {
    [ -n "$cgroup" ] || return 1
    [ ! -e "/sys/fs/cgroup$cgroup/cgroup.procs" ] || [ -z "$(cat "/sys/fs/cgroup$cgroup/cgroup.procs" 2>/dev/null)" ]
}

: > "$T/calls"
check "U1-: the test unit carries the shipped stop settings" \
      'grep -qx "KillMode=mixed" "$units/$name.service" && grep -qx "TimeoutStopSec=90" "$units/$name.service"'

: > "$T/calls"
systemctl --user start "$name.service"
until_or 10 '[ "$(count "app ready")" = 1 ]'
seen_cgroup
systemctl --user stop "$name.service"
check "U1a: a stop while the app runs: the app gets TERM and ends, the unit is inactive, its cgroup empty" \
      '[ "$(count "app got TERM")" = 1 ] && [ "$(systemctl --user is-active "$name.service")" = inactive ] && empty_cgroup'

: > "$T/calls"; : > "$T/slow-hold"
systemctl --user start "$name.service"
until_or 10 '[ "$(count "helper hold start")" = 1 ]'
seen_cgroup
systemctl --user stop "$name.service"
check "U1b: a stop during a slow hold: the hold runs to its end, the app never starts, inactive, cgroup empty" \
      '[ "$(count "helper hold done")" = 1 ] && [ "$(count "app start")" = 0 ] && [ "$(systemctl --user is-active "$name.service")" = inactive ] && empty_cgroup'
