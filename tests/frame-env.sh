# SPDX-License-Identifier: AGPL-3.0-only
# Sourced by the shell tests: where the harness, the photos and the work
# folders are. Each can be set from outside; the defaults are the tablet's.
#   FRAME_HARNESS   the folder with harness.qml (default: this folder)
#   FRAME_PHOTOS    the photos, only ever read (default: the frame's album folder on the tablet)
#   FRAME_TEST_DIR  where each test makes a folder of its own (default: ~/.cache/frame-tests)
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
H=${FRAME_HARNESS:-$here}
P=${FRAME_PHOTOS:-/home/tablet/Pictures/frame}
export FRAME_PHOTOS=$P          # the Python parts of the tests read it too
T=${FRAME_TEST_DIR:-$HOME/.cache/frame-tests}
if [ ! -f "$H/harness.qml" ]; then
    echo "FAIL no harness.qml in $H (set FRAME_HARNESS)"; exit 1
fi
if [ ! -d "$P" ]; then
    echo "FAIL the photo folder $P is not there (set FRAME_PHOTOS)"; exit 1
fi
mkdir -p "$T"
# The photos the frame takes from the folder (its FolderListModel's name filters).
photo_count() { ls "$P" | grep -c -E '\.(jpg|jpeg|png|JPG|JPEG|PNG)$'; }
