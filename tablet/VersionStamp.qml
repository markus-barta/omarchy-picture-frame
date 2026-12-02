pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// A version, drawn so that its twelve digits read as date, time and tail:
// every part at its own strength, the date tinted. The strengths and the tint
// come from version/calendar-version-display.json, a copy of the INSPR file
// that says how a calendar version is shown; nothing of it is repeated here.
import QtQuick

Row {
    id: stamp

    property string version: ""      // "YYMMDDhhmmss.0.0"
    property var display: null       // the content of calendar-version-display.json
    property color ink: "#FFFFFF"
    property real size: 12
    property bool lead: true         // with the "v" in front

    // The parts in the order of the file's "segments": v, yy, mm, dd, hh, mi, ss, tail.
    readonly property var parts: {
        if (!/^[0-9]{12}\.0\.0$/.test(version))
            return version === "" ? [] : [{ name: "plain", text: version }]
        const cut = { v: "v", yy: version.substring(0, 2), mm: version.substring(2, 4), dd: version.substring(4, 6),
                      hh: version.substring(6, 8), mi: version.substring(8, 10), ss: version.substring(10, 12), tail: version.substring(12) }
        const order = display && display.segments ? display.segments : ["v", "yy", "mm", "dd", "hh", "mi", "ss", "tail"]
        return order.filter((name) => cut[name] !== undefined && (lead || name !== "v")).map((name) => ({ name: name, text: cut[name] }))
    }
    function weightOf(name) {
        const weights = display && display.weights ? display.weights : null
        return weights && weights[name] !== undefined ? weights[name] : 1
    }
    // The date takes the tint, mixed into the ink in the Oklab colour space as the file asks.
    function inkOf(name) {
        const tint = display ? display.tint : null
        if (!tint || !tint.segments || tint.segments.indexOf(name) < 0 || !tint["default"])
            return stamp.ink
        return mixed(stamp.ink, Qt.color(tint["default"]), tint.mix)
    }
    function mixed(a, b, share) {
        const lab = (c) => {
            const lin = (v) => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
            const r = lin(c.r), g = lin(c.g), bl = lin(c.b)
            const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
            const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
            const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)
            return [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s]
        }
        const x = lab(a), y = lab(b)
        const L = x[0] + (y[0] - x[0]) * share, A = x[1] + (y[1] - x[1]) * share, B = x[2] + (y[2] - x[2]) * share
        const l = Math.pow(L + 0.3963377774 * A + 0.2158037573 * B, 3)
        const m = Math.pow(L - 0.1055613458 * A - 0.0638541728 * B, 3)
        const s = Math.pow(L - 0.0894841775 * A - 1.2914855480 * B, 3)
        const out = (v) => Math.max(0, Math.min(1, v <= 0.0031308 ? 12.92 * v : 1.055 * Math.pow(v, 1 / 2.4) - 0.055))
        return Qt.rgba(out(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                       out(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                       out(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s), 1)
    }

    Repeater {
        model: stamp.parts
        Text {
            required property var modelData
            text: modelData.text
            color: stamp.inkOf(modelData.name)
            opacity: stamp.weightOf(modelData.name)
            font.family: "monospace"; font.pixelSize: stamp.size
        }
    }
}
