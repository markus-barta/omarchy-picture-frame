#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Install or update the picture frame on a tablet over ssh. User-level only:
# everything lands in that user's home, nothing needs root.
#
#   ./install.sh <user@host> [album link] [--faces]
#
# --faces also sets up face finding on the tablet, so that the slow zoom and
# the cropping keep faces in view. It downloads OpenCV from PyPI into a Python
# environment of its own there (about 170 MB); without it nothing is downloaded.
#
# The album link (https://www.icloud.com/sharedalbum/#...) is needed the first
# time; without it an update keeps the link already on the tablet. It is sent
# on stdin and written only to ~/.config/picture-frame/config.json there.
# Extra ssh options, one per word: FRAME_SSH_OPTS="-o UserKnownHostsFile=..."
set -euo pipefail

faces=0
plain=()
for word in "$@"; do
    if [ "$word" = --faces ]; then faces=1; else plain+=("$word"); fi
done
target=${plain[0]:?usage: install.sh <user@host> [album link] [--faces]}
album=${plain[1]:-}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
read -r -a ssh_opts <<<"${FRAME_SSH_OPTS:-}"

remote() { ssh "${ssh_opts[@]}" "$target" "$@"; }

# Plain files only: no macOS metadata entries for the tablet to trip over.
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -C "$here/tablet" -cf - . |
    remote 'mkdir -p "$HOME/.local/share/picture-frame" && tar -C "$HOME/.local/share/picture-frame" -xf -'
printf '%s\n' "$album" | remote "FRAME_FACES=$faces sh \"\$HOME/.local/share/picture-frame/setup.sh\""
