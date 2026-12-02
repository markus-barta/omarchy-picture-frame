#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Install or update the picture frame on a tablet over ssh. User-level only:
# everything lands in that user's home, nothing needs root.
#
#   ./install.sh <user@host> [album link] [--faces] [--names "Anna,Ben"]
#
# --names gives the names that can be set on photos from the bar of the frame
# and then stand beside the date: six at most, and the frame shows the first
# 24 characters of each. They are kept only on the tablet; without the option
# the names already there stay, and "--names none" takes them away.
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
names=
plain=()
while [ $# -gt 0 ]; do
    case "$1" in
    --faces) faces=1 ;;
    --names) names=${2:?--names needs a list like "Anna,Ben", or none}; shift ;;
    *) plain+=("$1") ;;
    esac
    shift
done
target=${plain[0]:?usage: install.sh <user@host> [album link] [--faces] [--names "Anna,Ben"]}
album=${plain[1]:-}
# Each goes over as one line (see below): a line break inside one would cut it.
album=${album//[$'\r\n']/}
names=${names//[$'\r\n']/ }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
read -r -a ssh_opts <<<"${FRAME_SSH_OPTS:-}"

remote() { ssh "${ssh_opts[@]}" "$target" "$@"; }

# Plain files only: no macOS metadata entries for the tablet to trip over, and
# nothing a tool left beside the app's files (Python's compiled copies, Finder's
# notes). Compiled copies an earlier install took along are taken away.
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata --exclude '__pycache__' --exclude '.DS_Store' -C "$here/tablet" -cf - . |
    remote 'mkdir -p "$HOME/.local/share/picture-frame" && rm -rf "$HOME/.local/share/picture-frame/__pycache__" && tar -C "$HOME/.local/share/picture-frame" -xf -'
# The album link and the names go over as two lines on stdin, not on a command line.
printf '%s\n%s\n' "$album" "$names" | remote "FRAME_FACES=$faces sh \"\$HOME/.local/share/picture-frame/setup.sh\""
