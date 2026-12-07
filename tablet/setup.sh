#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Wire the picture frame into this user's session. No root. Safe to run again.
# Run on the tablet by install.sh, with three lines on stdin: the album link
# (an empty line keeps the link already in the config), the names that can be
# set on photos, separated by commas (an empty line keeps the names already
# there, "none" takes them away), and the address of a server to fetch
# settings and commands from (an empty line keeps what is there, "none" takes
# it away). FRAME_FACES=1 also sets up the optional face finding.
set -eu
app="$HOME/.local/share/picture-frame"
config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/picture-frame"
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
autostart="${XDG_CONFIG_HOME:-$HOME/.config}/labwc/autostart"
faces="$HOME/.local/share/picture-frame-faces"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

IFS= read -r album || album=
IFS= read -r names || names=
IFS= read -r remote || remote=
mkdir -p "$config_dir" "$unit_dir" "$HOME/Pictures/frame" "$HOME/.local/share/applications"

# A dated copy of the frame's settings before anything is restarted, so that
# what an install or a new version does to them can be seen and undone. The
# last twenty are kept, in kept/ beside the settings.
if [ -s "$config_dir/frame.conf" ]; then
    mkdir -p "$config_dir/kept"
    cp -p "$config_dir/frame.conf" "$config_dir/kept/frame.conf.$(date -u +%Y%m%dT%H%M%SZ)"
    # by the time in the name (cp -p keeps the file's own time, so two copies of unchanged settings tie)
    ls -1 "$config_dir/kept"/frame.conf.* | sort -r | tail -n +21 | while IFS= read -r old; do rm -f "$old"; done
    echo "settings: a copy kept in $config_dir/kept"
fi
python3 - "$config_dir/config.json" "$album" "$names" <<'EOF'
import json, os, sys
path, album, names = sys.argv[1], sys.argv[2].strip(), sys.argv[3].strip()
try:
    config = json.load(open(path))
except (OSError, ValueError):
    config = {}
if album:
    config["album"] = album
config.setdefault("photos_dir", "~/Pictures/frame")
if names == "none":
    config["names"] = []
elif names:
    config["names"] = [name.strip() for name in names.split(",") if name.strip()][:6]
with open(path, "w") as handle:
    json.dump(config, handle, indent=1)
    handle.write("\n")
os.chmod(path, 0o600)
print("config: album link %s, %d names" % ("set" if config.get("album") else "MISSING", len(config.get("names", []))))
EOF

# The server to fetch settings and commands from. Naming it (again) starts a
# new pairing: the frame makes up a token of its own and shows a code to
# compare at the server; nothing of an earlier pairing is kept.
# The address is looked at before anything is stopped.
python3 - "$remote" <<'ADDRESS'
import sys, urllib.parse
address = sys.argv[1].strip()
if address and address != "none":
    try:
        parts = urllib.parse.urlsplit(address)
        fine = parts.scheme in ("http", "https") and bool(parts.hostname) and not parts.username \
            and not parts.password and (parts.port or True) and address.isprintable() and " " not in address
    except ValueError:
        fine = False
    if not fine:
        sys.exit("remote: that is no address like http://server:8080/api/v2/clients/<name>")
ADDRESS
# The client writes that file too (its token, at its first start and when the
# server accepts it), so it is stopped before the file is touched. It is
# started again further down, and also if this script ends before that.
systemctl --user stop picture-frame-remote.service 2>/dev/null || true
trap 'systemctl --user start --no-block picture-frame-remote.service 2>/dev/null || true' EXIT
python3 - "$config_dir/remote.json" "$remote" <<'REMOTE'
import json, os, sys, urllib.parse
path, address = sys.argv[1], sys.argv[2].strip()
if address == "none":
    try:
        os.unlink(path)
        print("remote: taken away")
    except FileNotFoundError:
        pass
elif address:
    handle = os.open(path + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.fchmod(handle, 0o600)
    with os.fdopen(handle, "w", encoding="ascii") as written:    # every byte, or an error
        written.write(json.dumps({"url": address}, indent=1) + "\n")
        written.flush()
        os.fsync(written.fileno())
    os.replace(path + ".new", path)
    print("remote: server named; the frame asks to be let in, its code stands at the foot of its settings")
REMOTE

chmod +x "$app/picture-frame" "$app/frame-sync.py" "$app/frame-faces.py" "$app/frame-remote.py" "$app/frame-selftest.py" "$app/shell-awake" "$app/frame-supervise.py" \
    "$app/setup.sh" "$app/remove.sh"
cp "$app"/units/picture-frame.service "$app"/units/picture-frame-sync.service "$app"/units/picture-frame-sync.timer \
    "$app"/units/picture-frame-sync.path "$app"/units/picture-frame-faces.service "$app"/units/picture-frame-remote.service \
    "$app"/units/picture-frame-selftest.service "$app"/units/picture-frame-selftest.timer \
    "$app"/units/picture-frame-selftest-now.service \
    "$unit_dir/"

# Optional: finding faces needs OpenCV, kept in a Python environment of its
# own beside the app, so an update of the app leaves it alone.
# It counts as there only when it can load the face finder: a download that
# broke off leaves a Python without OpenCV behind, and the next run repairs it.
faces_ready() {
    [ -x "$faces/bin/python" ] && "$faces/bin/python" -c 'import cv2; cv2.FaceDetectorYN' >/dev/null 2>&1
}
if [ "${FRAME_FACES:-0}" = 1 ] && ! faces_ready; then
    echo "faces: installing OpenCV into $faces (about 170 MB)"
    if python3 -m venv "$faces" && "$faces/bin/pip" install --quiet --disable-pip-version-check opencv-python-headless \
        && faces_ready; then
        echo "faces: ready"
    else
        echo "faces: OpenCV could not be installed; the frame works without it"
    fi
fi
mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}/picture-frame"
sed "s|@APP@|$app|" "$app/picture-frame.desktop" > "$HOME/.local/share/applications/picture-frame.desktop"

# Start with the session: one line after Omarchy's own autostart.
if [ -f "$autostart" ]; then
    [ -e "$autostart.before-picture-frame" ] || cp -p "$autostart" "$autostart.before-picture-frame"
    {
        grep -v 'picture-frame' "$autostart" || true
        printf '%s\n' "\"\$HOME/.local/share/picture-frame/picture-frame\" start  # picture-frame"
    } > "$autostart.new"
    chmod --reference="$autostart" "$autostart.new"
    mv "$autostart.new" "$autostart"
    echo "autostart: line set (the file as it was before the first install: autostart.before-picture-frame)"
else
    echo "autostart: no labwc autostart file here, start it with: $app/picture-frame start"
fi

systemctl --user daemon-reload
systemctl --user enable --now picture-frame-sync.timer picture-frame-sync.path
# The frame's own long tests at 01:30, on mains power only, sandboxed
# (frame-selftest.py; install.sh put the tests into the app's selftest/ folder
# before this script, and stopped the self-test before any file changed).
systemctl --user enable --now picture-frame-selftest.timer
systemctl --user start --no-block picture-frame-sync.service
! faces_ready || systemctl --user start --no-block picture-frame-faces.service
# The client that fetches settings and commands: it starts with the session,
# and only where remote.json names a server.
systemctl --user enable picture-frame-remote.service
systemctl --user restart --no-block picture-frame-remote.service
systemctl --user stop picture-frame.service 2>/dev/null || true
"$app/picture-frame" start
echo "started: sync and frame"
