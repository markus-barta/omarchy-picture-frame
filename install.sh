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
# The frame's own long tests go along (tests/, and release 7's app from its
# tag for the test that settings survive a new version), to
# ~/.local/share/picture-frame-tests; the tablet runs them at night, on mains
# power (picture-frame-selftest.timer). Each copy is checked on both sides
# (sha256, the files it needs) and replaces the one before whole; that one is
# kept as tests.before (r7.before), and the one before it is deleted for good.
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
remote=
plain=()
while [ $# -gt 0 ]; do
    case "$1" in
    --faces) faces=1 ;;
    --names) names=${2:?--names needs a list like "Anna,Ben", or none}; shift ;;
    --remote) remote=${2:?--remote needs the address of the server, or none}; shift ;;
    *) plain+=("$1") ;;
    esac
    shift
done
target=${plain[0]:?usage: install.sh <user@host> [album link] [--faces] [--names "Anna,Ben"] [--remote <address>]}
# Said here, before anything is copied: setup.sh on the tablet checks it again.
case "$remote" in
*@* | *" "*) remote_fine=0 ;;      # no name or password in it, no blank
"" | none | http://* | https://*) remote_fine=1 ;;
*) remote_fine=0 ;;
esac
if [ "$remote_fine" = 0 ]; then
    echo "install.sh: --remote needs an address like http://server:8080/api/v2/clients/<name>, or none" >&2
    exit 2
fi
album=${plain[1]:-}
# Each goes over as one line (see below): a line break inside one would cut it.
album=${album//[$'\r\n']/}
names=${names//[$'\r\n']/ }
remote=${remote//[$'\r\n']/}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
read -r -a ssh_opts <<<"${FRAME_SSH_OPTS:-}"

# The guarded form keeps an empty list from tripping `set -u` in the bash 3.2
# that macOS ships.
remote() { ssh ${ssh_opts[@]+"${ssh_opts[@]}"} "$target" "$@"; }

# Plain files only: no macOS metadata entries for the tablet to trip over, and
# nothing a tool left beside the app's files (Python's compiled copies, Finder's
# notes). Compiled copies an earlier install took along are taken away.
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata --exclude '__pycache__' --exclude '.DS_Store' -C "$here/tablet" -cf - . |
    remote 'mkdir -p "$HOME/.local/share/picture-frame" && rm -rf "$HOME/.local/share/picture-frame/__pycache__" && tar -C "$HOME/.local/share/picture-frame" -xf -'
# The album link, the names and the server's address go as three lines on
# stdin, not on a command line.
printf '%s\n%s\n%s\n' "$album" "$names" "$remote" | remote "FRAME_FACES=$faces sh \"\$HOME/.local/share/picture-frame/setup.sh\""

# The tests and release 7's app, for the self-test at night. Each is packed
# into a file here first and checked: the packer ended well, tar -tf reads it
# back, the files the self-test needs are in it; its sha256 goes along.
# frame-selftest.py --place on the tablet checks the sha256 and the files
# again before it puts the copy in place. On any mismatch the tablet's copies
# stay as they are and this script ends with 3: the frame itself is installed
# by then.
selftest_failed() {
    echo "install.sh: the frame is installed, but the self-test's copies were not replaced: $*" >&2
    exit 3
}
work=$(mktemp -d "${TMPDIR:-/tmp}/frame-install.XXXXXX")
trap 'rm -f "$work/tests.tar" "$work/r7.tar"; rmdir "$work" 2> /dev/null || true' EXIT
r7_tag=$(sed -n 's/^R7_TAG=//p' "$here/tests/run.sh")
COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata --exclude '__pycache__' --exclude '.DS_Store' \
    -C "$here/tests" -cf "$work/tests.tar" . || selftest_failed "tests/ could not be packed"
git -C "$here" archive -o "$work/r7.tar" "$r7_tag" tablet ||
    selftest_failed "release 7's app (tag $r7_tag) could not be packed; git fetch --tags"
tests_sum=$("$here/tools/archive-check.sh" "$work/tests.tar" run.sh frame-env.sh harness.qml) ||
    selftest_failed "the packed tests are not whole"
r7_sum=$("$here/tools/archive-check.sh" "$work/r7.tar" tablet/Main.qml) ||
    selftest_failed "release 7's packed app is not whole"
place() { remote "python3 \"\$HOME/.local/share/picture-frame/frame-selftest.py\" --place $1 $2"; }
place tests "$tests_sum" < "$work/tests.tar" || selftest_failed "the tablet did not take the tests (see above)"
place r7 "$r7_sum" < "$work/r7.tar" || selftest_failed "the tablet did not take release 7's app (see above)"
