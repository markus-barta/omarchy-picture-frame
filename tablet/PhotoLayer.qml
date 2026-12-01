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
    // What a transition moves:
    property real shift: 0          // sideways, in pixels
    property real zoom: 1
    property real angle: 0          // around the vertical axis
    // The slow drift while the photo is up (Ken Burns): a zoom about a point.
    property real drift: 1
    property real driftX: 0.5
    property real driftY: 0.5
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
        Scale { origin.x: cell.width * cell.driftX; origin.y: cell.height * cell.driftY; xScale: cell.drift; yScale: cell.drift },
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
        // Placed by hand. Fitted, it is centred. Filling, a photo that is
        // too tall loses more at the bottom than at the top: heads are
        // usually in the upper part.
        readonly property real shape: implicitHeight > 0 ? implicitWidth / implicitHeight : 1
        readonly property bool wider: shape > cell.width / Math.max(1, cell.height)
        readonly property bool byWidth: cell.fill ? !wider : wider
        width: byWidth ? cell.width : cell.height * shape
        height: byWidth ? cell.width / shape : cell.height
        x: (cell.width - width) / 2
        y: (cell.height - height) * (cell.fill && height > cell.height ? 0.3 : 0.5)
        source: cell.source
        sourceSize: Qt.size(cell.bound, cell.bound)
        fillMode: Image.Stretch
        asynchronous: true; cache: false; autoTransform: true; smooth: true
    }
}
