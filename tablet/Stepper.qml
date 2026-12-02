// SPDX-License-Identifier: AGPL-3.0-only
// A number to count up and down, one step a tap.
import QtQuick

Row {
    id: stepper

    property int value: 0
    property int least: 1
    property int most: 120
    property string unit: ""
    property bool chosen: false     // the number is what is in force (not just what a choice elsewhere amounts to)
    signal moved(int value)

    spacing: 2

    RoundButton {
        size: 42; kind: "minus"
        opacity: stepper.value > stepper.least ? 1 : 0.3
        onActivated: if (stepper.value > stepper.least) stepper.moved(stepper.value - 1)
    }
    Text {
        width: 58; height: 42
        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
        text: stepper.value + stepper.unit
        color: stepper.chosen ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.66)
        font.family: "Adwaita Sans"; font.pixelSize: 15
        font.weight: stepper.chosen ? Font.DemiBold : Font.Normal
    }
    RoundButton {
        size: 42; kind: "plus"
        opacity: stepper.value < stepper.most ? 1 : 0.3
        onActivated: if (stepper.value < stepper.most) stepper.moved(stepper.value + 1)
    }
}
