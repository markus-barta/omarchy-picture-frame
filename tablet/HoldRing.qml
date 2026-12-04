// SPDX-License-Identifier: AGPL-3.0-only
// The ring of a hold (HoldArea): a faint circle that fills clockwise from the
// top as the hold goes on. It is square; its line lies just inside its edge.
import QtQuick

Canvas {
    id: ring

    property real progress: 0
    property real line: 4
    property color tone: "#FFFFFF"

    width: 48; height: width
    onProgressChanged: requestPaint()
    onToneChanged: requestPaint()
    onPaint: {
        const c = getContext("2d")
        c.reset()
        const r = (Math.min(width, height) - line) / 2
        c.lineWidth = line
        c.lineCap = "round"
        c.strokeStyle = Qt.rgba(1, 1, 1, 0.16)
        c.beginPath()
        c.arc(width / 2, height / 2, r, 0, 2 * Math.PI)
        c.stroke()
        if (progress > 0) {
            c.strokeStyle = tone
            c.beginPath()
            c.arc(width / 2, height / 2, r, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * Math.min(1, progress))
            c.stroke()
        }
    }
}
