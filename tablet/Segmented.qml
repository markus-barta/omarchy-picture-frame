pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// One choice out of a few: segments side by side on a common ground. The
// chosen one is lifted a little and set in white; nothing here is as loud as
// a panel's coloured button.
import QtQuick

Rectangle {
    id: seg

    property var options: []        // [[value, label], ...]
    property var value              // the chosen value
    property real limit: 0          // the width it may take; 0: as wide as its labels need
    property real side: 13          // room beside a label
    signal picked(var choice)

    readonly property real natural: {
        let sum = 0
        for (const option of options)
            sum += seg.widthOf(option[1])
        return sum
    }
    // Where the labels need more than the limit, every segment gets the same share.
    readonly property real share: limit > 0 && natural + 6 > limit ? Math.floor((limit - 6) / Math.max(1, options.length)) : 0

    function widthOf(label) { return Math.max(46, Math.ceil(metrics.advanceWidth(label)) + 2 * side) }

    width: (share > 0 ? share * options.length : natural) + 6
    height: 38
    radius: 11
    color: Qt.rgba(1, 1, 1, 0.08)

    FontMetrics { id: metrics; font.family: "Adwaita Sans"; font.pixelSize: 14; font.weight: Font.DemiBold }

    Row {
        x: 3; y: 3
        Repeater {
            model: seg.options
            Item {
                id: part
                required property var modelData
                readonly property bool chosen: modelData[0] === seg.value
                width: seg.share > 0 ? seg.share : seg.widthOf(modelData[1])
                height: seg.height - 6
                Rectangle {
                    anchors.fill: parent
                    radius: seg.radius - 3
                    color: part.chosen ? Qt.rgba(1, 1, 1, 0.26) : Qt.rgba(1, 1, 1, press.pressed ? 0.1 : 0)
                    border { width: 1; color: part.chosen ? Qt.rgba(1, 1, 1, 0.1) : "transparent" }
                }
                Text {
                    anchors.centerIn: parent
                    text: part.modelData[1]
                    color: part.chosen ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.66)
                    font.family: "Adwaita Sans"; font.pixelSize: 14
                    font.weight: part.chosen ? Font.DemiBold : Font.Normal
                }
                // Taller than it looks: a finger does not have to hit the ground exactly.
                MouseArea {
                    id: press
                    anchors { fill: parent; topMargin: -10; bottomMargin: -10 }
                    onClicked: seg.picked(part.modelData[0])
                }
            }
        }
    }
}
