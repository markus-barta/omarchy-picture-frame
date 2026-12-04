// SPDX-License-Identifier: AGPL-3.0-only
// A number to count up and down: − value +. A tap is one step; held, a
// button repeats, faster and in larger steps the longer it is held (the
// steps of `ladder`, landing on their multiples).
import QtQuick

Row {
    id: stepper

    property int value: 0
    property int least: 1
    property int most: 120
    property string unit: ""
    property var format: null       // value -> text; none: the value and the unit
    property var ladder: [1]        // the steps while a button is held, one after the other
    property bool chosen: false     // the number is what is in force (not just what a choice elsewhere amounts to)
    signal moved(int value)

    readonly property string text: format ? format(value) : value + unit

    // One step from the value: way +1 or -1, by the step onto its
    // multiples, within least and most.
    function stepBy(way, step) {
        const by = step || 1
        let next = way > 0 ? Math.floor(value / by) * by + by : Math.ceil(value / by) * by - by
        next = Math.max(least, Math.min(most, next))
        if (next !== value)
            moved(next)
    }

    spacing: 4

    // A round key, 44 px for a finger: a tap is one step, held it repeats.
    component Key: Item {
        id: key
        property var host
        property string kind
        property int way: 1
        readonly property bool can: host ? (way > 0 ? host.value < host.most : host.value > host.least) : false
        property int repeats: 0
        width: 44; height: 44
        opacity: can ? 1 : 0.3
        Rectangle {
            anchors.centerIn: parent
            width: 38; height: 38; radius: 19
            color: Qt.rgba(1, 1, 1, hold.pressed ? 0.24 : 0.1)
        }
        Glyph { anchors.centerIn: parent; kind: key.kind; size: 18 }
        MouseArea {
            id: hold
            anchors { fill: parent; margins: -4 }
            onPressed: {
                key.repeats = 0
                key.host.stepBy(key.way, key.host.ladder[0])
                again.interval = 450
                again.start()
            }
            onReleased: again.stop()
            onCanceled: again.stop()
        }
        Timer {
            id: again
            repeat: true
            onTriggered: {
                if (!hold.pressed || !key.can) {
                    stop()
                    return
                }
                key.repeats += 1
                // Faster at first, then larger steps: ten repeats on each.
                interval = Math.max(60, 160 - key.repeats * 10)
                const rung = Math.min(key.host.ladder.length - 1, Math.floor(key.repeats / 10))
                key.host.stepBy(key.way, key.host.ladder[rung])
            }
        }
    }

    Key { host: stepper; kind: "minus"; way: -1 }
    Text {
        width: Math.max(64, Math.ceil(implicitWidth) + 12); height: 44
        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
        text: stepper.text
        textFormat: Text.PlainText
        color: stepper.chosen ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.66)
        font.family: "Adwaita Sans"; font.pixelSize: 15
        font.weight: stepper.chosen ? Font.DemiBold : Font.Normal
    }
    Key { host: stepper; kind: "plus"; way: 1 }
}
