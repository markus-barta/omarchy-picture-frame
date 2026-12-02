pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// The whole album as small pictures, oldest first, in one list to scroll: tap
// a picture to go there. The photo on screen is framed, and the list opens
// where it is.
//
// Three ways to show where a month and a year begin:
//   "months"  a line of its own with the name, the year above it where it starts
//   "tiles"   a box of the size of a picture, in the run of the pictures
//   "plain"   pictures only; a new year starts a row and is written beside it
// and three sizes of the pictures.
//
// What makes it scroll smoothly on a small tablet: every picture is a small
// square copy made beforehand (see frame-sync.py), so nothing large is read
// while the list moves and nothing has to be cut to shape; and a row is one
// item with a fixed number of places that is handed on as the list moves,
// not built anew. A photo that has no small copy yet is shown from the photo
// itself, cut square; only then the list is drawn into a texture of its own,
// because cutting needs that on a turned stage.
import QtQuick
import QtQuick.Window

Item {
    id: album

    property var urls: []            // the photos shown, oldest first
    property var dates: ({})         // URL -> when the photo was taken
    property string current: ""      // the photo on screen
    property string serif: ""        // font family for the years and the title
    property string view: "months"   // "months", "tiles" or "plain"
    property string zoom: "medium"   // "small", "medium" or "large"
    property string thumbsDir: ""    // folder (as a URL) with a small square copy "<name without ending>.jpg" per photo
    property var thumbs: ({})        // the names without ending that have one
    signal picked(string url)
    signal closed()
    signal viewPicked(string name)
    signal zoomPicked(string name)

    readonly property real edge: 18
    readonly property real gap: 3
    readonly property real gutter: view === "plain" ? 32 : 0
    readonly property real aim: zoom === "small" ? 86 : zoom === "large" ? 170 : 118
    readonly property real across: width - 2 * edge - gutter
    readonly property int columns: Math.max(3, Math.floor((across + gap) / (aim + gap)))
    readonly property real tile: Math.max(24, Math.floor((across - (columns - 1) * gap) / columns))
    readonly property int thumb: Math.min(384, Math.ceil(tile * Screen.devicePixelRatio))

    // The rows of the list: { kind: "head", big, small } or { kind: "cells",
    // cells, mark }, each with h, year and the place of its first photo among
    // the photos. A cell is a photo { url, year } or the box of a month
    // { url: "", year, first, short }.
    readonly property var rows: build(urls, dates, view, columns, tile)
    // The first row of every year, for the years at the foot.
    readonly property var years: {
        const list = []
        const seen = {}
        for (let i = 0; i < rows.length; i++) {
            for (const cell of rows[i].cells) {
                if (cell.url !== "" && cell.year > 0 && seen[cell.year] !== true) {
                    seen[cell.year] = true
                    // Where a line with the year or the month stands above, the list goes to that.
                    let from = i
                    while (from > 0 && rows[from - 1].kind === "head" && rows[from - 1].year === cell.year)
                        from -= 1
                    list.push({ year: cell.year, row: from })
                }
            }
        }
        return list
    }
    // What can be seen just now: the rows at the upper and the lower edge.
    readonly property int upperRow: rows.length ? Math.max(0, list.indexAt(edge + gutter + 1, list.contentY + 8)) : -1
    // Below the last row there is none to find: then it is the last one.
    readonly property int lowerRow: {
        if (!rows.length)
            return -1
        const found = list.indexAt(edge + gutter + 1, list.contentY + list.height - 8)
        return found < 0 ? rows.length - 1 : Math.max(upperRow, found)
    }
    readonly property int yearShown: {
        // The list may still count the rows of the layout before.
        // A row of pictures can hold two years: the later one counts.
        for (let i = Math.min(rows.length - 1, lowerRow); i >= 0 && i >= upperRow; i--) {
            let latest = rows[i].year
            for (const cell of rows[i].cells)
                latest = Math.max(latest, cell.year)
            if (latest > 0)
                return latest
        }
        return 0
    }
    // What is in view, as "AUG – OKT 2025".
    readonly property string span: {
        if (upperRow < 0)
            return ""
        let first = null, last = null
        for (let i = upperRow; i <= lowerRow && i < rows.length; i++) {
            for (const cell of rows[i].cells) {
                const when = cell.url === "" ? undefined : dates[cell.url]
                if (!when || isNaN(when.getTime()))
                    continue
                if (!first)
                    first = when
                last = when
            }
        }
        if (!first)
            return ""
        const place = Qt.locale("de_AT")
        const month = (when) => when.toLocaleDateString(place, "MMMM")
        if (first.getFullYear() !== last.getFullYear())
            return (month(first).substring(0, 3) + " " + first.getFullYear() + " – "
                + month(last).substring(0, 3) + " " + last.getFullYear()).toUpperCase()
        if (first.getMonth() !== last.getMonth())
            return (month(first).substring(0, 3) + " – " + month(last).substring(0, 3) + " " + last.getFullYear()).toUpperCase()
        return (month(first) + " " + first.getFullYear()).toUpperCase()
    }
    // Some photo has no small copy (yet): see the note at the top.
    readonly property bool cutting: {
        for (const url of urls) {
            if (thumbs[stemOf(url)] !== true)
                return true
        }
        return false
    }

    function stemOf(url) {
        const name = url.substring(url.lastIndexOf("/") + 1)
        const dot = name.lastIndexOf(".")
        return dot > 0 ? name.substring(0, dot) : name
    }

    function build(urls, dates, view, columns, tile) {
        const place = Qt.locale("de_AT")
        const months = []
        let last = null
        for (const url of urls) {
            const when = dates[url]
            const known = when !== undefined && when !== null && !isNaN(when.getTime())
            const year = known ? when.getFullYear() : 0
            const month = known ? when.getMonth() : 0
            if (!last || last.year !== year || last.month !== month) {
                const name = known ? when.toLocaleDateString(place, "MMMM") : "Ohne Datum"
                last = {
                    year: year,
                    month: month,
                    first: !last || last.year !== year,
                    name: name,
                    short: known ? name.substring(0, 3) : "",
                    urls: []
                }
                months.push(last)
            }
            last.urls.push(url)
        }

        const rows = []
        const step = tile + gap
        if (view === "months") {
            for (const month of months) {
                const big = month.first && month.year > 0 ? String(month.year) : ""
                rows.push({ kind: "head", big: big, small: month.name.toUpperCase(), cells: [], mark: "",
                            h: big !== "" ? 84 : 44, year: month.year })
                const left = month.urls.map((url) => ({ url: url, year: month.year }))
                while (left.length)
                    rows.push({ kind: "cells", big: "", small: "", cells: left.splice(0, columns), mark: "", h: step, year: month.year })
            }
            return rows
        }
        // One run of cells, cut into rows.
        let line = null
        const flush = () => {
            if (line)
                rows.push(line)
            line = null
        }
        const put = (cell, mark) => {
            if (!line)
                line = { kind: "cells", big: "", small: "", cells: [], mark: mark, h: step, year: cell.year }
            line.cells.push(cell)
            if (line.cells.length >= columns)
                flush()
        }
        for (const month of months) {
            let mark = ""
            if (view === "tiles") {
                put({ url: "", year: month.year, first: month.first, short: month.short }, "")
            } else if (month.first) {
                flush()   // a year starts a row of its own
                mark = month.year > 0 ? String(month.year) : ""
            }
            for (const url of month.urls) {
                put({ url: url, year: month.year }, mark)
                mark = ""
            }
        }
        flush()
        return rows
    }

    function rowOf(url) {
        for (let i = 0; i < rows.length; i++) {
            for (const cell of rows[i].cells) {
                if (cell.url === url)
                    return i
            }
        }
        return -1
    }
    function firstPhoto(row) {
        for (let i = Math.max(0, row); i < rows.length; i++) {
            for (const cell of rows[i].cells) {
                if (cell.url !== "")
                    return cell.url
            }
        }
        return ""
    }
    // The list goes to a row: to the upper edge, or with the row in the middle.
    function show(row, middle) {
        if (row < 0 || row >= rows.length)
            return
        glide.stop()
        list.positionViewAtIndex(row, middle ? ListView.Center : ListView.Beginning)
        // A little air above a row brought to the upper edge, where there is a row above it.
        if (!middle)
            list.contentY = Math.max(list.originY - list.topMargin, list.contentY - list.topMargin)
    }
    // By most of what is in view up (-1) or down (1), for the keys.
    function turn(by) {
        const reach = Math.max(tile, list.height - tile)
        const least = list.originY - list.topMargin
        const most = Math.max(least, list.originY + list.contentHeight - list.height + list.bottomMargin)
        glide.to = Math.max(least, Math.min(most, list.contentY + by * reach))
        glide.restart()
    }

    // The photo the list stays with when it is laid out anew (another view or
    // size): the first one in view; when the album opens, the one on screen.
    property string hold: ""
    property bool settling: false
    onUpperRowChanged: if (!settling && visible) hold = firstPhoto(upperRow)
    onRowsChanged: {
        settling = true
        Qt.callLater(function() {
            album.show(album.rowOf(album.hold !== "" ? album.hold : album.current), album.hold === "")
            album.settling = false
        })
    }
    onVisibleChanged: {
        if (visible) {
            settling = true
            hold = ""
            Qt.callLater(function() {
                album.show(album.rowOf(album.current), true)
                album.settling = false
            })
        }
    }

    layer.enabled: visible && cutting
    layer.smooth: true
    layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))

    Rectangle { anchors.fill: parent; color: "#0C0C0E" }
    MouseArea { anchors.fill: parent }   // nothing reaches the photo underneath

    Text {
        visible: album.visible && album.urls.length === 0
        anchors.centerIn: parent
        text: "Noch keine Fotos"
        color: Qt.rgba(1, 1, 1, 0.56)
        font.family: "Adwaita Sans"; font.pixelSize: 16
    }

    ListView {
        id: list
        // Between the head and the foot. A row that is partly out of it runs
        // under them: they are opaque and lie over the list, so nothing has
        // to be cut.
        anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: foot.top }
        topMargin: 6
        bottomMargin: 6
        model: album.rows
        reuseItems: true
        // Rows are made ready well ahead, so no picture is read as it comes into view.
        cacheBuffer: 2000
        boundsBehavior: Flickable.StopAtBounds
        // A flick stays slow and short: a tablet whose display has no frame
        // sync shows fast movement distorted. The years at the foot are the
        // way to get far.
        flickDeceleration: 4500
        maximumFlickVelocity: 2200
        pixelAligned: true

        NumberAnimation { id: glide; target: list; property: "contentY"; duration: 320; easing.type: Easing.OutCubic }

        delegate: Item {
            id: line
            required property var modelData
            readonly property bool isHead: modelData.kind === "head"
            width: list.width
            height: modelData.h

            // "months": the year where it begins, and the month.
            Text {
                visible: line.isHead && line.modelData.big !== ""
                x: album.edge; y: 6
                text: line.modelData.big
                color: "#FFFFFF"
                font.family: album.serif; font.pixelSize: 42; font.italic: true; font.weight: Font.Medium
            }
            Text {
                visible: line.isHead
                x: album.edge + 2
                anchors { bottom: parent.bottom; bottomMargin: 10 }
                text: line.modelData.small
                color: Qt.rgba(1, 1, 1, 0.6)
                font.family: "Adwaita Sans"; font.pixelSize: 12; font.letterSpacing: 2.6; font.weight: Font.DemiBold
            }
            // "plain": the year, beside the row it begins in.
            Text {
                visible: !line.isHead && line.modelData.mark !== ""
                x: album.edge + (album.gutter - 8 - width) / 2
                y: (album.tile - height) / 2
                rotation: -90
                text: line.modelData.mark
                color: Qt.rgba(1, 1, 1, 0.92)
                font.family: album.serif; font.pixelSize: 22; font.italic: true; font.weight: Font.Medium
            }
            // A fixed number of places; a row hands them what it has.
            Repeater {
                model: album.columns
                Item {
                    id: cell
                    required property int index
                    readonly property var what: !line.isHead && index < line.modelData.cells.length ? line.modelData.cells[index] : null
                    readonly property string url: what ? what.url : ""
                    readonly property bool isMonth: what !== null && url === ""
                    readonly property bool opensYear: isMonth && what.first === true && what.year > 0
                    readonly property bool small: url !== "" && album.thumbs[album.stemOf(url)] === true
                    visible: what !== null
                    x: album.edge + album.gutter + index * (album.tile + album.gap)
                    width: album.tile; height: album.tile
                    clip: url !== "" && !small

                    Rectangle { anchors.fill: parent; color: cell.isMonth ? Qt.rgba(1, 1, 1, 0.07) : "#19191C" }
                    Image {
                        visible: cell.url !== ""
                        anchors.fill: parent
                        source: cell.url === "" ? "" : cell.small ? album.thumbsDir + "/" + album.stemOf(cell.url) + ".jpg" : cell.url
                        sourceSize: Qt.size(album.thumb, album.thumb)
                        fillMode: cell.small ? Image.Stretch : Image.PreserveAspectCrop
                        asynchronous: true; autoTransform: true; smooth: true
                        opacity: status === Image.Ready ? (press.pressed ? 0.6 : 1) : 0
                    }
                    // "tiles": the box of a month; the year stands large where it begins.
                    Column {
                        visible: cell.isMonth
                        anchors.centerIn: parent
                        spacing: Math.round(album.tile * 0.03)
                        Text {
                            visible: cell.opensYear
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: cell.isMonth ? String(cell.what.year) : ""
                            color: "#FFFFFF"
                            font.family: album.serif; font.pixelSize: Math.round(album.tile * 0.32)
                            font.italic: true; font.weight: Font.Medium
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: !cell.isMonth ? "" : cell.what.short !== "" ? cell.what.short.toUpperCase() : "?"
                            color: Qt.rgba(1, 1, 1, cell.opensYear ? 0.6 : 0.82)
                            font.family: "Adwaita Sans"; font.pixelSize: Math.max(11, Math.round(album.tile * 0.125))
                            font.letterSpacing: 2.2; font.weight: Font.DemiBold
                        }
                        Text {
                            visible: cell.isMonth && !cell.opensYear && cell.what.year > 0
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: cell.isMonth ? String(cell.what.year) : ""
                            color: Qt.rgba(1, 1, 1, 0.42)
                            font.family: "Adwaita Sans"; font.pixelSize: Math.max(10, Math.round(album.tile * 0.095))
                            font.letterSpacing: 0.6
                        }
                    }
                    // The photo on screen: a white frame, inside a dark hairline.
                    Rectangle {
                        visible: cell.url !== "" && cell.url === album.current
                        anchors.fill: parent
                        color: "transparent"
                        border { width: 3; color: "#FFFFFF" }
                    }
                    Rectangle {
                        visible: cell.url !== "" && cell.url === album.current
                        anchors { fill: parent; margins: 3 }
                        color: "transparent"
                        border { width: 1; color: Qt.rgba(0, 0, 0, 0.55) }
                    }
                    MouseArea {
                        id: press
                        anchors.fill: parent
                        enabled: cell.url !== ""
                        onClicked: album.picked(cell.url)
                    }
                }
            }
        }
    }
    // Where in the album the list is, while it moves.
    Rectangle {
        visible: list.visibleArea.heightRatio < 1
        x: parent.width - 7
        y: list.y + 6 + list.visibleArea.yPosition * (list.height - 12)
        width: 3; radius: 1.5
        height: Math.max(28, list.visibleArea.heightRatio * (list.height - 12))
        color: Qt.rgba(1, 1, 1, 0.42)
        opacity: list.moving || glide.running ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 300 } }
    }

    // The head: the ways to show the album, and the way out.
    Rectangle {
        id: head
        readonly property bool oneLine: album.width >= choices.width + 2 * 200
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: oneLine ? 66 : 118
        color: "#0C0C0E"
        MouseArea { anchors.fill: parent }
        Text {
            id: title
            x: album.edge; y: (66 - height) / 2
            text: "Album"
            color: "#FFFFFF"
            font.family: album.serif; font.pixelSize: 28; font.italic: true; font.weight: Font.Medium
        }
        Text {
            anchors { left: title.right; leftMargin: 12; baseline: title.baseline }
            text: album.urls.length === 1 ? "1 Foto" : album.urls.length + " Fotos"
            color: Qt.rgba(1, 1, 1, 0.5)
            font.family: "Adwaita Sans"; font.pixelSize: 13; font.letterSpacing: 0.6
        }
        Chip {
            x: parent.width - width - album.edge; y: 12
            label: "Fertig"; primary: true
            onTapped: album.closed()
        }
        Row {
            id: choices
            x: (parent.width - width) / 2
            y: head.oneLine ? 12 : 66
            spacing: 14
            Segmented {
                options: [["months", "Monate"], ["tiles", "Kacheln"], ["plain", "Nur Fotos"]]
                value: album.view
                onPicked: (choice) => album.viewPicked(choice)
            }
            Segmented {
                options: [["small", "Klein"], ["medium", "Mittel"], ["large", "Groß"]]
                value: album.zoom
                onPicked: (choice) => album.zoomPicked(choice)
            }
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 1
            color: Qt.rgba(1, 1, 1, 0.08)
        }
    }

    // The foot: what is in view, and the years to jump to.
    Rectangle {
        id: foot
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 64
        color: "#0C0C0E"
        MouseArea { anchors.fill: parent }

        // The years stand in the middle, so each side takes what the span at
        // the left needs. Where not all years fit beside it, the span gives
        // way; where they still do not fit, the ones around what is in view show.
        readonly property real yearWidth: 68
        readonly property real yearGap: 8
        readonly property real roomPlain: width - 2 * album.edge
        readonly property real roomWithSpan: width - 2 * (album.edge + span.implicitWidth + 16)
        function taken(count) { return count * yearWidth + Math.max(0, count - 1) * yearGap }
        readonly property bool spanFits: taken(album.years.length) <= roomWithSpan
        readonly property int most: Math.max(1, Math.floor(((spanFits ? roomWithSpan : roomPlain) + yearGap) / (yearWidth + yearGap)))
        readonly property var yearsShown: {
            const all = album.years
            if (all.length <= most)
                return all
            let at = 0
            for (let i = 0; i < all.length; i++) {
                if (all[i].year <= album.yearShown)
                    at = i
            }
            const first = Math.max(0, Math.min(all.length - most, at - Math.floor(most / 2)))
            return all.slice(first, first + most)
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: 1
            color: Qt.rgba(1, 1, 1, 0.08)
        }
        Text {
            id: span
            visible: foot.spanFits
            anchors { left: parent.left; leftMargin: album.edge + 2; verticalCenter: parent.verticalCenter }
            text: album.span
            color: Qt.rgba(1, 1, 1, 0.6)
            font.family: "Adwaita Sans"; font.pixelSize: 12; font.letterSpacing: 1.6; font.weight: Font.DemiBold
        }
        Row {
            anchors.centerIn: parent
            spacing: foot.yearGap
            Repeater {
                model: foot.yearsShown
                Chip {
                    required property var modelData
                    width: foot.yearWidth
                    label: String(modelData.year)
                    selected: modelData.year === album.yearShown
                    onTapped: album.show(modelData.row, false)
                }
            }
        }
    }
}
