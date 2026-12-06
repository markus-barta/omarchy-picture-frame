// SPDX-License-Identifier: AGPL-3.0-only
import QtQuick

// A value over a span up to now, for the history panel: a line from the start
// of the span to now, with stretches marked (charging) and the times under
// it. Points are [time in ms, value, marked (0 or 1)]; a gap longer than gap
// (the frame was off, or nothing was read) breaks the line, and the last value
// holds until now where it is not older than gap.
Item {
    id: chart

    property var points: []
    property real low: 0
    property real high: 100
    property bool logScale: false       // the light: 1 lx to 10 000 lx on one scale
    property color ink: Qt.rgba(1, 1, 1, 0.85)
    property color markInk: Qt.rgba(0.6, 0.89, 0.66, 0.28)
    property real now: Date.now()
    property real span: 24 * 3600 * 1000
    property real gap: Math.max(span / 30, 3000)
    // Fitted to what the span shows (linear, with a little room), for the
    // short views where a value moves within a narrow band; the band is
    // written at the top left, with unit after it.
    property bool fitted: false
    property string unit: ""
    readonly property real plotHeight: height - 18
    // what the span shows, and where nothing lies in it, the latest value that still holds
    readonly property var inView: {
        const shown = points.filter((one) => one[0] >= now - span)
        if (shown.length === 0 && points.length > 0) {
            const held = points[points.length - 1]
            if (now - held[0] <= gap && now > held[0])
                return [held]
        }
        return shown
    }
    readonly property real fitLow: inView.length ? Math.min(...inView.map((one) => one[1])) : low
    readonly property real fitHigh: inView.length ? Math.max(...inView.map((one) => one[1])) : high

    function yAt(value) {
        if (fitted) {
            const room = Math.max(1, (fitHigh - fitLow) * 0.15)
            const a = fitLow - room, b = fitHigh + room
            return plotHeight - Math.max(0, Math.min(1, (value - a) / (b - a))) * plotHeight
        }
        const v = logScale ? Math.log(1 + Math.max(0, value)) / Math.LN10 : value
        const a = logScale ? Math.log(1 + low) / Math.LN10 : low
        const b = logScale ? Math.log(1 + high) / Math.LN10 : high
        return plotHeight - Math.max(0, Math.min(1, (v - a) / (b - a))) * plotHeight
    }
    function xAt(time) {
        return Math.max(0, Math.min(1, 1 - (now - time) / span)) * width
    }

    onPointsChanged: plot.requestPaint()
    onNowChanged: plot.requestPaint()
    onSpanChanged: plot.requestPaint()
    onWidthChanged: plot.requestPaint()

    Canvas {
        id: plot
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: chart.plotHeight
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            // a faint line at each quarter of the span
            ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.1)
            ctx.lineWidth = 1
            for (let q = 0; q <= 4; q++) {
                const gx = Math.round(chart.xAt(chart.now - q * chart.span / 4)) + 0.5
                ctx.beginPath(); ctx.moveTo(gx, 0); ctx.lineTo(gx, height); ctx.stroke()
            }
            // What the span shows: its points, and the one before it, from which
            // the line comes in at the left edge (it is held from there).
            const all = chart.points
            const from = chart.now - chart.span
            let first = all.findIndex((one) => one[0] >= from)
            if (first < 0)
                first = all.length
            const before = first > 0 && first < all.length && all[first][0] - all[first - 1][0] <= chart.gap ? all[first - 1] : null
            const pts = all.slice(first)
            // nothing inside the span, but the latest value still holds: from the left edge to now
            if (pts.length === 0 && all.length > 0) {
                const held = all[all.length - 1]
                if (chart.now - held[0] <= chart.gap && chart.now > held[0]) {
                    if (held[2]) {
                        ctx.fillStyle = chart.markInk
                        ctx.fillRect(0, 0, chart.xAt(chart.now), height)
                    }
                    ctx.strokeStyle = chart.ink
                    ctx.lineWidth = 2
                    ctx.beginPath()
                    ctx.moveTo(0, chart.yAt(held[1]))
                    ctx.lineTo(chart.xAt(chart.now), chart.yAt(held[1]))
                    ctx.stroke()
                }
                return
            }
            const last = pts.length > 0 ? pts[pts.length - 1] : null
            const holds = last !== null && chart.now - last[0] <= chart.gap && chart.now > last[0]
            const joined = (i) => i > 0 ? pts[i][0] - pts[i - 1][0] <= chart.gap : before !== null
            // the marked stretches, as a band under the line
            ctx.fillStyle = chart.markInk
            if (before !== null && before[2] && pts.length > 0)
                ctx.fillRect(0, 0, Math.max(1, chart.xAt(pts[0][0])), height)
            for (let i = 0; i + 1 < pts.length; i++) {
                if (pts[i][2] && joined(i + 1)) {
                    const x0 = chart.xAt(pts[i][0]), x1 = chart.xAt(pts[i + 1][0])
                    ctx.fillRect(x0, 0, Math.max(1, x1 - x0), height)
                }
            }
            if (holds && last[2])
                ctx.fillRect(chart.xAt(last[0]), 0, Math.max(1, chart.xAt(chart.now) - chart.xAt(last[0])), height)
            // the line, broken where the frame was off; a point on its own gets a dot
            ctx.strokeStyle = chart.ink
            ctx.lineWidth = 2
            ctx.lineJoin = "round"
            ctx.beginPath()
            if (before !== null && pts.length > 0)
                ctx.moveTo(0, chart.yAt(before[1]))
            for (let i = 0; i < pts.length; i++) {
                const px = chart.xAt(pts[i][0]), py = chart.yAt(pts[i][1])
                if (joined(i))
                    ctx.lineTo(px, py)
                else
                    ctx.moveTo(px, py)
            }
            if (holds)
                ctx.lineTo(chart.xAt(chart.now), chart.yAt(last[1]))
            ctx.stroke()
            ctx.fillStyle = chart.ink
            for (let i = 0; i < pts.length; i++) {
                const alone = !joined(i) && !(i + 1 < pts.length && joined(i + 1)) && !(i === pts.length - 1 && holds)
                if (alone) {
                    ctx.beginPath(); ctx.arc(chart.xAt(pts[i][0]), chart.yAt(pts[i][1]), 2.5, 0, 2 * Math.PI); ctx.fill()
                }
            }
        }
    }
    Text {
        visible: chart.fitted && chart.inView.length > 0
        x: 4; y: 2
        text: (chart.fitLow === chart.fitHigh ? "" + chart.fitLow : chart.fitLow + " … " + chart.fitHigh) + (chart.unit !== "" ? " " + chart.unit : "")
        color: Qt.rgba(1, 1, 1, 0.45)
        font.family: "Adwaita Sans"; font.pixelSize: 11
    }
    // "24 h", "30 min", "30 s"
    function ago(ms) {
        return ms >= 3600000 ? (ms / 3600000).toString().replace(".", ",") + " h"
            : ms >= 60000 ? Math.round(ms / 60000) + " min" : Math.round(ms / 1000) + " s"
    }
    // the times under it: the start of the span, its middle, now
    Repeater {
        model: [[1, "vor " + chart.ago(chart.span)], [0.5, "vor " + chart.ago(chart.span / 2)], [0, "jetzt"]]
        Text {
            required property var modelData
            y: chart.plotHeight + 3
            x: Math.max(0, Math.min(chart.width - width, chart.xAt(chart.now - modelData[0] * chart.span) - width / 2))
            text: modelData[1]
            color: Qt.rgba(1, 1, 1, 0.45)
            font.family: "Adwaita Sans"; font.pixelSize: 11
        }
    }
}
