// SPDX-License-Identifier: AGPL-3.0-only
// Where a photo that fills the stage lies, by its faces: the part around all
// faces where they fit, around the surest face where they do not.
// Run by photolayer-test.sh: qml6 photolayer-test.qml -- photo=<a 1536x2048 png>
import QtQuick
import "../tablet"

Item {
    id: root
    width: 1024; height: 768
    property string photo: {
        for (const one of Qt.application.arguments)
            if (one.startsWith("photo=")) return one.substring(6)
        return ""
    }
    // A tall photo: a child's face high up (y 0.24 to 0.42), legs and a toy
    // low down taken for a second, larger face. As the finder writes them.
    readonly property var older: [0.4828, 0.5841, 0.2454, 0.2402, 0.8358, 1.0, 0.4062, 0.281, 0.7591, 0.9143]
    readonly property var newer: older.concat([0.4855, 0.3082, 0.3772, 0.2407, 0.5922, 0.4189, 0.3984, 0.2635, 0.5716, 0.3999])
    // Two faces near each other: their box fits.
    readonly property var close: [0.5, 0.35, 0.3, 0.25, 0.7, 0.45, 0.32, 0.27, 0.68, 0.43,
                                  0.4, 0.35, 0.3, 0.25, 0.48, 0.45, 0.32, 0.27, 0.46, 0.43]
    property int step: 0
    property int failures: 0

    PhotoLayer { id: layer; fill: true; source: root.photo ? "file://" + root.photo : "" }

    function say(ok, name, detail) {
        console.log((ok ? "ok   " : "FAIL ") + name + "  | " + detail)
        if (!ok) failures += 1
    }
    // The part of the photo on the stage, from top to bottom, as shares of its height.
    function shownY() {
        const p = layer.picture
        return [-p.y / p.height, (-p.y + height) / p.height]
    }
    function shows(top, bottom) {
        const [from, to] = shownY()
        return top >= from - 0.002 && bottom <= to + 0.002
    }
    function fmt(list) { return list.map((v) => v.toFixed(3)).join(" to ") }

    Timer {
        interval: 300; repeat: true; running: true
        onTriggered: {
            if (!layer.ready) {
                if (layer.failed) { console.log("FAIL the photo did not load: " + root.photo); Qt.exit(1) }
                return
            }
            if (root.step === 0) {
                layer.face = root.older
            } else if (root.step === 1) {
                root.say(!root.shows(0.2407, 0.4189), "P1: the face finder of before (ten numbers): the child's face is cut, as reported",
                         "shown " + root.fmt(root.shownY()))
                layer.face = root.newer
            } else if (root.step === 2) {
                root.say(layer.faceAt === 10 && root.shows(0.2407, 0.4189),
                         "P2: with the surest face known, not all faces fitting: the child's face is whole on the stage",
                         "faceAt " + layer.faceAt + ", shown " + root.fmt(root.shownY()))
                root.say(layer.zoomRoom > 1.01, "P3: the slow zoom has room about that face", "zoom " + layer.zoomRoom.toFixed(3))
                layer.face = root.close
            } else if (root.step === 3) {
                root.say(layer.faceAt === 0 && root.shows(0.25, 0.45), "P4: faces whose box fits: the part around all of them",
                         "faceAt " + layer.faceAt + ", shown " + root.fmt(root.shownY()))
                layer.fill = false
                layer.face = root.newer
            } else if (root.step === 4) {
                root.say(layer.faceAt === 0 && Math.abs(layer.picture.y) < 0.5, "P5: fitted, the whole photo shows: no choice to make",
                         "faceAt " + layer.faceAt + ", y " + layer.picture.y.toFixed(1))
                console.log("photolayer: done")
                Qt.exit(root.failures ? 1 : 0)
            }
            root.step += 1
        }
    }
}
