#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Take the picture frame out of this user's session again. No root.
# The photos (~/Pictures/frame) and the settings (~/.config/picture-frame)
# stay; the app folder is moved aside, not deleted.
set -eu
app="$HOME/.local/share/picture-frame"
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
autostart="${XDG_CONFIG_HOME:-$HOME/.config}/labwc/autostart"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

systemctl --user stop picture-frame.service picture-frame-sync.service 2>/dev/null || true
systemctl --user disable --now picture-frame-sync.timer picture-frame-sync.path 2>/dev/null || true
for unit in picture-frame.service picture-frame-sync.service picture-frame-sync.timer picture-frame-sync.path; do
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
[ ! -d "$app" ] || mv "$app" "$app.removed-$(date +%Y%m%d-%H%M%S)"
echo "removed: units, autostart line and launcher; app folder moved aside"
