pragma ComponentBehavior: Bound

import QtQuick
import Ryoku.Blobs
import Ryoku.Ui.Singletons
import shell.services
import shell.modules.sidebar as Kit

// macOS Activity Monitor styled live telemetry glass card
Rectangle {
    id: root

    required property real s
    required property var pal
    required property var monitor
    required property bool active

    readonly property bool showCpu: SidebarState.elementVisible("cpu")
    readonly property bool showTemperature: SidebarState.elementVisible("cpuTemperature")
    readonly property bool showGraph: SidebarState.elementVisible("liveGraph")
    readonly property bool showMemory: SidebarState.elementVisible("memory")
    readonly property bool showGpu: SidebarState.elementVisible("gpu")
    readonly property bool showNetwork: SidebarState.elementVisible("network")
    readonly property bool showDisk: SidebarState.elementVisible("disk")
    readonly property bool showBattery: SidebarState.elementVisible("battery")

    readonly property bool hasLeft: showCpu || showTemperature || showGraph
    readonly property int rightCount:
        (showMemory && monitor.memoryAvailable ? 1 : 0)
        + (showGpu && monitor.gpuAvailable ? 1 : 0)
        + (showNetwork && monitor.networkAvailable ? 1 : 0)
        + (showDisk && monitor.diskAvailable && monitor.storageTotalGiB > 0 ? 1 : 0)
        + (showBattery && monitor.batteryAvailable ? 1 : 0)
    readonly property bool hasReadings: hasLeft || rightCount > 0

    readonly property real cpuPct: monitor.cpuAvailable && isFinite(monitor.cpuPercent) ? monitor.cpuPercent : 0
    readonly property real cpuGhz: isFinite(monitor.cpuFrequencyGhz) ? monitor.cpuFrequencyGhz : 0
    readonly property real cpuTemp: monitor.cpuTempAvailable && isFinite(monitor.cpuTemp) ? monitor.cpuTemp : 0

    function tempPillText(): color {
        if (!isFinite(cpuTemp) || cpuTemp < 65)
            return pal.accentGreen;
        if (cpuTemp < 82)
            return pal.accentAmber;
        return pal.accentRedText;
    }

    function tempPillBg(): color {
        if (!isFinite(cpuTemp) || cpuTemp < 65)
            return Qt.rgba(48 / 255, 209 / 255, 88 / 255, 0.14);
        if (cpuTemp < 82)
            return Qt.rgba(255 / 255, 159 / 255, 10 / 255, 0.16);
        return Qt.rgba(255 / 255, 69 / 255, 58 / 255, 0.18);
    }

    function formatRate(bytes): string {
        const value = Math.max(0, bytes);
        if (value >= 1024 * 1024 * 1024)
            return I18n.tr("%1 GB/s").arg((value / (1024 * 1024 * 1024)).toFixed(1));
        if (value >= 1024 * 1024)
            return I18n.tr("%1 MB/s").arg((value / (1024 * 1024)).toFixed(1));
        return I18n.tr("%1 KB/s").arg((value / 1024).toFixed(1));
    }

    function formatDisk(rBytes, wBytes): string {
        const m = Math.max(0, rBytes, wBytes);
        let div = 1024;
        let unit = "KB/s";
        if (m >= 1024 * 1024 * 1024) { div = 1024 * 1024 * 1024; unit = "GB/s"; }
        else if (m >= 1024 * 1024) { div = 1024 * 1024; unit = "MB/s"; }
        return "R " + (Math.max(0, rBytes) / div).toFixed(1)
            + " · W " + (Math.max(0, wBytes) / div).toFixed(1) + " " + unit;
    }

    visible: hasReadings
    implicitHeight: hasReadings ? Math.max(Math.round(146 * s), rightCol.implicitHeight + Math.round(24 * s)) : 0
    radius: Math.round(14 * s)
    color: pal.tileBg
    border.width: 1
    border.color: pal.tileBorder
    clip: true

    // Left Column: CPU Hero + Live Sparkline
    Item {
        id: leftCol
        visible: root.hasLeft
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.leftMargin: Math.round(14 * root.s)
        anchors.topMargin: Math.round(12 * root.s)
        anchors.bottomMargin: Math.round(12 * root.s)
        width: root.rightCount > 0 ? Math.round((parent.width - 40 * root.s) * 0.43) : parent.width - Math.round(28 * root.s)

        Item {
            id: cpuHead
            width: parent.width
            height: Math.round(20 * root.s)

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("CPU")
                color: root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.DemiBold
                font.letterSpacing: 0.4
            }

            Rectangle {
                visible: root.showTemperature && root.monitor.cpuTempAvailable
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: tempTxt.implicitWidth + Math.round(12 * root.s)
                height: Math.round(18 * root.s)
                radius: height / 2
                color: root.tempPillBg()

                Text {
                    id: tempTxt
                    anchors.centerIn: parent
                    text: Math.round(root.cpuTemp) + " °C"
                    color: root.tempPillText()
                    font.family: root.pal.uiFont
                    font.pixelSize: Math.round(10 * root.s)
                    font.weight: Font.DemiBold
                }
            }
        }

        Item {
            id: cpuNumRow
            visible: root.showCpu
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: cpuHead.bottom
            anchors.topMargin: Math.round(4 * root.s)
            height: cpuValTxt.implicitHeight

            Text {
                id: cpuValTxt
                anchors.left: parent.left
                anchors.top: parent.top
                text: root.monitor.cpuAvailable ? (Math.round(root.cpuPct) + "%") : "--"
                color: root.pal.inkPrimary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(26 * root.s)
                font.weight: Font.DemiBold
            }

            Text {
                id: freqTxt
                anchors.left: cpuValTxt.right
                anchors.leftMargin: Math.round(8 * root.s)
                anchors.baseline: cpuValTxt.baseline
                text: root.cpuGhz > 0 ? (root.cpuGhz.toFixed(2) + " GHz") : ""
                color: root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
        }

        // Live 3-channel Activity Monitor sparkline
        Item {
            id: graphWrap
            visible: root.showGraph
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: cpuNumRow.visible ? cpuNumRow.bottom : cpuHead.bottom
            anchors.bottom: legendRow.top
            anchors.topMargin: Math.round(6 * root.s)
            anchors.bottomMargin: Math.round(5 * root.s)

            Rectangle {
                anchors.fill: parent
                radius: Math.round(8 * root.s)
                color: Qt.rgba(0, 0, 0, 0.22)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.05)
                clip: true

                Kit.VitalSparkline {
                    anchors.fill: parent
                    anchors.margins: Math.round(3 * root.s)
                    monitor: root.monitor
                    active: root.active && root.showGraph
                    s: root.s
                    channels: ["cpu", "memory", "gpu"]
                    colors: [root.pal.accentCyan, root.pal.accentGreen, root.pal.accentPurple]
                    fill: true
                    showGrid: true
                    detailPoints: false
                    lineWidth: Math.max(1, 1.3 * root.s)
                }
            }
        }

        // Compact channel legend
        Row {
            id: legendRow
            visible: root.showGraph
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            spacing: Math.round(10 * root.s)

            Repeater {
                model: [
                    { label: "CPU", dot: root.pal.accentCyan },
                    { label: "MEM", dot: root.pal.accentGreen },
                    { label: "GPU", dot: root.pal.accentPurple }
                ]
                delegate: Row {
                    required property var modelData
                    spacing: Math.round(4 * root.s)
                    Rectangle {
                        width: Math.round(6 * root.s)
                        height: width
                        radius: width / 2
                        color: modelData.dot
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: modelData.label
                        color: root.pal.inkSecondary
                        font.family: root.pal.uiFont
                        font.pixelSize: Math.round(10 * root.s)
                        font.weight: Font.Medium
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }
        }
    }

    // Subtle hairline vertical divider between CPU/Graph and right meters
    Rectangle {
        visible: root.hasLeft && root.rightCount > 0
        anchors.left: leftCol.right
        anchors.leftMargin: Math.round(12 * root.s)
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.topMargin: Math.round(12 * root.s)
        anchors.bottomMargin: Math.round(12 * root.s)
        width: 1
        color: root.pal.divider
    }

    // Right Column: Memory, GPU, Network, Disk, Battery
    Column {
        id: rightCol
        visible: root.rightCount > 0
        anchors.left: root.hasLeft ? leftCol.right : parent.left
        anchors.leftMargin: root.hasLeft ? Math.round(25 * root.s) : Math.round(14 * root.s)
        anchors.right: parent.right
        anchors.rightMargin: Math.round(14 * root.s)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Math.round(8 * root.s)

        // Memory
        Item {
            visible: root.showMemory && root.monitor.memoryAvailable
            width: parent.width
            height: Math.round(22 * root.s)

            Text {
                anchors.left: parent.left
                anchors.top: parent.top
                text: I18n.tr("Memory")
                color: root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Text {
                anchors.right: parent.right
                anchors.top: parent.top
                text: {
                    const base = root.monitor.memoryUsedGiB.toFixed(1) + " / " + root.monitor.memoryTotalGiB.toFixed(1) + " GiB";
                    return root.monitor.swapUsedGiB > 0.1
                        ? base + " · swap " + root.monitor.swapUsedGiB.toFixed(1)
                        : base;
                }
                color: root.pal.inkPrimary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.round(4 * root.s)
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.10)
                Rectangle {
                    height: parent.height
                    radius: parent.radius
                    width: parent.width * Math.max(0, Math.min(1,
                        root.monitor.memoryTotalGiB > 0 ? root.monitor.memoryUsedGiB / root.monitor.memoryTotalGiB : 0))
                    color: root.pal.accentGreen
                    Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                }
            }
        }

        // GPU
        Item {
            visible: root.showGpu && root.monitor.gpuAvailable
            width: parent.width
            height: Math.round(22 * root.s)

            Text {
                anchors.left: parent.left
                anchors.top: parent.top
                text: I18n.tr("GPU")
                color: root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Text {
                anchors.right: parent.right
                anchors.top: parent.top
                text: root.monitor.gpuTempAvailable
                    ? (Math.round(root.monitor.gpuPercent) + "% · " + Math.round(root.monitor.gpuTemp) + " °C")
                    : (Math.round(root.monitor.gpuPercent) + "%")
                color: root.pal.inkPrimary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.round(4 * root.s)
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.10)
                Rectangle {
                    height: parent.height
                    radius: parent.radius
                    width: parent.width * Math.max(0, Math.min(1, root.monitor.gpuPercent / 100))
                    color: root.pal.accentPurple
                    Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                }
            }
        }

        // Network
        Item {
            visible: root.showNetwork && root.monitor.networkAvailable
            width: parent.width
            height: Math.round(18 * root.s)

            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: I18n.tr("Network")
                color: root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: "↓ " + root.formatRate(root.monitor.networkRxBytesPerSec)
                    + "  ↑ " + root.formatRate(root.monitor.networkTxBytesPerSec)
                color: root.pal.inkPrimary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
        }

        // Disk
        Item {
            visible: root.showDisk && root.monitor.diskAvailable && root.monitor.storageTotalGiB > 0
            width: parent.width
            height: Math.round(22 * root.s)

            Text {
                anchors.left: parent.left
                anchors.top: parent.top
                text: I18n.tr("Disk")
                color: root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Text {
                anchors.right: parent.right
                anchors.top: parent.top
                text: root.formatDisk(root.monitor.diskReadBytesPerSec, root.monitor.diskWriteBytesPerSec)
                color: root.pal.inkPrimary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.round(4 * root.s)
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.10)
                Rectangle {
                    height: parent.height
                    radius: parent.radius
                    width: parent.width * Math.max(0, Math.min(1,
                        root.monitor.storageTotalGiB > 0 ? root.monitor.storageUsedGiB / root.monitor.storageTotalGiB : 0))
                    color: root.pal.accentCyan
                    Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                }
            }
        }

        // Battery
        Item {
            visible: root.showBattery && root.monitor.batteryAvailable
            width: parent.width
            height: Math.round(22 * root.s)

            Text {
                anchors.left: parent.left
                anchors.top: parent.top
                text: I18n.tr("Battery")
                color: root.pal.inkSecondary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Text {
                anchors.right: parent.right
                anchors.top: parent.top
                text: Math.round(root.monitor.batteryPercent) + "% · "
                    + (root.monitor.batteryCharging ? I18n.tr("Charging") : I18n.tr("On battery"))
                color: root.pal.inkPrimary
                font.family: root.pal.uiFont
                font.pixelSize: Math.round(11 * root.s)
                font.weight: Font.Medium
            }
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.round(4 * root.s)
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.10)
                Rectangle {
                    height: parent.height
                    radius: parent.radius
                    width: parent.width * Math.max(0, Math.min(1, root.monitor.batteryPercent / 100))
                    color: root.monitor.batteryCharging ? root.pal.accentGreen
                        : (root.monitor.batteryPercent <= 20 ? root.pal.accentRedText : root.pal.accentAmber)
                    Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                }
            }
        }
    }
}
