// SPDX-License-Identifier: AGPL-3.0-only
// A choice or an action in the settings: one of a row is the selected one.
import QtQuick

Rectangle {
    id: chip

    property string label
    property bool selected: false
    signal tapped()

    width: text.implicitWidth + 30; height: 42
    radius: height / 2
    color: selected ? Qt.rgba(1, 1, 1, 0.94) : Qt.rgba(1, 1, 1, press.pressed ? 0.22 : 0.09)
    border { width: 1; color: selected ? "transparent" : Qt.rgba(1, 1, 1, 0.12) }

    Text {
        id: text
        anchors.centerIn: parent
        text: chip.label
        color: chip.selected ? "#111114" : Qt.rgba(1, 1, 1, 0.9)
        font.family: "Adwaita Sans"; font.pixelSize: 15
        font.weight: chip.selected ? Font.DemiBold : Font.Normal
    }
    MouseArea {
        id: press
        anchors.fill: parent
        onClicked: chip.tapped()
    }
}
