pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// A value with presets, in the look the frame's server shows for its frames:
// the presets as dots on a line, the picked one large with a soft halo, the
// ones before it in the accent colour; "Eigene" (custom) is the last dot and
// opens a stepper for any number from least to most. A value that is none of
// the presets (set from outside, or with the stepper) shows as "Eigene"
// picked, with the stepper at its value. With more than six dots only the
// first, the last and the picked one carry their label; a dot pressed shows
// its own. Every dot has a finger's room, 48 px or more.
import QtQuick

Item {
    id: line

    property var options: []        // the presets, [[value, label], ...]
    property var value              // the value in force
    property bool custom: true      // "Eigene" as the last dot
    property real limit: 0          // the width it should take: the room beside the row's name
    property real room: 0           // the width it may take at most: the whole row
    // The stepper behind "Eigene":
    property int number: 0          // the number it starts from: what the value amounts to
    property int least: 1
    property int most: 100
    property var format: (n) => String(n)
    property var ladder: [1]
    signal picked(var choice)       // a preset
    signal entered(int number)      // a number of the stepper's
    signal opened()                 // "Eigene" tapped (its stepper opens at `number`)

    readonly property color accent: "#0A84FF"
    readonly property int count: options.length + (custom ? 1 : 0)
    readonly property bool dense: count > 6
    readonly property real span: {
        const least_ = count * 48, most_ = count * 64
        return limit >= least_ ? Math.min(most_, limit) : Math.max(least_, Math.min(most_, room > 0 ? room : most_))
    }
    readonly property real slot: span / Math.max(1, count)
    // Which preset a value is, or -1.
    function presetOf(v) {
        for (let i = 0; i < options.length; i++) {
            if (options[i][0] === v)
                return i
        }
        return -1
    }
    readonly property int presetAt: presetOf(value)
    // "Eigene" tapped: it stays picked (the stepper open) until a preset is.
    property bool held: false
    readonly property int pickedAt: custom && (held || presetAt < 0) ? options.length : presetAt
    readonly property bool customPicked: custom && pickedAt === options.length
    property int pressedAt: -1
    // For the tests: what the line shows.
    readonly property var look: ({
        picked: pickedAt, custom: customPicked, label: pickedAt >= 0 ? labelOf(pickedAt) : "",
        stepper: customPicked, shows: customPicked ? numbers.text : ""
    })

    function labelOf(i) { return i < options.length ? options[i][1] : "Eigene" }
    // As a tap on dot i, or on "Eigene" ("custom" or the last index).
    // "Eigene" stays picked whatever the value becomes through opened().
    function tap(i) {
        if (i === "custom" || i === options.length) {
            if (!custom)
                return
            held = true
            own = true
            opened()
            own = false
            return
        }
        held = false
        picked(options[i][0])
    }
    // A number for "Eigene", as the stepper gives it: kept within least and most.
    property bool own: false        // the value changes as the line itself asked
    function enter(n) {
        held = true
        own = true
        entered(Math.max(least, Math.min(most, Math.round(n))))
        own = false
    }
    // As a tap on the stepper's − (-1) or + (+1).
    function stepBy(way) { numbers.stepBy(way, 1) }

    // A value changed from elsewhere (not by the line) to a preset closes a
    // held "Eigene". The new value is looked up here: presetAt may not have
    // followed it yet when this runs.
    onValueChanged: if (!own && presetOf(value) >= 0) held = false
    // The sheet closed: next time the line shows what is in force.
    onVisibleChanged: if (!visible) held = false

    width: span
    height: customPicked ? 48 + numbers.height : 44

    // The line between the first and the last dot.
    Rectangle {
        x: line.slot / 2; y: 11
        width: line.span - line.slot; height: 2; radius: 1
        color: Qt.rgba(1, 1, 1, 0.2)
    }
    Repeater {
        model: line.count
        Item {
            id: dot
            required property int index
            readonly property bool chosen: index === line.pickedAt
            readonly property bool before: line.pickedAt >= 0 && index < line.pickedAt
            readonly property bool pressed: line.pressedAt === index
            x: index * line.slot
            width: line.slot; height: 44
            // Pressed: a ring under the finger.
            Rectangle {
                visible: dot.pressed
                x: (dot.width - width) / 2; y: 12 - height / 2
                width: 34; height: 34; radius: 17
                color: Qt.rgba(1, 1, 1, 0.12)
            }
            Rectangle {
                visible: dot.chosen
                x: (dot.width - width) / 2; y: 12 - height / 2
                width: 26; height: 26; radius: 13
                color: Qt.rgba(0.04, 0.52, 1, 0.22)
            }
            Rectangle {
                x: (dot.width - width) / 2; y: 12 - height / 2
                width: dot.chosen ? 18 : 8; height: width; radius: width / 2
                color: dot.chosen || dot.before ? line.accent : Qt.rgba(1, 1, 1, 0.45)
            }
            Text {
                // Over six dots: the first, the last, the picked and a pressed one.
                visible: !line.dense || dot.chosen || dot.pressed || dot.index === 0 || dot.index === line.count - 1
                anchors.horizontalCenter: parent.horizontalCenter
                y: 26
                text: line.labelOf(dot.index)
                textFormat: Text.PlainText
                color: dot.chosen || dot.pressed ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.55)
                font.family: "Adwaita Sans"; font.pixelSize: 13
                font.weight: dot.chosen ? Font.DemiBold : Font.Normal
            }
            MouseArea {
                anchors { fill: parent; topMargin: -6; bottomMargin: -6 }
                onPressed: line.pressedAt = dot.index
                onReleased: if (line.pressedAt === dot.index) line.pressedAt = -1
                onCanceled: if (line.pressedAt === dot.index) line.pressedAt = -1
                onClicked: line.tap(dot.index)
            }
        }
    }
    // "Eigene": its number, under the end of the line.
    Stepper {
        id: numbers
        visible: line.customPicked
        x: line.span - width; y: 48
        value: line.number
        least: line.least; most: line.most
        format: line.format
        ladder: line.ladder
        chosen: true
        onMoved: (n) => line.enter(n)
    }
}
