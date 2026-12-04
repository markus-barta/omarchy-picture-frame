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

# ---- the app under test, run in the harness ----
# Every run of the app is started and waited for with these, so that how it
# ended counts: a run ends with "harness: done" and exit 0, or the test fails.
#   app_start <run> <log> <limit> <harness arguments>...
#       starts it in the background, its output into <log> (one log per run),
#       its settings in $CONFIG (default $R/config). It ends by itself after
#       its steps. The harness gives up after <limit> s (exit 3); timeout
#       ends it 15 s later (124).
#   app_hold <run> <log> <limit> <harness arguments>...
#       the same, but the app stays on after its steps until the test ends it:
#   app_stop <why>
#       the test ends the held run on purpose, and says so; the harness then
#       ends as after its steps
#   app_wait
#       waits for the run's end; any other end than "harness: done" with exit
#       0 prints "FAIL <test> (<run>): the app ended with <status> (<reason>)"
#       and the test ends with exit 1, whatever its checks said
#   app_run <run> <log> <limit> <harness arguments>...
#       app_start and app_wait, in the foreground
#   app_wait_quit
#       waits for a run that the frame itself is meant to end, as a hold on
#       its quit does: it must end with exit 0 and "frame: quit" in its log,
#       before the harness is done; anything else is a FAIL as with app_wait
app_test=$(basename "$0")
app_failed=0
app_pid=
app_launch() {  # held or "", run, log, limit, harness arguments
    local held=$1 extra=()
    app_run_name=$2 app_log=$3 app_limit=$4 app_stop_file=
    shift 4
    if [ -n "$held" ]; then
        app_stop_file=$app_log.stop
        extra=("stop=$app_stop_file")
    fi
    if [ -n "$app_pid" ]; then
        echo "FAIL $app_test ($app_run_name): started while the run before was not waited for"; app_failed=1
    fi
    ( cd "$H" && QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QT_FORCE_STDERR_LOGGING=1 \
        QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1 XDG_CONFIG_HOME=${CONFIG:-$R/config} \
        exec timeout -k 5 $((app_limit + 15)) qml6 harness.qml -- limit="$app_limit" "${extra[@]}" "$@" ) > "$app_log" 2>&1 &
    app_pid=$!
}
app_start() { app_launch "" "$@"; }
app_hold() { app_launch held "$@"; }
app_run() { app_launch "" "$@"; app_wait; }
app_stop() {
    if [ -z "$app_stop_file" ] || [ -z "$app_pid" ]; then
        echo "FAIL $app_test ($app_run_name): app_stop without a held run of the app"; app_failed=1; return
    fi
    echo "     ($app_run_name) the test ends the app: $1"
    echo stop > "$app_stop_file"
}
app_wait() {
    if [ -z "$app_pid" ]; then
        echo "FAIL $app_test: app_wait without a run of the app"; app_failed=1; return
    fi
    wait "$app_pid"
    local code=$? why=
    app_pid=
    case $code in
    0)   grep -q 'harness: done' "$app_log" || why="it quit by itself before the harness was done" ;;
    2)   why="the harness could not load the app" ;;
    3)   why="the harness gave up after its limit of $app_limit s"
         [ -n "$app_stop_file" ] && [ ! -f "$app_stop_file" ] && why="$why; the test had not ended it" ;;
    4)   why="the harness was refused a picture" ;;
    124) why="it hung: timeout ended it $((app_limit + 15)) s after its start" ;;
    *)   if [ "$code" -gt 128 ]; then
             why="killed by signal $((code - 128)) ($(kill -l $((code - 128)) 2>/dev/null))"
         else
             why="exit $code"
         fi ;;
    esac
    if [ -n "$why" ]; then
        echo "FAIL $app_test ($app_run_name): the app ended with $code ($why)  | log: $(grep -v 'state at' "$app_log" | tail -2 | tr '\n' ' ' | cut -c1-160)"
        app_failed=1
    else
        echo "     ($app_run_name) the app ended as it should: harness: done, exit 0"
    fi
}
app_wait_quit() {
    if [ -z "$app_pid" ]; then
        echo "FAIL $app_test: app_wait_quit without a run of the app"; app_failed=1; return
    fi
    wait "$app_pid"
    local code=$? why=
    app_pid=
    if [ "$code" != 0 ]; then
        why="exit $code"
    elif grep -q 'harness: done' "$app_log"; then
        why="the harness ended it, not the frame"
    elif ! grep -q 'frame: quit' "$app_log"; then
        why="it ended without the frame's quit"
    fi
    if [ -n "$why" ]; then
        echo "FAIL $app_test ($app_run_name): the frame was to end itself, but $why  | log: $(grep -v 'state at' "$app_log" | tail -2 | tr '\n' ' ' | cut -c1-160)"
        app_failed=1
    else
        echo "     ($app_run_name) the frame ended itself, as it should: $(grep -o 'frame: quit.*' "$app_log" | head -1)"
    fi
}
# A run still going at the end of the test is ended, and counts as a failure.
app_exit() {
    local code=$?
    if [ -n "$app_pid" ]; then
        echo "FAIL $app_test ($app_run_name): the app was still running at the end of the test"
        kill "$app_pid" 2> /dev/null; wait "$app_pid" 2> /dev/null
        app_failed=1
    fi
    [ "$app_failed" = 0 ] || exit 1
    exit "$code"
}
trap app_exit EXIT
