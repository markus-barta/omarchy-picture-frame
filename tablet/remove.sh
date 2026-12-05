#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Take the picture frame out of this user's session again. No root.
# The photos (~/Pictures/frame) and the settings (~/.config/picture-frame)
# stay; the app folder and the face support are moved aside, not deleted.
set -eu
app="$HOME/.local/share/picture-frame"
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
autostart="${XDG_CONFIG_HOME:-$HOME/.config}/labwc/autostart"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

systemctl --user stop picture-frame.service picture-frame-sync.service picture-frame-faces.service \
    picture-frame-selftest.service picture-frame-selftest-now.service 2>/dev/null || true
systemctl --user disable --now picture-frame-sync.timer picture-frame-sync.path picture-frame-remote.service \
    picture-frame-selftest.timer 2>/dev/null || true
for unit in picture-frame.service picture-frame-sync.service picture-frame-sync.timer picture-frame-sync.path picture-frame-faces.service \
    picture-frame-remote.service picture-frame-selftest.service picture-frame-selftest.timer \
    picture-frame-selftest-now.service; do
    [ ! -e "$unit_dir/$unit" ] || mv "$unit_dir/$unit" "$unit_dir/$unit.removed"
done
systemctl --user daemon-reload
if [ -f "$autostart" ] && grep -q 'picture-frame' "$autostart"; then
    grep -v 'picture-frame' "$autostart" > "$autostart.new" || true
    chmod --reference="$autostart" "$autostart.new"
    mv "$autostart.new" "$autostart"
fi
launcher="$HOME/.local/share/applications/picture-frame.desktop"
[ ! -e "$launcher" ] || mv "$launcher" "$launcher.removed"
stamp=$(date +%Y%m%d-%H%M%S)
[ ! -d "$app" ] || mv "$app" "$app.removed-$stamp"
faces="$HOME/.local/share/picture-frame-faces"
[ ! -d "$faces" ] || mv "$faces" "$faces.removed-$stamp"
# Where releases before 34 kept the self-test's copies (now inside the app).
tests="$HOME/.local/share/picture-frame-tests"
[ ! -d "$tests" ] || mv "$tests" "$tests.removed-$stamp"
echo "removed: units, autostart line and launcher; app folder (with the self-test's tests) moved aside"
