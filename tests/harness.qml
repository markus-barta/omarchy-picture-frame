// SPDX-License-Identifier: AGPL-3.0-only
// Test harness, not part of the app: starts the frame's Main.qml in a window
// of a given size (meant for the offscreen platform), opens one panel after
// the other and saves a picture of each.
//
// qml6 harness.qml -- app=<folder with Main.qml> out=<folder> size=1024x768
//     steps=photo,bar,settings,album photos=<folder> battery=<dir> backlight=<dir>
//     [remote=<dir>] [state=<dir>] [names=A,B] [limit=<seconds>] [shots=0] [stop=<file>]
//     [more=<file>]
//
// A step is a panel to open ("photo" closes them) or one of these:
//   tag:Name  who:Name  next  night:21-7  call:fn[:text]  scroll:end|<px>   (see next())
//   do:<name>:<fn>[:<arg>]   calls fn of the item whose objectName is name,
//                            as a tap on it would; arg is read as JSON if it
//                            can be ("4", "-1", "0.2"), else as a word
//   look:<name>[@<label>]    logs "harness: look <name>[@<label>] <JSON>":
//                            that item's `look` (what it shows), or "none";
//                            no picture; the label tells two looks apart
//   see:<name>[@<label>]     logs "harness: look see:<name>[@<label>] <JSON>"
//                            with what no look of the app's tells: whether
//                            the item is on screen (`shown`: it and all its
//                            parents visible) and how far the first hold ring
//                            in it has filled (`progress`, 0 to 1, or null);
//                            the label tells two sees of one item apart
//   wait:<seconds>           waits; no picture
//   inbox:<file>             that file handed in as the client's inbox and
//                            taken at once, the next step straight after
//   press:<name>             a finger down on the middle of that item, as a
//                            real press (QtTest's TestEvent): what it does
//                            then is the app's own; the next step straight after
//   slide:<name>             that finger, still down, moved 40 px past the
//                            item's right edge; the next step straight after
//   release:<name>           the finger up where it went down; the next
//                            step straight after
//   touch:<name>:<fx>:<fy>:<dx>:<dy>
//                            a whole touch: down at that share of the item's
//                            width and height, slid dx, dy px in three moves,
//                            up there; the next step straight after (no
//                            commas, so it can stand in steps= too); each
//                            of the four is a plain number such as 0.5 or
//                            -27.5 that stays finite, anything else (blank,
//                            Infinity, 1e3, 400 digits) is not understood
//                            and nothing is touched
//   shot:<label>            a picture now, without the wait before it
// more=<file>: further steps, one a line, that the test appends while the
// app runs (with stop=, the app waits for them after its steps).
//
// It ends in one of these ways, and says which:
//   "harness: done", exit 0       after its steps; with stop=, only once the
//                                 test has written "stop" into that file (the
//                                 app stays on after its steps until then)
//   "harness: timeout", exit 3    after limit seconds (default 60)
//   exit 2                        Main.qml did not load
//   "harness: grab refused", exit 4
// with QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software
// QML_XHR_ALLOW_FILE_READ=1 QML_XHR_ALLOW_FILE_WRITE=1, and XDG_CONFIG_HOME
// set to a folder of the test's own (the settings land in
// $XDG_CONFIG_HOME/picture-frame/frame.conf). console.log reaches stderr
// only with QT_FORCE_STDERR_LOGGING=1. The arguments after "--" reach the
// app too: photos, battery, backlight, remote, state and names are its own.
import QtQuick
import QtQuick.Window
import QtTest

Item {
    id: root
    width: 8; height: 8

    property var win: null
    property var steps: []
    property int at: 0
    property bool ended: false
    property bool holding: false
    property int moreTaken: 0       // the lines of the more= file taken as steps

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
        stopWatch.running = arg("stop") !== ""
        moreWatch.running = arg("more") !== ""
        settle.start()
    }
    function end(code, why) {
        if (ended)
            return
        ended = true
        console.log("harness: " + why)
        Qt.exit(code)
    }

    TestEvent { id: pointer }
    property point pressedAt: Qt.point(0, 0)

    Timer { id: settle; interval: 3500; onTriggered: root.next() }
    Timer { id: wait; interval: 1600; onTriggered: root.grab() }
    Timer { id: pause; onTriggered: { root.at += 1; root.next() } }
    Timer { id: giveUp; interval: 60000; running: true; onTriggered: root.end(3, "timeout") }
    // stop=<file>: the test ends the run by writing "stop" into the file.
    Timer {
        id: stopWatch
        interval: 250
        repeat: true
        onTriggered: {
            let text = ""
            try {
                const request = new XMLHttpRequest()
                request.open("GET", "file://" + root.arg("stop"), false)
                request.send()
                text = request.responseText || ""
            } catch (error) {
                // not there yet
            }
            if (text.indexOf("stop") >= 0) {
                console.log("harness: stopped by the test at step " + root.at + " of " + root.steps.length)
                root.end(0, "done")
            }
        }
    }

    function readText(path) {
        try {
            const request = new XMLHttpRequest()
            request.open("GET", "file://" + path, false)
            request.send()
            return request.responseText || ""
        } catch (error) {
            return ""
        }
    }
    // more=<file>: steps the test adds while the app runs.
    Timer {
        id: moreWatch
        interval: 200
        repeat: true
        onTriggered: {
            const lines = root.readText(root.arg("more")).split("\n").filter((line) => line.trim() !== "")
            if (lines.length <= root.moreTaken)
                return
            root.steps = root.steps.concat(lines.slice(root.moreTaken).map((line) => line.trim()))
            root.moreTaken = lines.length
            if (root.holding) {
                root.holding = false
                root.next()
            }
        }
    }
    // The item of the app with that objectName, or null.
    function named(name, item) {
        if (!item)
            return null
        if (item.objectName === name)
            return item
        for (const child of item.children) {
            const found = named(name, child)
            if (found)
                return found
        }
        return null
    }
    // The first HoldRing at or under item: QML names an object of a type
    // from a .qml file after that file ("HoldRing_QMLTYPE_12(0x…)").
    function ringIn(item) {
        if (String(item).startsWith("HoldRing"))
            return item
        for (const child of item.children) {
            const found = ringIn(child)
            if (found)
                return found
        }
        return null
    }
    function word(text) {
        try {
            return JSON.parse(text)
        } catch (error) {
            return text
        }
    }

    function next() {
        if (ended)
            return
        if (at >= steps.length) {
            if (arg("stop") === "") {
                end(0, "done")
            } else if (!holding) {
                holding = true
                console.log("harness: steps through; the app stays on until the test stops it")
            }
            return
        }
        const what = steps[at]
        if (what.startsWith("look:")) {
            const name = what.substring(5), item = named(name.split("@")[0], win.contentItem)
            console.log("harness: look " + name + " " + (item && item.look !== undefined ? JSON.stringify(item.look) : "none"))
            at += 1
            Qt.callLater(next)
            return
        }
        if (what.startsWith("see:")) {
            const label = what.substring(4), item = named(label.split("@")[0], win.contentItem)
            const ring = item ? ringIn(item) : null
            console.log("harness: look see:" + label + " " + (item ? JSON.stringify({
                shown: item.visible,
                progress: ring ? Math.round(ring.progress * 1000) / 1000 : null }) : "none"))
            at += 1
            Qt.callLater(next)
            return
        }
        if (what.startsWith("press:") || what.startsWith("slide:") || what.startsWith("release:")) {
            const kind = what.substring(0, what.indexOf(":")), name = what.substring(kind.length + 1)
            const item = named(name, win.contentItem)
            let sent = false
            if (item && kind === "press") {
                pressedAt = Qt.point(item.width / 2, item.height / 2)
                sent = pointer.mousePress(item, pressedAt.x, pressedAt.y, Qt.LeftButton, Qt.NoModifier, -1)
            } else if (item && kind === "slide") {
                pressedAt = Qt.point(item.width + 40, item.height / 2)
                sent = pointer.mouseMove(item, pressedAt.x, pressedAt.y, -1, Qt.LeftButton, Qt.NoModifier)
            } else if (item) {
                sent = pointer.mouseRelease(item, pressedAt.x, pressedAt.y, Qt.LeftButton, Qt.NoModifier, -1)
            }
            console.log("harness: " + kind + " " + name + " " + (item ? (sent ? "sent" : "NOT sent") : "no such item"))
            at += 1
            Qt.callLater(next)
            return
        }
        // "touch:name:fx:fy:dx:dy": a finger down at that share of the item's
        // width and height, slid dx, dy px in three moves, let go there.
        if (what.startsWith("touch:")) {
            const parts = what.split(":"), item = named(parts[1], win.contentItem)
            const at0 = [Number(parts[2]), Number(parts[3])], by = [Number(parts[4]), Number(parts[5])]
            // Number() reads a blank as 0 and takes Infinity: only plain numbers count
            const plain = /^-?(\d+\.?\d*|\.\d+)$/
            let sent = false
            // and a plain number with 400 digits still turns into Infinity
            if (parts.length !== 6 || !parts.slice(2).every((part) => plain.test(part) && isFinite(Number(part)))) {
                console.log("harness: touch " + parts.slice(1).join(":") + " not understood (touch:name:fx:fy:dx:dy)")
            } else if (item) {
                const x0 = item.width * at0[0], y0 = item.height * at0[1]
                sent = pointer.mousePress(item, x0, y0, Qt.LeftButton, Qt.NoModifier, -1)
                for (let i = 1; i <= 3; i++)
                    sent = pointer.mouseMove(item, x0 + by[0] * i / 3, y0 + by[1] * i / 3, -1, Qt.LeftButton, Qt.NoModifier) && sent
                sent = pointer.mouseRelease(item, x0 + by[0], y0 + by[1], Qt.LeftButton, Qt.NoModifier, -1) && sent
            }
            console.log("harness: touch " + parts.slice(1).join(":") + " " + (item ? (sent ? "sent" : "NOT sent") : "no such item"))
            at += 1
            Qt.callLater(next)
            return
        }
        if (what.startsWith("shot:")) {
            grab()
            return
        }
        if (what.startsWith("wait:")) {
            pause.interval = Number(what.substring(5)) * 1000
            pause.start()
            return
        }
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
        } else if (what.startsWith("inbox:")) {
            // "inbox:<file>" hands that file in as the client's inbox, and the
            // frame takes it at once, as with its own look once a second; the
            // next step follows straight away (for a test that needs it
            // between two steps less than their usual wait apart).
            const text = readText(what.substring(6))
            const put = new XMLHttpRequest()
            put.open("PUT", "file://" + arg("remote") + "/inbox.json", false)
            put.send(text)
            win.remoteLook(text)
            console.log("harness: inbox handed in: " + text.length + " characters")
            at += 1
            next()
            return
        } else if (what.startsWith("call:")) {
            // "call:name" calls one of the frame's own functions, as a button
            // would; "call:name:text" with that text as its argument.
            const call = what.substring(5).split(":")
            win[call[0]](...call.slice(1))
        } else if (what.startsWith("do:")) {
            const parts = what.split(":"), item = named(parts[1], win.contentItem)
            if (!item || typeof item[parts[2]] !== "function")
                console.log("harness: do " + parts[1] + "." + parts[2] + ": no such item or function")
            else if (parts.length > 3)
                item[parts[2]](word(parts.slice(3).join(":")))
            else
                item[parts[2]]()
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
        const name = arg("out") + "/" + arg("size") + "-" + at + "-" + steps[at].replace(/[:"]/g, "-") + ".png"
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
        if (!ok)
            end(4, "grab refused")
    }
}
