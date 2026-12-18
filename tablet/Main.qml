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
import QtQuick.Effects
import Qt.labs.folderlistmodel
import "night.js" as Night
import "light.js" as Light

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
        property string motionLevel: "medium"   // how far it goes: weak, medium or strong
        property string motionTarget: "eyes"    // what it goes to: eyes, center or random
        property bool motionFaces: true         // it stops before a face would be cut
        property string motionWay: "in"         // in, out, or both in turns
        property string motionTime: "full"      // how long a ride takes: full or half of the time a photo is shown, or seconds
        property bool motionEase: true          // it starts and ends softly
        property bool dateFaint: false    // the date caption at half strength
        property string overlayStyle: "fade"    // how the date, the number and the marks sit on the photo: fade, soft, outline, tint, plate
        property string number: "off"     // the photo's number in the album, bottom right: off, x ("#15") or x/y ("15/196")
        property string lastShown: ""     // the photo last on screen (its name without the ending), to go on from after a restart
        property string night: "off"      // off, or the hours it lasts, as "22-7"
        property real nightLevel: 0.1     // position on the brightness rail during the night
        property real dayLevel: -1        // the position to return to in the morning; -1: not known
        property real dimAt: -1           // the brightness set, where it is darker than the backlight goes; -1: it is not
        property int brightnessScale: 1   // 2: the positions above are shares of the backlight (see carryOver)
        property bool nightOn: false      // the night dimming is in force (kept over a restart)
        property string nightStyle: "dark"    // dim: the backlight goes down; dark: the screen goes black and the show stands still
        property string nightWake: "10"       // how long a tap wakes the frame at night: minutes, or "morning"
        property bool nightLonger: false      // on Saturday and Sunday mornings the night lasts an hour longer
        property real nightManualUntil: 0     // "night now": dark until this moment (ms of the wall clock); 0: not
        property real nightBlackAt: -1        // the brightness before the night turned the backlight off; -1: it is not off
        property real lowBatteryAt: -1        // the brightness asked for while "Bitte laden" keeps the backlight low; -1: it is not
        property bool brightnessAuto: false   // the brightness follows the room's light (where there is a light sensor)
        property int brightnessPace: 3        // how many seconds it takes to follow a change of the light (darker: half again as long)
        property real autoRefLux: -1          // lux anchor for autoDay; always lux, also for rollback; -1: none
        property real autoRefRaw: -1          // raw anchor, separate so older releases still read lux
        property string autoRefMode: "lux"    // which anchor drives the controller
        property real autoDay: -1             // the daytime brightness wished for at the anchor light; -1: none yet
        property bool autoNeeded: false       // the wish changed, its light is not taken yet
        property real autoLast: -1            // where the last glide settled (to start from after a restart); -1: none
        property int autoVersion: 0           // 2: the state above is in this form (see autoStart, D9)
        property real autoRefAt: -1           // release 43's anchor brightness: no longer used (see autoStart, D9)
        property bool autoAnchorDue: false    // release 43's pending mark: no longer used (see autoStart, D9)
        // The photos left out, as file names in a JSON list, and of those the
        // ones left out on all devices ("" until first kept). Worked out from
        // the three below once there is a server; written in this form all the
        // same, so that an earlier release reading this file still finds them.
        property string hidden: "[]"
        property string hiddenScope: ""
        // Leaving out and showing again, for the server: [{ id, photo, scope, on }],
        // oldest first, as JSON; each stays until the client says the server has it.
        property string hideQueue: "[]"
        // The server's lists of the photos left out as last taken, by photo id
        // (the file name without its ending): { rev, all, device } as JSON; "" none yet.
        property string hiddenServer: ""
        property real hiddenRev: -1       // its revision, also for an earlier release; -1: none
        // Without such lists: what is left out here, by photo id, with only the
        // requests the server has taken (none still queued): { all, device } as
        // JSON; "" until first kept (then taken from hidden and hiddenScope).
        property string hiddenBase: ""
        property string hideAsking: ""    // the photo just left out while its place is being chosen
        property string range: "all"      // the time the photos shown are from, see rangeTest()
        property string tags: "{}"        // the names set on photos: file name without ending -> list, as JSON
        property string who: ""           // only the photos with this name are shown; empty: all
        property string albumView: "months"   // the album overview: months, tiles or plain
        property string albumZoom: "medium"   // its pictures: small, medium or large
        // Counted up once at each start (see Component.onCompleted). Qt's
        // Settings, finding a setting not yet in the file while it loads,
        // takes a copy of every setting to write, and those it has not loaded
        // yet go into that copy with their defaults: a new version with a new
        // setting wrote the names on photos and the photos left out back as
        // empty. A change once the loading is done takes the copy anew, from
        // what was loaded, before anything is written.
        property int starts: 0
    }

    readonly property string home: StandardPaths.writableLocation(StandardPaths.HomeLocation).toString()
    readonly property string stateDir: given("state") !== "" ? "file://" + given("state") : home + "/.local/state/picture-frame"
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
    // Where the light sensor may appear: a folder of IIO devices (on the tablet
    // /sys/bus/iio/devices), or "" for none. It is looked for while the bar is
    // up, so a sensor that comes later is found too.
    readonly property string lightBase: given("light")
    // The boot clock, sleep included; another file only for tests.
    readonly property string uptimeFile: given("uptime") !== "" ? given("uptime") : "/proc/uptime"
    // Photos are decoded no larger than the screen's longer side in real pixels.
    readonly property int pixelBound: Math.max(64, Math.ceil(Math.max(width, height) * Screen.devicePixelRatio))

    // ---- state ----
    property var all: []            // every photo in the folder, by file name
    property var dates: ({})        // URL -> when the photo was taken
    property var hiddenIds: ({})    // photo id (file name without ending) -> true: left out, see figureHidden()
    property var focus: ({})        // file name -> where the faces are, from frame-faces.py
    property var order: []          // the photos shown, in display order
    property string known: ""       // the folder's content the lists were built from
    property int pos: 0
    property int direction: 1       // the way the last change went
    property string wanted: ""      // URL waiting to come to the front
    property string osd: ""         // "", "bar", "settings", "motion", "choice", "versions", "hidden", "history" or "album"
    property int hiddenPage: 0
    property string syncLine: ""
    property string syncShort: ""   // for the bar's line: "Abgleich 12:12", or the day; "Abgleich fehlgeschlagen"
    property bool syncFailed: false // the last album sync did not succeed
    property PhotoLayer front: layerA
    property PhotoLayer back: layerB
    // A running transition: its kind, its way, and how far it is (0 to 1).
    property string effectNow: "fade"
    property int directionNow: 1
    property real t: 0
    onTChanged: if (run.running) applyTransition()
    // The slow zoom (Ken Burns) of the photo on screen: a ride from one pose
    // to another, see PhotoLayer for what a pose and a ride are.
    property bool rideIn: true      // the newest photo goes inwards (else from enlarged back to whole)
    property real driftFromZ: 1     // the pose the ride started from
    property real driftFromX: 0
    property real driftFromY: 0
    property real driftEndZ: 1      // and the one it ends in
    property real driftEndX: 0
    property real driftEndY: 0
    property real driftGone: 0      // how much of its time the ride has had, in ms
    property int driftLasts: 1      // and how long it takes, in ms
    property PhotoLayer driftCell: null
    readonly property bool nightNow: prefs.nightOn
    // The full night: dark, the show standing still. In the night hours when
    // so set, always on battery, and after "night now"; not while a tap has
    // woken the frame.
    property real clockNow: Date.now()      // moved on by the night's timer, so that what hangs on the time is looked at again
    property bool nightAwake: false         // woken by a tap or from outside, for prefs.nightWake
    property string nightPending: ""        // a photo asked for while the night was dark: shown when it is over
    property string nightMarked: "-"        // what the night mark holds, as last written
    readonly property bool onBattery: batteryState === "discharging"
    // On battery at 5 % or less (or on the cable while the charge falls,
    // see fillTime): "Bitte laden" over the photo, as on the
    // e-ink frame, and the show and the slow zoom stand still until it
    // charges. A dark night still goes over it.
    // Set once per battery reading from the percent and the status together,
    // so that a reading changing both (6 %, discharging to 5 %, charging)
    // never passes through a critical state on its way.
    property bool batteryCritical: false
    property bool criticalOnCable: false    // batteryCritical from a falling charge on the cable
    onBatteryCriticalChanged: {
        if (batteryCritical) {
            open("")
            advance.stop()
            if (run.running) {
                // A change under way is finished at once, as when a night begins.
                run.stop()
                settled()
            }
            if (wanted !== "") {
                // A photo still being read is held (see show) and comes when it charges.
                nightPending = wanted
                wanted = ""
            }
            stopDrift()
            if (brightnessKnown)
                applyBrightness()   // low, while the notice shows (writeBrightness)
        } else if (!nightDark) {
            if (brightnessKnown)
                applyBrightness()   // the brightness asked for again
            // As when a night ends: the photo held back first, then the show.
            if (nightPending !== "") {
                const url = nightPending
                nightPending = ""
                show(url)
            } else if (prefs.auto && order.length > 1) {
                restartAdvance()
            }
            startDrift()
        }
    }
    readonly property bool nightManual: prefs.nightManualUntil > clockNow
    // Dark by the night hours (as set, or always on battery), as against "night now".
    readonly property bool nightHoursDark: nightNow && (prefs.nightStyle === "dark" || onBattery)
    readonly property bool nightDark: brightnessMax > 0 && !nightAwake && (nightManual || nightHoursDark)
    // How the date, the number and the marks sit on the photo, as on the e-ink
    // frame: "fade" a dark fade at the bottom (as before), "soft" a soft
    // outline, "outline" a crisp one, "tint" a grey band behind them, "plate"
    // a white plate with dark letters.
    readonly property var overlayStyles: ["fade", "soft", "outline", "tint", "plate"]
    readonly property string overlay: overlayStyles.indexOf(prefs.overlayStyle) >= 0 ? prefs.overlayStyle : "fade"
    readonly property color overlayInk: overlay === "plate" ? "#1C1C1E" : "#FFFFFF"
    property string undoUrl: ""     // the photo just left out, while it can be taken back
    // Left out on all devices (the house's frames), by photo id -> true; the
    // others are left out on this frame only.
    property var hiddenAllIds: ({})
    // After leaving a photo out: where, while the choice runs ("" ) and
    // once made ("device" or "all"); this device by itself after 5 s.
    property string hideScopeAsked: ""
    property real hideScopeLeft: 1    // the 5 s running down, 1 to 0
    // The requests for the server (prefs.hideQueue), and those of them that
    // went into a state.json written, so the client may have seen them.
    property var hideQueued: []
    property var hideTold: ({})
    property int hideCount: 0       // makes each request's id its own within a run
    // The server's lists as last taken ({ rev, all, device }), or null before
    // the first; without them, what is left out here, by id: { all, device },
    // with the requests the server has taken folded in, never one still queued.
    property var hiddenServer: null
    property var hiddenLocal: ({ all: {}, device: {} })
    property bool prefsLoaded: false    // the settings may be written (see afterLoad)
    property int batteryPercent: -1 // -1: not known
    property string batteryState: ""    // charging, full, discharging or idle (on power, not charging)
    property string batteryLeft: ""     // "noch ca. 5 h" while on battery
    property var drain: []          // the last discharge currents, to steady that estimate
    property string batteryFull: "" // "voll in ca. 2 h" while charging
    property var filling: []        // [ms, charge] while charging, the last ten minutes
    property bool chargeFalling: false  // on the cable, but the charge falls (see fillTime)
    property int brightnessMax: 0
    property real brightnessAt: 1   // the slider, 0 to 1
    // The brightness asked for has been read once since the start: before
    // that, "Bitte laden" does not touch the backlight (its value would be
    // this default, not what is asked for); the first read applies it.
    property bool brightnessKnown: false
    property int brightnessRaw: 0
    property bool brightnessWaiting: false

    readonly property var hiddenList: all.filter((url) => hiddenIds[stemOf(url)] === true)
    // The album overview shows the photos by date, whatever order they are shown in.
    readonly property var albumUrls: {
        // A photo without a date goes to the end.
        const taken = (url) => {
            const when = dates[url]
            return when && !isNaN(when.getTime()) ? when.getTime() : Infinity
        }
        return chosen.slice().sort((a, b) => (taken(a) - taken(b)) || (a < b ? -1 : a > b ? 1 : 0))
    }

    // ---- which photos are shown: not the ones left out, a time range, a name ----
    // The range, in the settings as: "all"; "d30", "d90" the last so many
    // days; "m12", "m24" the last so many months; "ytd" this year;
    // "lastyear"; "thismonth" this month of any year; "onthisday" a week
    // either side of today's date in any year; "years:2024,2025" those years.
    property string today: Qt.formatDate(new Date(), "yyyy-MM-dd")   // changes at midnight, see dayCheck
    function rangeTest(range, today) {
        const now = new Date(today + "T12:00:00"), day = 86400000
        if (range === "ytd")
            return (when) => when.getFullYear() === now.getFullYear()
        if (range === "lastyear")
            return (when) => when.getFullYear() === now.getFullYear() - 1
        if (range === "thismonth")
            return (when) => when.getMonth() === now.getMonth()
        if (range === "onthisday")
            return (when) => {
                // The day of the photo in this year, the one before and the
                // one after: the nearest of the three counts. A 29 February
                // falls on 1 March in a year that has none.
                let apart = Infinity
                for (const year of [now.getFullYear() - 1, now.getFullYear(), now.getFullYear() + 1]) {
                    const then = new Date(year, when.getMonth(), when.getDate(), 12).getTime()
                    apart = Math.min(apart, Math.abs(then - now.getTime()) / day)
                }
                return apart <= 7.5
            }
        if (range.startsWith("years:")) {
            const years = range.substring(6).split(",").map((year) => parseInt(year))
            return (when) => years.indexOf(when.getFullYear()) >= 0
        }
        const count = parseInt(range.substring(1))
        if (range[0] === "d" && count > 0) {
            const from = now.getTime() - count * day
            return (when) => when.getTime() >= from
        }
        if (range[0] === "m" && count > 0) {
            // The same day so many months ago, or the last day of that month
            // where it has no such day (from a 29 February, a 31st).
            const from = new Date(now.getFullYear(), now.getMonth() - count, 1, 12)
            from.setDate(Math.min(now.getDate(), new Date(from.getFullYear(), from.getMonth() + 1, 0).getDate()))
            return (when) => when.getTime() >= from.getTime()
        }
        return null     // "all", and anything not understood
    }
    readonly property var notLeftOut: all.filter((url) => hiddenIds[stemOf(url)] !== true)
    readonly property bool ranged: rangeTest(prefs.range, today) !== null
    // The name whose photos alone are shown, or none. A name that is not
    // offered any more (see names) counts as none.
    readonly property string who: names.indexOf(prefs.who) >= 0 ? prefs.who : ""
    function setWho(name) { prefs.who = names.indexOf(name) >= 0 ? name : "" }
    // Where only one name's photos are shown and that name is taken off the
    // photo on screen, the photo does not leave at once: it stays as long as
    // the bar is open and it is on screen, so a slip of the finger is put
    // right with a second tap on the same photo. It leaves when the bar
    // closes or the show moves on.
    property string staying: ""
    onOsdChanged: if (osd !== "bar") staying = ""
    onShownUrlChanged: {
        if (shownUrl !== staying)
            staying = ""
        if (shownUrl !== "")
            prefs.lastShown = stemOf(shownUrl)
    }
    property bool resumed: false    // the show has gone on from the photo last on screen, once after the start
    readonly property var inChoice: {
        const test = rangeTest(prefs.range, today), name = who, kept = staying
        if (!test && name === "")
            return notLeftOut
        return notLeftOut.filter((url) => {
            if (test) {
                const when = dates[url]
                if (!(when && !isNaN(when.getTime()) && test(when)))
                    return false
            }
            if (name === "" || url === kept)
                return true
            const set = tags[stemOf(url)]
            return Array.isArray(set) && set.indexOf(name) >= 0
        })
    }
    // A choice without a photo in it shows all of them, and the settings say so.
    readonly property bool choiceEmpty: inChoice.length === 0 && notLeftOut.length > 0
    readonly property var chosen: choiceEmpty ? notLeftOut : inChoice
    // Where the photos to show change without anyone arranging them (the
    // range, the name, a name set or taken off, a new day), they are
    // arranged once the change has settled. Who
    // changes them and arranges at once (a folder read anew, a photo left
    // out) has done it by then, and nothing is arranged twice.
    onChosenChanged: Qt.callLater(arrangeIfStale)
    function arrangeIfStale() {
        const shown = new Set(order)
        if (order.length === chosen.length && chosen.every((url) => shown.has(url)))
            return
        arrange()
    }
    readonly property var albumYears: {
        const years = []
        for (const url of notLeftOut) {
            const when = dates[url]
            if (when && !isNaN(when.getTime()) && years.indexOf(when.getFullYear()) < 0)
                years.push(when.getFullYear())
        }
        return years.sort((a, b) => a - b)
    }
    readonly property var rangeYears: prefs.range.startsWith("years:")
        ? prefs.range.substring(6).split(",").map((year) => parseInt(year)) : []
    function toggleYear(year) {
        const years = rangeYears.filter((one) => one !== year)
        if (years.length === rangeYears.length)
            years.push(year)
        prefs.range = years.length ? "years:" + years.sort((a, b) => a - b).join(",") : "all"
    }
    // What the two ranges across the years take in, for the line under the choices.
    readonly property string rangeDetail: {
        const now = new Date(today + "T12:00:00"), place = Qt.locale("de_AT")
        if (prefs.range === "thismonth")
            return ": " + now.toLocaleDateString(place, "MMMM") + " aus allen Jahren"
        if (prefs.range === "onthisday")
            return ": eine Woche vor und nach dem " + now.toLocaleDateString(place, "d. MMMM") + ", aus allen Jahren"
        return ""
    }
    // The choice in a few words, for the row in the settings.
    readonly property string choiceLine: {
        const labels = { all: "Alle Fotos", d30: "Letzte 30 Tage", d90: "Letzte 90 Tage", m12: "Letzte 12 Monate", m24: "Letzte 2 Jahre",
                         ytd: "Dieses Jahr", lastyear: "Letztes Jahr", thismonth: "Dieser Monat", onthisday: "Um diesen Tag" }
        const range = prefs.range.startsWith("years:") ? rangeYears.join(", ") : (labels[prefs.range] || "Alle Fotos")
        const name = who === "" ? range : ranged ? range + " · mit " + who : "Mit " + who
        return name + " · " + (chosen.length === 1 ? "1 Foto" : chosen.length + " Fotos") + (choiceEmpty ? " (Auswahl leer)" : "")
    }
    // The same in a sentence, for the sheet of the choice.
    readonly property string choiceNote: choiceEmpty
        ? "Kein Foto" + (who !== "" ? " mit " + who : "") + (ranged ? " in diesem Zeitraum" : "") + ": es werden alle gezeigt."
        : (chosen.length === 1 ? "1 Foto wird gezeigt" : chosen.length + " Fotos werden gezeigt") + rangeDetail + "."

    // The date under the photo changes with the photo by fading: out, then
    // the new one in, and the shade under it goes along. A next photo with
    // the same date leaves it standing.
    property string captionText: ""
    property real captionShown: 0   // 0 to 1
    // The photo on screen, or the one coming once its change has begun: a
    // photo that is still being read does not bring its date ahead of itself.
    property string shownUrl: ""
    property real shownAt: 0            // when that photo began to come in (ms of the wall clock), for the server's page
    property real advanceFrom: 0        // when the wait for the next photo began (ms of the wall clock)
    readonly property string captionWanted: [dateText(shownUrl), namesText(shownUrl)].filter((part) => part !== "").join(" · ")
    // A photo's number is its place in the whole album, whatever is shown and
    // in which order: the same photo keeps its number. It is counted as the
    // server counts it for the e-ink frame, so both frames give a photo the
    // same number: by the day it was taken (local date), then by its name
    // (the album's id for it). "#15", or "15/196".
    function takenDay(url) {
        const when = new Date(dates[url])
        return when.getFullYear() * 10000 + (when.getMonth() + 1) * 100 + when.getDate()
    }
    readonly property var albumOrder: {
        const day = {}
        for (const url of all)
            day[url] = takenDay(url)
        return all.slice().sort((a, b) => (day[a] - day[b]) || (stemOf(a) < stemOf(b) ? -1 : stemOf(a) > stemOf(b) ? 1 : 0))
    }
    readonly property int shownNumber: albumOrder.indexOf(shownUrl) + 1
    readonly property string numberText: prefs.number === "off" || shownNumber < 1 ? ""
        : prefs.number === "x/y" ? shownNumber + "/" + albumOrder.length : "#" + shownNumber

    // ---- names on photos ----
    // The names that can be set come from the launcher (they are kept in the
    // config on the tablet, see install.sh --names). Which photo has which is
    // kept in the settings. In the bar a tap on a name sets it on the photo
    // on screen, a second takes it off; beside the date stand the names set.
    // Whatever the config holds, a name here is one line of at most
    // nameLength characters and stands once, and there are six at most: so
    // no name can outgrow a button or a line of the caption.
    readonly property int nameLength: 24
    readonly property var names: {
        const list = []
        for (const word of given("names").split(",")) {
            const name = Array.from(word.replace(/\s+/g, " ").trim()).slice(0, nameLength).join("").trim()
            if (name !== "" && list.indexOf(name) < 0 && list.length < 6)
                list.push(name)
        }
        return list
    }
    property var tags: ({})
    function stemOf(url) {
        const name = nameOf(url), dot = name.lastIndexOf(".")
        return dot > 0 ? name.substring(0, dot) : name
    }
    // The names on a photo, in the order they were given at install.
    function namesOf(url) {
        const set = url === "" ? undefined : tags[stemOf(url)]
        return Array.isArray(set) ? names.filter((name) => set.indexOf(name) >= 0) : []
    }
    function namesText(url) {
        const set = namesOf(url)
        return set.length < 2 ? set.join("") : set.slice(0, -1).join(", ") + " & " + set[set.length - 1]
    }
    function toggleName(name) {
        if (shownUrl === "" || names.indexOf(name) < 0)
            return
        const stem = stemOf(shownUrl), next = Object.assign({}, tags)
        const set = Array.isArray(next[stem]) ? next[stem].slice() : []
        const at = set.indexOf(name)
        if (at >= 0)
            set.splice(at, 1)
        else
            set.push(name)
        if (set.length)
            next[stem] = set
        else
            delete next[stem]
        // Taken off where only this name's photos are shown: the photo stays for now (see staying).
        if (name === who && at >= 0 && osd === "bar")
            staying = shownUrl
        tags = next
        prefs.tags = JSON.stringify(next)
        if (name === who && at < 0)
            staying = ""
    }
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
    // Under the settings and the list of photos left out the date steps away: it would show at their edge.
    // So does it where the status line of the open bar would come to lie on
    // it: a caption with names can be long, and a tall stage is narrow.
    readonly property bool captionUnderBar: osd === "bar" && note.visible && caption.x + caption.width + 12 > bar.x + note.x
    property real captionRoom: osd === "settings" || osd === "motion" || osd === "choice" || osd === "versions" || osd === "hidden" || osd === "history" || captionUnderBar ? 0 : 1
    Behavior on captionRoom { NumberAnimation { duration: 180 } }
    readonly property string currentUrl: order.length ? order[Math.min(pos, order.length - 1)] : ""

    Component.onCompleted: {
        Qt.callLater(afterLoad)     // the settings as loaded are what gets written (see starts)
        writeNightMark()        // a mark left by an earlier run is put right at once
        readBattery()
        loadHistory()
        readVersion()
        carryOver()
        readBrightness()
        readFocus()
        try {
            const kept = JSON.parse(prefs.tags)
            tags = kept && typeof kept === "object" && !Array.isArray(kept) ? kept : ({})
        } catch (error) {
            tags = ({})
        }
        // What is left out here, by id, as kept; else (an earlier release) as
        // the photos left out say. Before there was a choice every photo left
        // out counts as left out on all devices (and goes to the server so,
        // see afterLoad).
        let local = takenBase(prefs.hiddenBase)
        if (!local) try {
            local = { all: {}, device: {} }
            const names = JSON.parse(prefs.hidden)
            const everywhere = prefs.hiddenScope === "" ? names : JSON.parse(prefs.hiddenScope)
            for (const name of names) {
                if (typeof name === "string")
                    local.device[stemOf(name)] = true
            }
            for (const name of everywhere) {
                if (typeof name === "string" && local.device[stemOf(name)] === true) {
                    local.all[stemOf(name)] = true
                    delete local.device[stemOf(name)]
                }
            }
        } catch (error) {
            // none, or not readable: nothing left out
        }
        hiddenLocal = local
        hiddenServer = takenLists(prefs.hiddenServer)
        try {
            const kept = JSON.parse(prefs.hideQueue)
            hideQueued = Array.isArray(kept) ? kept.filter((entry) => entry && typeof entry.id === "string"
                && isPhotoId(entry.photo) && (entry.scope === "device" || entry.scope === "all") && typeof entry.on === "boolean") : []
        } catch (error) {
            hideQueued = []
        }
        figureHidden()      // nothing written yet: the settings are still loading
    }
    // Once the settings are loaded: no setting is written before (see starts).
    function afterLoad() {
        prefs.starts += 1
        migrateLightAnchor()
        prefsLoaded = true
        const asking = stemOf(prefs.hideAsking), askingHidden = asking !== "" && startHidden(asking)
        // The photos left out before there was a choice count as left out on
        // all devices: the server hears so, once, every one of them.
        if (prefs.hiddenScope === "") {
            queueHides(Object.keys(hiddenLocal.all).map((id) => [id, "all", true]))
            saveHidden()    // hiddenScope is kept from now on: this happens once
        }
        if (prefs.hiddenBase === "")
            saveBase()
        // A photo left out just before the frame stopped, its place not chosen:
        // this device, as after the 5 s.
        if (asking !== "") {
            const last = hideQueued.filter((entry) => entry.photo === asking).pop()
            if (askingHidden && !(last && last.on))
                queueHides([[asking, "device", true]])
            prefs.hideAsking = ""
        }
    }
    function migrateLightAnchor() {
        // Release 261218095812.0.0 stored raw in the lux key. Run only after
        // starts refreshed Qt Settings' complete loaded snapshot.
        if (prefs.autoRefMode === "raw" && prefs.autoRefRaw < 0) {
            prefs.autoRefRaw = prefs.autoRefLux
            prefs.autoRefLux = -1
        }
    }
    // Left out as the settings file had it at the start.
    function startHidden(id) {
        try {
            return JSON.parse(prefs.hidden).some((name) => typeof name === "string" && stemOf(name) === id)
        } catch (error) {
            return false
        }
    }

    function nameOf(url) { return url.substring(url.lastIndexOf("/") + 1) }

    // ---- faces ----

    function faceOf(url) {
        const found = focus[nameOf(url)]
        return found && found.length >= 6 ? found : []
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
        const urls = [], when = {}, seen = []
        for (let i = 0; i < files.count; i++) {
            const url = files.get(i, "fileUrl").toString()
            urls.push(url)
            when[url] = files.get(i, "fileModified")
            seen.push(url + " " + when[url].getTime())
        }
        // The dates belong to what was read: a photo given another date by
        // the sync comes back with it (the photo's number hangs on it).
        const signature = seen.join("\n")
        if (signature === known)
            return
        known = signature
        dates = when
        all = urls
        saveHidden()    // a photo left out that has come, under whatever ending, is written by its file name
        arrange()
    }

    // The order after a change of the folder or of what is left out. The
    // photo on screen stays; in random order what was already there keeps
    // its place and new photos land somewhere behind the one on screen.
    function arrange() {
        const visible = chosen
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
            shownAt = 0
            run.stop()
            for (const cell of [layerA, layerB]) { cell.source = ""; cell.opacity = 0 }
            return
        }
        const at = order.indexOf(current)
        if (at < 0) {
            pos = Math.min(pos, order.length - 1)
            if (!resumed) {
                // The first photo after a start (an install, a restart) is the
                // one last on screen, where it is still in the show.
                resumed = true
                const back = order.findIndex((url) => stemOf(url) === prefs.lastShown)
                if (back >= 0)
                    pos = back
            }
            show(order[pos])
        } else {
            pos = at
            // While a photo is awaited or coming in, the layer behind is its:
            // the next one is made ready when it has arrived (see settled).
            if (wanted === "" && !run.running) {
                preload()
                // 2. A show that stood still on its only photo goes on when there are more again.
                if (prefs.auto && order.length > 1 && !advance.running)
                    restartAdvance()
            }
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

    function hideCurrent() {
        if (!order.length)
            return
        // One left out just before, its place not chosen yet, keeps the one it would have had.
        if (undoUrl !== "" && hideScopeAsked === "")
            chooseHideScope("device")
        undoUrl = currentUrl
        // Where it is left out: chosen in the panel, this device by itself after 5 s.
        hideScopeAsked = ""
        prefs.hideAsking = nameOf(currentUrl)
        undoTimer.stop()
        scopeRun.restart()
        direction = 1
        figureHidden()
    }
    // Once, for the photo just left out: the server hears where with this.
    function chooseHideScope(scope) {
        if (undoUrl === "" || hideScopeAsked !== "")
            return
        scopeRun.stop()
        hideScopeAsked = scope === "all" ? "all" : "device"
        prefs.hideAsking = ""
        queueHides([[stemOf(undoUrl), hideScopeAsked, true]])
        undoTimer.interval = 2400   // the choice stays in view a moment, with the undo
        undoTimer.restart()
    }
    // Takes the last leaving-out back and shows that photo again, where the
    // server's lists do not leave it out all the same. The server hears of it
    // only if it may have heard of the leaving-out: once the place was chosen
    // and its request went into a state.json written; then it is asked to
    // show the photo again where it was left out, the place of that request
    // (or the one chosen), never what the lists say now.
    function undoHide() {
        const url = undoUrl
        const chosen = hideScopeAsked
        scopeRun.stop()
        undoUrl = ""
        prefs.hideAsking = ""
        if (url === "")
            return
        if (chosen !== "") {
            const photo = stemOf(url)
            let last = -1
            hideQueued.forEach((entry, index) => { if (entry.photo === photo) last = index })
            const entry = last >= 0 && hideQueued[last].on ? hideQueued[last] : null
            if (entry && hideTold[entry.id] !== true)
                saveHideQueue(hideQueued.filter((one, index) => index !== last))
            else
                queueHides([[photo, entry ? entry.scope : chosen, false]])
        }
        figureHidden()
        const at = order.indexOf(url)
        if (at >= 0) { direction = -1; pos = at; show(url) }
    }
    // Shows a photo left out again, where it is left out now: on all devices
    // or on this one.
    function unhide(url) {
        const photo = stemOf(url)
        if (undoUrl !== "" && stemOf(undoUrl) === photo) {
            undoHide()      // the one just left out, while it can be taken back: as the undo
            return
        }
        if (hiddenIds[photo] === true)
            queueHides([[photo, hiddenAllIds[photo] === true ? "all" : "device", false]])
        while (hiddenPage > 0 && hiddenPage * 12 >= hiddenList.length)
            hiddenPage -= 1
    }

    // ---- leaving out, with the server ----
    // What is left out here, or shown again, goes to the server as a request
    // { id, photo, scope, on }: kept in prefs.hideQueue, oldest first, and
    // listed in state.json (hide_queue, the oldest 64) until the inbox says
    // the server has it (hide_done); none is dropped before. The server's own
    // lists come back in the inbox (hidden) and are kept at each new revision.
    // What is left out is worked out from those lists and the requests the
    // server does not have yet, whenever either changes (figureHidden). A
    // photo's id is its file name without the ending: the album's files are
    // matched by that, whatever their ending and whenever they come.
    function isPhotoId(text) { return typeof text === "string" && /^[0-9A-Za-z-]{16,64}$/.test(text) }
    // Lists as the server gives them, or as kept: { rev, all, device } with
    // plain ids, each once; null if they are none.
    function takenLists(given) {
        let lists = given
        if (typeof given === "string") {
            try {
                lists = JSON.parse(given)
            } catch (error) {
                return null
            }
        }
        if (!lists || typeof lists !== "object" || !Number.isInteger(lists.rev) || !Array.isArray(lists.all) || !Array.isArray(lists.device))
            return null
        const ids = (list) => Array.from(new Set(list.slice(0, 4096).filter(isPhotoId)))
        return { rev: lists.rev, all: ids(lists.all), device: ids(lists.device) }
    }
    // What is left out: the server's lists (or, before there are any, what
    // was left out here), with the requests it does not have yet over them,
    // each as the server will apply it: a hide adds the photo to all devices
    // or to this one; a show-again on all devices clears every list of it,
    // on this device only this frame's. The photo whose place is being
    // chosen stays out. Written to the settings (once they are loaded) and
    // the show arranged anew when it changed.
    // One request, as the server applies it, to the sets of ids left out on
    // all devices and on this one.
    function applyRequest(entry, everywhere, here) {
        if (entry.on) {
            (entry.scope === "all" ? everywhere : here)[entry.photo] = true
        } else {
            delete here[entry.photo]
            if (entry.scope === "all")
                delete everywhere[entry.photo]
        }
    }
    // What is left out here without lists from a server, kept or as given; null if it is none.
    function takenBase(text) {
        try {
            const base = JSON.parse(text)
            if (!base || !Array.isArray(base.all) || !Array.isArray(base.device))
                return null
            const set = (list) => { const ids = {}; for (const id of list) if (isPhotoId(id)) ids[id] = true; return ids }
            return { all: set(base.all), device: set(base.device) }
        } catch (error) {
            return null
        }
    }
    function saveBase() {
        if (prefsLoaded)
            prefs.hiddenBase = JSON.stringify({ all: Object.keys(hiddenLocal.all), device: Object.keys(hiddenLocal.device) })
    }
    function figureHidden() {
        const everywhere = {}, here = {}
        if (hiddenServer) {
            for (const id of hiddenServer.all) everywhere[id] = true
            for (const id of hiddenServer.device) here[id] = true
        } else {
            Object.assign(everywhere, hiddenLocal.all)
            Object.assign(here, hiddenLocal.device)
        }
        for (const entry of hideQueued)
            applyRequest(entry, everywhere, here)
        const ids = Object.assign({}, everywhere, here)
        if (undoUrl !== "" && hideScopeAsked === "")
            ids[stemOf(undoUrl)] = true
        const keys = (set) => JSON.stringify(Object.keys(set).sort())
        const changed = keys(ids) !== keys(hiddenIds) || keys(everywhere) !== keys(hiddenAllIds)
        hiddenIds = ids
        hiddenAllIds = everywhere
        if (!prefsLoaded)
            return
        saveHidden()
        if (changed) {
            arrange()
            while (hiddenPage > 0 && hiddenPage * 12 >= hiddenList.length)
                hiddenPage -= 1
        }
    }
    // The photos left out as file names, as earlier releases keep them: the
    // album's file for each id, or the id with ".jpg" for one not there (yet).
    function saveHidden() {
        if (!prefsLoaded)
            return
        const files = {}
        for (const url of win.all)
            files[stemOf(url)] = nameOf(url)
        const names = (ids) => ids.map((id) => files[id] !== undefined ? files[id] : id + ".jpg")
        const left = JSON.stringify(names(Object.keys(hiddenIds)))
        const everywhere = JSON.stringify(names(Object.keys(hiddenAllIds).filter((id) => hiddenIds[id] === true)))
        if (prefs.hidden !== left)
            prefs.hidden = left
        if (prefs.hiddenScope !== everywhere)
            prefs.hiddenScope = everywhere
    }
    // A list of [photo id or file name, "device" or "all", true to leave out or false to show again].
    function queueHides(list) {
        const added = []
        for (const one of list) {
            const photo = stemOf(one[0])
            if (!isPhotoId(photo))
                continue
            hideCount += 1
            added.push({ id: "h" + Date.now().toString(36) + "-" + hideCount.toString(36) + "-" + Math.floor(Math.random() * 46656).toString(36),
                         photo: photo, scope: one[1] === "all" ? "all" : "device", on: one[2] === true })
        }
        if (added.length)
            saveHideQueue(hideQueued.concat(added))
    }
    // The whole queue is kept, however long: a request leaves it only when
    // the server has it (or it is taken back before anyone could see it).
    function saveHideQueue(list) {
        hideQueued = list
        if (prefsLoaded)
            prefs.hideQueue = JSON.stringify(hideQueued)
        figureHidden()
    }
    // The server's lists, at a new revision: kept. True if they were new.
    function takeHidden(given) {
        const lists = takenLists(given)
        if (!lists || (hiddenServer && lists.rev === hiddenServer.rev))
            return false
        hiddenServer = lists
        prefs.hiddenServer = JSON.stringify(lists)
        prefs.hiddenRev = lists.rev
        return true
    }
    // The requests the server has: they leave the queue. True if any did.
    function takeHideDone(ids) {
        if (!Array.isArray(ids) || !ids.length)
            return false
        const done = new Set(ids.slice(0, 256).filter((id) => typeof id === "string"))
        const left = hideQueued.filter((entry) => !done.has(entry.id))
        if (left.length === hideQueued.length)
            return false
        // Without lists from a server, what is left out here takes in what
        // the server has done, in the order it was asked; a request taken
        // back before it was seen (undoHide) never gets here.
        if (!hiddenServer) {
            const everywhere = Object.assign({}, hiddenLocal.all), here = Object.assign({}, hiddenLocal.device)
            for (const entry of hideQueued) {
                if (done.has(entry.id))
                    applyRequest(entry, everywhere, here)
            }
            hiddenLocal = { all: everywhere, device: here }
            saveBase()
        }
        hideQueued = left
        prefs.hideQueue = JSON.stringify(hideQueued)
        return true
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
    // What a touch on the photo was, from where the finger went down (x0, y0)
    // to where it let go (x1, y1), on a stage w wide: "next" or "previous"
    // (a swipe, or a tap on the right or left quarter), "middle" (a tap in the
    // middle), or "" (nothing). A swipe is a clear move sideways: more than
    // 48 px, half as much again sideways as up or down. Anything else that
    // stays within those 48 px is a tap, where it went down: a quick tap on
    // this screen often slides a few millimetres (measured: up to 40 px), and
    // a slide just short of a swipe is still meant as something. Only a
    // longer drag that is no swipe does nothing.
    function stageGesture(x0, y0, x1, y1, w) {
        const dx = x1 - x0, dy = y1 - y0
        if (Math.abs(dx) > 48 && Math.abs(dx) > Math.abs(dy) * 1.5)
            return dx < 0 ? "next" : "previous"
        if (Math.sqrt(dx * dx + dy * dy) > 48)
            return ""
        if (x0 < w * 0.26)
            return "previous"
        if (x0 > w * 0.74)
            return "next"
        return "middle"
    }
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
        if (nightDark || batteryCritical) {
            nightPending = url      // shown when the night is over and the battery charges
            return
        }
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
        shownAt = Date.now()
        const first = front.source.toString() === "" || front.opacity === 0
        const choice = prefs.effect === "random"
            ? ["fade", "slide", "zoom", "flip"][Math.floor(Math.random() * 4)] : prefs.effect
        effectNow = first ? "fade" : choice
        directionNow = direction
        back.z = 2; front.z = 1
        // With motion on, the coming photo already stands where its ride begins:
        // whole to go inwards, enlarged to come back out.
        back.anchorX = 0.25 + Math.random() * 0.5
        back.anchorY = 0.25 + Math.random() * 0.5
        rideIn = prefs.motionWay === "in" ? true : prefs.motionWay === "out" ? false : !rideIn
        back.place(prefs.motion && !rideIn ? back.zoomRoom : 1)
        comingReshaped = false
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
            // Each photo travels as far as it takes to be off the stage at the
            // far end of its way: an enlarged one is wider than the stage and
            // does not stand at its left edge.
            const leftOf = (cell) => -(cell.slideX + cell.drift) * cell.width
            const rightOf = (cell) => (1 - cell.slideX) * cell.width
            coming.shift = (1 - t) * (directionNow > 0 ? rightOf(coming) : leftOf(coming))
            going.shift = t * (directionNow > 0 ? leftOf(going) : rightOf(going))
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
        stopDrift()
        old.place(1)
        // Where the photo came to lie differently while it came in (fit or
        // fill, the stage turned), its pose goes onto its ride as it is now.
        // A change of what is asked of the ride leaves the pose alone: the
        // ride goes on from it.
        if (comingReshaped)
            shown.place(prefs.motion ? Math.min(shown.drift, shown.zoomRoom) : 1)
        comingReshaped = false
        startDrift()
        preload()
        if (prefs.auto)
            restartAdvance()
    }

    // The photo after this one is decoded ahead, so the change starts at once.
    function preload() {
        if (order.length > 1)
            put(back, order[(pos + 1) % order.length])
    }

    // The slow zoom of the photo on screen, over the time it stays up.
    // How long a ride takes, in ms.
    function rideMs() {
        const shown = (prefs.auto ? Math.max(3, prefs.seconds) : 30) * 1000
        if (prefs.motionTime === "full")
            return shown + 2500     // it goes on under the change to the next photo
        if (prefs.motionTime === "half")
            return shown / 2
        const seconds = parseFloat(prefs.motionTime)
        return (isNaN(seconds) ? 10 : Math.max(1, Math.min(120, seconds))) * 1000
    }
    // The same in whole seconds, as the settings show it.
    readonly property int rideSeconds: Math.max(1, Math.round((prefs.motionTime === "full" ? rideMs() - 2500 : rideMs()) / 1000))

    // Sends the photo on screen from the pose it has to an end of its ride:
    // the far one, or back to the whole photo. Called when a photo has come,
    // and whenever what is asked of the ride changes: it goes on from where
    // the photo stands, so nothing jumps.
    function stopDrift() {
        glide.stop()
        drifter.stop()
    }
    function startDrift() {
        if (nightDark || batteryCritical)
            return
        stopDrift()
        if (!prefs.motion || order.length === 0) {
            front.place(1)
            return
        }
        const end = rideIn ? front.zoomRoom : 1
        driftCell = front
        driftFromZ = front.drift; driftFromX = front.slideX; driftFromY = front.slideY
        driftEndZ = end
        driftEndX = (1 - end) * front.ride.x; driftEndY = (1 - end) * front.ride.y
        driftGone = 0
        driftLasts = rideMs()
        // How fast the fastest point of the photo moves at most, in screen
        // pixels a second; the larger of two estimates. One is for growing:
        // the corner furthest from the point the photo grows about, at the
        // larger end of the ride. The other is the way the corners of the
        // photo go from the pose it has to the end pose, which also counts a
        // ride that only moves the photo (after another target was chosen).
        // Half as fast again where the ride starts and ends softly.
        const far = Math.max(driftFromZ, driftEndZ)
        const reachX = Math.max(front.ride.x, 1 - front.ride.x) * front.width
        const reachY = Math.max(front.ride.y, 1 - front.ride.y) * front.height
        const growing = Math.sqrt(reachX * reachX + reachY * reachY) * far * Math.abs(Math.log(driftEndZ / driftFromZ))
        let going = 0
        for (const corner of [[0, 0], [1, 0], [0, 1], [1, 1]]) {
            const acrossBy = ((driftEndZ - driftFromZ) * corner[0] + driftEndX - driftFromX) * front.width
            const downBy = ((driftEndZ - driftFromZ) * corner[1] + driftEndY - driftFromY) * front.height
            going = Math.max(going, Math.sqrt(acrossBy * acrossBy + downBy * downBy))
        }
        // That way is gone through with a zoom growing by the same factor per
        // step, so its fastest moment is faster than the way by the time.
        if (Math.abs(driftEndZ - driftFromZ) > 0.0005)
            going *= Math.max(1, far * Math.abs(Math.log(driftEndZ / driftFromZ)) / Math.abs(driftEndZ - driftFromZ))
        const speed = Math.max(growing, going) / (driftLasts / 1000) * (prefs.motionEase ? 1.5 : 1) * Screen.devicePixelRatio
        // A ride must look smooth. Moved with every frame the screen shows it
        // does at any speed, at the cost of drawing all the time. One so slow
        // that a step of the timer stays under a pixel is moved by the timer,
        // which leaves the tablet cool.
        if (speed * drifter.interval / 1000 <= 1)
            drifter.start()
        else
            glide.start()
    }
    // `passed`: the ms since the step before. A frame that comes late counts
    // for no more than a little over two: the ride then takes that much
    // longer, which shows less than a jump to catch up.
    function driftStep(passed) {
        if (!driftCell) {
            stopDrift()
            return
        }
        driftGone += Math.max(0, Math.min(passed, glide.running ? 36 : drifter.interval))
        const gone = Math.min(1, driftGone / driftLasts)
        const done = prefs.motionEase ? gone * gone * (3 - 2 * gone) : gone
        // By the same factor in every step: the ride looks even, not slower the closer it gets.
        const enlarged = driftFromZ * Math.pow(driftEndZ / driftFromZ, done)
        // The slide goes with the enlargement, so a ride that starts on its own way stays on it.
        const along = Math.abs(driftEndZ - driftFromZ) > 0.0005 ? (enlarged - driftFromZ) / (driftEndZ - driftFromZ) : done
        driftCell.drift = enlarged
        driftCell.slideX = driftFromX + (driftEndX - driftFromX) * along
        driftCell.slideY = driftFromY + (driftEndY - driftFromY) * along
        if (gone >= 1)
            stopDrift()
    }
    // The photo on screen lies differently on the stage now: its pose goes
    // onto the way of the ride as it is now, and the ride goes on from there.
    property bool comingReshaped: false     // the photo coming in came to lie differently since it was placed
    function reseat(cell) {
        if (cell === back && run.running)
            comingReshaped = true
        if (cell !== front || run.running)
            return
        cell.place(prefs.motion ? Math.min(cell.drift, cell.zoomRoom) : 1)
        if (prefs.motion)
            startDrift()
    }
    readonly property real driftMost: prefs.motionLevel === "weak" ? 1.25 : prefs.motionLevel === "strong" ? 2.3 : 1.6
    function setMotion(on) {
        prefs.motion = on
        startDrift()
    }
    function setMotionLevel(level) {
        prefs.motionLevel = level
        prefs.motion = true
        startDrift()
    }
    // The photo on screen turns with it: inwards from where it stands, or back out.
    function setMotionWay(way) {
        prefs.motionWay = way
        if (way !== "both")
            rideIn = way === "in"
        startDrift()
    }

    function setAuto(on) {
        prefs.auto = on
        if (on) restartAdvance(); else advance.stop()
    }
    function setSeconds(seconds) {
        prefs.seconds = seconds
        setAuto(true)
    }
    // "90 s", "3 min", "1 h 30 min"
    function secondsText(seconds) {
        if (seconds < 60)
            return seconds + " s"
        if (seconds % 60 !== 0)
            return Math.floor(seconds / 60) + " min " + (seconds % 60) + " s"
        const minutes = seconds / 60
        if (minutes < 60)
            return minutes + " min"
        return Math.floor(minutes / 60) + " h" + (minutes % 60 ? " " + (minutes % 60) + " min" : "")
    }

    // ---- controls ----

    function open(what) {
        osd = what
        if (what === "bar") { hideBar.restart(); readBattery(); readBrightness(); readSync() } else hideBar.stop()
        if (what === "settings") { readSync(); syncPoll.start() } else syncPoll.stop()
        if (what === "hidden") hiddenPage = 0
        if (what === "history") { lightOpening += 1; lightLive = ({}); lightAsking = ({}); historyNow = Date.now(); searchLight() }
        if (what !== "bar" && what !== "history") lightLooking = false
    }
    // Ends the frame. On the screen that takes a hold (HoldArea), so that a
    // small hand can't end it with a tap; Esc on a keyboard ends it at once.
    function quitFrame(how) {
        console.log("frame: quit (" + how + ")")
        Qt.quit()
    }
    function touched() {
        if (osd === "bar")
            hideBar.restart()
        if (nightAwake && awakeTimer.running)
            extendWake()
    }

    function readFile(path, then) {
        const request = new XMLHttpRequest()
        request.onreadystatechange = function() {
            if (request.readyState === XMLHttpRequest.DONE)
                then(request.responseText || "")
        }
        request.open("GET", "file://" + path)
        request.send()
    }
    // A file whose read waits on hardware, read on a worker thread: the
    // battery's uevent asks its gauge (0.2 to 0.3 s on the tablet), a light
    // sensor that has gone to sleep takes 0.5 s to answer. Read here, on the
    // app's own thread, each froze the slideshow that long: a late tap, a
    // stutter in a fade, the bar a second late. then(text) runs on the app's
    // thread, with "" where the file could not be read, in the order asked.
    function readSlow(path, then) {
        slowAsked += 1
        slowWaiting[slowAsked] = then
        const message = { id: slowAsked, path: path }
        const worker = slowHolder.item
        if (worker && worker.ready)
            worker.sendMessage(message)
        else
            slowQueued.push(message)
    }
    property int slowAsked: 0
    property var slowWaiting: ({})       // id -> then
    property var slowQueued: []         // asked before the worker was ready
    Loader {
        id: slowHolder
        sourceComponent: WorkerScript {
            source: "slow-read.mjs"
            onReadyChanged: {
                if (!ready)
                    return
                const queued = win.slowQueued
                win.slowQueued = []
                for (const message of queued)
                    sendMessage(message)
            }
            onMessage: (answer) => {
                const then = win.slowWaiting[answer.id]
                delete win.slowWaiting[answer.id]
                if (then)
                    then(answer.text)
            }
        }
    }
    // The worker goes before the rest as the app quits: one still there when
    // the QML engine goes hung or crashed the quit about every second time
    // (seen with the window made by the test harness).
    Connections {
        target: Qt.application
        function onAboutToQuit() { slowHolder.active = false }
    }

    // ---- battery ----

    function readBattery() {
        if (batteryDir === "")
            return
        readSlow(batteryDir + "/uevent", function(text) {
            const values = {}
            for (const line of text.split("\n")) {
                const at = line.indexOf("=")
                if (at > 0)
                    values[line.substring(0, at).replace("POWER_SUPPLY_", "")] = line.substring(at + 1)
            }
            const percent = parseInt(values.CAPACITY)
            if (isNaN(percent)) {
                batteryPercent = -1
                batteryCritical = false
                criticalOnCable = false
                return
            }
            batteryPercent = percent
            const status = values.STATUS || ""
            batteryState = status === "Discharging" ? "discharging" : status === "Charging" ? "charging"
                : status === "Full" ? "full" : "idle"
            if (batteryState !== "discharging") {
                drain = []
                batteryLeft = ""
                if (batteryState === "charging")
                    fillTime(parseInt(values.CHARGE_NOW), parseInt(values.CHARGE_FULL))
                else
                    fillTime(0, 0)
                // On the cable but falling, it runs out all the same. Shown
                // for that reason, it stays until the percent is above 5:
                // the dimmed, still frame may gain a little, and the show
                // would undo it. (Plugged in while on battery: it goes.)
                criticalOnCable = batteryState === "charging" && (chargeFalling || criticalOnCable) && percent >= 0 && percent <= 5
                batteryCritical = criticalOnCable
                noteReading("battery", [Date.now(), percent, batteryState === "charging" && !chargeFalling ? 1 : 0])
                return
            }
            fillTime(0, 0)
            criticalOnCable = false
            batteryCritical = percent >= 0 && percent <= 5
            noteReading("battery", [Date.now(), percent, 0])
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
            batteryLeft = minutes > 0 ? "noch " + aboutTime(minutes) : ""
        })
    }
    // The quiet line under the bar's controls: where you are in the album,
    // when the next photo comes, the battery, the light, the last sync. Each
    // part with a meter says how full it is (0 to 1) and whether it warns.
    // Where the screen is too narrow for all of it (portrait, everything at
    // once), it gets shorter: first the battery and the light in a word or a
    // number (the meters say the rest) and no sync, then also no next photo.
    function lineParts(short) {
        return [
            { text: order.length ? (pos + 1) + " / " + order.length : "" },
            { text: short >= 2 ? "" : nextLine },
            { text: short >= 1 ? batteryShort : batteryLine, meter: "battery", level: batteryPercent / 100,
              warn: (batteryState === "discharging" || chargeFalling) && batteryPercent >= 0 && batteryPercent <= 15,
              charging: batteryState === "charging" && !chargeFalling },
            { text: short >= 1 ? lightShort : lightLine, meter: "light", level: lightLevel },
            { text: short >= 1 ? "" : syncShort }
        ].filter((part) => part.text !== "")
    }
    // How wide the line's parts are drawn (see the note under the bar): each
    // text, a meter of about 23 and the row's 6 before it, and between parts
    // the dot with its paddings and the row's 6.
    FontMetrics { id: lineFont; font.family: "Adwaita Sans"; font.pixelSize: 13 }
    function lineWidth(parts) {
        let width = 0
        for (let i = 0; i < parts.length; i++) {
            width += lineFont.advanceWidth(parts[i].text) + 0.6 * parts[i].text.length
            if (parts[i].meter)
                width += 23 + 6
            if (i > 0)
                width += 12 + lineFont.advanceWidth("·") + 6 + 6
        }
        return width
    }
    // The room for the line: the screen less a margin, and the note's padding.
    readonly property real lineRoom: stage.width - 32 - 28
    readonly property int lineShort: lineWidth(lineParts(0)) <= lineRoom ? 0 : lineWidth(lineParts(1)) <= lineRoom ? 1 : 2
    readonly property var barParts: lineParts(lineShort)
    readonly property string barLine: barParts.map((part) => part.text).join("   ·   ")
    // "ca. 5 h", "ca. 2,5 h", "ca. 40 min"
    function aboutTime(minutes) {
        if (minutes >= 90) {
            const hours = Math.round(minutes / 30) / 2
            return "ca. " + (hours % 1 === 0 ? hours.toFixed(0) : hours.toFixed(1).replace(".", ",")) + " h"
        }
        return "ca. " + Math.max(5, Math.round(minutes / 5) * 5) + " min"
    }
    // The time to full, from how fast the charge rose over the last minutes
    // (not from the current, whose sign the gauge does not promise). It is
    // told once the charge has risen for three minutes; it grows as charging
    // slows near the top. fillTime(0, 0): not charging, start again.
    // The gauge says "Charging" while the cable is in, also when the screen
    // takes more than the charger gives. Fallen by more than a thousandth of
    // the full charge against the reading of three minutes ago: chargeFalling,
    // "lädt nicht". Risen by as much against the reading of a minute or of
    // three minutes ago: it charges again. In between, what was said stays.
    function fillTime(charge, full) {
        const now = Date.now()
        if (!(charge >= 0) || !(full > 0)) {
            filling = []
            batteryFull = ""
            chargeFalling = false
            return
        }
        const kept = filling.filter((one) => one[0] <= now && now - one[0] <= 600000)
        kept.push([now, charge])
        filling = kept
        // the newest reading at least `age` ms old, or none
        function before(age) {
            let found = null
            for (const one of kept)
                if (now - one[0] >= age)
                    found = one
            return found
        }
        const step = full / 1000
        const minute = before(60000), three = before(180000)
        if ((minute !== null && charge - minute[1] >= step) || (three !== null && charge - three[1] >= step))
            chargeFalling = false
        else if (three !== null && charge - three[1] < -step)
            chargeFalling = true
        const span = now - kept[0][0]
        const rise = charge - kept[0][1]
        batteryFull = !chargeFalling && full > charge && three !== null && charge > three[1] && rise > 0
            ? "voll in " + aboutTime((full - charge) / rise * span / 60000) : ""
    }
    // ---- light ----

    // The light sensors found under lightBase: [{ dir, at }], at their I2C
    // address ("0x29") from the device tree where it says.
    property var lightSensors: []
    property bool lightFound: false     // capability remains available once found this run
    property real lightLux: -1      // -1: no sensor, or no reading yet
    property real lightValue: -1    // controller input, in lightMode's units
    property string lightMode: "lux"
    property var lightPair: ({ raw: -1, lux: -1 }) // latest complete pair, both from one sweep
    property real lightClip: 65535
    property var lightSamples: ({}) // dir -> last valid sample, for resolution hysteresis and clipping
    property real lightReadAt: 0
    // "Licht 3,4 lx", "Licht 120 lx", "Licht 1.240 lx"
    function luxText(lux) {
        return (lux < 10 ? lux.toFixed(1).replace(".", ",") : Math.round(lux).toLocaleString(Qt.locale("de_DE"), "f", 0)) + " lx"
    }
    readonly property string lightShort: lightValue < 0 ? "" : lightMode === "raw"
        ? Math.round(lightLevel * 100) + " % des Messbereichs" : luxText(lightLux)
    readonly property string lightLine: lightShort === "" ? "" : "Licht " + lightShort
    // A dark room to bright daylight on one scale: 1 lx is a quarter, 10 000 lx full.
    readonly property real lightLevel: Light.level(lightValue, lightMode, lightClip)
    // One search at a time; a search is numbered, and what an older one finds
    // is dropped. Closing the bar ends a search that never finished. A search
    // runs again every 5 minutes and when the history opens, so that a sensor
    // that comes later is found too, also when another one answers already.
    property bool lightLooking: false
    property int lightSearch: 0
    property real lightSearched: 0     // when the last search ended (ms)
    function searchLight() {
        if (lightLooking || lightBase === "")
            return
        lightLooking = true
        lightSearch += 1
        findLight(0, [], lightSearch)
    }
    function readLight() {
        if (lightBase === "")
            return
        if (lightSensors.length === 0 || Date.now() - lightSearched > 5 * 60000 || Date.now() < lightSearched) {
            searchLight()
            if (lightSensors.length === 0)
                return
        }
        // one sweep at a time: two sensors take about a second, and a new one
        // every second would drop each before it ends; a sweep stuck for 15 s
        // gives way
        if (lightSweeping && Date.now() - lightSweepAt < 15000 && Date.now() >= lightSweepAt)
            return
        lightRead += 1
        lightSweeping = true
        lightSweepAt = Date.now()
        readLux(lightSensors, 0, [], lightRead)
    }
    property bool lightSweeping: false
    property int lightSweeps: 0         // sweeps ended since the start
    property real lightSweepAt: 0
    function findLight(n, found, search) {
        if (search !== lightSearch)
            return
        if (n > 7) {
            lightLooking = false
            lightSearched = Date.now()
            lightSensors = found
            if (found.length > 0)
                lightFound = true
            if (found.length === 0) {
                lightRead += 1      // a read under way for the sensors before no longer counts
                lightLux = -1
                lightValue = -1
            } else {
                lightRead += 1
                readLux(found, 0, [], lightRead)
            }
            return
        }
        const dir = lightBase + "/iio:device" + n
        readLightFiles(dir, function(reading) {
            if (Light.sample(reading, null, 0) === null)
                return findLight(n + 1, found, search)
            readSlow(dir + "/uevent", function(info) {
                const at = (info.match(/^OF_FULLNAME=.*@([0-9a-fA-F]+)\s*$/m) || [])[1]
                findLight(n + 1, found.concat([{ dir: dir, at: at ? "0x" + at.toUpperCase() : "" }]), search)
            })
        })
    }
    // The brighter of the sensors counts: another may face away or be shaded.
    // None answering: hold the output until a valid reading returns; the
    // periodic search still finds replacements. Reads are numbered too:
    // only the latest one's outcome counts.
    property int lightRead: 0
    // Keep hardware reads off the UI thread, including the optional raw and
    // exposure attributes. Check exposure again after the count: a change
    // halfway through a sweep is discarded, rather than a false light step.
    function readLightFiles(dir, then) {
        const files = ["in_illuminance_integration_time", "in_illuminance_calibscale",
            "in_illuminance_input", "in_illuminance_both_raw",
            "in_illuminance_integration_time", "in_illuminance_calibscale", "name"]
        const values = []
        const next = function(i) {
            if (i >= files.length) {
                if (values[0] !== values[4] || values[1] !== values[5])
                    return then({ lux: "", both: "", time: "", gain: "" })
                return then({ lux: values[2], both: values[3], time: values[0], gain: values[1], name: values[6] })
            }
            readSlow(dir + "/" + files[i], function(text) {
                values.push(text.trim())
                next(i + 1)
            })
        }
        next(0)
    }
    function readLux(sensors, i, values, read) {
        if (read !== lightRead)
            return
        if (i >= sensors.length) {
            lightSweeping = false
            lightSweeps += 1
            const combined = Light.combine(values)
            if (combined.value < 0) {
                lightLux = -1
                lightValue = -1
                return
            }
            lightMode = combined.mode
            lightClip = combined.clip
            if (combined.raw > 0 && combined.lux > 0)
                lightPair = combined
            lightValue = combined.value
            lightLux = lightMode === "lux" ? lightValue : -1
            lightReadAt = Date.now()
            noteReading(lightMode === "raw" ? "relative" : "light", [lightReadAt, lightValue])
            return
        }
        const dir = sensors[i].dir
        readLightFiles(dir, function(reading) {
            if (read !== lightRead)
                return
            const physical = nightDark ? 0 : batteryCritical ? 1 / 12 : Math.max(floorAt, brightnessAt)
            const fresh = Light.sample(reading, lightSamples[dir], physical)
            const sample = Light.hold(fresh, lightSamples[dir], Date.now())
            if (fresh !== null) {
                const next = Object.assign({}, lightSamples)
                next[dir] = sample
                lightSamples = next
            }
            readLux(sensors, i + 1, values.concat([sample]), read)
        })
    }
    // The history's sensors, live: dir -> { lux, both, ir, low, high }, both
    // and ir the raw counts (all light, infrared), low and high of both since
    // the history opened. Each opening is numbered, and an answer from an
    // earlier one is dropped; a sensor still answering is not asked again.
    property var lightLive: ({})
    property int lightOpening: 0
    property var lightAsking: ({})     // dir -> the opening whose reads are under way
    function readLightLive() {
        const opening = lightOpening
        for (const sensor of lightSensors) {
            const dir = sensor.dir
            if (lightAsking[dir] !== undefined)
                continue
            const asking = Object.assign({}, lightAsking)
            asking[dir] = opening
            lightAsking = asking
            // only the opening that set the mark takes it away
            const done = function() {
                if (lightAsking[dir] !== opening)
                    return
                const left = Object.assign({}, lightAsking)
                delete left[dir]
                lightAsking = left
            }
            readSlow(dir + "/in_illuminance_input", function(lux) {
                readSlow(dir + "/in_illuminance_both_raw", function(both) {
                    readSlow(dir + "/in_illuminance_ir_raw", function(ir) {
                        done()
                        if (opening !== lightOpening)
                            return
                        const live = Object.assign({}, lightLive)
                        const was = live[dir] || {}
                        const raw = parseInt(both)
                        live[dir] = { lux: parseFloat(lux), both: raw, ir: parseInt(ir),
                                      low: isNaN(raw) ? was.low : Math.min(raw, was.low === undefined ? raw : was.low),
                                      high: isNaN(raw) ? was.high : Math.max(raw, was.high === undefined ? raw : was.high) }
                        lightLive = live
                        // for the history's chart only; the light that counts comes from the sweeps (readLux)
                        if (lightMode === "raw") {
                            const samples = lightSensors.map((one) => {
                                const value = live[one.dir] || {}, sample = lightSamples[one.dir] || {}
                                return Light.sample({ lux: value.lux, both: value.both,
                                    time: sample.time || "", gain: sample.gain || "", name: sample.name }, sample,
                                    nightDark ? 0 : batteryCritical ? 1 / 12 : Math.max(floorAt, brightnessAt))
                            })
                            const combined = Light.combine(samples)
                            if (combined.mode === "raw" && combined.value >= 0)
                                noteReading("relative", [Date.now(), combined.value])
                        } else {
                            const values = lightSensors.map((one) => (live[one.dir] || {}).lux).filter((v) => v >= 0)
                            if (values.length > 0)
                                noteReading("light", [Date.now(), Math.max(...values)])
                        }
                    })
                })
            })
        }
    }

    // ---- the history: the battery and the light over time ----
    // Two speeds. Every minute a value of each, kept for 49 h in history.json
    // in the state folder, so that a restart of the frame keeps them:
    // { battery: [[ms, percent, charging 0/1]], light: [[ms, lux]] }; written
    // every 5 minutes. And every single reading of the last 15 minutes, only in
    // memory: twice a second while the history is open, for the short views.
    // A file cut off by a crash reads as none; the history then starts anew.
    property var history: ({ battery: [], light: [], relative: [] })
    property var recent: ({ battery: [], light: [], relative: [] })
    property real historyNow: Date.now()
    property real historySpan: 24 * 3600 * 1000     // the view chosen in the history panel
    readonly property var historyViews: [[60000, "1 Min"], [600000, "10 Min"], [3600000, "1 Std"], [21600000, "6 Std"], [86400000, "24 Std"], [172800000, "48 Std"]]
    // What a view draws: the readings for the short views, the minutes for the long.
    function historyOf(kind) {
        return historySpan <= 15 * 60000 ? recent[kind] : history[kind]
    }
    function loadHistory() {
        const request = new XMLHttpRequest()
        request.onreadystatechange = function() {
            if (request.readyState !== XMLHttpRequest.DONE)
                return
            try {
                const kept = JSON.parse(request.responseText)
                const fine = (list) => Array.isArray(list) ? list.filter((one) => Array.isArray(one) && one.length >= 2
                    && typeof one[0] === "number" && typeof one[1] === "number") : []
                history = { battery: fine(kept.battery), light: fine(kept.light), relative: fine(kept.relative) }
            } catch (error) {
                // none yet, or cut off: start anew
            }
        }
        request.open("GET", stateDir + "/history.json")
        request.send()
    }
    // A reading as it comes: into the last 15 minutes.
    function noteReading(kind, entry) {
        const now = entry[0]
        const list = recent[kind].filter((one) => one[0] <= now && now - one[0] <= 15 * 60000)
        list.push(entry)
        const next = Object.assign({}, recent)
        next[kind] = list
        recent = next
        if (osd === "history")
            historyNow = now
    }
    property int historyMinutes: 0
    function sampleHistory() {
        const now = Date.now()
        const kept = (list) => list.filter((one) => one[0] <= now && now - one[0] <= 49 * 3600 * 1000)
        const battery = kept(history.battery)
        if (batteryPercent >= 0)
            battery.push([now, batteryPercent, batteryState === "charging" && !chargeFalling ? 1 : 0])
        const light = kept(history.light)
        if (lightLux >= 0)
            light.push([now, Math.round(lightLux * 10) / 10])
        const relative = kept(history.relative)
        if (lightMode === "raw" && lightValue >= 0)
            relative.push([now, Math.round(lightValue * 10) / 10])
        history = { battery: battery, light: light, relative: relative }
        historyNow = now
        historyMinutes += 1
        if (historyMinutes % 5 === 0) {
            const request = new XMLHttpRequest()
            request.open("PUT", stateDir + "/history.json")
            request.send(JSON.stringify(history))
        }
    }

    readonly property string batteryShort: batteryPercent < 0 ? "" : batteryState === "full" ? "Akku voll" : "Akku " + batteryPercent + " %"
    readonly property string batteryLine: batteryPercent < 0 ? ""
        : batteryState === "full" ? "Akku voll"
        : "Akku " + batteryPercent + " %" + (batteryState === "charging" ? (chargeFalling ? " · lädt nicht" : " · lädt" + (batteryFull !== "" ? ", " + batteryFull : ""))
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
                // D7: with automatic brightness on, the frame's own value is the
                // truth once known: a glide is not kept in the settings at every
                // step, so the backlight and dimAt may lag behind it. Also at night
                // and on a low battery (a read landing in the fade into the dark
                // would take the value last kept instead of the one reached);
                // only the values those recorded (below) are taken back.
                if (brightnessKnown && prefs.brightnessAuto && prefs.nightBlackAt < 0 && prefs.lowBatteryAt < 0)
                    return
                if (prefs.nightBlackAt < 0 && prefs.lowBatteryAt >= 0) {
                    // "Bitte laden" kept the backlight low: what was asked for
                    // is what stood before. Written anew: low again while the
                    // battery holds, else as asked.
                    brightnessAt = prefs.lowBatteryAt
                    brightnessKnown = true
                    applyBrightness()
                    checkNight()
                    return
                }
                if (prefs.nightBlackAt >= 0) {
                    // The night turned the backlight off: what was asked for is
                    // what stood before. Back on if the night is over meanwhile.
                    brightnessAt = prefs.nightBlackAt
                    brightnessKnown = true
                    if (!nightDark) {
                        prefs.nightBlackAt = -1
                        applyBrightness()
                    }
                    checkNight()    // the night kept from before may be over by now
                    return
                }
                const atFloor = Math.abs(raw - rawAt(floorAt)) <= 1
                // Once after an update: the floor of the version before may still stand.
                const atFloorBefore = floorBefore > 0 && Math.abs(raw - Math.max(1, Math.round(top * floorBefore))) <= 1
                floorBefore = 0
                if ((atFloor || atFloorBefore) && prefs.dimAt >= 0 && prefs.dimAt < floorAt) {
                    // The backlight stands where the frame keeps it for a darker setting: that setting holds.
                    brightnessAt = prefs.dimAt
                    if (!atFloor)
                        applyBrightness()
                } else {
                    // What the backlight says, as set by the frame or from outside it.
                    brightnessAt = atFloor ? floorAt : Math.max(0, Math.min(1, raw / top))
                    prefs.dimAt = brightnessAt < floorAt ? brightnessAt : -1
                    // Set darker from outside than the controls can be seen at:
                    // the backlight comes up to the floor and the veil takes over.
                    if (brightnessAt < floorAt)
                        applyBrightness()
                }
                const first = !brightnessKnown
                brightnessKnown = true
                checkNight()
                if (first && batteryCritical)
                    applyBrightness()   // "Bitte laden" came before the brightness was known
            })
        })
    }
    function setBrightness(position) {
        if (brightnessMax <= 0)
            return
        brightnessAt = Math.max(0, Math.min(1, position))
        prefs.dimAt = brightnessAt < floorAt ? brightnessAt : -1
        if (prefs.nightBlackAt >= 0)
            prefs.nightBlackAt = brightnessAt   // the backlight is off for the night: this comes back after it
        applyBrightness()
    }
    function applyBrightness() {
        if (brightnessMax <= 0)
            return
        brightnessRaw = rawAt(Math.max(brightnessAt, floorAt))
        if (brightnessGap.running) {
            brightnessWaiting = true
            return
        }
        writeBrightness()
        brightnessGap.start()
    }
    // A position on the rail is that share of the backlight's range.
    function rawAt(position) { return Math.max(1, Math.round(brightnessMax * position)) }

    // The version before kept positions on a rail that was not linear (a
    // position p meant 2 + 98 p squared percent of the backlight) and held
    // the backlight at 26.5 % for darker settings. What it kept is carried
    // over once: each position keeps what it meant in percent. Only values
    // that stand in the settings file are turned; one that was never written
    // is this version's own.
    property real floorBefore: 0    // the floor of the version before, until the backlight was read once
    function carryOver() {
        if (prefs.brightnessScale >= 2)
            return
        const kept = (key) => {
            const value = prefs.value(key)
            return value === undefined || value === null || value === "" ? NaN : parseFloat(value)
        }
        const turned = (position) => (2 + 98 * position * position) / 100
        const night = kept("nightLevel"), day = kept("dayLevel"), dim = kept("dimAt")
        if (!isNaN(night))
            prefs.nightLevel = turned(Math.max(0, Math.min(1, night)))
        if (!isNaN(day) && day >= 0)
            prefs.dayLevel = turned(Math.min(1, day))
        if (!isNaN(dim) && dim >= 0) {
            prefs.dimAt = turned(Math.min(1, dim))
            floorBefore = 0.265
        }
        prefs.brightnessScale = 2
    }

    // The controls must stay visible however dark the photo is set, also in
    // a bright room. So the backlight never goes below this share: for a
    // darker setting it stays there and a veil over the photo does the rest,
    // down to a tenth at the bottom of the rail. The backlight then no longer
    // tells the setting, which is kept in the settings as "dimAt".
    readonly property real floorAt: 0.55
    readonly property real veil: brightnessMax > 0 && brightnessAt < floorAt
        ? Math.min(0.9, 1 - brightnessAt / floorAt) : 0

    // ---- automatic brightness ----
    // Design note v5 on the ticket (rules D1 to D9). In short: one daytime
    // wish (autoDay) at one anchor light (autoRefLux or autoRefRaw); a change by hand makes
    // a new wish, whose light is taken at the next fresh reading (autoNeeded).
    // The brightness follows the light's square root from the anchor,
    // smoothed over the pace (darker: half again as long), with a dead band of
    // 2 % of the rail and a capped glide in fixed 0.25 s steps (no clock).
    // Night, "Bitte laden" and the night's level act on the output only and
    // never on the wish. It runs (autoOn) once it may (autoActive) has held
    // for a second after the start completed, and stops at once otherwise.
    property bool railHeld: false
    property bool railMoved: false
    readonly property bool autoActive: prefs.brightnessAuto && lightSensors.length > 0 && brightnessKnown && brightnessMax > 0
        && !nightNow && !nightDark && !batteryCritical && prefs.nightBlackAt < 0 && !railHeld
    property bool autoOn: false
    property bool startDone: false      // the first readBrightness and checkNight have run
    property int autoFreshAfter: 0      // a reading counts as fresh once lightSweeps is past this
    property real autoLog: NaN          // the smoothed light, as log10(1 + value) in the active units
    property real autoTarget: -1        // where the brightness is heading
    property bool autoMoving: false
    property bool autoGlided: false     // moved since it last settled
    readonly property real autoStep: 0.25     // the tick's interval, in seconds
    onAutoActiveChanged: {
        if (!autoActive) {
            autoSteady.stop()
            autoOn = false          // at once: nothing is saved here (D5)
        } else if (startDone) {
            autoSteady.restart()
        }
    }
    onStartDoneChanged: if (startDone && autoActive) autoSteady.restart()
    Timer {
        id: autoSteady
        interval: 1000
        onTriggered: {
            if (!win.autoActive || !win.startDone)
                return
            win.autoOn = true
            win.autoFreshAfter = win.lightSweeps     // D3: from a reading after the resume
            win.autoLog = NaN
            win.autoMoving = false
            win.autoGlided = false
        }
    }
    // D1: a wish by hand in daytime (the output is already set).
    function autoWish(value) {
        if (!prefs.brightnessAuto)
            return
        prefs.autoDay = Math.max(0, Math.min(1, value))
        prefs.autoNeeded = true
        autoFreshAfter = lightSweeps
    }
    function autoTick() {
        if (!prefsLoaded || lightValue < 0 || lightSweeps <= autoFreshAfter || Date.now() - lightReadAt > 15000 || Date.now() < lightReadAt)
            return      // D4: neither anchor nor glide before a fresh reading
        const light = Math.log(1 + lightValue) / Math.LN10
        if (prefs.autoRefMode !== lightMode) {
            const before = lightPair[prefs.autoRefMode], after = lightPair[lightMode]
            const ref = prefs.autoRefMode === "raw" ? prefs.autoRefRaw : prefs.autoRefLux
            if (!prefs.autoNeeded && ref >= 0) {
                // Both units from one complete sweep: preserve the wish even at a
                // capped output. Without a usable pair, hold until one arrives.
                if (!(before > 0) || !(after > 0))
                    return
                const converted = ref * after / before
                if (lightMode === "raw")
                    prefs.autoRefRaw = converted
                else
                    prefs.autoRefLux = converted
                if (!isNaN(autoLog))
                    autoLog += Math.log((1 + after) / (1 + before)) / Math.LN10
            }
            prefs.autoRefMode = lightMode
        }
        const ref = lightMode === "raw" ? prefs.autoRefRaw : prefs.autoRefLux
        if (prefs.autoNeeded || ref < 0 || prefs.autoDay < 0) {
            // D4: the wish's light
            if (prefs.autoDay < 0)
                prefs.autoDay = brightnessAt
            if (lightMode === "raw") {
                prefs.autoRefRaw = lightValue
                // Rollback can still use the corresponding lux anchor.
                prefs.autoRefLux = lightPair.lux >= 0 ? lightPair.lux : -1
            } else {
                prefs.autoRefLux = lightValue
            }
            prefs.autoNeeded = false
            setBrightness(prefs.autoDay)
            prefs.autoLast = prefs.autoDay
            autoLog = light
            autoTarget = prefs.autoDay
            autoMoving = false
            autoGlided = false
            return
        }
        if (isNaN(autoLog))
            autoLog = light
        const pace = Math.max(1, prefs.brightnessPace) * (light < autoLog ? 1.5 : 1)
        autoLog += (light - autoLog) * (1 - Math.exp(-autoStep / pace))
        const factor = Math.pow(10, 0.5 * (autoLog - Math.log(1 + ref) / Math.LN10))
        // At the anchor light the wish holds; a wish all the way down (or
        // nearly) still answers a change of the light, as if from a little above nothing.
        const share = prefs.autoDay >= 0.02 ? prefs.autoDay * factor : prefs.autoDay + 0.02 * (factor - 1)
        autoTarget = Math.max(Math.min(0.12, prefs.autoDay), Math.min(1, share))
        const off = autoTarget - brightnessAt
        if (!autoMoving && Math.abs(off) < 0.02)
            return
        // once moving, it goes on while the light still settles, and stops close to where it settles
        autoMoving = Math.abs(off) > 0.004 || Math.abs(light - autoLog) > 0.005
        const most = 0.6 / Math.max(1, prefs.brightnessPace) * autoStep
        brightnessAt = Math.max(0, Math.min(1, brightnessAt + Math.max(-most, Math.min(most, off))))
        applyBrightness()
        autoGlided = true
        if (!autoMoving) {
            // D5: settled
            autoGlided = false
            prefs.autoLast = brightnessAt
            prefs.dimAt = brightnessAt < floorAt ? brightnessAt : -1
        }
    }
    // A brightness set by hand by the keys or the server (the rail calls
    // autoWish itself on its release): the output, and in daytime the wish.
    function setBrightnessByHand(position) {
        setBrightness(position)
        if (!nightNow && !nightDark)
            autoWish(brightnessAt)
    }
    // D2: switching on makes the daytime brightness the wish; switching off
    // keeps the output where it is, as a brightness set keeps it.
    function setBrightnessAuto(on) {
        prefs.brightnessAuto = on
        if (on) {
            const night = nightNow || nightDark
            prefs.autoDay = night && prefs.dayLevel >= 0 ? prefs.dayLevel : brightnessAt
            prefs.autoNeeded = true
            autoFreshAfter = lightSweeps
        } else if (!nightNow && !nightDark && brightnessKnown) {
            setBrightness(brightnessAt)
        }
    }
    // D8 and D9, once the start has read the brightness and the night.
    function autoStart() {
        if (prefs.autoVersion < 2) {
            // D9: release 43's anchor is dropped; automatic on counts as switched on now.
            prefs.autoRefLux = -1
            prefs.autoRefRaw = -1
            prefs.autoDay = -1
            prefs.autoLast = -1
            prefs.autoNeeded = false
            prefs.autoVersion = 2
            if (prefs.brightnessAuto)
                setBrightnessAuto(true)
        }
        if (prefs.brightnessAuto && !nightNow && !nightDark && !batteryCritical && prefs.nightBlackAt < 0 && brightnessMax > 0) {
            const start = prefs.autoNeeded ? prefs.autoDay : prefs.autoLast >= 0 ? prefs.autoLast : prefs.autoDay
            if (start >= 0)
                setBrightness(start)
        }
        startDone = true
    }
    onBrightnessKnownChanged: if (brightnessKnown && !startDone) Qt.callLater(autoStart)
    // ---- day and night ----

    // The night hours as kept: whole hours as "22-7", or to the quarter hour
    // as "21:30-06:45". [from, to] in minutes of the day; null for "off" or
    // anything else.
    function nightSpan(text) {
        return Night.span(text)
    }
    function clockText(minutes) {
        return String(Math.floor(minutes / 60)).padStart(2, "0") + ":" + String(minutes % 60).padStart(2, "0")
    }
    // The form kept: whole hours as before, so that the presets and an
    // earlier version's value stay as they were.
    function nightKey(from, to) {
        return from % 60 === 0 && to % 60 === 0 ? (from / 60) + "-" + (to / 60) : clockText(from) + "-" + clockText(to)
    }
    // In the night hours now (see night.js: the end an hour later on weekend
    // mornings when so set, also past midnight).
    function isNight() {
        return Night.isNight(Date.now(), nightSpan(prefs.night), prefs.nightLonger)
    }
    // The next morning the night ends (ms of the wall clock): the end of the
    // night hours going on or next, or 7 o'clock when they are off.
    function nightEnds() {
        return Night.nextEnd(Date.now(), nightSpan(prefs.night), prefs.nightLonger)
    }
    // A tap at night, or a command from outside: awake for a while. "Night
    // now" ends with it: the frame is wanted, so outside the night hours it
    // simply stays light (a moon tapped by mistake in the day does not keep it
    // dark until the morning); in the night hours it is dark again after the
    // wake. Awake first, then the end of "night now": the black then goes as
    // for a wake, not with the morning's slow fade.
    function wakeNight() {
        nightAwake = true
        if (prefs.nightManualUntil > 0) {
            prefs.nightManualUntil = 0
            clockNow = Date.now()
        }
        if (prefs.nightWake === "morning")
            awakeTimer.stop()
        else
            extendWake()
    }
    // How long a wake lasts; a wake going on follows the new setting.
    function setNightWake(value) {
        prefs.nightWake = String(value)
        if (!nightAwake)
            return
        if (prefs.nightWake === "morning")
            awakeTimer.stop()
        else
            extendWake()
    }
    // "Night now", from the bar: dark until the morning, also outside the night hours.
    function nightNowAsked() {
        nightAwake = false
        awakeTimer.stop()
        prefs.nightManualUntil = nightEnds()
        clockNow = Date.now()
    }
    // How the screen goes dark and comes back.
    onNightDarkChanged: {
        if (nightDark) {
            open("")
            advance.stop()
            if (run.running) {
                // A change under way is finished at once: nothing moves in the dark.
                run.stop()
                settled()
            }
            if (wanted !== "") {
                // A photo still being read: it is shown when the night is over,
                // and its arrival meanwhile starts nothing (tryStart wants one).
                nightPending = wanted
                wanted = ""
            }
            stopDrift()
            nightShadeIn.restart()
        } else {
            nightShadeIn.stop()
            // The backlight from the brightness asked for, not from what was
            // last written (that may be the night's zero).
            if (prefs.nightBlackAt >= 0) {
                brightnessAt = prefs.nightBlackAt
                prefs.nightBlackAt = -1
            }
            applyBrightness()
            if (nightPending !== "") {
                // The photo asked for in the dark comes first; settled()
                // starts the show again once it is up.
                const url = nightPending
                nightPending = ""
                show(url)
            } else if (prefs.auto && order.length > 1) {
                restartAdvance()
            }
            startDrift()
            // In the morning softly, after a tap at once.
            // A black that never came in fully (a start in the day after a
            // night) goes at once too.
            nightShadeOut.duration = nightAwake || nightShade < 1 ? 400 : 60000
            nightShadeOut.restart()
        }
        Qt.callLater(writeNightMark)
    }
    property real nightShade: 0     // the black over everything: 1 while dark
    NumberAnimation { id: nightShadeIn; target: win; property: "nightShade"; to: 1; duration: 1500
        onFinished: {
            if (!win.nightDark)
                return
            if (prefs.nightBlackAt < 0) {
                // On disk before the backlight goes off: the launcher reads it
                // back if the frame is stopped in the dark.
                prefs.nightBlackAt = win.brightnessAt
                prefs.setValue("nightBlackAt", win.brightnessAt)
                prefs.sync()
            }
            win.writeRawBrightness(0)
        }
    }
    NumberAnimation { id: nightShadeOut; target: win; property: "nightShade"; to: 0; duration: 60000 }
    // A wake lasts by the wall clock too (see advanceWait).
    readonly property real nightWakeMs: Math.max(1, parseInt(prefs.nightWake) || 10) * 60000
    property real nightAwakeUntil: 0
    function extendWake() {
        nightAwakeUntil = Date.now() + nightWakeMs
        awakeTimer.start()
    }
    function wakeTick() {
        const now = Date.now()
        if (now + nightWakeMs < nightAwakeUntil)
            nightAwakeUntil = now + nightWakeMs     // the wall clock was set back
        if (now >= nightAwakeUntil) {
            awakeTimer.stop()
            nightAwake = false
        }
    }
    Timer {
        id: awakeTimer
        interval: 1000
        repeat: true
        onTriggered: win.wakeTick()
    }
    function writeRawBrightness(raw) {
        if (backlightDir === "")
            return
        const request = new XMLHttpRequest()
        request.open("PUT", "file://" + backlightDir + "/brightness")
        request.send(String(raw))
    }
    // For the album sync: while the night is dark it rests. The file holds the
    // moment the night ends (seconds of the wall clock), or nothing.
    function writeNightMark() {
        const mark = nightDark ? String(Math.round(nightEnds() / 1000)) : ""
        if (mark === nightMarked)
            return
        nightMarked = mark
        // One write per look of the night (Qt.callLater gathers the calls of
        // one turn into one), so two writes never race each other.
        const request = new XMLHttpRequest()
        request.open("PUT", stateDir + "/night")
        request.send(mark)
    }
    // Dims at the start of the night and returns to the day's brightness in the morning.
    function checkNight() {
        clockNow = Date.now()
        if (prefs.nightManualUntil > 0 && prefs.nightManualUntil <= clockNow)
            prefs.nightManualUntil = 0
        if (brightnessMax <= 0)
            return
        const night = isNight()
        if (nightAwake && !night && !nightManual) {
            // No night any more, scheduled or asked for: its wake is over too.
            nightAwake = false
            awakeTimer.stop()
        }
        Qt.callLater(writeNightMark)    // once all of this look has been done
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
        if (nightDark)
            return      // the backlight stays off until the night is over
        let raw = brightnessRaw
        if (batteryCritical) {
            // "Bitte laden" stays readable on a low backlight (a twelfth of
            // its range at most), and the last minutes last longer. The
            // brightness asked for is kept, so that a start meanwhile does not
            // take the low light for it.
            raw = Math.max(1, Math.min(raw, Math.floor(brightnessMax / 12)))
            if (brightnessKnown)
                prefs.lowBatteryAt = brightnessAt
        } else if (prefs.lowBatteryAt >= 0) {
            prefs.lowBatteryAt = -1
        }
        const request = new XMLHttpRequest()
        request.open("PUT", "file://" + backlightDir + "/brightness")
        request.send(String(raw))
    }

    // The sync runs as its own service; a request file starts it, and its
    // last result is read back from where it writes it.
    function requestSync() {
        const request = new XMLHttpRequest()
        request.open("PUT", stateDir + "/sync-request")
        request.send(String(Date.now()))
        syncLine = "Angefordert …"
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
                    ? (last.photos === 1 ? "1 Foto" : last.photos + " Fotos") + " · " + day + " " + clock
                    : "Fehlgeschlagen · " + day + " " + clock
                syncFailed = !last.ok
                const sameDay = at.toDateString() === new Date().toDateString()
                syncShort = !last.ok ? "Abgleich fehlgeschlagen" : "Abgleich " + (sameDay ? clock : day)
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

    // ---- commands handed in from outside ----
    // The frame itself never talks to a network. A client beside it
    // (frame-remote.py) may hand commands in through one file and read how
    // the frame stands from another. Both lie in the folder the launcher
    // names as remote=<folder>; without it nothing of this runs.
    //   inbox.json  { form: 3, for, seq, commands: [{ id, name, args, by }],
    //                 pair: "six digits", away, hide_done: [ids],
    //                 hidden: { rev, all: [photo ids], device: [photo ids] } }
    //   state.json  what remoteState() gives
    // hide_done and hidden belong to the leaving out (see takeHidden).
    // The frame stays the owner of its settings: nothing outside keeps them
    // for it, and what it writes to state.json is how they are. The command
    // "set" asks for settings to be changed, as args { name: value }. Each
    // goes through the function the controls use, and only values the
    // controls offer are taken (the steps below are those of the settings
    // sheet); the names of the last "set" that were not taken are listed as
    // ignored.
    // A command is carried out once, and not at all if its time is up. "by"
    // is that moment in seconds since the tablet started, the time it was
    // asleep included: the clock of /proc/uptime, read at once (not in the
    // background) just before each command, after the inbox was read. A
    // sleep before that read makes the time later, never earlier. That clock
    // does not jump when the tablet's time is set; the client keeps the same.
    // After a start nothing runs until one valid inbox has been passed over
    // (its commands count as done), and the ids done before the start are
    // taken back from state.json first: a command run just before a restart
    // does not run again.
    // "for" names the server the commands come
    // from: what the frame remembers as done holds for that one only.
    // While the client waits to be accepted by its server, "pair" is the code
    // to compare there; the foot of the settings shows it.
    readonly property string remoteDir: given("remote")
    // The night hours and the night's brightness offered: the presets, and
    // the value the frame has where it is none of them (set by an earlier
    // version, or on the rail at night), so that it can be seen and kept.
    readonly property var nightPresets: ["off", "21-6", "22-7", "23-7", "23-8"]
    // The night the settings' switch turns on, and what the band and the
    // times show while it is off: the night hours last in force since the
    // start, else 23-7 (as the server's page shows a night that is off).
    property string nightBefore: "23-7"
    readonly property string nightShown: nightSpan(prefs.night) ? prefs.night : nightBefore
    Connections {
        target: prefs
        function onNightChanged() {
            if (win.nightSpan(prefs.night))
                win.nightBefore = prefs.night
        }
    }
    // The settings' switch: on with the night shown, or off.
    function setNightOn(on) {
        if (!on && nightSpan(prefs.night))
            nightBefore = prefs.night
        setNight(on ? nightShown : "off")
    }
    readonly property var nightChoices: {
        const list = nightPresets.slice()
        if (list.indexOf(nightShown) < 0 && nightSpan(nightShown))
            list.push(nightShown)
        const start = (value) => value === "off" ? -1 : (parseInt(value) + 12) % 24     // evenings first
        return list.sort((a, b) => start(a) - start(b) || (a < b ? -1 : a > b ? 1 : 0))
    }
    readonly property real nightLevelNow: Math.round(prefs.nightLevel * 100) / 100
    // What the server may set. A list is a choice of those values; an object
    // with "kind" is a value in a range, with presets to offer: "int" a whole
    // number from min to max (or a named preset such as "morning"), "range" a
    // number from "from" to "to", "window" a night from start to end in steps
    // of step_minutes (or null: none), "set" some of the values.
    readonly property var remoteChoices: ({
        interval: { kind: "int", min: 5, max: 86400, presets: [5, 10, 20, 30, 60, 120, 300, 900] },
        order: ["date", "random"],
        fit: ["fit", "fill"],
        date: ["off", "year", "month", "day"],
        date_faint: [false, true],
        overlay_style: overlayStyles,
        number: ["off", "x", "x/y"],
        effect: ["none", "fade", "slide", "zoom", "flip", "random"],
        motion: ["off", "weak", "medium", "strong"],
        motion_target: ["eyes", "center", "random"],
        motion_faces: [false, true],
        motion_way: ["in", "out", "both"],
        motion_time: { kind: "int", min: 1, max: 120, presets: [3, 5, 10, "half", "full"] },
        motion_ease: [false, true],
        range: ["all", "d30", "d90", "m12", "m24", "ytd", "lastyear", "thismonth", "onthisday", "years"],
        range_years: { kind: "set", values: albumYears },
        night: { kind: "window", nullable: true, step_minutes: 15,
                 presets: nightPresets.filter((value) => value !== "off").map((value) => nightWindow(value)) },
        night_style: ["dim", "dark"],
        night_wake: { kind: "int", min: 1, max: 240, presets: [5, 10, 30, "morning"] },
        night_weekend: [false, true],
        night_brightness: { kind: "range", from: 0, to: 0.5, step: 0.01, presets: [0, 0.05, 0.1, 0.2, 0.3] },
        brightness_auto: [false, true],
        orientation: [0, 90, 180, 270]
    })
    // Night now ("dark until the morning") only where the screen can go dark.
    readonly property var remoteCommands: brightnessMax > 0
        ? ["next", "prev", "pause", "resume", "set", "night_now", "sync"] : ["next", "prev", "pause", "resume", "set", "sync"]
    property int remoteSeq: -1          // the inbox last taken in; -1: none since the start
    property bool remoteStarted: false  // the frame has looked for an inbox since its start
    property string remoteFor: ""       // the server the commands come from, as the client names it
    property var remoteDone: []         // the ids of the last commands carried out, for that server
    property var remoteIgnored: []      // the settings of the last "set" the frame does not have, or not with that value
    property string remotePair: ""      // the code to compare at the server, while the frame waits to be accepted
    property real remoteAway: 0         // since when the server has not answered, as the client tells (seconds of the wall clock); 0: it answers
    // Marked on the photo after ten minutes, so that a server restarted for an update does not show.
    readonly property bool serverAway: remoteDir !== "" && remoteAway > 0 && clockNow / 1000 - remoteAway > 600
    property string remoteWritten: ""   // the state as it was last written
    property double remoteWrittenAt: 0

    // Brightness and night dimming are there only where the backlight can be set.
    function remoteHas(name) {
        if (name === "brightness_auto")
            return brightnessMax > 0 && lightFound
        return brightnessMax > 0 || (name !== "brightness" && name.indexOf("night") !== 0)
    }
    // The brightness of the day: during the night the rail stands at the night's.
    readonly property real dayBrightness: nightNow && prefs.dayLevel >= 0 ? prefs.dayLevel : brightnessAt
    // The night as the server has it: {start, end} as "HH:MM", or null.
    function nightWindow(text) {
        const span = nightSpan(text)
        return span ? { start: clockText(span[0]), end: clockText(span[1]) } : null
    }
    function remoteSettings() {
        const now = {
            interval: prefs.seconds,
            order: prefs.shuffle ? "random" : "date",
            fit: prefs.fill ? "fill" : "fit",
            date: prefs.date,
            date_faint: prefs.dateFaint,
            overlay_style: overlay,
            number: prefs.number,
            effect: prefs.effect,
            motion: prefs.motion ? prefs.motionLevel : "off",
            motion_target: prefs.motionTarget,
            motion_faces: prefs.motionFaces,
            motion_way: prefs.motionWay,
            motion_time: /^\d+$/.test(prefs.motionTime) ? parseInt(prefs.motionTime) : prefs.motionTime,
            motion_ease: prefs.motionEase,
            range: rangeYears.length ? "years" : prefs.range,
            range_years: rangeYears,
            orientation: prefs.rotation
        }
        if (remoteHas("brightness_auto"))
            now.brightness_auto = prefs.brightnessAuto
        if (remoteHas("night")) {
            now.night = nightWindow(prefs.night)
            now.night_brightness = nightLevelNow
            now.night_style = prefs.nightStyle
            now.night_wake = prefs.nightWake === "morning" ? "morning" : parseInt(prefs.nightWake)
            now.night_weekend = prefs.nightLonger
            now.brightness = Math.round(dayBrightness * 100) / 100
        }
        return now
    }
    // Whether a value is one the choice offers (see remoteChoices).
    function fitsChoice(choice, value) {
        if (Array.isArray(choice))
            return choice.indexOf(value) >= 0
        if (!choice || typeof choice !== "object")
            return false
        if (choice.kind === "int")
            return (Number.isInteger(value) && value >= choice.min && value <= choice.max)
                || (typeof value === "string" && choice.presets.indexOf(value) >= 0)
        if (choice.kind === "range") {
            if (typeof value !== "number" || !(value >= choice.from && value <= choice.to))
                return false
            const steps = choice.step ? (value - choice.from) / choice.step : 0
            return Math.abs(steps - Math.round(steps)) < 1e-6
        }
        if (choice.kind === "set")
            return Array.isArray(value) && value.length <= 64 && value.every((one) => choice.values.indexOf(one) >= 0)
        if (choice.kind === "window")
            return value === null || windowKey(value, choice.step_minutes) !== ""
        return false
    }
    // A night asked for as {start, end} on the given step, in the form kept; "" if it is none.
    function windowKey(value, step) {
        if (!value || typeof value !== "object" || Array.isArray(value)
                || typeof value.start !== "string" || typeof value.end !== "string")
            return ""
        const span = nightSpan(value.start + "-" + value.end)
        if (!span || !/^\d{2}:\d{2}$/.test(value.start) || !/^\d{2}:\d{2}$/.test(value.end)
                || span[0] % step !== 0 || span[1] % step !== 0)
            return ""
        return nightKey(span[0], span[1])
    }
    // The time range and the years picked, asked for together or alone: the
    // years count only while the range is "years". The names of those of
    // the two the frame did not take.
    function takeRange(range, years, hasRange, hasYears) {
        const ignored = []
        const yearsOk = hasYears && fitsChoice(remoteChoices.range_years, years)
        if (hasYears && !yearsOk)
            ignored.push("range_years")
        if (hasRange && !fitsChoice(remoteChoices.range, range)) {
            ignored.push("range")
            return ignored
        }
        const target = hasRange ? range : (rangeYears.length ? "years" : prefs.range)
        if (target === "years") {
            const picked = (yearsOk ? years : rangeYears).slice().sort((a, b) => a - b)
            if (picked.length)
                prefs.range = "years:" + picked.join(",")
            else if (yearsOk && !hasRange)
                prefs.range = "all"     // the last year taken off, as at the frame
            else
                ignored.push("range")   // "years" with none picked: the range stays as it was
        } else {
            if (yearsOk && years.length)
                ignored.push("range_years")     // years only mean something with the range "years"
            prefs.range = target
        }
        return ignored
    }
    // One setting asked for; false if the frame has no such setting or does not offer that value.
    function takeSetting(name, value) {
        if (!remoteHas(name))
            return false
        if (name === "brightness") {
            if (typeof value !== "number" || !(value >= 0 && value <= 1))
                return false
            const position = Math.round(value * 100) / 100
            // D1: also a value equal to the one in force is a wish
            if (nightNow) {
                prefs.dayLevel = position   // in force from the morning
                autoWish(position)          // and the wish at the morning's light
            } else {
                if (Math.abs(position - dayBrightness) >= 0.005)
                    setBrightness(position)
                autoWish(position)
            }
            return true
        }
        const choices = remoteChoices[name]
        if (name === "night" && typeof value === "string") {
            // As an earlier server sends it: "off", or whole hours "22-7".
            const span = nightSpan(value)
            if (value !== "off" && !(span && span[0] % 60 === 0 && span[1] % 60 === 0))
                return false
            const key = value === "off" ? "off" : nightKey(span[0], span[1])
            if (key !== prefs.night)
                setNight(key)
            return true
        }
        if (!fitsChoice(choices, value))
            return false
        if (name === "interval") {
            if (value !== prefs.seconds) {
                prefs.seconds = value
                if (prefs.auto)
                    restartAdvance()
            }
        } else if (name === "brightness_auto") {
            if (value !== prefs.brightnessAuto)
                setBrightnessAuto(value)
        } else if (name === "date_faint") {
            prefs.dateFaint = value
        } else if (name === "overlay_style") {
            prefs.overlayStyle = value
        } else if (name === "effect") {
            prefs.effect = value
        } else if (name === "motion") {
            if (value === "off")
                setMotion(false)
            else if (!prefs.motion || value !== prefs.motionLevel)
                setMotionLevel(value)
        } else if (name === "motion_target") {
            prefs.motionTarget = value
            startDrift()
        } else if (name === "motion_faces") {
            prefs.motionFaces = value
            startDrift()
        } else if (name === "motion_way") {
            setMotionWay(value)
        } else if (name === "motion_time") {
            prefs.motionTime = String(value)
            startDrift()
        } else if (name === "motion_ease") {
            prefs.motionEase = value
            startDrift()
        } else if (name === "order") {
            if ((value === "random") !== prefs.shuffle)
                setShuffle(value === "random")
        } else if (name === "fit") {
            prefs.fill = value === "fill"
        } else if (name === "date") {
            prefs.date = value
        } else if (name === "number") {
            prefs.number = value
        } else if (name === "night") {
            const key = value === null ? "off" : windowKey(value, choices.step_minutes)
            if (key !== prefs.night)
                setNight(key)
        } else if (name === "night_style") {
            prefs.nightStyle = value
        } else if (name === "night_wake") {
            setNightWake(value)
        } else if (name === "night_weekend") {
            prefs.nightLonger = value
            checkNight()
        } else if (name === "night_brightness") {
            const position = Math.round(value * 100) / 100
            if (Math.abs(position - prefs.nightLevel) > 0.005)
                setNightLevel(position)
        } else if (name === "orientation") {
            prefs.rotation = value
        }
        return true
    }
    function takeCommand(command) {
        const name = command.name
        // From outside, as by a tap: next, previous and resume wake the frame
        // at night, and keep a wake going like a touch.
        if (name === "next" || name === "prev" || name === "resume") {
            if (nightDark)
                wakeNight()
            else
                touched()
        }
        if (name === "next") {
            next()
        } else if (name === "prev") {
            previous()
        } else if (name === "pause") {
            setAuto(false)
        } else if (name === "resume") {
            setAuto(true)
        } else if (name === "night_now") {
            // As the moon in the bar: dark until the morning.
            if (brightnessMax > 0)
                nightNowAsked()
        } else if (name === "sync") {
            requestSync()
        } else if (name === "set") {
            const wanted = command.args, ignored = []
            if (wanted && typeof wanted === "object" && !Array.isArray(wanted)) {
                const names = Object.keys(wanted).slice(0, 32)
                for (const setting of names) {
                    if (setting === "range" || setting === "range_years")
                        continue
                    if (!takeSetting(setting, wanted[setting]))
                        ignored.push(setting.substring(0, 40))
                }
                const hasRange = names.indexOf("range") >= 0, hasYears = names.indexOf("range_years") >= 0
                if (hasRange || hasYears)
                    ignored.push(...takeRange(wanted.range, wanted.range_years, hasRange, hasYears))
            }
            remoteIgnored = ignored
        }
    }
    // Seconds since the tablet started, sleep included, read now; NaN if not readable.
    function bootClock() {
        try {
            const request = new XMLHttpRequest()
            request.open("GET", "file://" + uptimeFile, false)
            request.send()
            return parseFloat(request.responseText || "")
        } catch (error) {
            return NaN
        }
    }
    // An inbox; `first` for the first valid one after the frame started.
    // True if it was a valid inbox.
    function takeRemote(text, first) {
        let inbox = null
        try {
            inbox = JSON.parse(text)
        } catch (error) {
            return false
        }
        if (!inbox || typeof inbox !== "object" || inbox.form !== 3 || !Number.isInteger(inbox.seq))
            return false
        if (!first && inbox.seq === remoteSeq)
            return true
        remoteSeq = inbox.seq
        remotePair = typeof inbox.pair === "string" && /^[0-9]{6}$/.test(inbox.pair) ? inbox.pair : ""
        remoteAway = typeof inbox.away === "number" && inbox.away > 0 ? inbox.away : 0
        const from = typeof inbox["for"] === "string" && /^[0-9a-f]{1,64}$/.test(inbox["for"]) ? inbox["for"] : ""
        if (from !== remoteFor) {
            // Another server, or the same one paired anew: its ids are its own.
            remoteFor = from
            remoteDone = []
            remoteIgnored = []
        }
        // The server's lists of those left out and the requests it has: what
        // is left out is worked out anew from both together. Also with the
        // first inbox after a start: neither is a command.
        const newLists = takeHidden(inbox.hidden)
        if (takeHideDone(inbox.hide_done) || newLists)
            figureHidden()
        const done = remoteDone.slice()
        const commands = (Array.isArray(inbox.commands) ? inbox.commands : []).slice(0, 16)
        for (const command of commands) {
            if (!command || typeof command.id !== "string" || typeof command.name !== "string"
                    || done.indexOf(command.id) >= 0)
                continue
            // One the frame does not know, one whose time is up (or whose time
            // cannot be told) and one of the first inbox after a start count as
            // done all the same: none is tried again. /proc/uptime gives
            // hundredths, cut off: the true time is up to 0.01 later.
            if (!first && typeof command.by === "number") {
                const now = bootClock()
                if (!isNaN(now) && now + 0.01 < command.by)
                    takeCommand(command)
            }
            done.push(command.id)
        }
        remoteDone = done.slice(-64)
        return true
    }
    // Before the first look: the ids done before a restart, from state.json.
    function remoteRestore() {
        try {
            const request = new XMLHttpRequest()
            request.open("GET", "file://" + remoteDir + "/state.json", false)
            request.send()
            const state = JSON.parse(request.responseText || "")
            if (state && state.form === 3 && typeof state["for"] === "string" && /^[0-9a-f]{1,64}$/.test(state["for"])
                    && Array.isArray(state.done)) {
                remoteFor = state["for"]
                remoteDone = state.done.filter((id) => typeof id === "string" && id.length <= 80).slice(-64)
            }
        } catch (error) {
            // None, half written, or not the frame's: nothing to take back.
        }
    }
    // How the frame stands, for the client: nothing in it names a person.
    function remoteState() {
        const shown = shownUrl !== "" ? shownUrl : currentUrl
        const taken = dates[shown]
        // The place told is that of the photo told. The show's own place moves
        // at once when a change is asked for, the photo only once it is read:
        // told apart, a place would come with the photo before it.
        const at = shown === "" ? -1 : order.indexOf(shown)
        // A photo on screen that has just left the show (left out, outside the
        // time range, gone from the album) has no place in it: none is told
        // until the next photo is there.
        const choices = {}
        for (const name of Object.keys(remoteChoices)) {
            if (remoteHas(name))
                choices[name] = remoteChoices[name]
        }
        if (remoteHas("brightness"))
            choices.brightness = { from: 0, to: 1 }
        return {
            form: 3,
            "for": remoteFor,
            seq: remoteSeq,
            done: remoteDone,
            ignored: remoteIgnored,
            settings: remoteSettings(),
            choices: choices,
            commands: remoteCommands,
            playing: prefs.auto,
            // For the server's page: when the next photo comes (none while
            // the show stands still), and how the screen is lit.
            next_at: nextAtMs > 0 ? Math.round(nextAtMs / 1000) : null,
            screen: nightDark ? "off" : nightNow ? "dim" : "on",
            night_until: nightDark || nightNow ? Math.round(nightEnds() / 1000) : null,
            // What holds the frame still now, whether the show is on or not:
            // a dark night, or "Bitte laden" (a dark night goes over it).
            held: nightDark ? "night" : batteryCritical ? "battery" : null,
            photo: shown === "" ? null
                : { id: stemOf(shown), taken: taken && !isNaN(taken.getTime()) ? Qt.formatDate(taken, "yyyy-MM-dd") : null,
                    shown_at: shownAt > 0 ? Math.round(shownAt / 1000) : null },
            position: shown !== "" && at < 0 ? null
                : { index: order.length ? (at >= 0 ? at : pos) + 1 : 0, of: order.length },
            // "not-charging": on the cable, but the charge falls (see fillTime)
            battery: batteryPercent < 0 ? null : { percent: batteryPercent, state: chargeFalling ? "not-charging" : batteryState },
            release: versionNow,
            // Photos left out or shown again here that the server does not have yet, oldest first.
            hide_queue: hideQueued.slice(0, 64)
        }
    }
    // Once a second: take what was handed in, then write the state if it
    // changed, and once a minute in any case, so the client sees the frame is there.
    property bool remoteRestored: false
    function remoteTick() {
        if (!prefsLoaded)
            return      // nothing taken in, and so nothing written, while the settings load
        if (!remoteRestored) {
            remoteRestore()
            remoteRestored = true
        }
        readFile(remoteDir + "/inbox.json", remoteLook)
    }
    function remoteLook(text) {
        // The barrier stays until a valid inbox has been passed over: a read
        // that fails, or finds nothing or half a file, does not lift it.
        if (text !== "" && takeRemote(text, !remoteStarted))
            remoteStarted = true
        const state = JSON.stringify(remoteState())
        const now = Date.now()
        if (state === remoteWritten && now - remoteWrittenAt < 60000)
            return
        remoteWritten = state
        remoteWrittenAt = now
        // From now on the client may have seen these requests (a request
        // only moves up in the queue: all told before are among them).
        const told = {}
        for (const entry of hideQueued.slice(0, 64))
            told[entry.id] = true
        hideTold = told
        const request = new XMLHttpRequest()
        request.open("PUT", "file://" + remoteDir + "/state.json")
        request.send(state)
    }

    // ---- which release this is, and what each release brought ----
    // Three files that come with the app (see tools/release.py): the release
    // in force, the history to show, and how a version is drawn.
    // The history: the releases, newest first ({ version, date, headline,
    // items: [{ label, text }] }), then what was built before the first of
    // them (kind "milestone": the same without a version).
    property var versionNotes: []
    property string versionNow: ""
    property var versionDisplay: null
    function readVersion() {
        const take = function(name, then) {
            const request = new XMLHttpRequest()
            request.onreadystatechange = function() {
                if (request.readyState !== XMLHttpRequest.DONE)
                    return
                try {
                    then(JSON.parse(request.responseText))
                } catch (error) {
                    // A copy of the app without these files shows no version.
                }
            }
            request.open("GET", Qt.resolvedUrl("version/" + name))
            request.send()
        }
        take("release.json", function(release) { versionNow = String(release.version || "") })
        take("notes.json", function(notes) { versionNotes = Array.isArray(notes) ? notes : [] })
        take("calendar-version-display.json", function(display) { versionDisplay = display })
    }
    // Text from a file, safe to stand in styled text.
    function plain(text) {
        return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    }

    // The small square copies of the photos the sync keeps for the album overview.
    readonly property string thumbsUrl: StandardPaths.writableLocation(StandardPaths.GenericCacheLocation) + "/picture-frame/thumbs"
    property var thumbs: ({})       // the names without ending that have one
    FolderListModel {
        id: thumbFiles
        folder: win.thumbsUrl
        nameFilters: ["*.jpg"]
        showDirs: false
        onCountChanged: thumbsSettle.restart()
        onStatusChanged: if (status === FolderListModel.Ready) thumbsSettle.restart()
    }
    Timer {
        id: thumbsSettle
        interval: 1500
        onTriggered: {
            const have = {}
            for (let i = 0; i < thumbFiles.count; i++) {
                const name = thumbFiles.get(i, "fileName")
                have[name.substring(0, name.lastIndexOf("."))] = true
            }
            win.thumbs = have
        }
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
    // The wait for the next photo follows the wall clock. Qt's Timers run on
    // the animation clock, which on the tablet runs ahead of the wall clock
    // while the slow zoom draws (a 120 s wait ended after about 100 s), so the
    // timer only looks at the clock once a second; next_at is what happens.
    readonly property real advanceWait: Math.max(3, prefs.seconds) * 1000
    onAdvanceWaitChanged: advanceFrom = Date.now()  // a new interval counts from now
    // When the next photo comes (ms of the wall clock), 0 while the show
    // stands still: told to the server and, as on the e-ink frame, in the bar.
    readonly property real nextAtMs: prefs.auto && advance.running && order.length > 1 && !nightDark && !batteryCritical
        ? advanceFrom + advanceWait : 0
    // In the bar for a wait of a minute or more; a shorter one has come
    // before the time could be read.
    readonly property string nextLine: nextAtMs > 0 && advanceWait >= 60000
        ? "nächstes um " + Qt.formatTime(new Date(nextAtMs), "HH:mm") : ""
    Timer {
        id: advance
        interval: 1000
        repeat: true
        onTriggered: win.advanceTick()
        onRunningChanged: if (running) win.advanceFrom = Date.now()
    }
    // The last stretch of a wait, to the moment: the look above comes only
    // once a second.
    Timer { id: advanceSoon; onTriggered: win.advanceTick() }
    function advanceTick() {
        if (!advance.running)
            return
        if (nightDark || batteryCritical) {
            advance.stop()      // a dark night stands still, whoever started the timer
            return
        }
        const now = Date.now()
        if (now < advanceFrom)
            advanceFrom = now   // the wall clock was set back: the wait begins again
        const left = advanceFrom + advanceWait - now
        if (left <= 0) {
            advance.stop()
            next()
        } else if (left < 1000) {
            advanceSoon.interval = Math.max(20, left)
            advanceSoon.restart()
        }
    }
    function restartAdvance() {
        if (nightDark || batteryCritical)
            return      // the show goes on when the night is over and the battery charges
        if (wanted !== "" || run.running)
            return      // a photo on its way: settled() starts the wait for the next once it is up
        advance.restart()
        advanceFrom = Date.now()
    }
    Timer { id: hideBar; interval: 6000; onTriggered: if (win.osd === "bar") win.open("") }
    // A new day moves the time range on.
    Timer {
        id: dayCheck
        interval: 600000; repeat: true; running: true
        onTriggered: {
            const day = Qt.formatDate(new Date(), "yyyy-MM-dd")
            if (day !== win.today)
                win.today = day
        }
    }
    Timer { id: syncPoll; interval: 3000; repeat: true; onTriggered: win.readSync() }
    // The sync's last result now and then also with nothing open, for the mark of a failed sync.
    Timer { interval: 300000; repeat: true; running: true; triggeredOnStart: true; onTriggered: win.readSync() }
    Timer { id: undoTimer; interval: 2400; onTriggered: win.undoUrl = "" }
    NumberAnimation {
        id: scopeRun
        target: win; property: "hideScopeLeft"; from: 1; to: 0; duration: 5000
        onFinished: if (win.hideScopeAsked === "" && win.undoUrl !== "") win.chooseHideScope("device")
    }
    Timer {
        id: captionSwap
        interval: 460
        onTriggered: {
            win.captionText = win.captionWanted
            win.captionShown = win.captionWanted === "" ? 0 : 1
        }
    }
    Timer { interval: 30000; repeat: true; running: win.batteryDir !== ""; onTriggered: win.readBattery() }
    // The light only while the bar shows it.
    Timer { interval: 2000; repeat: true; triggeredOnStart: true; running: win.lightBase !== "" && win.osd === "bar"; onTriggered: win.readLight() }
    // Automatic brightness: the light every second, a step every 250 ms.
    Timer { interval: 1000; repeat: true; running: win.autoOn; triggeredOnStart: true; onTriggered: win.readLight() }
    Timer { interval: 250; repeat: true; running: win.autoOn; onTriggered: win.autoTick() }
    // The light also when the bar is down, for the history; the history every minute.
    Timer { interval: 60000; repeat: true; triggeredOnStart: true; running: win.lightBase !== ""; onTriggered: win.readLight() }
    Timer { interval: 60000; repeat: true; running: true; onTriggered: win.sampleHistory() }
    // While the history is open, its charts move on with the time.
    Timer { interval: 1000; repeat: true; running: win.osd === "history"; onTriggered: win.historyNow = Date.now() }
    // The history panel reads the sensors twice a second (a reading takes their 0.5 s).
    Timer { interval: 500; repeat: true; triggeredOnStart: true; running: win.osd === "history"; onTriggered: win.readLightLive() }
    Timer { interval: 1000; repeat: true; running: win.remoteDir !== ""; onTriggered: win.remoteTick() }
    // The backlight is written at most every 50 ms while the slider moves.
    Timer {
        id: brightnessGap
        interval: 50
        onTriggered: if (win.brightnessWaiting) { win.brightnessWaiting = false; win.writeBrightness(); start() }
    }
    // What moves a ride on: every frame the screen shows, or, for a very slow
    // ride, a timer (64 ms: a whole number of the 16 ms its ticks come in).
    FrameAnimation { id: glide; onTriggered: win.driftStep(frameTime * 1000) }
    Timer { id: drifter; interval: 64; repeat: true; onTriggered: win.driftStep(interval) }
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

    // ---- the stage, turned as a whole ----
    // "Bitte laden": the battery is nearly empty and the tablet not charging.
    Rectangle {
        anchors.fill: parent
        z: 990
        color: "black"
        opacity: win.batteryCritical ? 0.9 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 600 } }
        MouseArea { anchors.fill: parent }     // the photo under it is not for touching now
        Column {
            anchors.centerIn: parent
            rotation: prefs.rotation
            spacing: 14
            Glyph { anchors.horizontalCenter: parent.horizontalCenter; kind: "battery-warning"; tone: "warn"; size: 72 }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Bitte laden"
                color: "#F4F4F4"
                font.family: "Adwaita Sans"; font.pixelSize: 40; font.weight: Font.DemiBold
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Akku " + Math.max(0, win.batteryPercent) + " %"
                color: Qt.rgba(1, 1, 1, 0.6)
                font.family: "Adwaita Sans"; font.pixelSize: 18
            }
        }
    }
    // Every touch anywhere keeps a wake going; it goes on to what it touches.
    MouseArea {
        anchors.fill: parent
        z: 999
        enabled: win.nightAwake
        propagateComposedEvents: true
        onPressed: (mouse) => { win.touched(); mouse.accepted = false }
    }
    // The night's black, over everything; while the night is dark a tap
    // anywhere wakes the frame and goes no further.
    Rectangle {
        anchors.fill: parent
        z: 1000
        color: "black"
        opacity: win.nightShade
        visible: opacity > 0 || win.nightDark
        MouseArea {
            anchors.fill: parent
            enabled: win.nightDark
            onPressed: win.wakeNight()
        }
    }

    Item {
        id: stage
        // The soft outline by a shader where the frame draws on the GPU; drawn
        // in software (as in the tests), Qt's own outline stands in.
        readonly property bool overlayShader: win.overlay === "soft" && GraphicsInfo.api !== GraphicsInfo.Software
        readonly property int overlayText: win.overlay === "outline" || (win.overlay === "soft" && !overlayShader) ? Text.Outline : Text.Normal
        readonly property color overlayEdge: win.overlay === "outline" ? Qt.rgba(0, 0, 0, 0.75) : Qt.rgba(0, 0, 0, 0.5)
        readonly property bool overlayBacked: win.overlay === "tint" || win.overlay === "plate"
        readonly property color overlayBacking: win.overlay === "plate" ? Qt.rgba(1, 1, 1, 0.88) : Qt.rgba(0, 0, 0, 0.42)
        readonly property bool sideways: prefs.rotation % 180 !== 0
        width: sideways ? win.height : win.width
        height: sideways ? win.width : win.height
        anchors.centerIn: parent
        rotation: prefs.rotation
        focus: true

        // Each key keeps a wake going (touched()), also those handled here.
        Keys.onLeftPressed: { win.touched(); win.osd === "album" ? albumView.turn(-1) : win.previous() }
        Keys.onRightPressed: { win.touched(); win.osd === "album" ? albumView.turn(1) : win.next() }
        Keys.onUpPressed: { win.touched(); win.setBrightnessByHand(win.brightnessAt + 0.1) }
        Keys.onDownPressed: { win.touched(); win.setBrightnessByHand(win.brightnessAt - 0.1) }
        Keys.onSpacePressed: { win.touched(); win.setAuto(!prefs.auto) }
        Keys.onEscapePressed: { win.touched(); win.osd === "" ? Qt.quit() : win.open("") }
        Keys.onReturnPressed: { win.touched(); win.open(win.osd === "" ? "bar" : win.osd === "bar" ? "settings" : "") }
        // With a keyboard attached: R turn, H leave this photo out, U show the
        // last one left out again, L the list of those, F fit or fill,
        // D date, E transition, M motion, N night hours, S sync now, Up and Down brightness,
        // A the album; in the album Left and Right scroll, V changes the view, Z the size.
        Keys.onPressed: (event) => {
            win.touched()       // a key keeps a wake going, like a touch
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
            else if (event.key === Qt.Key_N) win.setNight(cycle(["off", "21-6", "22-7", "23-7", "23-8"], prefs.night))
        }

        // The two photos of a change swap which one lies on top; that order
        // stays inside this item, below everything else on the stage.
        Item {
            anchors.fill: parent
            PhotoLayer {
                id: layerA
                bound: win.pixelBound; fill: prefs.fill
                reach: win.driftMost; target: prefs.motionTarget; keepFaces: prefs.motionFaces
                onReadyChanged: win.tryStart(); onFailedChanged: win.tryStart(); onReshaped: win.reseat(layerA)
            }
            PhotoLayer {
                id: layerB
                bound: win.pixelBound; fill: prefs.fill
                reach: win.driftMost; target: prefs.motionTarget; keepFaces: prefs.motionFaces
                onReadyChanged: win.tryStart(); onFailedChanged: win.tryStart(); onReshaped: win.reseat(layerB)
            }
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
            opacity: Math.max(win.captionShown, number.text !== "" ? 1 : 0) * win.captionRoom * (win.overlay === "fade" ? 1 : 0)
            visible: opacity > 0
            gradient: Gradient {
                GradientStop { position: 0; color: "transparent" }
                GradientStop { position: 1; color: Qt.rgba(0, 0, 0, prefs.dateFaint ? 0.2 : 0.42) }
            }
        }
        // Behind the date and the number, for "tint" and "plate".
        Rectangle {
            x: caption.x - 12; y: caption.y - 4; width: caption.width + 24; height: caption.height + 8
            radius: 9
            color: stage.overlayBacking
            visible: stage.overlayBacked && caption.text !== "" && caption.opacity > 0
            opacity: Math.min(1, caption.opacity * 1.1)
        }
        Rectangle {
            x: number.x - 10; y: number.y - 3; width: number.width + 20; height: number.height + 6
            radius: 8
            color: stage.overlayBacking
            visible: stage.overlayBacked && number.text !== "" && number.opacity > 0
            opacity: Math.min(1, number.opacity * 1.3)
        }
        Text {
            id: caption
            anchors { left: parent.left; bottom: parent.bottom; leftMargin: 30; bottomMargin: 22 }
            // Within the stage: a date with many names takes a second line, and
            // is cut after that. A word too long for a line is broken. It
            // leaves the number its corner.
            width: Math.min(implicitWidth, parent.width - 60 - (number.text !== "" ? number.width + 24 : 0))
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            text: win.captionText
            textFormat: Text.PlainText
            opacity: win.captionShown * win.captionRoom * (prefs.dateFaint ? 0.5 : 0.92)
            color: win.overlayInk
            style: stage.overlayText; styleColor: stage.overlayEdge
            // Drawn through the soft outline's shader below when it is there; then not on its own.
            visible: !stage.overlayShader
            font.family: serif.name; font.pixelSize: 27; font.weight: Font.Medium; font.italic: true
            font.letterSpacing: 0.3
        }
        // The photo's number, small in the other corner, on the date's line.
        FontMetrics { id: captionFont; font: caption.font }
        FontMetrics { id: numberFont; font: number.font }
        Text {
            id: number
            anchors {
                right: parent.right; bottom: parent.bottom; rightMargin: 30
                bottomMargin: 22 + captionFont.descent - numberFont.descent
            }
            text: win.numberText
            textFormat: Text.PlainText
            visible: text !== "" && !stage.overlayShader
            opacity: win.captionRoom * (win.osd === "" ? 1 : 0) * (prefs.dateFaint ? 0.45 : 0.7)
            Behavior on opacity { NumberAnimation { duration: 180 } }
            color: win.overlayInk
            style: stage.overlayText; styleColor: stage.overlayEdge
            font.family: serif.name; font.pixelSize: 20; font.weight: Font.Medium; font.italic: true
            font.letterSpacing: 0.3
        }
        // The soft outline of the date and the number, as Qt's MultiEffect
        // documentation draws a shadow: from the hidden text, with room around it.
        MultiEffect {
            source: caption
            anchors.fill: caption
            visible: stage.overlayShader && caption.text !== ""
            opacity: caption.opacity
            autoPaddingEnabled: true
            shadowEnabled: true; shadowColor: "black"; shadowOpacity: 0.85; shadowBlur: 0.3
        }
        MultiEffect {
            source: number
            anchors.fill: number
            visible: stage.overlayShader && number.text !== ""
            opacity: number.opacity
            autoPaddingEnabled: true
            shadowEnabled: true; shadowColor: "black"; shadowOpacity: 0.85; shadowBlur: 0.3
        }

        // Touch: edges change the photo, the middle brings the controls.
        // Darkens the photo where it is set darker than the backlight goes.
        Rectangle {
            anchors.centerIn: parent
            width: Math.max(parent.width, parent.height); height: width
            color: "black"
            opacity: win.veil
            visible: opacity > 0
        }

        MouseArea {
            objectName: "stageTouch"
            anchors.fill: parent
            property real startX: 0
            property real startY: 0
            // For the tests: what is open, and where in the play order the
            // photo on screen is (1 to of).
            readonly property var look: ({ osd: win.osd, at: win.pos + 1, of: win.order.length })
            onPressed: (mouse) => { startX = mouse.x; startY = mouse.y }
            onReleased: (mouse) => {
                if (win.osd === "settings" || win.osd === "motion" || win.osd === "choice" || win.osd === "versions" || win.osd === "hidden" || win.osd === "history") {
                    win.open("")
                    return
                }
                const gesture = win.stageGesture(startX, startY, mouse.x, mouse.y, width)
                if (gesture === "")
                    return
                if (win.order.length === 0) win.open(win.osd === "" ? "settings" : "")
                else if (gesture === "previous") win.previous()
                else if (gesture === "next") win.next()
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

        // Something wrong that the frame cannot put right itself, as on the
        // e-ink frame: the server has not answered for ten minutes, the last
        // album sync failed, or the frame waits to be accepted by its server.
        // Quiet, left of the battery's mark; gone when it is right again.
        Rectangle {
            x: marks.x - 9; y: marks.y - 3; width: marks.width + 18; height: marks.height + 6
            radius: 9
            color: stage.overlayBacking
            visible: stage.overlayBacked && marks.visible
            opacity: Math.min(1, marks.opacity * 1.4)
        }
        Rectangle {
            x: lowBattery.x - 9; y: lowBattery.y - 3; width: lowBattery.width + 18; height: lowBattery.height + 6
            radius: 9
            color: stage.overlayBacking
            visible: stage.overlayBacked && lowBattery.visible
            opacity: Math.min(1, lowBattery.opacity * 1.4)
        }
        Row {
            id: marks
            anchors { right: lowBattery.visible ? lowBattery.left : parent.right; top: parent.top
                      rightMargin: lowBattery.visible ? 14 : 24; topMargin: 20 }
            spacing: 10
            opacity: win.serverAway || win.syncFailed || win.remotePair !== "" ? 0.62 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 400 } }
            Text {
                visible: win.remotePair !== ""
                height: 28; verticalAlignment: Text.AlignVCenter
                text: "nicht gekoppelt"
                color: win.overlay === "plate" ? win.overlayInk : "#F4F4F4"
                style: win.overlay === "fade" ? Text.Raised : win.overlay === "soft" ? Text.Outline : stage.overlayText
                styleColor: win.overlay === "fade" ? Qt.rgba(0, 0, 0, 0.5) : stage.overlayEdge
                font.family: "Adwaita Sans"; font.pixelSize: 14
            }
            Glyph { visible: win.serverAway; kind: "cloud-off"; tone: win.overlay === "plate" ? "dark" : "light" }
            Glyph { visible: win.syncFailed; kind: "refresh-cw-off"; tone: win.overlay === "plate" ? "dark" : "light" }
        }
        // On battery, or on the cable with the charge falling, and getting
        // low: the one thing shown without being asked.
        Row {
            id: lowBattery
            anchors { right: parent.right; top: parent.top; rightMargin: 24; topMargin: 20 }
            spacing: 6
            readonly property bool low: (win.batteryState === "discharging" || win.chargeFalling) && win.batteryPercent >= 0 && win.batteryPercent < 20
            readonly property bool veryLow: low && win.batteryPercent < 10
            opacity: low ? (veryLow ? 0.96 : 0.62) : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 400 } }
            Glyph {
                kind: "battery"
                level: win.batteryPercent / 100
                tone: parent.veryLow ? (win.overlay === "plate" ? "warndark" : "warn") : win.overlay === "plate" ? "dark" : "light"
            }
            Text {
                height: 28; verticalAlignment: Text.AlignVCenter
                text: win.batteryPercent + " %"
                color: parent.veryLow ? (win.overlay === "plate" ? "#C0392B" : "#FF9A8A") : win.overlay === "plate" ? win.overlayInk : "#F4F4F4"
                style: win.overlay === "fade" ? Text.Raised : win.overlay === "soft" ? Text.Outline : stage.overlayText
                styleColor: win.overlay === "fade" ? Qt.rgba(0, 0, 0, 0.5) : stage.overlayEdge
                font.family: "Adwaita Sans"; font.pixelSize: 14
            }
        }

        // Just left a photo out: where (this frame, or every frame in the
        // house), with this frame chosen by itself after 5 s, and a few
        // seconds to take it back.
        Rectangle {
            id: hidePanel
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: win.osd === "bar" ? bar.height + 46 : 34 }
            width: Math.min(stage.width - 40, 560); height: hideColumn.height + 28; radius: 24
            color: Qt.rgba(0.07, 0.07, 0.08, 0.86)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
            opacity: win.undoUrl !== "" && (win.osd === "" || win.osd === "bar") ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220 } }
            Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }
            Column {
                id: hideColumn
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
                spacing: 12
                Item {
                    width: parent.width; height: 42
                    Glyph {
                        id: hideMark
                        kind: "eye-off"; size: 22
                        anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
                    }
                    Text {
                        anchors { left: hideMark.right; leftMargin: 10; right: hideUndo.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        elide: Text.ElideRight
                        // The words of the e-ink frame's question, so both frames say the same.
                        text: win.hideScopeAsked === "all" ? "Ausgeblendet: auf allen Geräten"
                            : win.hideScopeAsked === "device" ? "Ausgeblendet: nur auf diesem Gerät" : "Foto ausgeblendet – wo?"
                        color: Qt.rgba(1, 1, 1, 0.9); font.family: "Adwaita Sans"; font.pixelSize: 16; font.weight: Font.DemiBold
                    }
                    Chip {
                        id: hideUndo
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        label: "Rückgängig"
                        onTapped: win.undoHide()
                    }
                }
                // The two places, large and apart; this device is chosen
                // unless the other is tapped, its bar runs down the 5 s.
                Row {
                    visible: win.hideScopeAsked === ""
                    width: parent.width; spacing: 10
                    Repeater {
                        model: [["device", "tablet", "Nur auf diesem Gerät", "nur dieses iPad"], ["all", "monitor-smartphone", "Auf allen Geräten", "alle Rahmen im Haus"]]
                        Rectangle {
                            id: scopeTile
                            readonly property bool preset: modelData[0] === "device"
                            width: (parent.width - 10) / 2; height: 108; radius: 16
                            color: preset ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.05)
                            border { width: preset ? 2 : 1; color: preset ? Qt.rgba(1, 1, 1, 0.75) : Qt.rgba(1, 1, 1, 0.22) }
                            clip: true
                            Column {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: -6    // clear of the run-down at the bottom
                                spacing: 7
                                Glyph { kind: modelData[1]; size: 30; anchors.horizontalCenter: parent.horizontalCenter }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: modelData[2]
                                    color: Qt.rgba(1, 1, 1, scopeTile.preset ? 0.96 : 0.8)
                                    font.family: "Adwaita Sans"; font.pixelSize: 15; font.weight: scopeTile.preset ? Font.DemiBold : Font.Normal
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: modelData[3]
                                    color: Qt.rgba(1, 1, 1, 0.55)
                                    font.family: "Adwaita Sans"; font.pixelSize: 12
                                }
                            }
                            // The 5 s until this device is taken.
                            Rectangle {
                                visible: scopeTile.preset
                                anchors { left: parent.left; bottom: parent.bottom; leftMargin: 14; bottomMargin: 7 }
                                width: (parent.width - 28) * win.hideScopeLeft; height: 3; radius: 1.5
                                color: Qt.rgba(1, 1, 1, 0.7)
                            }
                            MouseArea { anchors.fill: parent; onClicked: win.chooseHideScope(modelData[0]) }
                        }
                    }
                }
                Text {
                    visible: win.hideScopeAsked === ""
                    width: parent.width; horizontalAlignment: Text.AlignHCenter
                    text: "In " + Math.max(1, Math.ceil(win.hideScopeLeft * 5)) + " s: nur auf diesem Gerät"
                    color: Qt.rgba(1, 1, 1, 0.55); font.family: "Adwaita Sans"; font.pixelSize: 13
                }
            }
        }

        // ---- the bar: what you reach for most ----
        Item {
            id: bar
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 22 }
            width: pill.width; height: (naming.visible ? naming.height + 10 : 0) + pill.height + (note.visible ? note.height + 10 : 0)
            opacity: win.osd === "bar" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

            // The names: a tap sets one on the photo on screen, a second takes it off.
            Rectangle {
                id: naming
                visible: win.names.length > 0 && win.shownUrl !== ""
                anchors { top: parent.top; horizontalCenter: parent.horizontalCenter }
                // As wide as the names need, at most the stage: then they go on
                // in further lines, and a very long name is cut.
                // The brightness rail at the right edge lies above this panel:
                // the panel stays clear of the rail and of the margin around
                // it that takes touches, on both sides, as it stands in the middle.
                readonly property real room: stage.width - 32 - 2 * (win.brightnessMax > 0 ? stage.width - dimmer.x + dimmer.reach + 12 : 24)
                width: Math.min(room, namingFlow.childrenRect.width) + 32
                height: namingFlow.childrenRect.height + 16
                radius: Math.min(29, height / 2)
                color: Qt.rgba(0.07, 0.07, 0.08, 0.8)
                border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                MouseArea { anchors.fill: parent }   // taps on it never reach the photo
                Flow {
                    id: namingFlow
                    x: 16; y: 8
                    width: naming.room
                    spacing: 8
                    Item {
                        width: 22; height: 42
                        Glyph { kind: "tag"; size: 22; opacity: 0.72; anchors.centerIn: parent }
                    }
                    Repeater {
                        model: win.names
                        Chip {
                            required property string modelData
                            width: Math.min(implicitWidth, 220, naming.room - 30)
                            label: modelData
                            selected: win.namesOf(win.shownUrl).indexOf(modelData) >= 0
                            onTapped: { win.toggleName(modelData); win.touched() }
                        }
                    }
                }
            }
            Rectangle {
                id: pill
                anchors { top: parent.top; topMargin: naming.visible ? naming.height + 10 : 0 }
                width: row.width + 24; height: 96; radius: 48
                color: Qt.rgba(0.07, 0.07, 0.08, 0.8)
                border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
                MouseArea { anchors.fill: parent }   // taps on the pill never reach the photo
                Row {
                    id: row
                    anchors.centerIn: parent
                    RoundButton { size: 84; kind: "previous"; onActivated: { win.previous(); win.touched() } }
                    RoundButton { size: 84; kind: prefs.auto ? "pause" : "play"; onActivated: { win.setAuto(!prefs.auto); win.touched() } }
                    RoundButton { size: 84; kind: "next"; onActivated: { win.next(); win.touched() } }
                    Item {
                        width: 21; height: 84
                        Rectangle { anchors.centerIn: parent; width: 1; height: 34; color: Qt.rgba(1, 1, 1, 0.16) }
                    }
                    RoundButton { size: 84; kind: "album"; onActivated: win.open("album") }
                    RoundButton { size: 84; kind: "hide"; onActivated: { win.hideCurrent(); win.touched() } }
                    RoundButton { size: 84; kind: "settings"; onActivated: win.open("settings") }
                    // Into the night now; while a tap has woken it in dark night hours, back into them.
                    RoundButton {
                        size: 84; kind: "moon"
                        visible: win.brightnessMax > 0
                        onActivated: {
                            if (win.nightAwake && win.nightHoursDark) {
                                win.nightAwake = false
                                awakeTimer.stop()
                            } else {
                                win.nightNowAsked()
                            }
                        }
                    }
                    // Ends the frame only when held; the bar stays up meanwhile.
                    RoundButton {
                        id: quitButton
                        objectName: "quitButton"
                        size: 84; kind: "quit"; hold: true
                        onHoldingChanged: holding ? hideBar.stop() : win.touched()
                        onActivated: win.quitFrame("bar")
                    }
                }
            }
            // Under the controls and quieter than them: where you are in the
            // album, how the battery is doing and how bright the room is, the
            // battery and the light each with a meter to see at a glance.
            Rectangle {
                id: note
                objectName: "barNote"
                readonly property string hint: quitButton.hinting ? "Zum Beenden halten" : ""
                readonly property var look: ({ text: hint !== "" ? hint : win.barLine,
                    meters: win.barParts.filter((part) => part.meter).map((part) => part.meter + " " + part.level.toFixed(2)
                        + (part.warn ? " warn" : "") + (part.charging ? " charging" : "")),
                    short: win.lineShort, width: Math.round(width), screen: Math.round(stage.width) })
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
                visible: hint !== "" || win.barParts.length > 0
                width: (hint !== "" ? hintText.implicitWidth : parts.implicitWidth) + 28; height: 28; radius: 14
                color: Qt.rgba(0.07, 0.07, 0.08, 0.5)
                Text {
                    id: hintText
                    anchors.centerIn: parent
                    visible: note.hint !== ""
                    text: note.hint
                    color: Qt.rgba(1, 1, 1, 0.68)
                    font.family: "Adwaita Sans"; font.pixelSize: 13; font.letterSpacing: 0.6
                }
                Row {
                    id: parts
                    anchors.centerIn: parent
                    visible: note.hint === ""
                    Repeater {
                        // Keep the tap targets when a live meter changes.
                        // An array model recreates every delegate on a reading,
                        // cancelling a press before the finger can lift.
                        model: win.barParts.length
                        // A part with a meter opens the history: its tap area
                        // reaches past the small line, so a finger finds it.
                        Item {
                            id: part
                            required property int index
                            readonly property var entry: win.barParts[index] || ({ text: "" })
                            objectName: "barPart-" + (entry.meter || index)
                            width: partRow.implicitWidth; height: partRow.implicitHeight
                            MouseArea {
                                anchors { fill: parent; leftMargin: part.index > 0 ? 14 : -10; rightMargin: -10; topMargin: -14; bottomMargin: -10 }
                                enabled: !!part.entry.meter
                                onPressed: hideBar.stop()
                                onReleased: win.touched()
                                onCanceled: win.touched()
                                onClicked: win.open("history")
                            }
                        Row {
                            id: partRow
                            spacing: 6
                            Text {
                                visible: part.index > 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: "·"
                                leftPadding: 12; rightPadding: 6   // with the row's 6: the same space on both sides
                                color: Qt.rgba(1, 1, 1, 0.68)
                                font.family: "Adwaita Sans"; font.pixelSize: 13
                            }
                            BarMeter {
                                visible: !!part.entry.meter
                                anchors.verticalCenter: parent.verticalCenter
                                kind: part.entry.meter || ""
                                level: part.entry.level || 0; warn: !!part.entry.warn; charging: !!part.entry.charging
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: part.entry.text
                                color: part.entry.warn ? "#FF9A8A" : Qt.rgba(1, 1, 1, 0.68)
                                font.family: "Adwaita Sans"; font.pixelSize: 13; font.letterSpacing: 0.6
                            }
                        }
                        }
                    }
                }
            }
        }

        // For the tests: what the automatic brightness does.
        Item {
            objectName: "autoBrightness"
            // as a hand on the rail does: set, then let go
            function setAt(position) { win.setBrightnessByHand(position) }
            // "night now" with a read of the backlight landing during the fade (as one the bar started just before)
            function nightNowRead() { win.nightNowAsked(); win.readBrightness() }
            function wake() { win.wakeNight() }
            readonly property var look: ({ active: win.autoActive, at: Math.round(win.brightnessAt * 1000) / 1000,
                target: Math.round(win.autoTarget * 1000) / 1000, lux: win.lightLux,
                mode: win.lightMode, light: win.lightValue, label: win.lightShort, floor: win.floorAt,
                ref: [prefs.autoRefMode === "raw" ? prefs.autoRefRaw : prefs.autoRefLux,
                    Math.round(prefs.autoDay * 1000) / 1000], raw: win.brightnessRaw,
                on: win.autoOn, needed: prefs.autoNeeded, last: Math.round(prefs.autoLast * 1000) / 1000,
                critical: win.batteryCritical, osd: win.osd, black: Math.round(prefs.nightBlackAt * 1000) / 1000 })
        }
        // ---- brightness: a rail at the right edge, filled from the bottom ----
        Rectangle {
            id: dimmer
            readonly property real inset: 6
            readonly property real least: width - 2 * inset            // the filled part at its smallest: a disc
            readonly property real travel: height - 2 * inset - least  // how far its top moves
            anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter; verticalCenterOffset: -34 }
            width: 76; height: Math.max(220, Math.min(380, stage.height - 330))
            readonly property real reach: 14   // how far around the rail a touch still counts as on it
            radius: width / 2
            color: Qt.rgba(0.07, 0.07, 0.08, 0.8)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.12) }
            opacity: win.osd === "bar" && win.brightnessMax > 0 ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

            Rectangle {
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: dimmer.inset }
                width: dimmer.least; height: dimmer.least + dimmer.travel * win.brightnessAt
                radius: width / 2
                color: Qt.rgba(1, 1, 1, 0.94)
                Glyph {
                    kind: "sun"; tone: "dark"; size: 30
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: (dimmer.least - height) / 2 }
                }
            }
            MouseArea {
                anchors { fill: parent; margins: -dimmer.reach }
                preventStealing: true
                function follow(mouse) {
                    win.setBrightness(1 - (mouse.y - 14 - dimmer.inset - dimmer.least / 2) / dimmer.travel)
                    win.railMoved = true
                }
                // Let go, or taken away after a move: at night the night's level, in daytime the wish (D1).
                function done() {
                    win.railHeld = false
                    if (win.nightNow) prefs.nightLevel = win.brightnessAt
                    else if (win.railMoved && !win.nightDark) win.autoWish(win.brightnessAt)
                    win.railMoved = false
                    win.touched()
                }
                onPressed: (mouse) => { hideBar.stop(); win.railHeld = true; win.railMoved = false; follow(mouse) }
                onPositionChanged: (mouse) => follow(mouse)
                onReleased: done()
                onCanceled: done()
            }
        }

        // ---- the settings ----
        // The photo steps back while they are open.
        Rectangle {
            anchors.centerIn: parent
            width: Math.max(parent.width, parent.height); height: width
            color: "black"
            opacity: win.osd === "settings" || win.osd === "motion" || win.osd === "choice" || win.osd === "versions" || win.osd === "hidden" || win.osd === "history" ? 0.5 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220 } }
        }
        Rectangle {
            id: sheet
            objectName: "settingsSheet"
            readonly property bool twoUp: stage.width >= 940
            readonly property real half: twoUp ? (body.width - 20) / 2 : body.width
            // For the tests: how large it is drawn.
            readonly property var look: ({ scale: Math.round(scale * 1000) / 1000, width: width, height: height })
            anchors.centerIn: parent
            width: Math.min(stage.width - 48, twoUp ? 976 : 704)
            height: body.height + 44
            scale: Math.min(1, (stage.height - 32) / height)
            radius: 30
            color: Qt.rgba(0.07, 0.07, 0.08, 0.94)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.1) }
            opacity: win.osd === "settings" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            Column {
                id: body
                x: 24; y: 20
                width: parent.width - 48
                spacing: 14

                Item {
                    width: body.width; height: 44
                    Text {
                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Einstellungen"
                        color: "#FFFFFF"
                        font.family: serif.name; font.pixelSize: 30; font.italic: true; font.weight: Font.Medium
                    }
                    Chip {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        label: "Fertig"; primary: true
                        onTapped: win.open("")
                    }
                }

                SettingsGroup {
                    width: body.width
                    title: "Wiedergabe"
                    SettingRow {
                        id: paceRow
                        first: true
                        icon: "timer"; label: "Wechsel"
                        // Off and the presets on a line; "Eigene" (and a value set
                        // from outside that is none of them) any time the server may set.
                        DotLine {
                            objectName: "paceLine"
                            limit: paceRow.clearRoom; room: paceRow.room
                            options: [[0, "Aus"], [5, "5 s"], [10, "10 s"], [20, "20 s"], [30, "30 s"], [60, "1 min"], [120, "2 min"], [300, "5 min"], [900, "15 min"]]
                            value: prefs.auto ? prefs.seconds : 0
                            number: prefs.seconds
                            least: win.remoteChoices.interval.min; most: win.remoteChoices.interval.max
                            format: (n) => win.secondsText(n)
                            ladder: [1, 5, 30, 300, 1800]
                            onPicked: (choice) => { if (choice === 0) win.setAuto(false); else win.setSeconds(choice) }
                            onEntered: (n) => win.setSeconds(n)
                            // "Eigene" while the show stands still: it goes on at the time in
                            // force, as the extra choice for that time did before the dots.
                            onOpened: if (!prefs.auto) win.setSeconds(prefs.seconds)
                        }
                    }
                    SettingRow {
                        id: orderRow
                        icon: "shuffle"; label: "Reihenfolge"
                        Segmented {
                            limit: orderRow.room
                            options: [[true, "Zufällig"], [false, "Nach Datum"]]
                            value: prefs.shuffle
                            onPicked: (choice) => win.setShuffle(choice)
                        }
                    }
                    SettingRow {
                        id: effectRow
                        icon: "blend"; label: "Übergang"
                        Segmented {
                            limit: effectRow.room
                            options: [["none", "Keiner"], ["fade", "Blende"], ["slide", "Schieben"], ["zoom", "Zoom"], ["flip", "Wenden"], ["random", "Zufall"]]
                            value: prefs.effect
                            onPicked: (choice) => prefs.effect = choice
                        }
                    }
                    SettingRow {
                        id: motionRow
                        icon: "zoom-in"; label: "Bewegung"; note: "Ken Burns: langsames Zoomen im Bild"
                        Row {
                            spacing: 8
                            Segmented {
                                limit: motionRow.room - 80
                                options: [["off", "Aus"], ["weak", "Schwach"], ["medium", "Mittel"], ["strong", "Stark"]]
                                value: prefs.motion ? prefs.motionLevel : "off"
                                onPicked: (choice) => { if (choice === "off") win.setMotion(false); else win.setMotionLevel(choice) }
                            }
                            Chip { height: 38; label: "Mehr"; onTapped: win.open("motion") }
                        }
                    }
                }

                // Four cards of two rows each: side by side they form an even grid.
                Grid {
                    columns: sheet.twoUp ? 2 : 1
                    columnSpacing: 20; rowSpacing: 14

                    Column {
                        width: sheet.half
                        spacing: 14
                        SettingsGroup {
                            width: parent.width
                            title: "Darstellung"
                            SettingRow {
                                id: fillRow
                                first: true
                                icon: "maximize"; label: "Anzeige"
                                Segmented {
                                    limit: fillRow.room
                                    options: [[false, "Einpassen"], [true, "Füllen"]]
                                    value: prefs.fill
                                    onPicked: (choice) => prefs.fill = choice
                                }
                            }
                            SettingRow {
                                id: brightRow
                                icon: "sun"; label: "Helligkeit"
                                note: win.lightSensors.length === 0 ? "Ohne Lichtsensor nur von Hand"
                                    : prefs.brightnessAuto ? "Folgt dem Raumlicht" : ""
                                Segmented {
                                    objectName: "brightnessMode"
                                    limit: brightRow.room
                                    options: [[true, "Automatisch"], [false, "Von Hand"]]
                                    value: prefs.brightnessAuto
                                    onPicked: (choice) => win.setBrightnessAuto(choice)
                                }
                            }
                            SettingRow {
                                id: brightPaceRow
                                icon: "timer"; label: "Anpassung"; note: "Dunkler etwas langsamer"
                                opacity: prefs.brightnessAuto ? 1 : 0.4
                                Segmented {
                                    objectName: "brightnessPace"
                                    enabled: prefs.brightnessAuto
                                    limit: brightPaceRow.room
                                    options: [[2, "2 s"], [3, "3 s"], [5, "5 s"], [10, "10 s"]]
                                    value: prefs.brightnessPace
                                    onPicked: (choice) => prefs.brightnessPace = choice
                                }
                            }
                            SettingRow {
                                id: turnRow
                                icon: "rotate-cw"; label: "Ausrichtung"
                                Segmented {
                                    limit: turnRow.room
                                    options: [[0, "0°"], [90, "90°"], [180, "180°"], [270, "270°"]]
                                    value: prefs.rotation
                                    onPicked: (choice) => prefs.rotation = choice
                                }
                            }
                        }
                        SettingsGroup {
                            width: parent.width
                            title: "Datum"
                            SettingRow {
                                id: dateRow
                                first: true
                                icon: "calendar"; label: "Anzeigen"
                                Segmented {
                                    limit: dateRow.room
                                    options: [["off", "Aus"], ["year", "Jahr"], ["month", "Monat"], ["day", "Tag"]]
                                    value: prefs.date
                                    onPicked: (choice) => prefs.date = choice
                                }
                            }
                            SettingRow {
                                icon: "contrast"; label: "Dezent"
                                opacity: prefs.date === "off" ? 0.4 : 1
                                Toggle {
                                    enabled: prefs.date !== "off"
                                    on: prefs.dateFaint
                                    onFlipped: (on) => prefs.dateFaint = on
                                }
                            }
                            SettingRow {
                                id: overlayRow
                                icon: "blend"; label: "Auf dem Foto"; note: "Datum, Nummer und Zeichen"
                                Segmented {
                                    limit: overlayRow.room
                                    options: [["fade", "Verlauf"], ["soft", "Weich"], ["outline", "Kontur"], ["tint", "Grau"], ["plate", "Weiß"]]
                                    value: win.overlay
                                    onPicked: (choice) => prefs.overlayStyle = choice
                                }
                            }
                            SettingRow {
                                id: numberRow
                                icon: "hash"; label: "Nummer"
                                // How it would look on the photo on screen.
                                readonly property int example: Math.max(1, win.shownNumber)
                                Segmented {
                                    limit: numberRow.room
                                    options: [["off", "Aus"], ["x", "#" + numberRow.example],
                                              ["x/y", numberRow.example + "/" + Math.max(numberRow.example, win.albumOrder.length)]]
                                    value: prefs.number
                                    onPicked: (choice) => prefs.number = choice
                                }
                            }
                        }
                    }

                    Column {
                        width: sheet.half
                        spacing: 14
                        SettingsGroup {
                            width: parent.width
                            visible: win.brightnessMax > 0
                            title: "Nacht"
                            SettingRow {
                                id: nightRow
                                first: true
                                icon: "moon"; label: "Nachtstunden"; note: "von – bis, Uhr"
                                Toggle {
                                    objectName: "nightSwitch"
                                    on: prefs.night !== "off"
                                    onFlipped: (on) => win.setNightOn(on)
                                }
                            }
                            // The night on a band from noon to noon, above the hours to
                            // pick; while it is off, both show the night the switch turns on.
                            Item {
                                width: parent.width
                                height: nightHours.height + 10
                                Column {
                                    id: nightHours
                                    x: 16 + 36
                                    width: parent.width - x - 16
                                    spacing: 4
                                    NightBand {
                                        objectName: "nightBand"
                                        width: parent.width
                                        night: win.nightShown
                                        on: prefs.night !== "off"
                                    }
                                    // A tap on one while the night is off turns it on with those hours.
                                    Segmented {
                                        objectName: "nightTimes"
                                        limit: nightHours.width
                                        side: 10
                                        opacity: prefs.night === "off" ? 0.5 : 1
                                        options: win.nightChoices.filter((value) => value !== "off").map((value) => [value, value.replace("-", "–")])
                                        value: win.nightShown
                                        onPicked: (choice) => win.setNight(choice)
                                    }
                                }
                            }
                            SettingRow {
                                id: nightStyleRow
                                icon: "contrast"; label: "Nachts"; note: "Am Akku immer dunkel"
                                opacity: prefs.night === "off" ? 0.4 : 1
                                Segmented {
                                    enabled: prefs.night !== "off"
                                    limit: nightStyleRow.room
                                    options: [["dim", "Gedimmt"], ["dark", "Dunkel"]]
                                    value: prefs.nightStyle
                                    onPicked: (choice) => prefs.nightStyle = choice
                                }
                            }
                            SettingRow {
                                id: nightWakeRow
                                icon: "timer"; label: "Wecken"; note: "nach Antippen"
                                DotLine {
                                    objectName: "wakeLine"
                                    limit: nightWakeRow.clearRoom; room: nightWakeRow.room
                                    options: [["5", "5 min"], ["10", "10 min"], ["30", "30 min"], ["morning", "Früh"]]
                                    value: prefs.nightWake
                                    // "Eigene" from what a wake lasts now (10 min after "Früh").
                                    number: Math.round(win.nightWakeMs / 60000)
                                    least: win.remoteChoices.night_wake.min; most: win.remoteChoices.night_wake.max
                                    format: (n) => n + " min"
                                    ladder: [1, 5, 15]
                                    onPicked: (choice) => win.setNightWake(choice)
                                    onEntered: (n) => win.setNightWake(n)
                                }
                            }
                            SettingRow {
                                icon: "calendar"; label: "Wochenende"; note: "Samstag und Sonntag früh eine Stunde länger"
                                opacity: prefs.night === "off" ? 0.4 : 1
                                Toggle {
                                    enabled: prefs.night !== "off"
                                    on: prefs.nightLonger
                                    onFlipped: (on) => { prefs.nightLonger = on; win.checkNight() }
                                }
                            }
                            // Always there, so the cards keep their size; it only means something in a dimmed night.
                            SettingRow {
                                id: nightLevelRow
                                icon: "sun-dim"; label: "Helligkeit"
                                opacity: prefs.night === "off" || prefs.nightStyle === "dark" ? 0.4 : 1
                                // A position on the brightness rail, as the server may set it.
                                ValueSlider {
                                    objectName: "nightLevel"
                                    enabled: prefs.night !== "off"
                                    width: Math.max(200, Math.min(320, nightLevelRow.besideRoom))
                                    from: win.remoteChoices.night_brightness.from
                                    to: win.remoteChoices.night_brightness.to
                                    step: win.remoteChoices.night_brightness.step
                                    value: win.nightLevelNow
                                    format: (v) => Math.round(v * 100) + " %"
                                    onMoved: (v) => win.setNightLevel(v)
                                }
                            }
                        }
                        SettingsGroup {
                            width: parent.width
                            title: "Album"
                            SettingRow {
                                first: true
                                icon: "refresh-cw"; label: "Abgleich"; note: win.syncLine
                                Chip { height: 38; label: "Jetzt abgleichen"; onTapped: win.requestSync() }
                            }
                            SettingRow {
                                icon: "list-filter"; label: "Auswahl"
                                note: win.choiceLine + (win.hiddenList.length ? " · " + win.hiddenList.length + " ausgeblendet" : "")
                                Chip { height: 38; label: "Mehr"; onTapped: win.open("choice") }
                            }
                        }
                    }
                }

                // The way out of the frame: a row like the others, in a card of its own.
                SettingsGroup {
                    width: body.width
                    SettingRow {
                        objectName: "quitRow"
                        first: true
                        action: true; warn: true; hold: true
                        icon: "power"; label: "Bilderrahmen beenden"
                        note: hinting ? "Zum Beenden halten" : ""
                        onTapped: win.quitFrame("settings")
                    }
                }
                // What is installed: the name of the newest release, and its
                // version in small. A tap shows what each release brought.
                Item {
                    visible: win.versionNow !== ""
                    width: body.width; height: 20
                    Row {
                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 10
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: win.versionNotes.length && win.versionNotes[0].kind !== "milestone" ? win.versionNotes[0].headline : "Bilderrahmen"
                            color: Qt.rgba(1, 1, 1, 0.6)
                            font.family: "Adwaita Sans"; font.pixelSize: 13
                        }
                        VersionStamp {
                            anchors.verticalCenter: parent.verticalCenter
                            version: win.versionNow
                            display: win.versionDisplay
                            size: 11
                            opacity: 0.8
                        }
                    }
                    // While the frame waits to be accepted by its server: the code to compare there.
                    Text {
                        visible: win.remotePair !== ""
                        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        text: "Koppeln · " + win.remotePair.substring(0, 3) + " " + win.remotePair.substring(3)
                        color: Qt.rgba(1, 1, 1, 0.6)
                        font.family: "Adwaita Sans"; font.pixelSize: 13
                    }
                    MouseArea {
                        anchors { fill: parent; topMargin: -10; bottomMargin: -12 }
                        onClicked: win.open("versions")
                    }
                }
            }
        }

        // ---- the last day: battery and light, and the sensors live ----
        Rectangle {
            id: historySheet
            objectName: "historySheet"
            readonly property var look: ({ shown: win.osd === "history", span: win.historySpan,
                battery: win.historyOf("battery").length, light: win.historyOf("light").length,
                relative: win.historyOf("relative").length, lightBase: win.lightBase,
                sensorDirs: win.lightSensors.map((sensor) => sensor.dir),
                sensors: win.lightSensors.map((sensor) => sensor.at + " " + (win.lightLive[sensor.dir] ? win.lightLive[sensor.dir].both : "-")) })
            anchors.centerIn: parent
            width: Math.min(stage.width - 48, 704)
            height: historyBody.height + 44
            radius: 30
            color: Qt.rgba(0.07, 0.07, 0.08, 0.94)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.1) }
            opacity: win.osd === "history" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            Column {
                id: historyBody
                x: 24; y: 20
                width: parent.width - 48
                spacing: 12

                Item {
                    width: parent.width; height: 44
                    Text {
                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Verlauf"
                        color: "#FFFFFF"
                        font.family: serif.name; font.pixelSize: 30; font.italic: true; font.weight: Font.Medium
                    }
                    Chip {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        label: "Fertig"; primary: true
                        onTapped: win.open("")
                    }
                }
                Segmented {
                    objectName: "historyView"
                    limit: historyBody.width
                    options: win.historyViews
                    value: win.historySpan
                    onPicked: (choice) => { win.historySpan = choice; win.historyNow = Date.now() }
                }
                // the battery
                Row {
                    x: 6; spacing: 8
                    BarMeter { anchors.verticalCenter: parent.verticalCenter; kind: "battery"; level: win.batteryPercent / 100
                        warn: (win.batteryState === "discharging" || win.chargeFalling) && win.batteryPercent >= 0 && win.batteryPercent <= 15; charging: win.batteryState === "charging" && !win.chargeFalling }
                    Text { text: win.batteryLine !== "" ? win.batteryLine : "Akku unbekannt"; color: Qt.rgba(1, 1, 1, 0.85); font.family: "Adwaita Sans"; font.pixelSize: 15 }
                }
                HistoryChart {
                    width: parent.width; height: 110
                    points: win.historyOf("battery"); low: 0; high: 100; now: win.historyNow; span: win.historySpan
                    gap: Math.max(win.historySpan / 30, 75000)     // the battery is read every 30 s
                }
                // the light, where there is a sensor or was one
                Row {
                    visible: win.lightSensors.length > 0 || win.history.light.length > 0 || win.history.relative.length > 0
                    x: 6; spacing: 8
                    BarMeter { anchors.verticalCenter: parent.verticalCenter; kind: "light"; level: win.lightLevel }
                    Text { text: win.lightLine !== "" ? win.lightLine : "Licht: kein Sensor"; color: Qt.rgba(1, 1, 1, 0.85); font.family: "Adwaita Sans"; font.pixelSize: 15 }
                }
                HistoryChart {
                    visible: win.lightSensors.length > 0 || win.history.light.length > 0 || win.history.relative.length > 0
                    width: parent.width; height: 110
                    points: win.historyOf(win.lightMode === "raw" ? "relative" : "light")
                    low: 0; high: win.lightMode === "raw" ? win.lightClip : 10000
                    logScale: win.lightMode !== "raw"; now: win.historyNow; span: win.historySpan
                    fitted: win.historySpan <= 3600000; unit: win.lightMode === "raw" ? "Rohwerte" : "lx"
                    gap: Math.max(win.historySpan / 30, 75000)     // with the history closed, the light is read every 60 s
                }
                // each sensor, live: to find where it sits and how it reacts
                Repeater {
                    model: win.osd === "history" ? win.lightSensors : []
                    Column {
                        id: sensorRow
                        required property var modelData
                        readonly property var live: win.lightLive[modelData.dir] || ({})
                        readonly property var sample: win.lightSamples[modelData.dir] || ({})
                        readonly property real clip: Light.clipLevel(Light.exposure(sample.time) || 0.1, sample.name)
                        width: historyBody.width; spacing: 4
                        Item {
                            width: parent.width; height: 20
                            Text {
                                x: 6
                                text: "Sensor " + (sensorRow.modelData.at || "?") + "   "
                                    + ((win.lightSamples[sensorRow.modelData.dir] || {}).mode === "raw" ? "relativ (Rohwerte)"
                                        : sensorRow.live.lux >= 0 ? win.luxText(sensorRow.live.lux) : "…")
                                color: Qt.rgba(1, 1, 1, 0.85); font.family: "Adwaita Sans"; font.pixelSize: 14
                            }
                            Text {
                                anchors.right: parent.right
                                text: sensorRow.live.both >= 0 ? "roh " + sensorRow.live.both + " · IR " + sensorRow.live.ir
                                    + " · seit Öffnen " + sensorRow.live.low + "–" + sensorRow.live.high : ""
                                color: Qt.rgba(1, 1, 1, 0.5); font.family: "Adwaita Sans"; font.pixelSize: 12
                            }
                        }
                        // The raw count as a share of this sensor's actual range.
                        Rectangle {
                            x: 6; width: parent.width - 12; height: 6; radius: 3
                            color: Qt.rgba(1, 1, 1, 0.12)
                            Rectangle {
                                height: parent.height; radius: parent.radius
                                width: sensorRow.live.both >= 0 ? parent.width * Light.level(sensorRow.live.both, "raw", sensorRow.clip) : 0
                                color: Qt.rgba(1, 1, 1, 0.8)
                                Behavior on width { NumberAnimation { duration: 300 } }
                            }
                        }
                    }
                }
                Text {
                    visible: win.lightSensors.length > 0
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: "Live, zweimal je Sekunde. Fahr mit dem Finger am oberen Rand entlang: wo der Rohwert fällt, sitzt der Sensor. Ohne die Werkskalibrierung zeigen die Lux zu wenig."
                    color: Qt.rgba(1, 1, 1, 0.45); font.family: "Adwaita Sans"; font.pixelSize: 12
                }
            }
        }

        // ---- what each release brought ----
        Rectangle {
            id: versionsSheet
            readonly property real room: stage.height - 48 - 44 - 44 - 14
            anchors.centerIn: parent
            width: Math.min(stage.width - 48, 704)
            height: versionsBody.height + 44
            radius: 30
            color: Qt.rgba(0.07, 0.07, 0.08, 0.94)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.1) }
            opacity: win.osd === "versions" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            Column {
                id: versionsBody
                x: 24; y: 20
                width: parent.width - 48
                spacing: 14

                Item {
                    width: parent.width; height: 44
                    Text {
                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Versionen"
                        color: "#FFFFFF"
                        font.family: serif.name; font.pixelSize: 30; font.italic: true; font.weight: Font.Medium
                    }
                    Row {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        spacing: 8
                        Chip { label: "Einstellungen"; onTapped: win.open("settings") }
                        Chip { label: "Fertig"; primary: true; onTapped: win.open("") }
                    }
                }
                // The releases, newest first; a list to scroll where they do not all fit.
                Item {
                    id: versionsWindow
                    readonly property bool scrolls: versionsList.height > versionsSheet.room
                    width: parent.width
                    height: Math.min(versionsList.height, versionsSheet.room)
                    clip: scrolls
                    // Cutting needs a texture of its own on a turned stage.
                    layer.enabled: scrolls && versionsSheet.visible
                    Flickable {
                        anchors.fill: parent
                        contentHeight: versionsList.height
                        interactive: versionsWindow.scrolls
                        boundsBehavior: Flickable.StopAtBounds
                        Column {
                            id: versionsList
                            width: versionsWindow.width
                            spacing: 12
                            Repeater {
                                model: win.osd === "versions" ? win.versionNotes : []
                                Column {
                                    id: slot
                                    required property var modelData
                                    required property int index
                                    // What was built before the first release is no release
                                    // and has no version: a milestone, under a line of its own.
                                    readonly property bool milestone: modelData.kind === "milestone"
                                    readonly property bool opensMilestones: milestone
                                        && (index === 0 || win.versionNotes[index - 1].kind !== "milestone")
                                    width: versionsList.width
                                    spacing: 10
                                    Text {
                                        visible: slot.opensMilestones
                                        topPadding: 8; leftPadding: 8
                                        text: "VOR DER ERSTEN VERSION"
                                        color: Qt.rgba(1, 1, 1, 0.5)
                                        font.family: "Adwaita Sans"; font.pixelSize: 12; font.letterSpacing: 2.2; font.weight: Font.DemiBold
                                    }
                                    Rectangle {
                                        width: slot.width; height: entryBody.height + 28
                                        radius: 18
                                        color: Qt.rgba(1, 1, 1, 0.055)
                                        border { width: 1; color: Qt.rgba(1, 1, 1, 0.07) }
                                        Column {
                                            id: entryBody
                                            x: 16; y: 14
                                            width: parent.width - 32
                                            spacing: 6
                                            Text {
                                                width: parent.width
                                                text: slot.modelData.headline
                                                wrapMode: Text.WordWrap
                                                color: "#FFFFFF"
                                                font.family: serif.name; font.pixelSize: 23; font.italic: true; font.weight: Font.Medium
                                            }
                                            Row {
                                                spacing: 10
                                                Text {
                                                    text: slot.modelData.date
                                                    color: Qt.rgba(1, 1, 1, 0.6)
                                                    font.family: "Adwaita Sans"; font.pixelSize: 13
                                                }
                                                VersionStamp {
                                                    visible: !slot.milestone
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    version: slot.milestone ? "" : String(slot.modelData.version || "")
                                                    display: win.versionDisplay
                                                    size: 11
                                                    opacity: 0.8
                                                }
                                                Text {
                                                    visible: slot.milestone
                                                    text: "Meilenstein"
                                                    color: Qt.rgba(1, 1, 1, 0.45)
                                                    font.family: "Adwaita Sans"; font.pixelSize: 13
                                                }
                                            }
                                            Item { width: 1; height: 2 }
                                            Repeater {
                                                model: slot.modelData.items
                                                Text {
                                                    required property var modelData
                                                    width: entryBody.width
                                                    textFormat: Text.StyledText
                                                    text: "<b>" + win.plain(modelData.label) + "</b>&nbsp;&nbsp;" + win.plain(modelData.text)
                                                    wrapMode: Text.WordWrap
                                                    lineHeight: 1.15
                                                    color: Qt.rgba(1, 1, 1, 0.86)
                                                    font.family: "Adwaita Sans"; font.pixelSize: 14
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // ---- which photos are shown ----
        Rectangle {
            id: choiceSheet
            anchors.centerIn: parent
            width: Math.min(stage.width - 48, 704)
            height: choiceBody.height + 44
            scale: Math.min(1, (stage.height - 32) / height)
            radius: 30
            color: Qt.rgba(0.07, 0.07, 0.08, 0.94)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.1) }
            opacity: win.osd === "choice" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            Column {
                id: choiceBody
                x: 24; y: 20
                width: parent.width - 48
                spacing: 14

                Item {
                    width: parent.width; height: 44
                    Text {
                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Auswahl"
                        color: "#FFFFFF"
                        font.family: serif.name; font.pixelSize: 30; font.italic: true; font.weight: Font.Medium
                    }
                    Row {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        spacing: 8
                        Chip { label: "Einstellungen"; onTapped: win.open("settings") }
                        Chip { label: "Fertig"; primary: true; onTapped: win.open("") }
                    }
                }

                SettingsGroup {
                    width: parent.width
                    title: "Zeitraum"
                    SettingRow {
                        id: lastRow
                        first: true
                        icon: "calendar-range"; label: "Zuletzt"
                        note: "Bis heute"     // short: the choices stand beside it
                        Segmented {
                            limit: lastRow.room
                            options: [["all", "Alle"], ["d30", "30 Tage"], ["d90", "90 Tage"], ["m12", "12 Monate"], ["m24", "2 Jahre"]]
                            value: prefs.range
                            onPicked: (choice) => prefs.range = choice
                        }
                    }
                    SettingRow {
                        id: calendarRow
                        icon: "calendar-days"; label: "Kalender"
                        // What is not plain from the names: these two take every year.
                        note: "Dieser Monat: jeder " + Qt.locale("de_DE").monthName(Number(win.today.substring(5, 7)) - 1, Locale.LongFormat)
                            + " · Um diesen Tag: ± 1 Woche · aus allen Jahren"
                        Segmented {
                            limit: calendarRow.room
                            options: [["ytd", "Dieses Jahr"], ["lastyear", "Letztes Jahr"], ["thismonth", "Dieser Monat"], ["onthisday", "Um diesen Tag"]]
                            value: prefs.range
                            onPicked: (choice) => prefs.range = choice
                        }
                    }
                    SettingRow {
                        id: yearsRow
                        icon: "calendar"; label: "Jahre"
                        note: "Eines oder mehrere antippen"
                        Flow {
                            // As wide as the years need, at most the row: then they go on in a further line.
                            width: Math.min(yearsRow.room, win.albumYears.length * 64 + Math.max(0, win.albumYears.length - 1) * 6)
                            spacing: 6
                            Repeater {
                                model: win.albumYears
                                Chip {
                                    required property int modelData
                                    width: 64; height: 38
                                    label: String(modelData)
                                    selected: win.rangeYears.indexOf(modelData) >= 0
                                    onTapped: win.toggleYear(modelData)
                                }
                            }
                        }
                    }
                }
                // Only the photos with one name: offered where names are set up.
                SettingsGroup {
                    visible: win.names.length > 0
                    width: parent.width
                    title: "Namen"
                    SettingRow {
                        id: whoRow
                        first: true
                        icon: "tag"; label: "Person"
                        note: "Fotos mit diesem Namen"
                        Flow {
                            id: whoFlow
                            readonly property var choices: [""].concat(win.names)
                            function labelOf(name) { return name === "" ? "Alle" : "mit " + name }
                            // A button is as wide as its label needs in the bolder letters of
                            // the chosen one, so that nothing moves when the choice changes.
                            function widthOf(name) { return Math.min(whoRow.room, Math.ceil(whoMetrics.advanceWidth(labelOf(name))) + 32) }
                            // As wide as the choices need, at most the row: then they go on in a further line.
                            readonly property real natural: {
                                let sum = 0
                                for (const name of choices)
                                    sum += widthOf(name) + spacing
                                return sum - spacing
                            }
                            width: Math.min(whoRow.room, natural)
                            spacing: 6
                            FontMetrics { id: whoMetrics; font.family: "Adwaita Sans"; font.pixelSize: 15; font.weight: Font.DemiBold }
                            Repeater {
                                model: whoFlow.choices
                                Chip {
                                    required property string modelData
                                    width: whoFlow.widthOf(modelData); height: 38
                                    label: whoFlow.labelOf(modelData)
                                    selected: win.who === modelData
                                    onTapped: win.setWho(modelData)
                                }
                            }
                        }
                    }
                }
                Text {
                    leftPadding: 8
                    width: parent.width
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: win.choiceNote
                    color: Qt.rgba(1, 1, 1, win.choiceEmpty ? 0.86 : 0.6); font.family: "Adwaita Sans"; font.pixelSize: 14
                }
                SettingsGroup {
                    width: parent.width
                    SettingRow {
                        first: true
                        icon: "eye-off"; label: "Ausgeblendet"
                        note: win.hiddenList.length === 0 ? "Keine · das Auge in der Leiste blendet ein Foto aus"
                            : win.hiddenList.length === 1 ? "1 Foto" : win.hiddenList.length + " Fotos"
                        Chip {
                            visible: win.hiddenList.length > 0
                            width: visible ? implicitWidth : 0
                            height: 38
                            label: "Ansehen"
                            onTapped: win.open("hidden")
                        }
                    }
                }
            }
        }

        // ---- the slow zoom in detail ----
        Rectangle {
            id: motionSheet
            anchors.centerIn: parent
            width: Math.min(stage.width - 48, 704)
            height: motionBody.height + 44
            scale: Math.min(1, (stage.height - 32) / height)
            radius: 30
            color: Qt.rgba(0.07, 0.07, 0.08, 0.94)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.1) }
            opacity: win.osd === "motion" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            Column {
                id: motionBody
                x: 24; y: 20
                width: parent.width - 48
                spacing: 14

                Item {
                    width: parent.width; height: 44
                    Text {
                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Ken Burns"
                        color: "#FFFFFF"
                        font.family: serif.name; font.pixelSize: 30; font.italic: true; font.weight: Font.Medium
                    }
                    Row {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        spacing: 8
                        Chip { label: "Einstellungen"; onTapped: win.open("settings") }
                        Chip { label: "Fertig"; primary: true; onTapped: win.open("") }
                    }
                }

                SettingsGroup {
                    width: parent.width
                    SettingRow {
                        id: strengthRow
                        first: true
                        icon: "zoom-in"; label: "Stärke"
                        Segmented {
                            limit: strengthRow.room
                            options: [["off", "Aus"], ["weak", "Schwach"], ["medium", "Mittel"], ["strong", "Stark"]]
                            value: prefs.motion ? prefs.motionLevel : "off"
                            onPicked: (choice) => { if (choice === "off") win.setMotion(false); else win.setMotionLevel(choice) }
                        }
                    }
                    SettingRow {
                        id: targetRow
                        icon: "crosshair"; label: "Ziel"
                        opacity: prefs.motion ? 1 : 0.4
                        Segmented {
                            enabled: prefs.motion
                            limit: targetRow.room
                            options: [["eyes", "Augen"], ["center", "Bildmitte"], ["random", "Zufall"]]
                            value: prefs.motionTarget
                            onPicked: (choice) => { prefs.motionTarget = choice; win.startDrift() }
                        }
                    }
                    SettingRow {
                        icon: "scan-face"; label: "Gesichter im Bild halten"; note: "Endet, bevor Augen, Nase oder Mund den Rand erreichen"
                        opacity: prefs.motion ? 1 : 0.4
                        Toggle {
                            enabled: prefs.motion
                            on: prefs.motionFaces
                            onFlipped: (on) => { prefs.motionFaces = on; win.startDrift() }
                        }
                    }
                    SettingRow {
                        id: wayRow
                        icon: "expand"; label: "Richtung"
                        opacity: prefs.motion ? 1 : 0.4
                        Segmented {
                            enabled: prefs.motion
                            limit: wayRow.room
                            options: [["in", "Hinein"], ["out", "Heraus"], ["both", "Abwechselnd"]]
                            value: prefs.motionWay
                            onPicked: (choice) => win.setMotionWay(choice)
                        }
                    }
                    SettingRow {
                        id: timeRow
                        icon: "hourglass"; label: "Dauer"; note: "Halb, Ganz: Anteil der Anzeigedauer"
                        opacity: prefs.motion ? 1 : 0.4
                        // "Eigene": any number of seconds, from what a ride lasts now.
                        DotLine {
                            objectName: "rideLine"
                            enabled: prefs.motion
                            limit: timeRow.clearRoom; room: timeRow.room
                            options: [["3", "3 s"], ["5", "5 s"], ["10", "10 s"], ["half", "Halb"], ["full", "Ganz"]]
                            value: prefs.motionTime
                            number: Math.min(win.remoteChoices.motion_time.max, win.rideSeconds)
                            least: win.remoteChoices.motion_time.min; most: win.remoteChoices.motion_time.max
                            format: (n) => n + " s"
                            ladder: [1, 5]
                            onPicked: (choice) => { prefs.motionTime = choice; win.startDrift() }
                            onEntered: (n) => { prefs.motionTime = String(n); win.startDrift() }
                        }
                    }
                    SettingRow {
                        icon: "spline"; label: "Sanft anfahren"; note: "Langsam los, langsam aus"
                        opacity: prefs.motion ? 1 : 0.4
                        Toggle {
                            enabled: prefs.motion
                            on: prefs.motionEase
                            onFlipped: (on) => { prefs.motionEase = on; win.startDrift() }
                        }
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
            thumbsDir: win.thumbsUrl
            thumbs: win.thumbs
            onViewPicked: (name) => prefs.albumView = name
            onZoomPicked: (name) => prefs.albumZoom = name
            onPicked: (url) => win.jumpTo(url)
            onClosed: win.open("")
        }

        // ---- photos left out: hold one to show it again ----
        Rectangle {
            id: leftOut
            anchors.centerIn: parent
            width: Math.min(stage.width - 48, 704)
            height: leftOutColumn.height + 44
            radius: 30
            color: Qt.rgba(0.07, 0.07, 0.08, 0.94)
            border { width: 1; color: Qt.rgba(1, 1, 1, 0.1) }
            opacity: win.osd === "hidden" ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            MouseArea { anchors.fill: parent }

            readonly property int pages: Math.max(1, Math.ceil(win.hiddenList.length / 12))

            Column {
                id: leftOutColumn
                x: 24; y: 20
                width: parent.width - 48
                spacing: 14

                Item {
                    width: parent.width; height: 44
                    Text {
                        x: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Ausgeblendet"
                        color: "#FFFFFF"
                        font.family: serif.name; font.pixelSize: 30; font.italic: true; font.weight: Font.Medium
                    }
                    Chip {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        label: "Fertig"; primary: true
                        onTapped: win.open("")
                    }
                }
                Text {
                    leftPadding: 6
                    text: win.hiddenList.length ? "Halten zeigt ein Foto wieder an." : "Keine ausgeblendeten Fotos."
                    color: Qt.rgba(1, 1, 1, 0.6); font.family: "Adwaita Sans"; font.pixelSize: 14
                }
                Flow {
                    width: parent.width
                    spacing: 10
                    Repeater {
                        model: win.osd === "hidden" ? win.hiddenList.slice(win.hiddenPage * 12, win.hiddenPage * 12 + 12) : []
                        Rectangle {
                            id: tile
                            required property string modelData
                            required property int index
                            objectName: "leftOut" + index
                            // What the tile shows, for the tests (harness look:).
                            // ringOff: the ring's middle less the tile's, in px.
                            readonly property var look: ({ holding: tileHold.holding, hinting: tileHold.hinting, ring: tileRing.visible,
                                ringOff: [tileRing.x + tileRingLine.x + tileRingLine.width / 2 - width / 2, tileRing.y + tileRingLine.y + tileRingLine.height / 2 - height / 2] })
                            width: 156; height: 117; radius: 12
                            color: Qt.rgba(1, 1, 1, tileHold.pressed ? 0.2 : 0.06)
                            Image {
                                anchors { fill: parent; margins: 6 }
                                source: tile.modelData
                                sourceSize: Qt.size(320, 320)
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true; cache: false; autoTransform: true
                            }
                            // The ring, on a dark disc so that it shows on any photo.
                            Rectangle {
                                id: tileRing
                                visible: tileHold.holding
                                anchors.centerIn: parent
                                width: 64; height: 64; radius: 32
                                color: Qt.rgba(0.07, 0.07, 0.08, 0.72)
                                HoldRing { id: tileRingLine; anchors.centerIn: parent; width: 52; progress: tileHold.progress }
                            }
                            // After a short press: how it goes.
                            Rectangle {
                                visible: tileHold.hinting
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 6 }
                                height: 26; radius: 7
                                color: Qt.rgba(0.07, 0.07, 0.08, 0.86)
                                Text {
                                    anchors.centerIn: parent
                                    text: "Zum Zeigen halten"
                                    color: Qt.rgba(1, 1, 1, 0.9); font.family: "Adwaita Sans"; font.pixelSize: 13
                                }
                            }
                            HoldArea { id: tileHold; anchors.fill: parent; onHeld: win.unhide(tile.modelData) }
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
                    Chip {
                        anchors.right: parent.right
                        label: "Auswahl"
                        onTapped: win.open("choice")
                    }
                }
            }
        }
    }
}
