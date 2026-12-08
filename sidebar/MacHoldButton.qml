pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.Ui.Singletons

// macOS hold-to-confirm session button (prevents accidental reboot/poweroff taps)
Item {
    id: root

    required property real s
    required property var pal
    required property string glyph
    required property string label
    required property string tip
    property bool destructive: false
    property int holdMs: 650
    property real progress: 0

    signal held()

    implicitWidth: Math.round(34 * s)
    implicitHeight: Math.round(32 * s)

    NumberAnimation {
        id: holdAnim
        target: root
        property: "progress"
        from: 0
        to: 1
        duration: root.holdMs
        easing.type: Easing.Linear
        onFinished: {
            if (area.pressed) {
                root.progress = 0;
                root.held();
            }
        }
    }

    NumberAnimation {
        id: releaseAnim
        target: root
        property: "progress"
        to: 0
        duration: 140
        easing.type: Easing.OutCubic
    }

    Rectangle {
        id: btn
        anchors.fill: parent
        radius: Math.round(10 * root.s)
        color: area.pressed
            ? (root.destructive ? Qt.rgba(215 / 255, 0, 21 / 255, 0.28) : Qt.rgba(1, 1, 1, 0.18))
            : area.containsMouse
                ? (root.destructive ? Qt.rgba(215 / 255, 0, 21 / 255, 0.16) : root.pal.circleIdleHover)
                : root.pal.circleIdleBg
        border.width: 1
        border.color: area.containsMouse
            ? (root.destructive ? Qt.rgba(1, 105 / 255, 97 / 255, 0.45) : root.pal.tileBorderHover)
            : Qt.rgba(1, 1, 1, 0.08)
        clip: true

        Behavior on color { ColorAnimation { duration: 110; easing.type: Easing.OutCubic } }

        // Smooth horizontal hold fill
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * root.progress
            radius: parent.radius
            color: root.destructive ? root.pal.accentRed : root.pal.accentBlue
            visible: root.progress > 0.005
        }

        Text {
            anchors.centerIn: parent
            text: root.glyph
            color: root.progress > 0.45
                ? "#ffffff"
                : (root.destructive && area.containsMouse ? root.pal.accentRedText : root.pal.inkPrimary)
            font.family: root.pal.iconFont
            font.pixelSize: Math.round(16 * root.s)
        }
    }

    // Crisp floating tooltip above button
    Rectangle {
        id: tooltip
        visible: area.containsMouse || area.pressed
        anchors.bottom: parent.top
        anchors.bottomMargin: Math.round(7 * root.s)
        anchors.horizontalCenter: parent.horizontalCenter
        width: tipText.implicitWidth + Math.round(14 * root.s)
        height: Math.round(24 * root.s)
        radius: Math.round(7 * root.s)
        color: Qt.rgba(28 / 255, 28 / 255, 32 / 255, 0.96)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.16)
        z: 30

        Text {
            id: tipText
            anchors.centerIn: parent
            text: area.pressed ? root.label : root.tip
            color: root.pal.inkPrimary
            font.family: root.pal.uiFont
            font.pixelSize: Math.round(11 * root.s)
            font.weight: Font.Medium
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPressed: {
            releaseAnim.stop();
            root.progress = 0;
            holdAnim.restart();
        }
        onReleased: {
            holdAnim.stop();
            releaseAnim.restart();
        }
        onCanceled: {
            holdAnim.stop();
            releaseAnim.restart();
        }
    }
}
