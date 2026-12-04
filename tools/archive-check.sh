#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# For install.sh, before it sends an archive to the tablet: the tar reads
# back whole (tar -tf) and holds every file named; prints its sha256, which
# frame-selftest.py --place checks again on the tablet.
# usage: archive-check.sh <tar> <file in it>...
set -eu
archive=${1:?usage: archive-check.sh <tar> <file in it>...}
shift
listing=$(tar -tf "$archive") || { echo "archive-check: $archive does not read back whole" >&2; exit 1; }
for needed in "$@"; do
    printf '%s\n' "$listing" | sed 's#^\./##' | grep -qxF -- "$needed" ||
        { echo "archive-check: $archive lacks $needed" >&2; exit 1; }
done
if command -v sha256sum > /dev/null; then sha256sum "$archive"; else shasum -a 256 "$archive"; fi | cut -d' ' -f1
