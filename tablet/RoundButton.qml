// SPDX-License-Identifier: AGPL-3.0-only
// A round icon button, sized for a finger.
import QtQuick

Item {
    id: button

    property string kind
    signal activated()

    width: 64; height: 64

    Rectangle {
        anchors.centerIn: parent
        width: 52; height: 52; radius: 26
        color: Qt.rgba(1, 1, 1, press.pressed ? 0.18 : 0)
    }
    Glyph { anchors.centerIn: parent; kind: button.kind }
    MouseArea {
        id: press
        anchors.fill: parent
        onClicked: button.activated()
    }
}
