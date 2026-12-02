// SPDX-License-Identifier: AGPL-3.0-only
// Picture frame: shows the photos of one folder full screen, one after the
// other. Tap the left or right edge (or swipe) for the previous or next
// photo; tap the middle for the controls, and from there the settings.
//
// Started by ./picture-frame as: qml6 Main.qml -- <photos folder>
// The display's own rotation does not work on every tablet, so the whole
// stage can be turned in steps of 90 degrees.
import QtCore
import QtQuick
import QtQuick.Window
import Qt.labs.folderlistmodel

Window {
    id: win

    visible: true
    visibility: Window.FullScreen
    color: "black"
    title: "Bilderrahmen"

    // ---- settings (kept in ~/.config/picture-frame/frame.conf) ----
    Settings {
        id: prefs
        location: StandardPaths.writableLocation(StandardPaths.GenericConfigLocation) + "/picture-frame/frame.conf"
        property int rotation: 90
        property int seconds: 30
        property bool auto: true          // change the photo by itself
        property bool shuffle: true
        property bool fill: false         // cover the screen (cropping) instead of fitting
        property string effect: "fade"    // none, fade, slide, zoom, flip, random
        property string date: "off"       // off, year, month, day
        property bool motion: false       // slow zoom while a photo is up (Ken Burns)
        property bool dateFaint: false    // the date caption at half strength
        property string night: "off"      // off, or the hours it lasts, as "22-7"
        property real nightLevel: 0.18    // brightness slider position during the night
        property real dayLevel: -1        // the position to return to in the morning; -1: not known
        property bool nightOn: false      // the night dimming is in force (kept over a restart)
        property string hidden: "[]"      // file names left out, as a JSON list
        property string albumView: "months"   // the album overview: months, tiles or plain
        property string albumZoom: "medium"   // its pictures: small, medium or large
    }

    readonly property string home: StandardPaths.writableLocation(StandardPaths.HomeLocation).toString()
    readonly property string stateDir: home + "/.local/state/picture-frame"
    // What the launcher passes after "--", as name=value.
    function given(name) {
        const args = Qt.application.arguments
        for (let i = args.length - 1; i > 0; i--) {
            if (args[i].startsWith(name + "="))
                return args[i].substring(name.length + 1)
        }
        return ""
    }
    readonly property url photosUrl: given("photos") !== ""
        ? "file://" + given("photos")
        : StandardPaths.writableLocation(StandardPaths.PicturesLocation) + "/frame"
    // The battery and the backlight of the tablet in /sys, or "" where there is none.
    readonly property string batteryDir: given("battery")
    readonly property string backlightDir: given("backlight")
    // Photos are decoded no larger than the screen's longer side in real pixels.
    readonly property int pixelBound: Math.max(64, Math.ceil(Math.max(width, height) * Screen.devicePixelRatio))

    // ---- state ----
    property var all: []            // every photo in the folder, by file name
    property var dates: ({})        // URL -> when the photo was taken
    property var hidden: ({})       // file name -> true
    property var focus: ({})        // file name -> where the faces are, from frame-faces.py
    property var order: []          // the photos shown, in display order
    property string known: ""       // the folder's content the lists were built from
    property int pos: 0
    property int direction: 1       // the way the last change went
    property string wanted: ""      // URL waiting to come to the front
    property string osd: ""         // "", "bar", "settings", "hidden" or "album"
    property int hiddenPage: 0
    property string syncLine: ""
    property PhotoLayer front: layerA
    property PhotoLayer back: layerB
    // A running transition: its kind, its way, and how far it is (0 to 1).
    property string effectNow: "fade"
    property int directionNow: 1
    property real t: 0
    onTChanged: if (run.running) applyTransition()
    property real driftTo: 1        // where the slow zoom of the coming photo ends
    property real driftFrom: 1
    property real driftEnd: 1       // where the zoom of the photo on screen ends
    property double driftBegan: 0   // when the zoom of the photo on screen started, in ms
    property int driftLasts: 1      // and how long it takes, in ms
    property PhotoLayer driftCell: null
    readonly property bool nightNow: prefs.nightOn
    property string undoUrl: ""     // the photo just left out, while it can be taken back
    property int batteryPercent: -1 // -1: not known
    property string batteryState: ""    // charging, full, discharging or idle (on power, not charging)
    property string batteryLeft: ""     // "noch ca. 5 h" while on battery
    property var drain: []          // the last discharge currents, to steady that estimate
    property int brightnessMax: 0
    property real brightnessAt: 1   // the slider, 0 to 1
    property int brightnessRaw: 0
    property bool brightnessWaiting: false

    readonly property var hiddenList: all.filter((url) => hidden[nameOf(url)] === true)
    // The album overview shows the photos by date, whatever order they are shown in.
    readonly property var albumUrls: {
        // A photo without a date goes to the end.
        const taken = (url) => {
            const when = dates[url]
            return when && !isNaN(when.getTime()) ? when.getTime() : Infinity
        }
        return all.filter((url) => hidden[nameOf(url)] !== true)
            .sort((a, b) => (taken(a) - taken(b)) || (a < b ? -1 : a > b ? 1 : 0))
    }

    // The date under the photo changes with the photo by fading: out, then
    // the new one in, and the shade under it goes along. A next photo with
    // the same date leaves it standing.
    property string captionText: ""
    property real captionShown: 0   // 0 to 1
    // The photo on screen, or the one coming once its change has begun: a
    // photo that is still being read does not bring its date ahead of itself.
    property string shownUrl: ""
    readonly property string captionWanted: dateText(shownUrl)
    onCaptionWantedChanged: {
        if (captionText === "" || captionShown === 0) {
            captionText = captionWanted
            captionShown = captionWanted === "" ? 0 : 1
        } else {
            captionShown = 0
            captionSwap.restart()
        }
    }
    Behavior on captionShown { NumberAnimation { duration: 450; easing.type: Easing.InOutSine } }
    readonly property string currentUrl: order.length ? order[Math.min(pos, order.length - 1)] : ""

    Component.onCompleted: {
        readBattery()
        readBrightness()
        readFocus()
        try {
            const names = JSON.parse(prefs.hidden), set = {}
            for (const name of names) set[name] = true
            hidden = set
        } catch (error) {
            hidden = ({})
        }
    }

    function nameOf(url) { return url.substring(url.lastIndexOf("/") + 1) }

    // ---- faces ----

    function faceOf(url) {
        const found = focus[nameOf(url)]
        return found && found.length === 6 ? found : []
    }
    // A photo goes into a layer together with what is known about its faces.
    function put(cell, url) {
        cell.face = faceOf(url)
        cell.source = url
    }
    // The face finder runs after a sync and writes its result as a file.
    function readFocus() {
        const request = new XMLHttpRequest()
        request.onreadystatechange = function() {
            if (request.readyState !== XMLHttpRequest.DONE)
                return
            try {
                focus = JSON.parse(request.responseText)
            } catch (error) {
                return
            }
            // The photo waiting behind the one on screen takes it over now; the
            // one on screen keeps its place until it has gone.
            if (wanted !== "" || run.running)
                return
            back.face = faceOf(back.source.toString())
            // A photo that is the only one never goes: it takes its faces over where it stands.
            const found = faceOf(front.source.toString())
            if (order.length === 1 && JSON.stringify(found) !== JSON.stringify(front.face)) {
                front.face = found
                startDrift()
            }
        }
        request.open("GET", stateDir + "/focus.json")
        request.send()
    }

    function shuffled(list) {
        for (let i = list.length - 1; i > 0; i--) {
            const j = Math.floor(Math.random() * (i + 1))
            const held = list[i]; list[i] = list[j]; list[j] = held
        }
        return list
    }

    // ---- which photos, in which order ----

    // Follows the folder as the sync adds and removes files.
    function rebuild() {
        settle.stop()
        ceiling.stop()
        const urls = [], when = {}
        for (let i = 0; i < files.count; i++) {
            const url = files.get(i, "fileUrl").toString()
            urls.push(url)
            when[url] = files.get(i, "fileModified")
        }
        const signature = urls.join("\n")
        if (signature === known)
            return
        known = signature
        dates = when
        all = urls
        arrange()
    }

    // The order after a change of the folder or of what is left out. The
    // photo on screen stays; in random order what was already there keeps
    // its place and new photos land somewhere behind the one on screen.
    function arrange() {
        const visible = all.filter((url) => hidden[nameOf(url)] !== true)
        const current = currentUrl
        let next
        if (!prefs.shuffle) {
            next = visible.slice().sort((a, b) => (dates[a] - dates[b]) || (a < b ? -1 : 1))
        } else {
            const wantedSet = new Set(visible)
            next = order.filter((url) => wantedSet.has(url))
            const had = new Set(next)
            const anchor = next.indexOf(current)
            for (const url of shuffled(visible.filter((u) => !had.has(u)))) {
                const from = anchor + 1
                next.splice(from + Math.floor(Math.random() * (next.length - from + 1)), 0, url)
            }
        }
        order = next
        if (!order.length) {
            wanted = ""
            shownUrl = ""
            run.stop()
            for (const cell of [layerA, layerB]) { cell.source = ""; cell.opacity = 0 }
            return
        }
        const at = order.indexOf(current)
        if (at < 0) {
            pos = Math.min(pos, order.length - 1)
            show(order[pos])
        } else {
            pos = at
            preload()
        }
    }

    function setShuffle(on) {
        prefs.shuffle = on
        if (on && order.length > 1) {
            const current = currentUrl
            order = [current].concat(shuffled(order.filter((url) => url !== current)))
            pos = 0
            preload()
        } else {
            arrange()
        }
    }

    function saveHidden() { prefs.hidden = JSON.stringify(Object.keys(hidden)) }
    function hideCurrent() {
        if (!order.length)
            return
        const set = Object.assign({}, hidden)
        set[nameOf(currentUrl)] = true
        undoUrl = currentUrl
        undoTimer.restart()
        hidden = set
        saveHidden()
        direction = 1
        arrange()
    }
    // Takes the last leaving-out back and shows that photo again.
    function undoHide() {
        const url = undoUrl
        undoUrl = ""
        if (url === "" || hidden[nameOf(url)] !== true)
            return
        unhide(url)
        const at = order.indexOf(url)
        if (at >= 0) { direction = -1; pos = at; show(url) }
    }
    function unhide(url) {
        const set = Object.assign({}, hidden)
        delete set[nameOf(url)]
        hidden = set
        saveHidden()
        arrange()
        if (hiddenPage > 0 && hiddenPage * 12 >= hiddenList.length)
            hiddenPage -= 1
    }

    // ---- changing the photo ----

    function step(delta) {
        if (order.length < 2)
            return
        direction = delta
        pos = (pos + delta + order.length) % order.length
        show(order[pos])
    }
    function next() { step(1) }
    function previous() { step(-1) }
    // Straight to one photo, as the album overview asks for it.
    function jumpTo(url) {
        const at = order.indexOf(url)
        if (at >= 0 && url !== currentUrl) {
            direction = at > pos ? 1 : -1
            pos = at
            show(url)
        }
        open("")
    }

    function show(url) {
        if (run.running) {
            // A change asked for during a change: finish the running one at once.
            run.stop()
            settled()
        }
        wanted = url
        if (back.source.toString() !== url)
            put(back, url)
        advance.stop()
        tryStart()
    }

    function tryStart() {
        if (wanted === "" || back.source.toString() !== wanted)
            return
        if (back.failed) {
            // An unreadable file: leave it out of this run and go on the same way.
            const broken = order.indexOf(wanted)
            if (broken >= 0) {
                const rest = order.slice(); rest.splice(broken, 1); order = rest
            }
            wanted = ""
            if (order.length) {
                pos = ((direction > 0 ? broken : broken - 1) + order.length) % order.length
                show(order[pos])
            }
            return
        }
        if (!back.ready)
            return
        shownUrl = wanted
        const first = front.source.toString() === "" || front.opacity === 0
        const choice = prefs.effect === "random"
            ? ["fade", "slide", "zoom", "flip"][Math.floor(Math.random() * 4)] : prefs.effect
        effectNow = first ? "fade" : choice
        directionNow = direction
        back.z = 2; front.z = 1
        // With motion on, the coming photo already stands where its slow zoom begins.
        // It turns about the eyes, and no further than every face stays in view.
        const inward = Math.random() < 0.5
        back.anchorX = 0.3 + Math.random() * 0.4
        back.anchorY = 0.25 + Math.random() * 0.3
        const most = Math.min(1.12, back.zoomRoom)
        back.drift = prefs.motion ? (inward ? 1 : most) : 1
        driftTo = prefs.motion ? (inward ? most : 1) : 1
        if (effectNow === "none") {
            settled()
            return
        }
        run.duration = effectNow === "fade" ? 1100 : effectNow === "zoom" ? 1300 : 750
        t = 0
        applyTransition()
        run.start()
    }

    // Where both photos are at point t of the running transition.
    function applyTransition() {
        const coming = back, going = front
        if (effectNow === "fade") {
            coming.opacity = t
        } else if (effectNow === "slide") {
            coming.opacity = 1
            coming.shift = (1 - t) * directionNow * stage.width
            going.shift = -t * directionNow * stage.width
        } else if (effectNow === "zoom") {
            coming.opacity = Math.min(1, t * 1.25)
            coming.zoom = 1.18 - 0.18 * t
        } else if (effectNow === "flip") {
            if (t < 0.5) {
                coming.opacity = 0
                going.angle = t * 180 * directionNow
            } else {
                going.opacity = 0
                coming.opacity = 1
                coming.angle = -(1 - t) * 180 * directionNow
            }
        }
    }

    function settled() {
        const shown = back, old = front
        for (const cell of [shown, old]) { cell.shift = 0; cell.zoom = 1; cell.angle = 0 }
        old.opacity = 0
        shown.opacity = 1
        front = shown
        back = old
        wanted = ""
        drifter.stop()
        old.drift = 1
        startDrift()
        preload()
        if (prefs.auto)
            advance.restart()
    }

    // The photo after this one is decoded ahead, so the change starts at once.
    function preload() {
        if (order.length > 1)
            put(back, order[(pos + 1) % order.length])
    }

    // The slow zoom of the photo on screen, over the time it stays up.
    function startDrift() {
        drifter.stop()
        if (!prefs.motion || order.length === 0) {
            front.drift = 1
            return
        }
        const most = Math.min(1.12, front.zoomRoom)
        if (front.drift === driftTo)
            driftTo = front.drift > (1 + most) / 2 ? 1 : most
        driftCell = front
        driftFrom = front.drift
        // Its own copy: driftTo is set anew for the next photo while this one still moves.
        driftEnd = driftTo
        driftBegan = Date.now()
        driftLasts = (prefs.auto ? Math.max(6, prefs.seconds) : 30) * 1000 + 2500
        drifter.start()
    }
    // A zoom this slow needs no more than a dozen steps a second; drawing it
    // at the screen's rate kept the whole tablet busy (about 3 W on an iPad mini 4).
    function driftStep() {
        if (!driftCell) {
            drifter.stop()
            return
        }
        const done = Math.min(1, (Date.now() - driftBegan) / driftLasts)
        // Both ends stay inside the room the faces leave as it is now.
        const room = driftCell.zoomRoom
        const from = Math.min(driftFrom, room), end = Math.min(driftEnd, room)
        driftCell.drift = from + (end - from) * done
        if (done >= 1)
            drifter.stop()
    }
    function setMotion(on) {
        prefs.motion = on
        startDrift()
    }

    function setAuto(on) {
        prefs.auto = on
        if (on) advance.restart(); else advance.stop()
    }
    function setSeconds(seconds) {
        prefs.seconds = seconds
        setAuto(true)
    }

    // ---- controls ----

    function open(what) {
        osd = what
        if (what === "bar") { hideBar.restart(); readBattery(); readBrightness() } else hideBar.stop()
        if (what === "settings") { readSync(); syncPoll.start() } else syncPoll.stop()
        if (what === "hidden") hiddenPage = 0
    }
    function touched() { if (osd === "bar") hideBar.restart() }

    function readFile(path, then) {
        const request = new XMLHttpRequest()
        request.onreadystatechange = function() {
            if (request.readyState === XMLHttpRequest.DONE)
                then(request.responseText || "")
        }
        request.open("GET", "file://" + path)
        request.send()
    }

    // ---- battery ----

    function readBattery() {
        if (batteryDir === "")
            return
        readFile(batteryDir + "/uevent", function(text) {
            const values = {}
            for (const line of text.split("\n")) {
                const at = line.indexOf("=")
                if (at > 0)
                    values[line.substring(0, at).replace("POWER_SUPPLY_", "")] = line.substring(at + 1)
            }
            const percent = parseInt(values.CAPACITY)
            if (isNaN(percent)) {
                batteryPercent = -1
                return
            }
            batteryPercent = percent
            const status = values.STATUS || ""
            batteryState = status === "Discharging" ? "discharging" : status === "Charging" ? "charging"
                : status === "Full" ? "full" : "idle"
            if (batteryState !== "discharging") {
                drain = []
                batteryLeft = ""
                return
            }
            // The time left, from the charge and the mean of the last currents:
            // one reading jumps with every change of the picture.
            const current = Math.abs(parseInt(values.CURRENT_NOW))
            if (current > 0) {
                const recent = drain.slice(-9)
                recent.push(current)
                drain = recent
            }
            const charge = parseInt(values.CHARGE_NOW)
            let minutes = 0
            if (charge > 0 && drain.length) {
                let sum = 0
                for (const one of drain) sum += one
                minutes = charge / (sum / drain.length) * 60
            } else if (parseInt(values.TIME_TO_EMPTY_NOW) > 0) {
                minutes = parseInt(values.TIME_TO_EMPTY_NOW) / 60
            }
            if (minutes <= 0) {
                batteryLeft = ""
            } else if (minutes >= 90) {
                const hours = Math.round(minutes / 30) / 2
                batteryLeft = "noch ca. " + (hours % 1 === 0 ? hours.toFixed(0) : hours.toFixed(1).replace(".", ",")) + " h"
            } else {
                batteryLeft = "noch ca. " + Math.max(5, Math.round(minutes / 5) * 5) + " min"
            }
        })
    }
    readonly property string batteryLine: batteryPercent < 0 ? ""
        : batteryState === "full" ? "Akku voll"
        : "Akku " + batteryPercent + " %" + (batteryState === "charging" ? " · lädt"
            : batteryState === "idle" ? " · am Netz"
            : batteryLeft !== "" ? " · " + batteryLeft : "")

    // ---- brightness ----

    // The slider is finer at the dark end: position p gives 2 + 98 p² percent.
    function readBrightness() {
        if (backlightDir === "")
            return
        readFile(backlightDir + "/max_brightness", function(text) {
            const top = parseInt(text)
            if (isNaN(top) || top <= 0)
                return
            brightnessMax = top
            readFile(backlightDir + "/brightness", function(now) {
                const raw = parseInt(now)
                if (isNaN(raw) || brightnessGap.running)
                    return
                brightnessAt = Math.sqrt(Math.max(0, Math.min(1, (raw * 100 / top - 2) / 98)))
                checkNight()
            })
        })
    }
    function setBrightness(position) {
        if (brightnessMax <= 0)
            return
        brightnessAt = Math.max(0, Math.min(1, position))
        brightnessRaw = Math.max(1, Math.round(brightnessMax * (2 + 98 * brightnessAt * brightnessAt) / 100))
        if (brightnessGap.running) {
            brightnessWaiting = true
            return
        }
        writeBrightness()
        brightnessGap.start()
    }
    // ---- day and night ----

    function isNight() {
        const hours = prefs.night.split("-")
        if (hours.length !== 2)
            return false
        const from = parseInt(hours[0]), to = parseInt(hours[1]), now = new Date()
        const hour = now.getHours() + now.getMinutes() / 60
        return from > to ? (hour >= from || hour < to) : (hour >= from && hour < to)
    }
    // Dims at the start of the night and returns to the day's brightness in the morning.
    function checkNight() {
        if (brightnessMax <= 0)
            return
        const night = isNight()
        if (night === prefs.nightOn)
            return
        prefs.nightOn = night
        if (night) {
            // Started in the night already dimmed, the day's brightness is the one kept before.
            prefs.dayLevel = brightnessAt
            setBrightness(prefs.nightLevel)
        } else {
            setBrightness(prefs.dayLevel >= 0 ? prefs.dayLevel : 1)
        }
    }
    function setNight(hours) {
        prefs.night = hours
        checkNight()
    }
    function setNightLevel(position) {
        prefs.nightLevel = position
        if (nightNow)
            setBrightness(position)
    }

    function writeBrightness() {
        const request = new XMLHttpRequest()
        request.open("PUT", "file://" + backlightDir + "/brightness")
        request.send(String(brightnessRaw))
    }

    // The sync runs as its own service; a request file starts it, and its
    // last result is read back from where it writes it.
    function requestSync() {
        const request = new XMLHttpRequest()
        request.open("PUT", stateDir + "/sync-request")
        request.send(String(Date.now()))
        syncLine = "Abgleich angefordert"
    }
    function readSync() {
        const request = new XMLHttpRequest()
        request.onreadystatechange = function() {
            if (request.readyState !== XMLHttpRequest.DONE)
                return
            try {
                const last = JSON.parse(request.responseText)
                const at = new Date(last.at)
                const clock = at.toLocaleTimeString(Qt.locale("de_AT"), "HH:mm")
                const day = at.toLocaleDateString(Qt.locale("de_AT"), "d. MMM")
                syncLine = last.ok
                    ? last.photos + " Fotos im Album, abgeglichen " + day + " " + clock
                    : "Abgleich " + day + " " + clock + " fehlgeschlagen"
            } catch (error) {
                if (syncLine === "") syncLine = "Noch kein Abgleich"
            }
        }
        request.open("GET", stateDir + "/last-sync.json")
        request.send()
    }

    function dateText(url) {
        const when = dates[url]
        if (prefs.date === "off" || !when || isNaN(when.getTime()))
            return ""
        const pattern = prefs.date === "year" ? "yyyy" : prefs.date === "month" ? "MMMM yyyy" : "d. MMMM yyyy"
        return when.toLocaleDateString(Qt.locale("de_AT"), pattern)
    }

    FolderListModel {
        id: files
        folder: win.photosUrl
        nameFilters: ["*.jpg", "*.jpeg", "*.png", "*.JPG", "*.JPEG", "*.PNG"]
        showDirs: false
        sortField: FolderListModel.Name
        onCountChanged: win.folderChanged()
        onStatusChanged: if (status === FolderListModel.Ready) win.folderChanged()
    }
    function folderChanged() {
        if (all.length === 0) { rebuild(); return }
        settle.restart()
        if (!ceiling.running) ceiling.start()
    }
    // A sync adds files one by one: wait until the folder is quiet, but no
    // longer than the ceiling, so a long first download shows up as it goes.
    Timer { id: settle; interval: 2500; onTriggered: win.rebuild() }
    Timer { id: ceiling; interval: 20000; onTriggered: win.rebuild() }
    Timer { id: advance; interval: Math.max(3, prefs.seconds) * 1000; onTriggered: win.next() }
    Timer { id: hideBar; interval: 6000; onTriggered: if (win.osd === "bar") win.osd = "" }
    Timer { id: syncPoll; interval: 3000; repeat: true; onTriggered: win.readSync() }
    Timer { id: undoTimer; interval: 7000; onTriggered: win.undoUrl = "" }
    Timer {
        id: captionSwap
        interval: 460
        onTriggered: {
            win.captionText = win.captionWanted
            win.captionShown = win.captionWanted === "" ? 0 : 1
        }
    }
    Timer { interval: 30000; repeat: true; running: win.batteryDir !== ""; onTriggered: win.readBattery() }
    // The backlight is written at most every 50 ms while the slider moves.
    Timer {
        id: brightnessGap
        interval: 50
        onTriggered: if (win.brightnessWaiting) { win.brightnessWaiting = false; win.writeBrightness(); start() }
    }
    Timer { id: drifter; interval: 80; repeat: true; onTriggered: win.driftStep() }
    Timer { interval: 120000; repeat: true; running: true; onTriggered: win.readFocus() }
    Timer { interval: 30000; repeat: true; running: true; onTriggered: win.checkNight() }

    NumberAnimation {
        id: run
        target: win; property: "t"
        from: 0; to: 1
        easing.type: Easing.InOutSine
        onFinished: win.settled()
    }

    FontLoader { id: serif; source: "fonts/CormorantGaramond-Italic.ttf" }

    component Heading: Text {
        width: 112
        height: 42
        verticalAlignment: Text.AlignVCenter
        color: Qt.rgba(1, 1, 1, 0.56)
        font.family: "Adwaita Sans"; font.pixelSize: 14
    }

    // ---- the stage, turned as a whole ----
    Item {
        id: stage
        readonly property bool sideways: prefs.rotation % 180 !== 0
        width: sideways ? win.height : win.width
        height: sideways ? win.width : win.height
        anchors.centerIn: parent
        rotation: prefs.rotation
        focus: true

        Keys.onLeftPressed: win.osd === "album" ? albumView.go(albumView.page - 1) : win.previous()
        Keys.onRightPressed: win.osd === "album" ? albumView.go(albumView.page + 1) : win.next()
        Keys.onUpPressed: win.setBrightness(win.brightnessAt + 0.1)
        Keys.onDownPressed: win.setBrightness(win.brightnessAt - 0.1)
        Keys.onSpacePressed: win.setAuto(!prefs.auto)
        Keys.onEscapePressed: win.osd === "" ? Qt.quit() : win.open("")
        Keys.onReturnPressed: win.open(win.osd === "" ? "bar" : win.osd === "bar" ? "settings" : "")
        // With a keyboard attached: R turn, H leave this photo out, U show the
        // last one left out again, L the list of those, F fit or fill,
        // D date, E transition, M motion, N night hours, S sync now, Up and Down brightness,
        // A the album; in the album Left and Right turn the page, V changes the view, Z the size.
        Keys.onPressed: (event) => {
            const cycle = (list, value) => list[(list.indexOf(value) + 1) % list.length]
            if (event.key === Qt.Key_R) prefs.rotation = (prefs.rotation + 90) % 360
            else if (event.key === Qt.Key_H) win.hideCurrent()
            else if (event.key === Qt.Key_U) { if (win.hiddenList.length) win.unhide(win.hiddenList[win.hiddenList.length - 1]) }
            else if (event.key === Qt.Key_L) win.open(win.osd === "hidden" ? "" : "hidden")
            else if (event.key === Qt.Key_A) win.open(win.osd === "album" ? "" : "album")
            else if (event.key === Qt.Key_V && win.osd === "album") prefs.albumView = cycle(["months", "tiles", "plain"], prefs.albumView)
            else if (event.key === Qt.Key_Z && win.osd === "album") prefs.albumZoom = cycle(["small", "medium", "large"], prefs.albumZoom)
            else if (event.key === Qt.Key_F) prefs.fill = !prefs.fill
            else if (event.key === Qt.Key_D) prefs.date = cycle(["off", "year", "month", "day"], prefs.date)
            else if (event.key === Qt.Key_E) prefs.effect = cycle(["none", "fade", "slide", "zoom", "flip", "random"], prefs.effect)
            else if (event.key === Qt.Key_S) win.requestSync()
            else if (event.key === Qt.Key_M) win.setMotion(!prefs.motion)
            else if (event.key === Qt.Key_N) win.setNight(cycle(["off", "20-6", "21-7", "22-7", "23-7"], prefs.night))
        }

        // The two photos of a change swap which one lies on top; that order
        // stays inside this item, below everything else on the stage.
        Item {
            anchors.fill: parent
            PhotoLayer { id: layerA; bound: win.pixelBound; fill: prefs.fill; onReadyChanged: win.tryStart(); onFailedChanged: win.tryStart() }
            PhotoLayer { id: layerB; bound: win.pixelBound; fill: prefs.fill; onReadyChanged: win.tryStart(); onFailedChanged: win.tryStart() }
        }

        // Nothing to show.
        Column {
            anchors.centerIn: parent
            spacing: 10
            visible: win.order.length === 0
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: win.all.length ? "Alle Fotos sind ausgeblendet" : "Noch keine Fotos"
                color: "#E8E8E8"; font.family: "Adwaita Sans"; font.pixelSize: 26; font.weight: Font.Light
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: win.all.length ? "Tippen öffnet die Einstellungen" : win.photosUrl.toString().replace("file://", "")
                color: "#8A8A8A"; font.family: "Adwaita Sans"; font.pixelSize: 14
            }
        }

        // The date the photo was taken: small, in a corner, over a faint shade.
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 150
            opacity: win.captionShown
            visible: opacity > 0
            gradient: Gradient {
                GradientStop { position: 0; color: "transparent" }
                GradientStop { position: 1; color: Qt.rgba(0, 0, 0, prefs.dateFaint ? 0.2 : 0.42) }
            }
        }
        Text {
            id: caption
            anchors { left: parent.left; bottom: parent.bottom; leftMargin: 30; bottomMargin: 22 }
            text: win.captionText
            opacity: win.captionShown * (prefs.dateFaint ? 0.5 : 0.92)
            color: "#FFFFFF"
            font.family: serif.name; font.pixelSize: 27; font.weight: Font.Medium; font.italic: true
            font.letterSpacing: 0.3
        }

        // Touch: edges change the photo, the middle brings the controls.
        MouseArea {
            anchors.fill: parent
            property real startX: 0
            property real startY: 0
            onPressed: (mouse) => { startX = mouse.x; startY = mouse.y }
            onReleased: (mouse) => {
                if (win.osd === "settings" || win.osd === "hidden") {
                    win.open("")
                    return
                }
                const dx = mouse.x - startX, dy = mouse.y - startY
                if (Math.abs(dx) > 48 && Math.abs(dx) > Math.abs(dy) * 1.5) {
                    if (dx < 0) win.next(); else win.previous()
                    return
                }
                if (Math.abs(dx) > 14 || Math.abs(dy) > 14)
                    return
                if (win.order.length === 0) win.open(win.osd === "" ? "settings" : "")
                else if (mouse.x < width * 0.26) win.previous()
                else if (mouse.x > width * 0.74) win.next()
                else win.open(win.osd === "bar" ? "" : "bar")
            }
        }

        // A small mark while the change is off and the controls are away.
        Glyph {
            kind: "pause"
            anchors { left: parent.left; top: parent.top; margins: 22 }
            opacity: !prefs.auto && win.osd === "" && win.order.length > 1 ? 0.45 : 0
            Behavior on opacity { NumberAnimation { duration: 250 } }
        }

        // On battery and getting low: the one thing shown without being asked.
        Row {
            anchors { right: parent.right; top: parent.top; rightMargin: 24; topMargin: 20 }
            spacing: 6
            readonly property bool low: win.batteryState === "discharging" && win.batteryPercent >= 0 && win.batteryPercent < 20
            readonly property bool veryLow: low && win.batteryPercent < 10
            opacity: low ? (veryLow ? 0.96 : 0.62) : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 400 } }
            Glyph {
                kind: "battery"
                level: Math.max(0.08, win.batteryPercent / 100)
                ink: parent.veryLow ? "#FF8F7E" : "#F4F4F4"
            }
            Text {
                height: 28; verticalAlignment: Text.AlignVCenter
                text: win.batteryPercent + " %"
                color: parent.veryLow ? "#FF8F7E" : "#F4F4F4"
                style: Text.Raised; styleColor: Qt.rgba(0, 0, 0, 0.5)
                font.family: "Adwaita Sans"; font.pixelSize: 14
            }
        }

        // Just left a photo out: a few seconds to take that back.
        Rectangle {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: win.osd === "bar" ? bar.height + 46 : 34 }
            width: undoRow.width + 14; height: 54; radius: 27
            color: Qt.rgba(0.07, 0.07, 0.08, 0.82)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
            opacity: win.undoUrl !== "" && (win.osd === "" || win.osd === "bar") ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220 } }
            MouseArea { anchors.fill: parent }
            Row {
                id: undoRow
                anchors.centerIn: parent
                spacing: 12
                Text {
                    height: 42; leftPadding: 16; verticalAlignment: Text.AlignVCenter
                    text: "Foto ausgeblendet"
                    color: Qt.rgba(1, 1, 1, 0.86); font.family: "Adwaita Sans"; font.pixelSize: 15
                }
                Chip { label: "Rückgängig"; onTapped: win.undoHide() }
            }
        }

        // ---- the bar: what you reach for most ----
        Item {
            id: bar
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 34 }
            width: pill.width; height: pill.height + 28 + (dimmer.visible ? dimmer.height + 10 : 0)
            opacity: win.osd === "bar" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

            // Where you are in the album, and how the battery is doing.
            Rectangle {
                anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: -6 }
                visible: status.text !== ""
                width: status.implicitWidth + 28; height: 26; radius: 13
                color: Qt.rgba(0.07, 0.07, 0.08, 0.62)
                Text {
                    id: status
                    anchors.centerIn: parent
                    text: (win.order.length ? (win.pos + 1) + " / " + win.order.length : "")
                        + (win.order.length && win.batteryLine !== "" ? "   ·   " : "") + win.batteryLine
                    color: Qt.rgba(1, 1, 1, 0.84)
                    font.family: "Adwaita Sans"; font.pixelSize: 13; font.letterSpacing: 0.6
                }
            }
            // Brightness: drag along the line.
            Rectangle {
                id: dimmer
                anchors { bottom: pill.top; bottomMargin: 10 }
                visible: win.brightnessMax > 0
                width: pill.width; height: 48; radius: 24
                color: Qt.rgba(0.07, 0.07, 0.08, 0.78)
                border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                Glyph { id: sun; kind: "sun"; x: 18; anchors.verticalCenter: parent.verticalCenter }
                Item {
                    id: track
                    anchors { left: sun.right; leftMargin: 14; right: parent.right; rightMargin: 26; verticalCenter: parent.verticalCenter }
                    height: parent.height
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width; height: 4; radius: 2
                        color: Qt.rgba(1, 1, 1, 0.22)
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * win.brightnessAt; height: 4; radius: 2
                        color: Qt.rgba(1, 1, 1, 0.92)
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        x: parent.width * win.brightnessAt - width / 2
                        width: 22; height: 22; radius: 11
                        color: "#F4F4F4"
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    preventStealing: true
                    function follow(mouse) { win.setBrightness((mouse.x - track.x) / track.width) }
                    onPressed: (mouse) => { hideBar.stop(); follow(mouse) }
                    onPositionChanged: (mouse) => follow(mouse)
                    onReleased: { if (win.nightNow) prefs.nightLevel = win.brightnessAt; win.touched() }
                    onCanceled: win.touched()
                }
            }
            Rectangle {
                id: pill
                anchors.bottom: parent.bottom
                width: row.width + 20; height: 72; radius: 36
                color: Qt.rgba(0.07, 0.07, 0.08, 0.78)
                border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                MouseArea { anchors.fill: parent }   // taps on the pill never reach the photo
                Row {
                    id: row
                    anchors.centerIn: parent
                    RoundButton { kind: "previous"; onActivated: { win.previous(); win.touched() } }
                    RoundButton { kind: prefs.auto ? "pause" : "play"; onActivated: { win.setAuto(!prefs.auto); win.touched() } }
                    RoundButton { kind: "next"; onActivated: { win.next(); win.touched() } }
                    Item {
                        width: 17; height: 64
                        Rectangle { anchors.centerIn: parent; width: 1; height: 26; color: Qt.rgba(1, 1, 1, 0.16) }
                    }
                    RoundButton { kind: "album"; onActivated: win.open("album") }
                    RoundButton { kind: "hide"; onActivated: { win.hideCurrent(); win.touched() } }
                    RoundButton { kind: "settings"; onActivated: win.open("settings") }
                    RoundButton { kind: "close"; onActivated: Qt.quit() }
                }
            }
        }

        // ---- the settings ----
        Rectangle {
            id: sheet
            anchors.centerIn: parent
            width: Math.min(stage.width - 40, 860)
            height: options.height + 44
            scale: Math.min(1, (stage.height - 24) / height)
            radius: 26
            color: Qt.rgba(0.07, 0.07, 0.08, 0.9)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
            opacity: win.osd === "settings" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            Column {
                id: options
                x: 24; y: 22
                width: parent.width - 48
                spacing: 10
                readonly property real room: width - 112

                Row {
                    Heading { text: "Anzeige" }
                    Flow {
                        width: options.room; spacing: 8
                        Chip { label: "Einpassen"; selected: !prefs.fill; onTapped: prefs.fill = false }
                        Chip { label: "Füllen"; selected: prefs.fill; onTapped: prefs.fill = true }
                    }
                }
                Row {
                    Heading { text: "Wechsel" }
                    Flow {
                        width: options.room; spacing: 8
                        Chip { label: "Aus"; selected: !prefs.auto; onTapped: win.setAuto(false) }
                        Repeater {
                            model: [[5, "5 s"], [10, "10 s"], [20, "20 s"], [30, "30 s"], [60, "1 min"], [120, "2 min"], [300, "5 min"], [900, "15 min"]]
                            Chip {
                                required property var modelData
                                label: modelData[1]
                                selected: prefs.auto && prefs.seconds === modelData[0]
                                onTapped: win.setSeconds(modelData[0])
                            }
                        }
                    }
                }
                Row {
                    Heading { text: "Übergang" }
                    Flow {
                        width: options.room; spacing: 8
                        Repeater {
                            model: [["none", "Keiner"], ["fade", "Blende"], ["slide", "Schieben"], ["zoom", "Zoom"], ["flip", "Wenden"], ["random", "Zufall"]]
                            Chip {
                                required property var modelData
                                label: modelData[1]
                                selected: prefs.effect === modelData[0]
                                onTapped: prefs.effect = modelData[0]
                            }
                        }
                    }
                }
                Row {
                    Heading { text: "Bewegung" }
                    Flow {
                        width: options.room; spacing: 8
                        Chip { label: "Aus"; selected: !prefs.motion; onTapped: win.setMotion(false) }
                        Chip { label: "Ken Burns"; selected: prefs.motion; onTapped: win.setMotion(true) }
                    }
                }
                Row {
                    Heading { text: "Reihenfolge" }
                    Flow {
                        width: options.room; spacing: 8
                        Chip { label: "Zufällig"; selected: prefs.shuffle; onTapped: win.setShuffle(true) }
                        Chip { label: "Nach Datum"; selected: !prefs.shuffle; onTapped: win.setShuffle(false) }
                    }
                }
                Row {
                    Heading { text: "Datum" }
                    Flow {
                        width: options.room; spacing: 8
                        Repeater {
                            model: [["off", "Aus"], ["year", "Jahr"], ["month", "Monat"], ["day", "Tag"]]
                            Chip {
                                required property var modelData
                                label: modelData[1]
                                selected: prefs.date === modelData[0]
                                onTapped: prefs.date = modelData[0]
                            }
                        }
                        Item { width: 6; height: 42 }
                        Chip { label: "Dezent"; selected: prefs.dateFaint; onTapped: prefs.dateFaint = !prefs.dateFaint }
                    }
                }
                Row {
                    visible: win.brightnessMax > 0
                    Heading { text: "Nacht" }
                    Flow {
                        width: options.room; spacing: 8
                        Repeater {
                            model: [["off", "Aus"], ["20-6", "20–6 Uhr"], ["21-7", "21–7 Uhr"], ["22-7", "22–7 Uhr"], ["23-7", "23–7 Uhr"]]
                            Chip {
                                required property var modelData
                                label: modelData[1]
                                selected: prefs.night === modelData[0]
                                onTapped: win.setNight(modelData[0])
                            }
                        }
                    }
                }
                Row {
                    visible: win.brightnessMax > 0 && prefs.night !== "off"
                    Heading { text: "Nachthelligkeit" }
                    Flow {
                        width: options.room; spacing: 8
                        Repeater {
                            model: [2, 5, 10, 20]
                            Chip {
                                required property int modelData
                                readonly property real position: Math.sqrt((modelData - 2) / 98)
                                label: modelData + " %"
                                selected: Math.abs(prefs.nightLevel - position) < 0.03
                                onTapped: win.setNightLevel(position)
                            }
                        }
                    }
                }
                Row {
                    Heading { text: "Ausrichtung" }
                    Flow {
                        width: options.room; spacing: 8
                        Repeater {
                            model: [0, 90, 180, 270]
                            Chip {
                                required property int modelData
                                label: modelData + "°"
                                selected: prefs.rotation === modelData
                                onTapped: prefs.rotation = modelData
                            }
                        }
                    }
                }
                Row {
                    Heading { text: "Ausgeblendet" }
                    Flow {
                        width: options.room; spacing: 8
                        Chip {
                            label: win.hiddenList.length === 1 ? "1 Foto ansehen" : win.hiddenList.length + " Fotos ansehen"
                            visible: win.hiddenList.length > 0
                            onTapped: win.open("hidden")
                        }
                        Text {
                            visible: win.hiddenList.length === 0
                            height: 42; verticalAlignment: Text.AlignVCenter
                            text: "Keine"
                            color: Qt.rgba(1, 1, 1, 0.82); font.family: "Adwaita Sans"; font.pixelSize: 15
                        }
                    }
                }
                Row {
                    Heading { text: "Album" }
                    Flow {
                        width: options.room; spacing: 8
                        Chip { label: "Jetzt abgleichen"; onTapped: win.requestSync() }
                        Text {
                            height: 42; verticalAlignment: Text.AlignVCenter
                            text: win.syncLine
                            color: Qt.rgba(1, 1, 1, 0.62); font.family: "Adwaita Sans"; font.pixelSize: 14
                        }
                    }
                }
                Item {
                    width: options.width; height: 46
                    Row {
                        anchors { right: parent.right; bottom: parent.bottom }
                        spacing: 8
                        Chip { label: "Bilderrahmen beenden"; onTapped: Qt.quit() }
                        Chip { label: "Fertig"; selected: true; onTapped: win.open("") }
                    }
                }
            }
        }

        // ---- the whole album, to pick a photo from ----
        AlbumView {
            id: albumView
            anchors.fill: parent
            opacity: win.osd === "album" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            urls: visible ? win.albumUrls : []
            dates: win.dates
            current: win.currentUrl
            serif: serif.name
            view: prefs.albumView
            zoom: prefs.albumZoom
            onViewPicked: (name) => prefs.albumView = name
            onZoomPicked: (name) => prefs.albumZoom = name
            onPicked: (url) => win.jumpTo(url)
            onClosed: win.open("")
        }

        // ---- photos left out: tap one to show it again ----
        Rectangle {
            id: leftOut
            anchors.centerIn: parent
            width: Math.min(stage.width - 40, 700)
            height: leftOutColumn.height + 44
            radius: 26
            color: Qt.rgba(0.07, 0.07, 0.08, 0.92)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
            opacity: win.osd === "hidden" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            readonly property int pages: Math.max(1, Math.ceil(win.hiddenList.length / 12))

            Column {
                id: leftOutColumn
                x: 24; y: 22
                width: parent.width - 48
                spacing: 14

                Text {
                    text: win.hiddenList.length ? "Ausgeblendete Fotos: Antippen zeigt ein Foto wieder an" : "Keine ausgeblendeten Fotos"
                    color: Qt.rgba(1, 1, 1, 0.82); font.family: "Adwaita Sans"; font.pixelSize: 15
                }
                Flow {
                    width: parent.width
                    spacing: 10
                    Repeater {
                        model: win.osd === "hidden" ? win.hiddenList.slice(win.hiddenPage * 12, win.hiddenPage * 12 + 12) : []
                        Rectangle {
                            id: tile
                            required property string modelData
                            width: 153; height: 115; radius: 12
                            color: Qt.rgba(1, 1, 1, tileTap.pressed ? 0.2 : 0.06)
                            Image {
                                anchors { fill: parent; margins: 6 }
                                source: tile.modelData
                                sourceSize: Qt.size(320, 320)
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true; cache: false; autoTransform: true
                            }
                            MouseArea { id: tileTap; anchors.fill: parent; onClicked: win.unhide(tile.modelData) }
                        }
                    }
                }
                Item {
                    width: parent.width; height: 42
                    Row {
                        anchors.left: parent.left
                        spacing: 8
                        visible: leftOut.pages > 1
                        Chip { label: "Zurück"; onTapped: win.hiddenPage = Math.max(0, win.hiddenPage - 1) }
                        Text {
                            height: 42; verticalAlignment: Text.AlignVCenter
                            text: (win.hiddenPage + 1) + " / " + leftOut.pages
                            color: Qt.rgba(1, 1, 1, 0.62); font.family: "Adwaita Sans"; font.pixelSize: 14
                        }
                        Chip { label: "Weiter"; onTapped: win.hiddenPage = Math.min(leftOut.pages - 1, win.hiddenPage + 1) }
                    }
                    Row {
                        anchors.right: parent.right
                        spacing: 8
                        Chip { label: "Einstellungen"; onTapped: win.open("settings") }
                        Chip { label: "Fertig"; selected: true; onTapped: win.open("") }
                    }
                }
            }
        }
    }
}
