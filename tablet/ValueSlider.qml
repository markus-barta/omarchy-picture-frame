// SPDX-License-Identifier: AGPL-3.0-only
// A number in a range, in the look the frame's server shows for its frames:
// a slider, filled in the accent colour up to the value, with the value
// beside it. The knob follows the finger along the whole track, in steps.
import QtQuick

Item {
    id: slider

    property real from: 0
    property real to: 1
    property real step: 0.01
    property real value: 0
    property var format: (v) => String(v)
    signal moved(real value)

    readonly property color accent: "#0A84FF"
    readonly property real knob: 26
    readonly property real track: width - valueText.width - 12 - knob
    readonly property real share: to > from ? Math.max(0, Math.min(1, (value - from) / (to - from))) : 0
    // For the tests: what the slider shows.
    readonly property var look: ({ value: value, shows: valueText.text })

    // A value as a finger or the tests give it: on a step, within the range.
    function enter(v) {
        const steps = Math.round((Math.max(from, Math.min(to, v)) - from) / step)
        const next = Math.round((from + steps * step) * 1e6) / 1e6
        if (Math.abs(next - value) > step / 2)
            moved(next)
    }

    implicitWidth: 260
    height: 44

    Item {
        id: rail
        x: slider.knob / 2; y: (slider.height - 4) / 2
        width: slider.track; height: 4
        Rectangle { anchors.fill: parent; radius: 2; color: Qt.rgba(1, 1, 1, 0.18) }
        Rectangle { width: slider.share * parent.width; height: 4; radius: 2; color: slider.accent }
    }
    Rectangle {
        x: slider.share * slider.track; y: (slider.height - height) / 2
        width: slider.knob; height: slider.knob; radius: slider.knob / 2
        color: "#FFFFFF"
        border { width: 1; color: Qt.rgba(0, 0, 0, 0.25) }
    }
    Text {
        id: valueText
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        width: 48
        horizontalAlignment: Text.AlignRight
        text: slider.format(slider.value)
        textFormat: Text.PlainText
        color: "#FFFFFF"
        font.family: "Adwaita Sans"; font.pixelSize: 15; font.weight: Font.DemiBold
    }
    MouseArea {
        anchors { left: parent.left; right: valueText.left; top: parent.top; bottom: parent.bottom; topMargin: -4; bottomMargin: -4 }
        preventStealing: true
        function follow(x) { slider.enter(slider.from + (x - slider.knob / 2) / Math.max(1, slider.track) * (slider.to - slider.from)) }
        onPressed: (mouse) => follow(mouse.x)
        onPositionChanged: (mouse) => follow(mouse.x)
    }
}
