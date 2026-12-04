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
    // From the newest face finder, ten more: the same for the surest face
    // alone. Where the box around all faces does not fit on the stage (a tall
    // photo filling a wide stage, faces far apart, or a pattern taken for a
    // face far from the real one), the surest face is what stays in view.
    readonly property bool allFit: face.length < 20
        || ((face[4] - face[2]) * photo.width <= width + 0.5 && (face[5] - face[3]) * photo.height <= height + 0.5)
    readonly property int faceAt: allFit ? 0 : 10
    readonly property alias picture: photo     // where the photo lies (for the tests)
    // What a transition moves:
    property real shift: 0          // sideways, in pixels
    property real zoom: 1
    property real angle: 0          // around the vertical axis

    // ---- the slow zoom while the photo is up (Ken Burns) ----
    // The pose just now: how far the photo is enlarged, and where its top
    // left corner then stands, as shares of the stage (0 or less). The
    // slideshow moves these three; nothing here changes them by itself, so a
    // change of what is asked for never makes the photo jump.
    property real drift: 1
    property real slideX: 0
    property real slideY: 0
    // What the slideshow asks for:
    property real reach: 1.12        // how far the photo may be enlarged at most
    property string target: "eyes"   // what it goes to: "eyes", "center" or "random"
    property bool keepFaces: true    // stop before an eye, a nose or a mouth reaches the edge
    property real anchorX: 0.5       // the point picked at random for this photo
    property real anchorY: 0.5
    // The ride that follows from it: how far it goes, and the point the photo
    // grows about. Something moves towards the middle of the stage while the
    // photo grows: the eyes (to a little above the middle), the random point,
    // or nothing, where the target is the middle itself. The point it grows
    // about lies beyond that something, seen from where it is to go, and on
    // the stage, so no edge of the photo comes into view.
    readonly property var ride: {
        if (width <= 0 || height <= 0)
            return { zoom: 1, x: 0.5, y: 0.5 }
        const within = (value) => Math.max(0, Math.min(1, value))
        const across = (share) => within((photo.x + share * photo.width) / width)
        const down = (share) => within((photo.y + share * photo.height) / height)
        let far = Math.max(1, reach)
        let fromX = 0.5, fromY = 0.5, toY = 0.5
        if (target === "eyes" && hasFace) {
            fromX = across(face[faceAt]); fromY = down(face[faceAt + 1]); toY = 0.44
        } else if (target !== "center") {
            fromX = within(anchorX); fromY = within(anchorY)
            // Asked for the eyes where none are known: a random point, and half as far.
            if (target === "eyes")
                far = 1 + (far - 1) / 2
        }
        const about = (zoom, from, to) => zoom <= 1.001 ? from : within(from + (from - to) / (zoom - 1))
        let zoom = far
        if (keepFaces && hasFace) {
            const core = face.length >= 10 ? faceAt + 6 : 2
            const left = across(face[core]), top = down(face[core + 1])
            const right = across(face[core + 2]), bottom = down(face[core + 3])
            const fits = (zoom) => {
                const x = about(zoom, fromX, 0.5), y = about(zoom, fromY, toY)
                return x + zoom * (left - x) >= 0 && x + zoom * (right - x) <= 1
                    && y + zoom * (top - y) >= 0 && y + zoom * (bottom - y) <= 1
            }
            if (!fits(far)) {
                let low = 1, high = far
                for (let i = 0; i < 14; i++) {
                    const middle = (low + high) / 2
                    if (fits(middle)) low = middle; else high = middle
                }
                zoom = low
            }
        }
        return { zoom: zoom, x: about(zoom, fromX, 0.5), y: about(zoom, fromY, toY) }
    }
    // How far this photo's ride goes.
    readonly property real zoomRoom: ride.zoom
    // Puts the photo on the way of its ride, enlarged by `enlarged`.
    function place(enlarged) {
        drift = enlarged
        slideX = (1 - enlarged) * ride.x
        slideY = (1 - enlarged) * ride.y
    }
    // The photo lies differently on the stage (fit or fill, the stage turned,
    // faces newly known): a ride under way has to be set anew.
    readonly property string lay: fill + " " + width + " " + height + " " + photo.x + " " + photo.y
        + " " + photo.width + " " + photo.height + " " + JSON.stringify(face)
    signal reshaped()
    onLayChanged: reshaped()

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
        Scale { xScale: cell.drift; yScale: cell.drift },
        Translate { x: cell.slideX * cell.width; y: cell.slideY * cell.height },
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
        // is the one around the faces (around the surest face, where not all
        // of them fit, see allFit); where none are known, a photo that is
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
        x: placed(cell.width, width, cell.hasFace ? (cell.face[cell.faceAt + 2] + cell.face[cell.faceAt + 4]) / 2 : 0.5, 0.5)
        y: placed(cell.height, height, cell.hasFace ? (cell.face[cell.faceAt + 3] + cell.face[cell.faceAt + 5]) / 2 : 0.5, 0.3)
        source: cell.source
        sourceSize: Qt.size(cell.bound, cell.bound)
        fillMode: Image.Stretch
        asynchronous: true; cache: false; autoTransform: true; smooth: true
    }
}
