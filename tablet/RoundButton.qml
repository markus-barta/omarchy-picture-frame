// SPDX-License-Identifier: AGPL-3.0-only
// A round icon button, sized for a finger.
import QtQuick

Item {
    id: button

    property string kind
    property real size: 64
    signal activated()

    width: size; height: size

    Rectangle {
        anchors.centerIn: parent
        width: button.size - 14; height: width; radius: width / 2
        color: Qt.rgba(1, 1, 1, press.pressed ? 0.18 : 0)
    }
    Glyph { anchors.centerIn: parent; kind: button.kind; size: Math.round(button.size * 0.4) }
    MouseArea {
        id: press
        anchors.fill: parent
        onClicked: button.activated()
    }
}
