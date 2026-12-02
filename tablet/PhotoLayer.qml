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
    // bottom], the middle of the eyes and the box around all faces; [] if
    // none are known.
    property var face: []
    readonly property bool hasFace: face.length === 6
    // What a transition moves:
    property real shift: 0          // sideways, in pixels
    property real zoom: 1
    property real angle: 0          // around the vertical axis
    // The slow zoom while the photo is up (Ken Burns). It turns about the
    // eyes where faces are known, else about a point the slideshow picks.
    property real drift: 1
    property real anchorX: 0.5
    property real anchorY: 0.4
    readonly property real originX: hasFace && width > 0
        ? Math.max(0.05, Math.min(0.95, (photo.x + face[0] * photo.width) / width)) : anchorX
    readonly property real originY: hasFace && height > 0
        ? Math.max(0.05, Math.min(0.95, (photo.y + face[1] * photo.height) / height)) : anchorY
    // How far the photo may be enlarged about that point before a face
    // leaves the stage; 2 where no faces are known.
    readonly property real zoomRoom: {
        if (!hasFace || width <= 0 || height <= 0)
            return 2
        const left = (photo.x + face[2] * photo.width) / width, right = (photo.x + face[4] * photo.width) / width
        const top = (photo.y + face[3] * photo.height) / height, bottom = (photo.y + face[5] * photo.height) / height
        let most = 2
        if (right > originX) most = Math.min(most, (1 - originX) / (right - originX))
        if (left < originX) most = Math.min(most, originX / (originX - left))
        if (bottom > originY) most = Math.min(most, (1 - originY) / (bottom - originY))
        if (top < originY) most = Math.min(most, originY / (originY - top))
        return Math.max(1, most)
    }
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
