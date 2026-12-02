pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// One choice out of a few: segments side by side on a common ground, the
// chosen one filled.
import QtQuick

Rectangle {
    id: seg

    property var options: []        // [[value, label], ...]
    property var value              // the chosen value
    property real limit: 0          // the width it may take; 0: as wide as its labels need
    signal picked(var choice)

    readonly property real side: 14   // room beside a label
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
    height: 42
    radius: 13
    color: Qt.rgba(1, 1, 1, 0.075)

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
                    color: part.chosen ? Qt.rgba(1, 1, 1, 0.94) : Qt.rgba(1, 1, 1, press.pressed ? 0.12 : 0)
                }
                Text {
                    anchors.centerIn: parent
                    text: part.modelData[1]
                    color: part.chosen ? "#111114" : Qt.rgba(1, 1, 1, 0.86)
                    font.family: "Adwaita Sans"; font.pixelSize: 14
                    font.weight: part.chosen ? Font.DemiBold : Font.Normal
                }
                MouseArea {
                    id: press
                    anchors.fill: parent
                    onClicked: seg.picked(part.modelData[0])
                }
            }
        }
    }
}
