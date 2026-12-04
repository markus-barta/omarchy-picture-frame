// SPDX-License-Identifier: AGPL-3.0-only
// One of the frame's icons: a line drawing from the Lucide set in icons/.
// They are white; some also exist in dark, for a light ground, and in the
// warning red.
import QtQuick
import QtQuick.Window

Image {
    id: glyph

    // An icon's file name, or one of the frame's own names for what a button does.
    property string kind
    property string tone: "light"   // "light", "dark", "warn", or "warndark" (the warning on a white plate)
    property real size: 28
    property real level: 1          // for "battery": how full it is, 0 to 1

    readonly property string file: {
        switch (kind) {
        case "previous": return "chevron-left"
        case "next": return "chevron-right"
        case "album": return "layout-grid"
        case "hide": return "eye-off"
        case "settings": return "sliders-horizontal"
        case "quit": return "power"
        case "battery": return level < 0.12 ? "battery-warning" : level < 0.4 ? "battery-low" : level < 0.75 ? "battery-medium" : "battery-full"
        }
        return kind
    }

    width: size; height: size
    source: file === "" ? "" : Qt.resolvedUrl("icons/" + file + (tone === "light" ? "" : "-" + tone) + ".svg")
    sourceSize: Qt.size(Math.ceil(size * Screen.devicePixelRatio), Math.ceil(size * Screen.devicePixelRatio))
    smooth: true
}
