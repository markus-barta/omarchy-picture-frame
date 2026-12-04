pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// The night hours on a day's band, noon to noon, in the look the frame's
// server shows for its frames: the night lit in the accent colour, its ends
// as dots; off, it is dim and shows where the night would be. It is drawn
// from the hours; the times beside it are the control. A night that ends at
// noon ends at the band's right end.
import QtQuick
import "night.js" as Night

Item {
    id: band

    property string night: ""       // the hours as kept, "22-7" or "21:30-06:45"
    property bool on: true

    readonly property color accent: "#0A84FF"
    readonly property real inset: 10        // room for an end's dot at either end
    readonly property real track: width - 2 * inset
    readonly property var span: Night.span(night)
    // A time of day as its place on the band, 0 at noon to 1 at the next noon.
    function at(minutes) { return (((minutes - 720) % 1440) + 1440) % 1440 / 1440 }
    readonly property real startFraction: span ? at(span[0]) : -1
    readonly property real endFraction: {
        if (!span)
            return -1
        const end = at(span[1])
        return end === 0 && startFraction > 0 ? 1 : end
    }
    // The lit parts: one, or two where the night goes over noon.
    readonly property var parts: !span ? []
        : startFraction <= endFraction ? [[startFraction, endFraction]] : [[startFraction, 1], [0, endFraction]]
    // For the tests: what the band shows.
    readonly property var look: ({
        start: Math.round(startFraction * 10000) / 10000, end: Math.round(endFraction * 10000) / 10000,
        parts: parts.map((part) => [Math.round(part[0] * 10000) / 10000, Math.round(part[1] * 10000) / 10000]),
        on: on
    })

    height: 40

    Rectangle {
        id: rail
        x: band.inset; y: 7
        width: band.track; height: 4; radius: 2
        color: Qt.rgba(1, 1, 1, 0.18)
        Repeater {
            model: band.parts
            Rectangle {
                required property var modelData
                x: modelData[0] * rail.width
                width: Math.max(4, (modelData[1] - modelData[0]) * rail.width)
                height: 4; radius: 2
                color: band.on ? band.accent : Qt.rgba(1, 1, 1, 0.5)
                opacity: band.on ? 1 : 0.5
            }
        }
        Repeater {
            model: band.span ? [band.startFraction, band.endFraction] : []
            Item {
                id: end
                required property real modelData
                x: modelData * rail.width - 10; y: 2 - 10
                width: 20; height: 20
                Rectangle {
                    visible: band.on
                    anchors.fill: parent; radius: 10
                    color: Qt.rgba(0.04, 0.52, 1, 0.22)
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 14; height: 14; radius: 7
                    color: band.on ? band.accent : Qt.rgba(1, 1, 1, 0.5)
                    opacity: band.on ? 1 : 0.5
                }
            }
        }
    }
    // The hours of the band: noon, evening, midnight, morning, noon.
    Repeater {
        model: ["12:00", "18:00", "00:00", "06:00", "12:00"]
        Text {
            required property string modelData
            required property int index
            readonly property real point: band.inset + index / 4 * band.track
            x: index === 0 ? band.inset - 2 : index === 4 ? point - width + 2 : point - width / 2
            y: 20
            text: modelData
            color: Qt.rgba(1, 1, 1, 0.5)
            font.family: "Adwaita Sans"; font.pixelSize: 12
        }
    }
}
