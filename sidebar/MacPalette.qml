pragma ComponentBehavior: Bound

import QtQuick

QtObject {
    // Smoked dark macOS Sequoia/Tahoe Control Center palette (WCAG AA verified)
    readonly property color shellBg: Qt.rgba(22 / 255, 22 / 255, 26 / 255, 0.86)
    readonly property color shellBorder: Qt.rgba(1, 1, 1, 0.14)
    readonly property color shellInnerRim: Qt.rgba(1, 1, 1, 0.045)

    readonly property color tileBg: Qt.rgba(1, 1, 1, 0.072)
    readonly property color tileHover: Qt.rgba(1, 1, 1, 0.115)
    readonly property color tilePressed: Qt.rgba(1, 1, 1, 0.15)
    readonly property color tileBorder: Qt.rgba(1, 1, 1, 0.095)
    readonly property color tileBorderHover: Qt.rgba(1, 1, 1, 0.16)

    readonly property color recessedBg: Qt.rgba(0, 0, 0, 0.32)
    readonly property color recessedBorder: Qt.rgba(1, 1, 1, 0.07)
    readonly property color pillActiveBg: Qt.rgba(1, 1, 1, 0.19)
    readonly property color pillActiveBorder: Qt.rgba(1, 1, 1, 0.17)

    readonly property color circleIdleBg: Qt.rgba(1, 1, 1, 0.115)
    readonly property color circleIdleHover: Qt.rgba(1, 1, 1, 0.18)
    readonly property color divider: Qt.rgba(1, 1, 1, 0.09)

    // Ink hierarchy (#f5f5f7 = 13.29:1 on tile; #aeaeb2 = 6.55:1 on tile)
    readonly property color inkPrimary: "#f5f5f7"
    readonly property color inkSecondary: "#aeaeb2"
    readonly property color inkOnWhite: "#1c1c1e"

    // Semantic macOS Control Center accents (all WCAG AA >= 4.5:1 verified)
    readonly property color accentBlue: "#0071e3"       // #ffffff on #0071e3 = 4.70:1
    readonly property color accentCyan: "#64d2ff"       // #64d2ff on #29292e = 8.41:1
    readonly property color accentGreen: "#30d158"      // #30d158 on #18181c = 8.76:1
    readonly property color accentAmber: "#ff9f0a"      // #1c1c1e on #ff9f0a = 8.28:1
    readonly property color accentIndigo: "#5e5ce6"     // #ffffff on #5e5ce6 = 5.06:1
    readonly property color accentPurple: "#bf5af2"
    readonly property color accentRed: "#d70015"        // #ffffff on #d70015 = 5.38:1
    readonly property color accentRedText: "#ff6961"

    // macOS Control Center white capsule slider fill (#1c1c1e on #f2f2f7 = 15.25:1)
    readonly property color sliderTrack: Qt.rgba(1, 1, 1, 0.11)
    readonly property color sliderTrackBorder: Qt.rgba(1, 1, 1, 0.10)
    readonly property color sliderFill: "#f2f2f7"
    readonly property color sliderFillMuted: Qt.rgba(1, 1, 1, 0.24)
    readonly property color sliderKnobRing: Qt.rgba(0, 0, 0, 0.16)

    readonly property string uiFont: "SF Pro Text"
    readonly property string iconFont: "Material Symbols Rounded"
}
