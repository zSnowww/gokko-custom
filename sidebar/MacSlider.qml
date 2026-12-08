pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.Ui.Singletons

// Authentic macOS Control Center capsule slider (26px pill track, white fill, embedded glyph)
Rectangle {
    id: root

    required property real s
    required property var pal
    required property string label
    required property string glyph
    required property real value
    property real from: 0
    property real to: 1
    property bool available: true
    property bool muted: false
    property bool muteEnabled: false
    property bool expanded: false
    property bool expandable: true

    signal adjusted(real nextValue)
    signal muteRequested()
    signal expandedRequested(bool open)

    readonly property real clamped: Math.max(0, Math.min(1, to > from ? (value - from) / (to - from) : 0))
    readonly property real displayFraction: muted ? 0 : clamped
    readonly property int pct: Math.round(clamped * 100)
    readonly property bool dragging: trackArea.pressed

    implicitHeight: Math.round(64 * s)
    radius: Math.round(14 * s)
    color: cardHover.hovered ? pal.tileHover : pal.tileBg
    border.width: 1
    border.color: cardHover.hovered ? pal.tileBorderHover : pal.tileBorder

    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

    HoverHandler { id: cardHover }

    function valueForX(px): real {
        const usable = Math.max(1, track.width - track.height);
        const frac = Math.max(0, Math.min(1, (px - track.height / 2) / usable));
        return root.from + frac * (root.to - root.from);
    }

    Column {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Math.round(12 * root.s)
        anchors.rightMargin: Math.round(12 * root.s)
        spacing: Math.round(7 * root.s)

        Item {
            width: parent.width
            height: Math.round(18 * root.s)

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: root.label
                color: root.available ? root.pal.inkPrimary : root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(12 * root.s)
                font.weight: Font.DemiBold
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(6 * root.s)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: !root.available ? "--"
                        : root.muted ? I18n.tr("Muted")
                        : (root.pct + "%")
                    color: root.pal.inkSecondary
                    font.family: root.pal.uiFont
                    font.pixelSize: Math.round(11 * root.s)
                    font.weight: Font.Medium
                }

                Rectangle {
                    id: expandBtn
                    visible: root.expandable && root.available
                    width: Math.round(20 * root.s)
                    height: width
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: expandArea.containsMouse || root.expanded
                        ? Qt.rgba(1, 1, 1, 0.18)
                        : Qt.rgba(1, 1, 1, 0.08)

                    Behavior on color { ColorAnimation { duration: 110; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: "expand_more"
                        color: root.pal.inkPrimary
                        font.family: root.pal.iconFont
                        font.pixelSize: Math.round(14 * root.s)
                        rotation: root.expanded ? 180 : 0
                        Behavior on rotation { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                    }

                    MouseArea {
                        id: expandArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.expandedRequested(!root.expanded)
                    }
                }
            }
        }

        // macOS Control Center thick capsule track
        Rectangle {
            id: track
            width: parent.width
            height: Math.round(24 * root.s)
            radius: height / 2
            color: root.pal.sliderTrack
            border.width: 1
            border.color: root.pal.sliderTrackBorder
            opacity: root.available ? 1.0 : 0.45
            clip: true

            // Active white fill capsule with integrated circular end
            Rectangle {
                id: fillCapsule
                readonly property real minW: track.height
                readonly property real targetW: root.muted
                    ? minW
                    : minW + (track.width - minW) * root.displayFraction
                width: Math.max(minW, Math.min(track.width, targetW))
                height: track.height
                radius: height / 2
                color: root.muted ? root.pal.sliderFillMuted : root.pal.sliderFill

                Behavior on width {
                    enabled: !root.dragging
                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                }
                Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                // Subtle specular knob rim at right cap of white capsule
                Rectangle {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.rightMargin: 1
                    width: parent.height - 2
                    height: width
                    radius: width / 2
                    color: "transparent"
                    border.width: 1
                    border.color: root.muted ? Qt.rgba(1, 1, 1, 0.14) : root.pal.sliderKnobRing
                }
            }

            // Embedded icon on left side of capsule (acts as mute toggle if enabled)
            Item {
                id: iconHit
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: track.height + Math.round(4 * root.s)
                height: track.height
                z: 2

                Text {
                    anchors.centerIn: parent
                    text: root.glyph
                    color: root.muted ? root.pal.inkPrimary : root.pal.inkOnWhite
                    font.family: root.pal.iconFont
                    font.pixelSize: Math.round(14 * root.s)
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: root.available && root.muteEnabled
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: mouse => {
                        mouse.accepted = true;
                        root.muteRequested();
                    }
                }
            }

            MouseArea {
                id: trackArea
                anchors.fill: parent
                enabled: root.available
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPressed: mouse => {
                    if (root.muteEnabled && mouse.x < track.height) {
                        root.muteRequested();
                        return;
                    }
                    root.adjusted(root.valueForX(mouse.x));
                }
                onPositionChanged: mouse => {
                    if (pressed)
                        root.adjusted(root.valueForX(mouse.x));
                }
                onWheel: wheel => {
                    const step = 0.05;
                    const delta = wheel.angleDelta.y > 0 ? step : -step;
                    const next = Math.max(root.from, Math.min(root.to, root.value + delta));
                    root.adjusted(next);
                }
            }
        }
    }
}
