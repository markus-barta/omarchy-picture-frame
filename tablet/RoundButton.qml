// SPDX-License-Identifier: AGPL-3.0-only
// A round icon button, sized for a finger. With `hold` it acts only once held
// (HoldArea): a ring fills around it meanwhile, and a short press only hints.
import QtQuick

Item {
    id: button

    property string kind
    property real size: 64
    property bool hold: false
    readonly property bool holding: holdArea.holding
    readonly property bool hinting: holdArea.hinting
    // What the button shows, for the tests (harness look:).
    // ringOff: the ring's middle less the icon's, in px.
    readonly property var look: ({ holding: holdArea.holding, hinting: holdArea.hinting, ring: ring.visible,
        ringOff: [ring.x + ring.width / 2 - glyph.x - glyph.width / 2, ring.y + ring.height / 2 - glyph.y - glyph.height / 2] })
    signal activated()

    width: size; height: size

    Rectangle {
        anchors.centerIn: parent
        width: button.size - 14; height: width; radius: width / 2
        color: Qt.rgba(1, 1, 1, press.pressed || holdArea.pressed ? 0.18 : 0)
    }
    // Just outside the pressed disc, inside the button.
    HoldRing {
        id: ring
        anchors.centerIn: parent
        width: button.size - 6
        progress: holdArea.progress
        visible: button.hold && holdArea.holding
    }
    Glyph { id: glyph; anchors.centerIn: parent; kind: button.kind; size: Math.round(button.size * 0.4) }
    MouseArea {
        id: press
        anchors.fill: parent
        enabled: !button.hold
        onClicked: button.activated()
    }
    HoldArea {
        id: holdArea
        anchors.fill: parent
        enabled: button.hold
        onHeld: button.activated()
    }
}
