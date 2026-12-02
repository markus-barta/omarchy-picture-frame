// SPDX-License-Identifier: AGPL-3.0-only
// One photo. When it is fitted into the stage, a soft, dimmed enlargement of
// itself lies behind it, so photos of another shape don't sit on black bars.
import QtQuick
import QtQuick.Window

Item {
    id: cell

    property url source
    property int bound: 2048        // longest side the photo is decoded to, in real pixels
    property bool fill: false       // cover the stage (cropping) instead of fitting into it
    // Where the faces are, as fractions of the photo: [x, y, left, top, right,
    // bottom], the middle of the eyes and the box around all faces, and, from
    // a newer face finder, four more: the box around eyes, noses and mouths.
    // [] if none are known.
    property var face: []
    readonly property bool hasFace: face.length >= 6
    // What a transition moves:
    property real shift: 0          // sideways, in pixels
    property real zoom: 1
    property real angle: 0          // around the vertical axis

    // The slow zoom while the photo is up (Ken Burns): "drift" is how far the
    // photo is enlarged just now, "reach" how far it may go at most.
    property real drift: 1
    property real reach: 1.12
    property real anchorX: 0.5      // without faces: the point the slideshow picked
    property real anchorY: 0.4
    // Where faces are known it is a ride towards the eyes: they move to a
    // point a little above the middle while the photo grows, and it stops
    // where an eye, a nose or a mouth would reach the edge. Without faces the
    // photo grows about the picked point, and only half as far: there is
    // nothing known to ride to.
    readonly property var ride: {
        if (!hasFace || width <= 0 || height <= 0)
            return { zoom: 1 + (Math.max(1, reach) - 1) / 2, x: anchorX, y: anchorY }
        const within = (value) => Math.max(0, Math.min(1, value))
        const across = (share) => within((photo.x + share * photo.width) / width)
        const down = (share) => within((photo.y + share * photo.height) / height)
        const eyeX = across(face[0]), eyeY = down(face[1])
        const core = face.length >= 10 ? 6 : 2
        const left = across(face[core]), top = down(face[core + 1])
        const right = across(face[core + 2]), bottom = down(face[core + 3])
        // The point the photo grows about lies beyond the eyes, seen from
        // where they are to go, and on the stage, so no edge of the photo
        // comes into view.
        const about = (zoom, eye, aim) => zoom <= 1.001 ? eye : within(eye + (eye - aim) / (zoom - 1))
        const fits = (zoom) => {
            const x = about(zoom, eyeX, 0.5), y = about(zoom, eyeY, 0.44)
            return x + zoom * (left - x) >= 0 && x + zoom * (right - x) <= 1
                && y + zoom * (top - y) >= 0 && y + zoom * (bottom - y) <= 1
        }
        let low = 1, high = Math.max(1, reach)
        if (fits(high)) {
            low = high
        } else {
            for (let i = 0; i < 14; i++) {
                const middle = (low + high) / 2
                if (fits(middle)) low = middle; else high = middle
            }
        }
        return { zoom: low, x: about(low, eyeX, 0.5), y: about(low, eyeY, 0.44) }
    }
    readonly property real originX: ride.x
    readonly property real originY: ride.y
    // How far this photo can be enlarged.
    readonly property real zoomRoom: ride.zoom
    // The slow zoom as it is drawn: held inside that room at any moment, also
    // when the room changes while the zoom runs (fit or fill, the stage turned).
    readonly property real driftShown: Math.max(1, Math.min(drift, zoomRoom))
    readonly property bool ready: photo.status === Image.Ready
    readonly property bool failed: photo.status === Image.Error

    anchors.fill: parent
    opacity: 0
    // Drawn once into a texture of its own: cut at its edges (a cropped photo
    // is larger than the stage) and cheap to move.
    layer.enabled: true
    layer.smooth: true
    layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
    transform: [
        Scale { origin.x: cell.width * cell.originX; origin.y: cell.height * cell.originY; xScale: cell.driftShown; yScale: cell.driftShown },
        Scale { origin.x: cell.width / 2; origin.y: cell.height / 2; xScale: cell.zoom; yScale: cell.zoom },
        Rotation { origin.x: cell.width / 2; origin.y: cell.height / 2; axis { x: 0; y: 1; z: 0 } angle: cell.angle },
        Translate { x: cell.shift }
    ]

    Rectangle { anchors.fill: parent; color: "black" }
    Image {
        anchors.fill: parent
        visible: !cell.fill
        source: cell.source
        sourceSize: Qt.size(40, 40)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true; cache: false; autoTransform: true; smooth: true
        opacity: status === Image.Ready ? 0.5 : 0
    }
    Image {
        id: photo
        // Placed by hand. Fitted, it is centred. Filling, the part that shows
        // is the one around the faces; where none are known, a photo that is
        // too tall loses more at the bottom than at the top, where heads
        // usually are.
        readonly property real shape: implicitHeight > 0 ? implicitWidth / implicitHeight : 1
        readonly property bool wider: shape > cell.width / Math.max(1, cell.height)
        readonly property bool byWidth: cell.fill ? !wider : wider
        function placed(room, size, middle, otherwise) {
            if (size <= room)
                return (room - size) / 2
            if (!cell.hasFace)
                return (room - size) * otherwise
            return Math.max(room - size, Math.min(0, room / 2 - middle * size))
        }
        width: byWidth ? cell.width : cell.height * shape
        height: byWidth ? cell.width / shape : cell.height
        x: placed(cell.width, width, cell.hasFace ? (cell.face[2] + cell.face[4]) / 2 : 0.5, 0.5)
        y: placed(cell.height, height, cell.hasFace ? (cell.face[3] + cell.face[5]) / 2 : 0.5, 0.3)
        source: cell.source
        sourceSize: Qt.size(cell.bound, cell.bound)
        fillMode: Image.Stretch
        asynchronous: true; cache: false; autoTransform: true; smooth: true
    }
}
