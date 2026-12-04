// SPDX-License-Identifier: AGPL-3.0-only
// One row of a card: an icon and a name at fixed places, and a control at
// the right edge where there is room for it beside the name, else in a line
// of its own underneath. A row can also be an action: then the whole row is
// the button. An action with `hold` acts only once held (HoldArea): a ring
// fills around its icon meanwhile, and a short press only hints.
import QtQuick

Item {
    id: row

    property string icon
    property string label
    property string note: ""        // a quiet line under the name
    property bool first: false      // the first row of a card has no line above it
    property bool action: false     // the whole row can be tapped
    property bool warn: false       // an action that ends something
    property bool hold: false       // the action needs a hold, not a tap
    readonly property bool holding: holdArea.holding
    readonly property bool hinting: holdArea.hinting
    // What the row shows, for the tests (harness look:).
    // ringOff: the ring's middle less the icon's, in px.
    readonly property var look: ({ holding: holdArea.holding, hinting: holdArea.hinting, ring: ring.visible, note: row.note,
        ringOff: [ring.x + ring.width / 2 - iconGlyph.x - iconGlyph.width / 2, ring.y + ring.height / 2 - iconGlyph.y - iconGlyph.height / 2] })
    signal tapped()
    default property alias control: holder.data

    readonly property real pad: 16
    readonly property real room: width - 2 * pad       // what a control may take at most
    readonly property real besideRoom: room - 36 - name.implicitWidth - 16     // what it may take beside the name
    readonly property real clearRoom: room - 36 - Math.max(name.implicitWidth, noteText.implicitWidth) - 16  // ... with the note in full
    readonly property bool beside: holder.width <= besideRoom
    readonly property real lead: Math.max(54, names.height + 16)

    width: parent ? parent.width : 0
    height: beside ? Math.max(lead, holder.height + 12) : lead - 4 + holder.height + 12

    Rectangle {
        visible: !row.first
        x: row.pad + 36
        width: parent.width - x
        height: 1
        color: Qt.rgba(1, 1, 1, 0.07)
    }
    // An action shows that it is pressed; made for a card of one row.
    Rectangle {
        visible: row.action && (press.pressed || holdArea.pressed)
        anchors { fill: parent; margins: 1 }
        radius: 17
        color: Qt.rgba(1, 1, 1, 0.08)
    }
    // Around the icon, while a hold goes on.
    HoldRing {
        id: ring
        x: row.pad + 11 - width / 2
        y: row.lead / 2 - height / 2
        width: 36
        line: 3
        tone: row.warn ? "#FF9A8A" : "#FFFFFF"
        progress: holdArea.progress
        visible: row.hold && holdArea.holding
    }
    Glyph {
        id: iconGlyph
        x: row.pad
        y: (row.lead - height) / 2
        kind: row.icon
        tone: row.warn ? "warn" : "light"
        size: 22
        opacity: row.warn ? 1 : 0.72
    }
    Column {
        id: names
        x: row.pad + 36
        y: (row.lead - height) / 2
        width: row.beside ? row.room - 36 - holder.width - 14 : row.room - 36
        spacing: 2
        Text {
            id: name
            width: parent.width
            text: row.label
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: row.warn ? "#FF9A8A" : Qt.rgba(1, 1, 1, 0.94)
            font.family: "Adwaita Sans"; font.pixelSize: 16
        }
        Text {
            id: noteText
            visible: row.note !== ""
            width: parent.width
            text: row.note
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: Qt.rgba(1, 1, 1, 0.5)
            font.family: "Adwaita Sans"; font.pixelSize: 13
        }
    }
    MouseArea {
        id: press
        anchors.fill: parent
        enabled: row.action && !row.hold
        onClicked: row.tapped()
    }
    HoldArea {
        id: holdArea
        anchors.fill: parent
        enabled: row.action && row.hold
        onHeld: row.tapped()
    }
    Item {
        id: holder
        x: row.beside ? row.width - row.pad - width : row.pad
        y: row.beside ? (row.height - height) / 2 : row.lead - 4
        width: childrenRect.width; height: childrenRect.height
    }
}
