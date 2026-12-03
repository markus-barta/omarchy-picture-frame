// SPDX-License-Identifier: AGPL-3.0-only
// Test harness, not part of the app: starts the frame's Main.qml in a window
// of a given size (meant for the offscreen platform), opens one panel after
// the other and saves a picture of each.
//
// qml6 harness.qml -- app=<folder with Main.qml> out=<folder> size=1024x768
//     steps=photo,bar,settings,album photos=<folder> battery=<dir> backlight=<dir>
//     [remote=<dir>] [state=<dir>] [names=A,B] [limit=<seconds>] [shots=0]
// with QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
// QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1, and XDG_CONFIG_HOME
// set to a folder of the test's own (the settings land in
// $XDG_CONFIG_HOME/picture-frame/frame.conf). console.log reaches stderr
// only with QT_FORCE_STDERR_LOGGING=1. The arguments after "--" reach the
// app too: photos, battery, backlight, remote, state and names are its own.
import QtQuick
import QtQuick.Window

Item {
    id: root
    width: 8; height: 8

    property var win: null
    property var steps: []
    property int at: 0

    function arg(name) {
        const args = Qt.application.arguments
        for (let i = args.length - 1; i > 0; i--) {
            if (args[i].startsWith(name + "="))
                return args[i].substring(name.length + 1)
        }
        return ""
    }

    Component.onCompleted: {
        const made = Qt.createComponent("file://" + arg("app") + "/Main.qml")
        if (made.status !== Component.Ready) {
            console.log("harness: " + made.errorString())
            Qt.exit(2)
            return
        }
        const size = arg("size").split("x")
        win = made.createObject(null, { visibility: Window.Windowed, width: Number(size[0]), height: Number(size[1]) })
        steps = arg("steps").split(",")
        if (arg("limit") !== "")
            giveUp.interval = Number(arg("limit")) * 1000
        settle.start()
    }

    Timer { id: settle; interval: 3500; onTriggered: root.next() }
    Timer { id: wait; interval: 1600; onTriggered: root.grab() }
    Timer { id: giveUp; interval: 60000; running: true; onTriggered: { console.log("harness: timeout"); Qt.exit(3) } }

    function next() {
        if (at >= steps.length) {
            console.log("harness: done")
            Qt.exit(0)
            return
        }
        const what = steps[at]
        // "tag:Name" sets or takes off a name on the photo on screen, with the bar open.
        if (what.startsWith("tag:")) {
            win.open("bar")
            win.toggleName(what.substring(4))
        } else if (what.startsWith("who:")) {
            // "who:Name" shows only the photos with that name; the panel stays as it is.
            win.setWho(what.substring(4))
        } else if (what === "next") {
            win.next()
        } else if (what.startsWith("night:")) {
            // "night:21-7" sets the night hours as the settings sheet would.
            win.setNight(what.substring(6))
        } else if (what.startsWith("call:")) {
            // "call:name" calls one of the frame's own functions, as a button would.
            win[what.substring(5)]()
        } else if (what.startsWith("scroll:")) {
            // "scroll:end" or "scroll:<px>" moves every list on screen that has more than fits.
            for (const list of lists(win.contentItem, [])) {
                if (list.contentHeight > list.height)
                    list.contentY = what === "scroll:end" ? list.contentHeight - list.height : Number(what.substring(7))
            }
        } else {
            win.open(what === "photo" ? "" : what)
        }
        wait.start()
    }
    function lists(item, found) {
        for (const child of item.children) {
            if (child.visible && child.contentY !== undefined && child.contentHeight !== undefined)
                found.push(child)
            lists(child, found)
        }
        return found
    }
    function grab() {
        // shots=0: no picture of a step that only waits.
        if (arg("shots") === "0" && steps[at] === "photo") {
            root.at += 1
            root.next()
            return
        }
        const name = arg("out") + "/" + arg("size") + "-" + at + "-" + steps[at].replace(":", "-") + ".png"
        console.log("harness: state at " + steps[at] + ": osd=" + win.osd + " at=" + win.brightnessAt.toFixed(3)
            + " raw written=" + win.brightnessRaw + " veil=" + win.veil.toFixed(3)
            + (win.choiceLine !== undefined ? " | " + win.choiceLine + " | in the show: " + win.order.length
                + " | shown: " + win.shownUrl.split("/").pop().substring(0, 6) + (win.staying !== "" ? " (staying)" : "") : "")
            + (win.captionWanted !== undefined ? " | caption: " + win.captionWanted + " | kept: " + (win.tags ? JSON.stringify(win.tags).length : 0) + " chars" : "")
            + (win.barLine !== undefined ? " | bar line: " + win.barLine + " | next_ms: " + win.nextAtMs : ""))
        const ok = win.contentItem.grabToImage(function(result) {
            console.log("harness: " + name + " " + (result.saveToFile(name) ? "saved" : "NOT saved"))
            root.at += 1
            root.next()
        })
        if (!ok) {
            console.log("harness: grab refused")
            Qt.exit(4)
        }
    }
}
