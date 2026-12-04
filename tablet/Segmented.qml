pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// One choice out of a few, in the look the frame's server shows for its
// frames: segments on a common tint, the chosen one lifted one step lighter
// and set in white. Where the labels need more than the room there is, they
// go on in a further line, and the segments of a line share it evenly.
import QtQuick

Rectangle {
    id: seg

    property var options: []        // [[value, label], ...]
    property var value              // the chosen value
    property real limit: 0          // the width it may take; 0: as wide as its labels need
    property real side: 13          // room beside a label
    signal picked(var choice)

    readonly property real pad: 3
    readonly property real gap: 2
    readonly property real cell: 32     // a segment's height
    function widthOf(label) { return Math.max(46, Math.ceil(metrics.advanceWidth(label)) + 2 * side) }
    // As a tap on segment i.
    function tap(i) { picked(options[i][0]) }
    // For the tests: what it shows.
    readonly property var look: ({
        value: value, picked: options.findIndex((option) => option[0] === value), lines: lineCount,
        width: width, height: height
    })

    readonly property real natural: {
        let sum = 0
        for (const option of options)
            sum += seg.widthOf(option[1])
        return sum + Math.max(0, options.length - 1) * gap
    }
    readonly property bool wraps: limit > 0 && natural + 2 * pad > limit
    // Where each segment stands: [x, y, width] inside the tint.
    readonly property var places: {
        const inner = wraps ? limit - 2 * pad : natural
        const lines = [[]]
        let used = 0
        for (let i = 0; i < options.length; i++) {
            const w = seg.widthOf(options[i][1])
            const line = lines[lines.length - 1]
            if (line.length && used + gap + w > inner) {
                lines.push([i])
                used = w
            } else {
                used += (line.length ? gap : 0) + w
                line.push(i)
            }
        }
        const found = []
        lines.forEach((line, row) => {
            let own = 0
            for (const i of line)
                own += seg.widthOf(seg.options[i][1])
            // A line that wrapped is filled: the room left is shared out.
            const extra = seg.wraps ? (inner - own - (line.length - 1) * gap) / line.length : 0
            let x = 0
            for (const i of line) {
                const w = seg.widthOf(seg.options[i][1]) + extra
                found[i] = [x, row * (seg.cell + gap), w]
                x += w + gap
            }
        })
        return found
    }
    readonly property int lineCount: {
        let rows = 0
        for (const place of places)
            rows = Math.max(rows, Math.round(place[1] / (cell + gap)) + 1)
        return Math.max(1, rows)
    }

    width: (wraps ? limit - 2 * pad : natural) + 2 * pad
    height: lineCount * cell + (lineCount - 1) * gap + 2 * pad
    radius: 10
    color: Qt.rgba(1, 1, 1, 0.08)

    FontMetrics { id: metrics; font.family: "Adwaita Sans"; font.pixelSize: 14; font.weight: Font.DemiBold }

    Repeater {
        model: seg.options
        Item {
            id: part
            required property var modelData
            required property int index
            readonly property bool chosen: modelData[0] === seg.value
            readonly property var place: seg.places[index] || [0, 0, 0]
            x: seg.pad + place[0]; y: seg.pad + place[1]
            width: place[2]; height: seg.cell
            // Lifted: a shadow under it, a lighter face and a fine edge.
            Rectangle {
                visible: part.chosen
                anchors { fill: parent; topMargin: 1; bottomMargin: -1 }
                radius: 8
                color: Qt.rgba(0, 0, 0, 0.32)
            }
            Rectangle {
                anchors.fill: parent
                radius: 8
                color: part.chosen ? Qt.rgba(1, 1, 1, 0.17) : Qt.rgba(1, 1, 1, press.pressed ? 0.08 : 0)
                border { width: 1; color: part.chosen ? Qt.rgba(1, 1, 1, 0.1) : "transparent" }
            }
            Text {
                anchors.centerIn: parent
                text: part.modelData[1]
                textFormat: Text.PlainText
                color: part.chosen ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.66)
                font.family: "Adwaita Sans"; font.pixelSize: 14
                font.weight: part.chosen ? Font.DemiBold : Font.Normal
            }
            // Taller than it looks: a finger does not have to hit the tint
            // exactly. Between two lines each takes half the gap.
            MouseArea {
                id: press
                anchors {
                    fill: parent
                    topMargin: part.place[1] > 0 ? -seg.gap / 2 : -10
                    bottomMargin: part.place[1] + seg.cell + seg.gap < seg.height - 2 * seg.pad ? -seg.gap / 2 : -10
                }
                onClicked: seg.picked(part.modelData[0])
            }
        }
    }
}
