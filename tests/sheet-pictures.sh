#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-only
# Pictures of the settings sheet, its Ken Burns sheet and its choice sheet,
# drawn by two apps with the same settings and the same stand-in photos: one
# before a change and one after, at both rotations, to be looked at side by
# side. A third run of each shows custom values and the night off.
# They land in $FRAME_TEST_DIR/pictures as <before|after>-rot<0|90>[-custom]-<sheet>.png.
# usage: sheet-pictures.sh <app folder> <app folder before>     (folders: see frame-env.sh)
after=$(cd "${1:?usage: sheet-pictures.sh <app folder> <app folder before>}" && pwd) || exit 1
before=$(cd "${2:?usage: sheet-pictures.sh <app folder> <app folder before>}" && pwd) || exit 1
. "$(dirname "$0")/frame-env.sh"
R=$T/pictures-$$
out=$T/pictures
mkdir -p "$R" "$out"
n=0
# shoot <before|after> <app> <rotation> <kind> <settings lines>
shoot() {
    local which=$1 app=$2 rot=$3 kind=$4 conf=$5 run=$R/$1-$3-$4
    mkdir -p "$run/config/picture-frame" "$run/backlight" "$run/state" "$run/out"
    echo 1771 > "$run/backlight/brightness"; echo 2047 > "$run/backlight/max_brightness"
    printf '[General]\nrotation=%s\nshuffle=false\ndate=day\nfill=false\nbrightnessScale=2\nnightLevel=0.1\nnightStyle=dim\nmotion=true\nmotionLevel=medium\n%s\n' "$rot" "$conf" \
        > "$run/config/picture-frame/frame.conf"
    CONFIG=$run/config app_run "$which rotation $rot $kind" "$run/run.log" 60 app=$app out=$run/out size=1024x768 shots=0 \
        steps=photo,settings,look:settingsSheet,motion,choice photos=$P backlight=$run/backlight state=$run/state names=A,B
    local name saved=()
    for sheet in settings motion choice; do
        name=$which-rot$rot$( [ "$kind" = custom ] && echo -custom )-$sheet.png
        if cp "$run"/out/*-"$sheet".png "$out/$name" 2> /dev/null; then saved+=("$name"); fi
    done
    n=$((n + 1))
    local scale
    scale=$(grep -o 'harness: look settingsSheet .*' "$run/run.log" | head -1 | cut -d' ' -f4-)
    if [ ${#saved[@]} = 3 ]; then
        echo "ok   P$n: $which, rotation $rot, $kind: ${saved[*]}  | sheet ${scale:-(no look)}"
    else
        echo "FAIL P$n: $which, rotation $rot, $kind: only ${saved[*]:-none} saved"
    fi
}
plain='auto=true\nseconds=30\nnight=22-7\nnightWake=10\nmotionTime=full'
custom='auto=true\nseconds=75\nnight=off\nnightWake=15\nmotionTime=25'
for rot in 0 90; do
    shoot before "$before" $rot plain "$(printf "$plain")"
    shoot after "$after" $rot plain "$(printf "$plain")"
done
shoot before "$before" 0 custom "$(printf "$custom")"
shoot after "$after" 0 custom "$(printf "$custom")"
ls "$out"
echo "pictures: $out"
