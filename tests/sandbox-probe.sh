#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Run by sandbox-test.sh inside the self-test's sandbox (systemd-run under the
# unit's own lines): what the run could write, and what bounds it, as
# KEY=VALUE lines. It writes only names of this test run (MARKER, PROBE_HOME),
# and never over anything (noclobber).
set -o noclobber
: > "$PROBE_HOME/u1" 2> /dev/null && echo HOME_WRITE=yes || echo HOME_WRITE=no
: > "/run/user/$(id -u)/$MARKER-u1" 2> /dev/null && echo RUN_WRITE=yes || echo RUN_WRITE=no
for d in /tmp /var/tmp /dev/shm; do
    # the last mount at that place is the one in force
    echo "MOUNT $d $(findmnt -n -o FSTYPE,SIZE --mountpoint "$d" | tail -1 | tr -s ' ')"
done
: > "/tmp/$MARKER-u1" && echo TMP_WRITE=yes
writable=""
for d in / /etc /usr /var /var/lib /var/cache /var/log /srv /opt /mnt /media /run "/run/user/$(id -u)" \
    "$HOME" "$HOME/.cache" "$HOME/.config" "$HOME/.local/share" "$HOME/Pictures" "$HOME/Pictures/frame"; do
    [ -w "$d" ] && writable="$writable $d"
done
echo "WRITABLE=${writable# }"
python3 - << 'PY'
# Every mount at or under /home and /run/user that is not read-only. In
# mountinfo a later line for the same place covers an earlier one.
top = {}
for line in open("/proc/self/mountinfo"):
    fields = line.split()
    top[fields[4]] = fields[5].split(",")[0]
under = [place for place, first in top.items()
         if (place in ("/home", "/run/user") or place.startswith(("/home/", "/run/user/"))) and first != "ro"]
print("RW_UNDER_HOME=" + " ".join(sorted(under)))
PY
cg=/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)
echo "MEMORY_MAX=$(cat "$cg/memory.max")"
echo "SWAP_MAX=$(cat "$cg/memory.swap.max")"
echo "OOM=$(cat /proc/self/oom_score_adj)"
echo "CORE=$(ulimit -c)"
