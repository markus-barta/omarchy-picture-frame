#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Runs the long tests by group, one test after the other, and prints each
# test's output. Ends non-zero if any test prints a FAIL line, ends non-zero
# (as a shell test does when a run of the app did not end with "harness:
# done" and exit 0, see frame-env.sh), crashes, runs out of time or prints
# fewer ok lines than it has checks.
#
#   tests/run.sh <group>...      groups: night night2 battery barline wallclock quick python pictures tablet, or all
#                                (tablet: the self-test's sandbox, on the tablet only; not in CI or the night)
#
# FRAME_APP       the app under test (default: tablet/ of this checkout)
# FRAME_PHOTOS    the photos, only read (default: the frame's folder on the tablet;
#                 tests/make-photos.py writes stand-ins)
# FRAME_TEST_DIR  the tests' own folders (default: ~/.cache/frame-tests)
# FRAME_R7        release 7's app for keep-chain-test.sh (default: taken from
#                 its tag with git archive)
# FRAME_ONLY      only the test of that name in the groups asked for (e.g.
#                 number-test.sh), as the self-test's dry run does
# FRAME_BEFORE    the revision whose app draws the "before" pictures of
#                 sheet-pictures.sh (default: the last release tag before
#                 HEAD); its tablet/ is taken with git archive
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/.." && pwd)
export FRAME_APP=${FRAME_APP:-$repo/tablet}
export FRAME_TEST_DIR=${FRAME_TEST_DIR:-$HOME/.cache/frame-tests}
export QT_FORCE_STDERR_LOGGING=1        # console.log into each test's run.log
R7_TAG=v261203065627.0.0

# group, seconds at most, ok lines it must print, the test and its arguments
plan() {
    cat <<'PLAN'
night     330  9    night-test.sh @app
night2    540  12   night-test2.sh @app
battery   330  9    battery-test.sh @app 0
battery   330  9    battery-test.sh @app 90
barline   1000 8    barline-test.sh @app 90
wallclock 240  4    wallclock-test.sh @app
quick     90   4    number-test.sh @app
quick     90   6    choices-test.sh @app
quick     180  19   settings-test.sh @app
quick     200  22   sheet-test.sh @app
quick     420  3    keep-chain-test.sh @app @r7
quick     90   2    remote-fields-test.sh @app
quick     90   1    redate-app-test.sh @app
quick     90   5    photolayer-test.sh @app
quick     90   3    hide-scope-test.sh @app
quick     240  14   hold-test.sh @app
quick     180  10   tap-test.sh @app
quick     150  9    stall-test.sh @app
quick     360  18   hide-sync-test.sh @app
quick     240  8    meters-test.sh @app
quick     200  11   history-test.sh @app
quick     540  21   auto-test.sh @app
quick     420  19   auto-raw-test.sh @app
quick     240  8    settings-migration-test.sh @app
quick     180  4    selftest-dry-test.sh @app
python    180  146  remote-client-test.py @app/frame-remote.py
python    60   7    sync-redate-test.py @app/frame-sync.py
python    60   24   sync-album-test.py @app/frame-sync.py
python    30   15   night-math-test.js @app/night.js
python    30   64   light-math-test.js @app
python    30   19   settings-migration-validator-test.py
python    30   9    faces-summary-test.py @app/frame-faces.py
python    120  48   selftest-test.py @app/frame-selftest.py
python    60   32   shell-awake-test.sh @app/shell-awake
python    30   15   supervise-inventory-test.py @app
python    420  46   launcher-awake-test.sh @app
pictures  300  6    sheet-pictures.sh @app @before
tablet    600  11   sandbox-test.sh @app
tablet    120  3    unit-u1-test.sh @app
PLAN
}
groups=$(plan | awk '{ print $1 }' | uniq | tr '\n' ' ')
[ $# -gt 0 ] || { echo "usage: tests/run.sh <group>...   groups: ${groups}all" >&2; exit 2; }
wanted=()
for group in "$@"; do
    if [ "$group" = all ]; then
        wanted+=($groups)
    elif [[ " $groups" == *" $group "* ]]; then
        wanted+=("$group")
    else
        echo "run.sh: no group $group (groups: ${groups}all)" >&2; exit 2
    fi
done

if [[ " ${wanted[*]} " != " python " ]] && ! command -v qml6 > /dev/null; then
    echo "FAIL no qml6 (Qt 6's QML runtime) on the PATH" >&2; exit 1
fi
mkdir -p "$FRAME_TEST_DIR/logs"
summary=()
failed=0

# release 7's app, for the keep chain
release7() {
    if [ -n "${FRAME_R7:-}" ]; then echo "$FRAME_R7"; return; fi
    local to="$FRAME_TEST_DIR/r7-$$"
    mkdir -p "$to" && git -C "$repo" archive "$R7_TAG" tablet < /dev/null | tar -x -C "$to" && echo "$to/tablet"
}

# The revision to compare with in the pictures: FRAME_BEFORE, else the last
# release tag before HEAD (one on HEAD itself does not count).
before_rev() {
    if [ -n "${FRAME_BEFORE:-}" ]; then echo "$FRAME_BEFORE"; return; fi
    git -C "$repo" tag --list 'v*' --merged HEAD --no-contains HEAD --sort=-v:refname 2> /dev/null | head -1
}
# That revision's app, taken out with git archive; nothing if there is none.
before_app() {
    local to="$FRAME_TEST_DIR/before-$$"
    git -C "$repo" rev-parse -q --verify "$1^{commit}" > /dev/null || return
    mkdir -p "$to" && git -C "$repo" archive "$1" tablet < /dev/null | tar -x -C "$to" && echo "$to/tablet"
}

run_one() {  # group, seconds, ok lines wanted, test, arguments
    local group=$1 limit=$2 want=$3 name=$4; shift 4
    local args=() arg r7 rev was
    for arg in "$@"; do
        case $arg in
        @app*) arg=$FRAME_APP${arg#@app} ;;
        @r7)
            r7=$(release7)
            if [ -z "$r7" ] || [ ! -f "$r7/Main.qml" ]; then
                echo "FAIL $name: release 7's app not found (tag $R7_TAG; set FRAME_R7)"
                summary+=("FAIL  $group  $name: release 7's app not found"); failed=$((failed + 1)); return
            fi
            arg=$r7 ;;
        @before)
            rev=$(before_rev)
            was=
            [ -n "$rev" ] && was=$(before_app "$rev")
            if [ -z "$was" ] || [ ! -f "$was/Main.qml" ]; then
                echo "FAIL $name: no app before the changes at revision '${rev:-none}' (no release tag before HEAD, or not a revision with tablet/; set FRAME_BEFORE)"
                summary+=("FAIL  $group  $name: no app before the changes at '${rev:-none}'"); failed=$((failed + 1)); return
            fi
            echo "     the app before: $rev ($(git -C "$repo" rev-parse --short "$rev^{commit}"))"
            arg=$was ;;
        esac
        args+=("$arg")
    done
    local log="$FRAME_TEST_DIR/logs/$group-${name%.*}-${#summary[@]}.log"
    local runner=bash
    [[ $name == *.py ]] && runner=python3
    [[ $name == *.js ]] && runner=node
    echo "=== $group: $name ${*}  (at most ${limit} s, ${want} checks)"
    local began=$SECONDS
    timeout -k 15 "$limit" "$runner" "$here/$name" "${args[@]}" < /dev/null > "$log" 2>&1
    local code=$? took=$((SECONDS - began))
    cat "$log"
    local ok fail crash why=""
    ok=$(grep -c '^ok ' "$log")
    fail=$(grep -c '^FAIL' "$log")
    crash=$(grep -c '^Traceback' "$log")
    [ "$fail" -gt 0 ] && why="$why, $fail FAIL"
    [ "$crash" -gt 0 ] && why="$why, $crash traceback"
    [ "$code" = 124 ] || [ "$code" = 137 ] && why="$why, timed out after ${limit} s"
    [ "$code" != 0 ] && [ "$code" != 124 ] && [ "$code" != 137 ] && why="$why, exit $code"
    [ "$ok" -lt "$want" ] && why="$why, $ok of $want ok"
    if [ -z "$why" ]; then
        summary+=("ok    $group  $name ${*}: $ok ok, ${took} s")
    else
        summary+=("FAIL  $group  $name ${*}: $ok ok${why}, ${took} s")
        failed=$((failed + 1))
    fi
    echo
}

for group in "${wanted[@]}"; do
    while read -r g limit want name rest; do
        [ "$g" = "$group" ] || continue
        [ -z "${FRAME_ONLY:-}" ] || [ "$name" = "$FRAME_ONLY" ] || continue
        # shellcheck disable=SC2086
        run_one "$g" "$limit" "$want" "$name" $rest
    done < <(plan)
done

echo "=== summary"
printf '%s\n' "${summary[@]}"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '```'; printf '%s\n' "${summary[@]}"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
fi
[ "$failed" = 0 ]
