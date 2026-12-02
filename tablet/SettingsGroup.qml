// SPDX-License-Identifier: AGPL-3.0-only
// Settings that belong together: a quiet title (or none), and a card with a
// row each.
import QtQuick

Column {
    id: group

    property string title: ""
    default property alias rows: list.data

    spacing: 8

    Text {
        visible: group.title !== ""
        leftPadding: 8
        text: group.title.toUpperCase()
        color: Qt.rgba(1, 1, 1, 0.5)
        font.family: "Adwaita Sans"; font.pixelSize: 12; font.letterSpacing: 2.2; font.weight: Font.DemiBold
    }
    Rectangle {
        width: group.width; height: list.height
        radius: 18
        color: Qt.rgba(1, 1, 1, 0.055)
        border { width: 1; color: Qt.rgba(1, 1, 1, 0.07) }
        Column { id: list; width: parent.width }
    }
}
