#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Sent by install.sh and run on the tablet before any file there changes
# (`bash -s`, not installed). It stops the self-test's timer and services, so
# that no run of an older version goes on while its files are replaced.
#
# What the user manager knows decides, not where unit files lie:
#   - a unit it does not know and that does not run (a first install): skipped;
#   - any other (loaded, or still running after its file went): stopped.
# A stop that fails, or a user manager that does not answer, ends this with
# exit 1, and install.sh stops before its first file. SYSTEMCTL names a
# stand-in for the tests.
set -u
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
systemctl=${SYSTEMCTL:-systemctl}
status=0
for unit in picture-frame-selftest.timer picture-frame-selftest.service picture-frame-selftest-now.service; do
    load=$("$systemctl" --user show -p LoadState --value "$unit" 2> /dev/null) || load=
    active=$("$systemctl" --user show -p ActiveState --value "$unit" 2> /dev/null) || active=
    if [ -z "$load" ] || [ -z "$active" ]; then
        echo "quiesce: the user manager does not answer for $unit" >&2
        status=1
        continue
    fi
    if [ "$load" = not-found ] && [ "$active" = inactive ]; then
        continue
    fi
    if ! "$systemctl" --user stop "$unit"; then
        echo "quiesce: $unit could not be stopped" >&2
        status=1
    fi
done
exit "$status"
