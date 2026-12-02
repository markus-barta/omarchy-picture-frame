// SPDX-License-Identifier: AGPL-3.0-only
// One setting in a card: its icon and name, and its control beside them
// where there is room for it, else in a line of its own underneath.
import QtQuick

Item {
    id: row

    property string icon
    property string label
    property string note: ""        // a quiet line under the name
    property bool first: false      // the first row of a card has no line above it
    default property alias control: holder.data

    readonly property real pad: 16
    readonly property real room: width - 2 * pad       // what a control may take at most
    readonly property bool beside: holder.width <= room - 172
    readonly property real lead: Math.max(58, names.height + 22)

    width: parent ? parent.width : 0
    height: beside ? Math.max(lead, holder.height + 16) : lead - 6 + holder.height + 14

    Rectangle {
        visible: !row.first
        x: row.pad + 36
        width: parent.width - x
        height: 1
        color: Qt.rgba(1, 1, 1, 0.07)
    }
    Glyph {
        x: row.pad
        y: (row.lead - height) / 2
        kind: row.icon
        size: 22
        opacity: 0.72
    }
    Column {
        id: names
        x: row.pad + 36
        y: (row.lead - height) / 2
        width: row.beside ? row.room - 36 - holder.width - 12 : row.room - 36
        spacing: 2
        Text {
            width: parent.width
            text: row.label
            elide: Text.ElideRight
            color: Qt.rgba(1, 1, 1, 0.94)
            font.family: "Adwaita Sans"; font.pixelSize: 16
        }
        Text {
            visible: row.note !== ""
            width: parent.width
            text: row.note
            wrapMode: Text.WordWrap
            color: Qt.rgba(1, 1, 1, 0.5)
            font.family: "Adwaita Sans"; font.pixelSize: 13
        }
    }
    Item {
        id: holder
        x: row.beside ? row.width - row.pad - width : row.pad
        y: row.beside ? (row.height - height) / 2 : row.lead - 6
        width: childrenRect.width; height: childrenRect.height
    }
}
