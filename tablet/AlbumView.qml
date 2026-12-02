pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// The whole album as small pictures, month by month: tap one to go there.
// A year begins with its number, a month with its name; the photo on screen
// is framed, and the view opens where it is.
import QtQuick
import QtQuick.Window

Item {
    id: album

    property var urls: []           // the photos shown, oldest first
    property var dates: ({})        // URL -> when the photo was taken
    property string current: ""     // the photo on screen
    property string serif: ""       // font family for the year and the title
    signal picked(string url)
    signal closed()

    readonly property real edge: 18
    readonly property real gap: 3
    readonly property int columns: Math.max(3, Math.floor((width - 2 * edge + gap) / (118 + gap)))
    readonly property real tile: Math.floor((width - 2 * edge - (columns - 1) * gap) / columns)
    readonly property int thumb: Math.ceil(tile * Screen.devicePixelRatio)

    // The months that have photos, in order: { year, month, first (of its year), urls }.
    readonly property var months: {
        const list = []
        let last = null
        for (const url of urls) {
            const when = dates[url]
            const known = when && !isNaN(when.getTime())
            const year = known ? when.getFullYear() : 0
            const month = known ? when.getMonth() : 0
            if (!last || last.year !== year || last.month !== month) {
                last = {
                    year: year,
                    month: month,
                    first: !last || last.year !== year,
                    name: known ? when.toLocaleDateString(Qt.locale("de_AT"), "MMMM") : "Ohne Datum",
                    urls: []
                }
                list.push(last)
            }
            last.urls.push(url)
        }
        return list
    }

    // Opens at the month of the photo on screen.
    function showCurrent() {
        for (let i = 0; i < months.length; i++) {
            if (months[i].urls.indexOf(current) >= 0) {
                list.positionViewAtIndex(i, ListView.Center)
                return
            }
        }
    }
    onVisibleChanged: if (visible) Qt.callLater(showCurrent)

    // Drawn into a texture of its own while it is up: inside it the small
    // pictures can be cut square whichever way the stage is turned.
    layer.enabled: visible
    layer.smooth: true
    layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))

    Rectangle { anchors.fill: parent; color: "#0C0C0E" }
    MouseArea { anchors.fill: parent }   // nothing reaches the photo underneath

    ListView {
        id: list
        anchors { fill: parent; topMargin: head.height }
        model: album.months
        cacheBuffer: 1600
        boundsBehavior: Flickable.StopAtBounds
        footer: Item { width: 1; height: 28 }

        delegate: Column {
            id: section
            required property var modelData
            required property int index
            width: list.width

            Text {
                visible: section.modelData.first
                leftPadding: album.edge
                topPadding: section.index === 0 ? 14 : 40
                text: section.modelData.year > 0 ? section.modelData.year : ""
                color: "#FFFFFF"
                font.family: album.serif; font.pixelSize: 44; font.italic: true; font.weight: Font.Medium
            }
            Text {
                leftPadding: album.edge + 2
                topPadding: section.modelData.first ? 6 : 26
                bottomPadding: 10
                text: section.modelData.name.toUpperCase()
                color: Qt.rgba(1, 1, 1, 0.58)
                font.family: "Adwaita Sans"; font.pixelSize: 12; font.letterSpacing: 2.6; font.weight: Font.DemiBold
            }
            Flow {
                x: album.edge
                width: list.width - 2 * album.edge
                spacing: album.gap
                Repeater {
                    model: section.modelData.urls
                    Item {
                        id: cell
                        required property string modelData
                        readonly property bool shown: modelData === album.current
                        width: album.tile; height: album.tile
                        clip: true
                        Rectangle { anchors.fill: parent; color: "#19191C" }
                        Image {
                            anchors.fill: parent
                            source: cell.modelData
                            sourceSize: Qt.size(album.thumb, album.thumb)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true; autoTransform: true; smooth: true
                            opacity: status === Image.Ready ? (press.pressed ? 0.7 : 1) : 0
                            Behavior on opacity { NumberAnimation { duration: 180 } }
                        }
                        // The photo on screen: a white frame, inside a dark hairline.
                        Rectangle {
                            visible: cell.shown
                            anchors.fill: parent
                            color: "transparent"
                            border { width: 3; color: "#FFFFFF" }
                        }
                        Rectangle {
                            visible: cell.shown
                            anchors { fill: parent; margins: 3 }
                            color: "transparent"
                            border { width: 1; color: Qt.rgba(0, 0, 0, 0.55) }
                        }
                        MouseArea { id: press; anchors.fill: parent; onClicked: album.picked(cell.modelData) }
                    }
                }
            }
        }
    }

    // The head stays put; the pictures run under it.
    Rectangle {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 66
        color: "#0C0C0E"
        MouseArea { anchors.fill: parent }
        Text {
            anchors { left: parent.left; leftMargin: album.edge; verticalCenter: parent.verticalCenter }
            text: "Album"
            color: "#FFFFFF"
            font.family: album.serif; font.pixelSize: 28; font.italic: true; font.weight: Font.Medium
        }
        Text {
            anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter }
            text: album.urls.length === 1 ? "1 Foto" : album.urls.length + " Fotos"
            color: Qt.rgba(1, 1, 1, 0.56)
            font.family: "Adwaita Sans"; font.pixelSize: 13; font.letterSpacing: 0.6
        }
        Chip {
            anchors { right: parent.right; rightMargin: album.edge; verticalCenter: parent.verticalCenter }
            label: "Fertig"; selected: true
            onTapped: album.closed()
        }
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 1
            color: Qt.rgba(1, 1, 1, 0.08)
        }
    }
}
