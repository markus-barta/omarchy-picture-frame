// SPDX-License-Identifier: AGPL-3.0-only
// A press that counts only once it is held: for what a small hand should not
// do with a tap, as ending the frame or showing a left-out photo again.
// Held for `time` ms, it gives `held`. Let go sooner, and nothing happens but
// a hint for a while (`hinting`); slid off, or taken by a list that scrolls,
// nothing at all. `progress` runs from 0 to 1 while it is held, for a ring.
import QtQuick

MouseArea {
    id: area

    property int time: 2000         // how long a hold must last
    property int hintTime: 2000     // how long the hint stays after a short press
    property real progress: 0
    property bool hinting: false
    readonly property bool holding: wait.running
    signal held()

    function drop() {
        wait.stop()
        fill.stop()
        progress = 0
    }

    onPressed: {
        hint.stop()
        hinting = false
        progress = 0
        wait.restart()
        fill.restart()
    }
    onReleased: {
        if (!wait.running)
            return      // held to the end, or slid off before: the release adds nothing
        drop()
        hinting = true
        hint.restart()
    }
    onCanceled: drop()
    onContainsMouseChanged: if (pressed && !containsMouse) drop()
    onEnabledChanged: if (!enabled) drop()
    onVisibleChanged: if (!visible) drop()

    // The timer decides; the animation only draws.
    Timer {
        id: wait
        interval: area.time
        onTriggered: {
            area.drop()
            area.held()
        }
    }
    NumberAnimation { id: fill; target: area; property: "progress"; from: 0; to: 1; duration: area.time }
    Timer { id: hint; interval: area.hintTime; onTriggered: area.hinting = false }
}
