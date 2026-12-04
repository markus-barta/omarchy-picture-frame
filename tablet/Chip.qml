// SPDX-License-Identifier: AGPL-3.0-only
// A button with a word on it. Plain, it is a quiet outline; "selected" marks
// the one of a few that is in force; "primary" is the one coloured button of
// a panel, the way out of it. A chip selected is set in the accent colour,
// as the frame's server shows a checked chip.
import QtQuick

Rectangle {
    id: chip

    property string label
    property bool selected: false
    property bool primary: false
    signal tapped()

    implicitWidth: text.implicitWidth + (primary ? 40 : 30); implicitHeight: 42
    radius: height / 2
    color: primary ? (press.pressed ? "#0970D8" : "#0A84FF")
        : selected ? (press.pressed ? "#0970D8" : "#0A84FF")
        : Qt.rgba(1, 1, 1, press.pressed ? 0.22 : 0.09)
    border { width: 1; color: primary || selected ? "transparent" : Qt.rgba(1, 1, 1, 0.12) }

    Text {
        id: text
        anchors.centerIn: parent
        // A label is shown as it is written, never read as markup; one that
        // is longer than its button is cut with an ellipsis.
        textFormat: Text.PlainText
        width: Math.min(implicitWidth, Math.max(0, chip.width - 20))
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        text: chip.label
        color: chip.primary || chip.selected ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.9)
        font.family: "Adwaita Sans"; font.pixelSize: 15
        font.weight: chip.primary || chip.selected ? Font.DemiBold : Font.Normal
    }
    MouseArea {
        id: press
        anchors { fill: parent; topMargin: -6; bottomMargin: -6 }
        onClicked: chip.tapped()
    }
}
