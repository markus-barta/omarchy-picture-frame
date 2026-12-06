// SPDX-License-Identifier: AGPL-3.0-only
import QtQuick

// A small meter in the bar's line, to see at a glance how full the battery is
// and how bright the room is: for the battery a battery that fills, for the
// light five steps that rise.
Item {
    id: meter

    property string kind            // "battery" or "light"
    property real level: 0          // 0 to 1
    property bool warn: false       // low battery: the warning colour
    property bool charging: false

    readonly property real shown: Math.max(0, Math.min(1, level))
    readonly property color ink: warn ? "#FF9A8A" : charging ? "#9BE3A8" : Qt.rgba(1, 1, 1, 0.82)
    readonly property color track: Qt.rgba(1, 1, 1, 0.2)

    implicitWidth: kind === "battery" ? 22 : 23
    implicitHeight: 12
    width: implicitWidth
    height: implicitHeight

    // The battery: its outline, its tip, and the charge inside.
    Item {
        visible: meter.kind === "battery"
        anchors.fill: parent
        Rectangle {
            x: 0; y: 1; width: 19; height: 10; radius: 2.5
            color: "transparent"
            border { width: 1.2; color: Qt.rgba(1, 1, 1, 0.6) }
        }
        Rectangle { x: 19.6; y: 4; width: 2; height: 4; radius: 1; color: Qt.rgba(1, 1, 1, 0.6) }
        Rectangle {
            x: 2.4; y: 3.4; height: 5.2; radius: 1
            width: Math.max(1.4, 14.2 * meter.shown)
            color: meter.ink
        }
    }

    // The light: five steps, lit up to the level (the first as soon as there
    // is any light).
    Row {
        visible: meter.kind === "light"
        anchors.bottom: parent.bottom
        spacing: 2
        Repeater {
            model: 5
            Rectangle {
                required property int index
                anchors.bottom: parent.bottom
                width: 3; radius: 1
                height: 4 + index * 2
                color: meter.shown >= (index + 0.5) / 5 || (index === 0 && meter.shown > 0) ? meter.ink : meter.track
            }
        }
    }
}
