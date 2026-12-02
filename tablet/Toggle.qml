// SPDX-License-Identifier: AGPL-3.0-only
// On or off.
import QtQuick

Item {
    id: toggle

    property bool on: false
    signal flipped(bool on)

    width: 52; height: 32

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: toggle.on ? "#30D158" : Qt.rgba(1, 1, 1, 0.16)
        Behavior on color { ColorAnimation { duration: 140 } }
    }
    Rectangle {
        x: toggle.on ? parent.width - width - 2 : 2; y: 2
        width: 28; height: 28; radius: 14
        color: "#FFFFFF"
        Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    }
    MouseArea {
        anchors { fill: parent; margins: -10 }
        onClicked: toggle.flipped(!toggle.on)
    }
}
