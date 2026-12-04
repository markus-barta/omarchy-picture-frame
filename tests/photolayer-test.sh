#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Where a tall photo filling a wide stage lies, by its faces (photolayer-test.qml).
# usage: photolayer-test.sh <app folder>     (the test QML imports ../tablet: it
# runs on a copy of the app folder next to a copy of the tests)
app=$(cd "${1:?usage: photolayer-test.sh <app folder>}" && pwd) || exit 1
here=$(cd "$(dirname "$0")" && pwd)
T=${FRAME_TEST_DIR:-$HOME/.cache/frame-tests}
R=$T/photolayer-$$
mkdir -p "$R/tests" && cp -r "$app" "$R/tablet" && cp "$here/photolayer-test.qml" "$R/tests/"
python3 - "$R/tall.png" <<'PY'
import struct, sys, zlib
w, h = 1536, 2048
row = b"\x00" + bytes((90, 120, 150)) * w
raw = zlib.compress(row * h, 9)
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                              + chunk(b"IDAT", raw) + chunk(b"IEND", b""))
PY
( cd "$R/tests" && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 \
    timeout -k 5 60 qml6 photolayer-test.qml -- photo="$R/tall.png" ) > "$R/run.log" 2>&1
status=$?
sed -n 's/^qml: //p' "$R/run.log" | grep -E '^(ok|FAIL)'
grep -q 'photolayer: done' "$R/run.log" || { echo "FAIL photolayer-test.qml did not end as it should (exit $status)  | $(tail -3 "$R/run.log" | tr '\n' ' ')"; exit 1; }
exit $status
