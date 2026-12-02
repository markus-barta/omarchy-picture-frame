// SPDX-License-Identifier: AGPL-3.0-only
// On or off.
import QtQuick

Item {
    id: toggle

    property bool on: false
    signal flipped(bool on)

    width: 58; height: 34

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: toggle.on ? Qt.rgba(1, 1, 1, 0.94) : Qt.rgba(1, 1, 1, 0.14)
        Behavior on color { ColorAnimation { duration: 140 } }
    }
    Rectangle {
        x: toggle.on ? parent.width - width - 3 : 3; y: 3
        width: 28; height: 28; radius: 14
        color: toggle.on ? "#111114" : Qt.rgba(1, 1, 1, 0.9)
        Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    }
    MouseArea {
        anchors { fill: parent; margins: -8 }
        onClicked: toggle.flipped(!toggle.on)
    }
}
