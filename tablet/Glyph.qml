pragma ComponentBehavior: Bound
// SPDX-License-Identifier: AGPL-3.0-only
// The frame's icons, drawn as lines in a 28 x 28 box.
import QtQuick
import QtQuick.Shapes

Item {
    id: glyph

    property string kind
    property color ink: "#F4F4F4"

    width: 28; height: 28

    component Line: ShapePath {
        strokeColor: glyph.ink; strokeWidth: 2.2; fillColor: "transparent"
        capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
    }

    Shape {
        visible: glyph.kind === "previous"; anchors.fill: parent
        Line { startX: 17; startY: 6; PathLine { x: 10; y: 14 } PathLine { x: 17; y: 22 } }
    }
    Shape {
        visible: glyph.kind === "next"; anchors.fill: parent
        Line { startX: 11; startY: 6; PathLine { x: 18; y: 14 } PathLine { x: 11; y: 22 } }
    }
    Shape {
        visible: glyph.kind === "pause"; anchors.fill: parent
        Line { strokeWidth: 3; startX: 10; startY: 7; PathLine { x: 10; y: 21 } }
        Line { strokeWidth: 3; startX: 18; startY: 7; PathLine { x: 18; y: 21 } }
    }
    Shape {
        visible: glyph.kind === "play"; anchors.fill: parent
        Line { fillColor: glyph.ink; startX: 10; startY: 6.5; PathLine { x: 21.5; y: 14 } PathLine { x: 10; y: 21.5 } PathLine { x: 10; y: 6.5 } }
    }
    Shape {
        visible: glyph.kind === "turn"; anchors.fill: parent
        Line { PathAngleArc { centerX: 14; centerY: 14; radiusX: 8; radiusY: 8; startAngle: -60; sweepAngle: 300 } }
        Line { startX: 5.1; startY: 6.2; PathLine { x: 10; y: 7.1 } PathLine { x: 8.3; y: 11.8 } }
    }
    Shape {
        visible: glyph.kind === "close"; anchors.fill: parent
        Line { startX: 8; startY: 8; PathLine { x: 20; y: 20 } }
        Line { startX: 20; startY: 8; PathLine { x: 8; y: 20 } }
    }
    // An eye with a stroke through it: leave this photo out.
    Shape {
        visible: glyph.kind === "hide"; anchors.fill: parent
        Line { startX: 3.5; startY: 14; PathQuad { x: 24.5; y: 14; controlX: 14; controlY: 3.5 } PathQuad { x: 3.5; y: 14; controlX: 14; controlY: 24.5 } }
        Line { PathAngleArc { centerX: 14; centerY: 14; radiusX: 3; radiusY: 3; startAngle: 0; sweepAngle: 360 } }
        Line { startX: 6; startY: 5; PathLine { x: 22; y: 23 } }
    }
    // Three sliders: the settings.
    Shape {
        visible: glyph.kind === "settings"; anchors.fill: parent
        Line { startX: 5; startY: 8; PathLine { x: 23; y: 8 } }
        Line { startX: 5; startY: 14; PathLine { x: 23; y: 14 } }
        Line { startX: 5; startY: 20; PathLine { x: 23; y: 20 } }
        Line { fillColor: glyph.ink; PathAngleArc { centerX: 17.5; centerY: 8; radiusX: 2.4; radiusY: 2.4; startAngle: 0; sweepAngle: 360 } }
        Line { fillColor: glyph.ink; PathAngleArc { centerX: 10; centerY: 14; radiusX: 2.4; radiusY: 2.4; startAngle: 0; sweepAngle: 360 } }
        Line { fillColor: glyph.ink; PathAngleArc { centerX: 19; centerY: 20; radiusX: 2.4; radiusY: 2.4; startAngle: 0; sweepAngle: 360 } }
    }
}
