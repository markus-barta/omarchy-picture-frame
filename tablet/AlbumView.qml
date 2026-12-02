pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// The whole album as small pictures, oldest first: tap one to go there. The
// photo on screen is framed, and the view opens on its page.
//
// Three ways to show where a month and a year begin:
//   "months"  a line of its own with the name, the year above it where it starts
//   "tiles"   a box of the size of a picture, in the run of the pictures
//   "plain"   pictures only; a new year starts a row and is written beside it
// and three sizes of the pictures.
//
// It is laid out in pages, not as one long list to scroll: a tablet whose
// display has no frame sync tears and stutters while a full screen moves, and
// a page that stands still does neither.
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
    readonly property int thumb: Math.ceil(tile * Screen.devicePixelRatio)
    readonly property real room: Math.max(tile + 90, height - head.height - foot.height - 12)
    readonly property int rowsFit: Math.max(1, Math.floor((room + gap) / (tile + gap)))
    // Where every row is a row of pictures, a full page sits in the middle.
    readonly property real lead: view === "months" ? 0
        : Math.max(0, Math.floor((room - rowsFit * (tile + gap) + gap) / 2))

    property int page: 0
    property string pressedUrl: ""
    // The photo the view stays with when it is laid out anew; "": the one on screen.
    property string keep: ""
    // A page is a list of rows: { kind: "head", big, small } or
    // { kind: "cells", cells, mark }, each with y, h and year. A cell is a
    // photo { url, year } or the box of a month { url: "", year, first, short }.
    readonly property var pages: build(urls, dates, view, columns, tile, room, rowsFit)
    readonly property var shown: pages.length ? pages[Math.min(page, pages.length - 1)] : []
    // The page the first photo of every year is on, for the row of years at
    // the foot. A row of pictures can hold the end of one year and the start
    // of the next.
    readonly property var years: {
        const list = []
        const seen = {}
        for (let i = 0; i < pages.length; i++) {
            for (const row of pages[i]) {
                for (const cell of row.cells) {
                    if (cell.url !== "" && cell.year > 0 && seen[cell.year] !== true) {
                        seen[cell.year] = true
                        list.push({ year: cell.year, page: i })
                    }
                }
            }
        }
        return list
    }
    // The latest year on the page: the one a tap on a year has just gone to.
    readonly property int yearShown: {
        let latest = 0
        for (const row of shown) {
            latest = Math.max(latest, row.year)
            for (const cell of row.cells)
                latest = Math.max(latest, cell.year)
        }
        return latest
    }
    // What the page spans, as "AUG – OKT 2025".
    readonly property string span: {
        let first = null, last = null
        for (const row of shown) {
            for (const cell of row.cells) {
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

    function build(urls, dates, view, columns, tile, room, rowsFit) {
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

        const pages = []
        const step = tile + gap
        let rows = null, used = 0
        const turn = () => { rows = []; used = 0; pages.push(rows) }
        const add = (row) => { row.y = used; rows.push(row); used += row.h }

        if (view === "months") {
            for (const month of months) {
                const left = month.urls.map((url) => ({ url: url, year: month.year }))
                let begun = false
                while (left.length) {
                    const big = !begun && month.first && month.year > 0 ? String(month.year) : ""
                    const height = big !== "" ? 84 : 44
                    if (!rows || (used > 0 && used + height + step > room))
                        turn()
                    // At the top of a page a month says its year too, unless the year stands above it.
                    const withYear = used === 0 && big === "" && month.year > 0
                    add({ kind: "head", big: big, small: (withYear ? month.name + " " + month.year : month.name).toUpperCase(),
                          cells: [], mark: "", h: height, year: month.year })
                    begun = true
                    let placed = 0
                    while (left.length && (placed === 0 || used + step <= room)) {
                        add({ kind: "cells", big: "", small: "", cells: left.splice(0, columns), mark: "", h: step, year: month.year })
                        placed += 1
                    }
                    if (left.length)
                        turn()
                }
            }
            return pages
        }

        // One run of cells, cut into rows and the rows into pages.
        let line = null
        const flush = () => {
            if (line) {
                if (!rows || rows.length >= rowsFit)
                    turn()
                add(line)
            }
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
                // The box of a month does not stand alone at the end of a
                // page: it moves on, to stand with its first photo.
                const rowOnPage = !rows || rows.length >= rowsFit ? 0 : rows.length
                if (line && line.cells.length === columns - 1 && rowOnPage === rowsFit - 1)
                    flush()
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
        return pages
    }

    function holds(rows, url) {
        for (const row of rows) {
            for (const cell of row.cells) {
                if (cell.url === url)
                    return true
            }
        }
        return false
    }
    function pageOf(url) {
        for (let i = 0; i < pages.length; i++) {
            if (holds(pages[i], url))
                return i
        }
        return 0
    }
    function firstPhoto(rows) {
        for (const row of rows) {
            for (const cell of row.cells) {
                if (cell.url !== "")
                    return cell.url
            }
        }
        return ""
    }
    function go(to) {
        if (!pages.length)
            return
        const next = Math.max(0, Math.min(pages.length - 1, to))
        if (next === page)
            return
        page = next
        keep = holds(pages[next], current) ? "" : firstPhoto(pages[next])
    }
    // The photo at a point of the page, or "".
    function at(x, y) {
        const from = x - edge - gutter
        const column = Math.floor(from / (tile + gap))
        if (column < 0 || from - column * (tile + gap) > tile)
            return ""
        for (const row of shown) {
            const top = lead + row.y
            if (row.kind === "cells" && y >= top && y < top + tile)
                return column < row.cells.length ? row.cells[column].url : ""
        }
        return ""
    }

    onPagesChanged: page = pageOf(keep !== "" ? keep : current)
    onVisibleChanged: if (!visible) keep = ""

    // Drawn into a texture of its own while it is up: inside it the small
    // pictures can be cut square whichever way the stage is turned.
    layer.enabled: visible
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

    Item {
        id: sheet
        anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 6 }
        height: album.room

        Repeater {
            model: album.shown
            Item {
                id: line
                required property var modelData
                readonly property bool isHead: modelData.kind === "head"
                y: album.lead + modelData.y
                width: sheet.width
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
                Row {
                    visible: !line.isHead
                    x: album.edge + album.gutter
                    spacing: album.gap
                    Repeater {
                        model: line.modelData.cells
                        Item {
                            id: cell
                            required property var modelData
                            readonly property string url: modelData.url
                            readonly property bool isMonth: url === ""
                            readonly property bool opensYear: isMonth && modelData.first === true && modelData.year > 0
                            width: album.tile; height: album.tile
                            clip: true
                            Rectangle { anchors.fill: parent; color: cell.isMonth ? Qt.rgba(1, 1, 1, 0.07) : "#19191C" }
                            Image {
                                visible: !cell.isMonth
                                anchors.fill: parent
                                source: cell.url
                                sourceSize: Qt.size(album.thumb, album.thumb)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true; autoTransform: true; smooth: true
                                opacity: status === Image.Ready ? (album.pressedUrl === cell.url ? 0.6 : 1) : 0
                                Behavior on opacity { NumberAnimation { duration: 140 } }
                            }
                            // "tiles": the box of a month; the year stands large where it begins.
                            Column {
                                visible: cell.isMonth
                                anchors.centerIn: parent
                                spacing: Math.round(album.tile * 0.03)
                                Text {
                                    visible: cell.opensYear
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: cell.isMonth ? String(cell.modelData.year) : ""
                                    color: "#FFFFFF"
                                    font.family: album.serif; font.pixelSize: Math.round(album.tile * 0.32)
                                    font.italic: true; font.weight: Font.Medium
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: !cell.isMonth ? "" : cell.modelData.short !== "" ? cell.modelData.short.toUpperCase() : "?"
                                    color: Qt.rgba(1, 1, 1, cell.opensYear ? 0.6 : 0.82)
                                    font.family: "Adwaita Sans"; font.pixelSize: Math.max(11, Math.round(album.tile * 0.125))
                                    font.letterSpacing: 2.2; font.weight: Font.DemiBold
                                }
                                Text {
                                    visible: cell.isMonth && !cell.opensYear && cell.modelData.year > 0
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: cell.isMonth ? String(cell.modelData.year) : ""
                                    color: Qt.rgba(1, 1, 1, 0.42)
                                    font.family: "Adwaita Sans"; font.pixelSize: Math.max(10, Math.round(album.tile * 0.095))
                                    font.letterSpacing: 0.6
                                }
                            }
                            // The photo on screen: a white frame, inside a dark hairline.
                            Rectangle {
                                visible: !cell.isMonth && cell.url === album.current
                                anchors.fill: parent
                                color: "transparent"
                                border { width: 3; color: "#FFFFFF" }
                            }
                            Rectangle {
                                visible: !cell.isMonth && cell.url === album.current
                                anchors { fill: parent; margins: 3 }
                                color: "transparent"
                                border { width: 1; color: Qt.rgba(0, 0, 0, 0.55) }
                            }
                        }
                    }
                }
            }
        }

        // One touch area for the page: a swipe turns it, a tap picks a photo.
        MouseArea {
            anchors.fill: parent
            property real startX: 0
            property real startY: 0
            onPressed: (mouse) => { startX = mouse.x; startY = mouse.y; album.pressedUrl = album.at(mouse.x, mouse.y) }
            onPositionChanged: (mouse) => { if (Math.abs(mouse.x - startX) > 14 || Math.abs(mouse.y - startY) > 14) album.pressedUrl = "" }
            onCanceled: album.pressedUrl = ""
            onReleased: (mouse) => {
                const dx = mouse.x - startX, dy = mouse.y - startY
                const far = Math.abs(dx) > Math.abs(dy) ? dx : dy
                const url = album.pressedUrl
                album.pressedUrl = ""
                if (Math.abs(far) > 56)
                    album.go(album.page + (far < 0 ? 1 : -1))   // to the left or upwards: on
                else if (url !== "" && album.at(mouse.x, mouse.y) === url)
                    album.picked(url)
            }
        }
    }

    // The head: the ways to show the album, and the way out.
    Rectangle {
        id: head
        readonly property bool oneLine: album.width >= choices.width + 2 * 200
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: oneLine ? 66 : 118
        color: "#0C0C0E"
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
            label: "Fertig"
            onTapped: album.closed()
        }
        Row {
            id: choices
            x: (parent.width - width) / 2
            y: head.oneLine ? 12 : 66
            spacing: 6
            Chip { label: "Monate"; selected: album.view === "months"; onTapped: album.viewPicked("months") }
            Chip { label: "Kacheln"; selected: album.view === "tiles"; onTapped: album.viewPicked("tiles") }
            Chip { label: "Nur Fotos"; selected: album.view === "plain"; onTapped: album.viewPicked("plain") }
            Item { width: 18; height: 1 }
            Chip { label: "Klein"; selected: album.zoom === "small"; onTapped: album.zoomPicked("small") }
            Chip { label: "Mittel"; selected: album.zoom === "medium"; onTapped: album.zoomPicked("medium") }
            Chip { label: "Groß"; selected: album.zoom === "large"; onTapped: album.zoomPicked("large") }
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 1
            color: Qt.rgba(1, 1, 1, 0.08)
        }
    }

    // The foot: back and on, what the page spans, the years to jump to.
    Item {
        id: foot
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 70

        // The years stand in the middle, so each side takes what the wider
        // one needs. Where not all years fit beside the span, the span gives
        // way; where they still do not fit, the ones around the page show.
        readonly property real yearWidth: 68
        readonly property real yearGap: 8
        readonly property real arrow: backward.width + 22
        readonly property real pageSide: arrow + count.implicitWidth
        readonly property real roomPlain: width - 2 * Math.max(arrow, pageSide)
        readonly property real roomWithSpan: width - 2 * Math.max(arrow + span.implicitWidth, pageSide)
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
        RoundButton {
            id: backward
            anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
            kind: "previous"
            opacity: album.page > 0 ? 1 : 0.25
            onActivated: album.go(album.page - 1)
        }
        Text {
            id: span
            visible: foot.spanFits
            anchors { left: backward.right; leftMargin: 4; verticalCenter: parent.verticalCenter }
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
                    onTapped: album.go(modelData.page)
                }
            }
        }
        Text {
            id: count
            anchors { right: forward.left; rightMargin: 4; verticalCenter: parent.verticalCenter }
            text: album.pages.length ? (album.page + 1) + " / " + album.pages.length : ""
            color: Qt.rgba(1, 1, 1, 0.56)
            font.family: "Adwaita Sans"; font.pixelSize: 13; font.letterSpacing: 0.6
        }
        RoundButton {
            id: forward
            anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
            kind: "next"
            opacity: album.page < album.pages.length - 1 ? 1 : 0.25
            onActivated: album.go(album.page + 1)
        }
    }
}
