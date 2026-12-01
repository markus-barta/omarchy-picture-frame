#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Install or update the picture frame on a tablet over ssh. User-level only:
# everything lands in that user's home, nothing needs root.
#
#   ./install.sh <user@host> [album link]
#
# The album link (https://www.icloud.com/sharedalbum/#...) is needed the first
# time; without it an update keeps the link already on the tablet. It is sent
# on stdin and written only to ~/.config/picture-frame/config.json there.
# Extra ssh options, one per word: FRAME_SSH_OPTS="-o UserKnownHostsFile=..."
set -euo pipefail

target=${1:?usage: install.sh <user@host> [album link]}
album=${2:-}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
read -r -a ssh_opts <<<"${FRAME_SSH_OPTS:-}"

remote() { ssh "${ssh_opts[@]}" "$target" "$@"; }

# Plain files only: no macOS metadata entries for the tablet to trip over.
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -C "$here/tablet" -cf - . |
    remote 'mkdir -p "$HOME/.local/share/picture-frame" && tar -C "$HOME/.local/share/picture-frame" -xf -'
printf '%s\n' "$album" | remote 'sh "$HOME/.local/share/picture-frame/setup.sh"'
