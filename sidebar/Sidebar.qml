pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Ryoku.Blobs
import Ryoku.Ui
import Ryoku.Ui.Singletons
import shell.services
import shell.modules.sidebar as Kit

// macOS Sequoia/Tahoe Dark Smoked-Glass Control Center for Ryoku (Super + Esc)
Item {
    id: root

    required property var screen
    property real us: 1
    property bool active: false
    property real availableWidth: 0
    property real availableHeight: 0
    property string placement: SidebarState.position
    signal closeRequested()

    readonly property real s: us
    readonly property string requestedPage: SidebarState.activeTab(screen)
    readonly property bool pluginsEnabled: SidebarState.elementVisible("pluginCards")
    readonly property string page: requestedPage === "plugins" && !pluginsEnabled ? "controls" : requestedPage
    readonly property bool detail: page !== "controls"
    readonly property bool overviewActive: active && !detail
    readonly property var pluginCards: pluginHost.cards()
    readonly property real pad: Math.round(14 * s)
    readonly property real gap: Math.round(10 * s)

    // Volume & brightness state
    property bool volumeOpen: false
    property bool brightnessOpen: false
    property int externalBrightness: -1
    property real pendingBrightness: -1

    readonly property string outputName: screen && screen.name ? String(screen.name) : Wm.focusedOutput
    readonly property string ddcBus: {
        const displays = Devices.ddcMonitors || [];
        for (let i = 0; i < displays.length; ++i) {
            if (String(displays[i].label) === root.outputName)
                return String(displays[i].bus);
        }
        return "";
    }
    readonly property bool showVolume: SidebarState.elementVisible("volume")
    readonly property bool showBrightness: SidebarState.elementVisible("brightness")
    readonly property bool brightnessAvailable: ddcBus !== "" ? externalBrightness >= 0 : Devices.backlightAvailable
    readonly property real brightnessValue: pendingBrightness >= 0 ? pendingBrightness
        : ddcBus !== "" ? Math.max(0, externalBrightness) / 100
        : Math.max(0, Devices.backlightPct) / 100
    readonly property bool volumeAvailable: !!(Audio.sink && Audio.sink.audio)
    readonly property bool volumeMuted: volumeAvailable && Audio.sink.audio.muted
    readonly property real volumeValue: volumeAvailable ? Math.min(1, Audio.sink.audio.volume) : 0

    // Connectivity state
    readonly property bool showWifi: SidebarState.elementVisible("wifi")
    readonly property bool showBluetooth: SidebarState.elementVisible("bluetooth")
    readonly property bool showEthernet: SidebarState.elementVisible("ethernet")
    readonly property bool showVpn: SidebarState.elementVisible("vpn")
    readonly property var connectedBt: showBluetooth
        ? BluetoothPower.devices.filter(d => d && d.connected) : []
    readonly property var activeAp: {
        if (!showWifi) return null;
        const aps = Network.accessPoints || [];
        for (let i = 0; i < aps.length; i++)
            if (aps[i] && aps[i].active) return aps[i];
        return null;
    }
    readonly property string wifiSubtitle: {
        if (!Network.wifiPresent) return I18n.tr("No adapter");
        if (!Network.wifiRadio) return I18n.tr("Off");
        if (!Network.activeSsid)
            return Network.wifiConnectivity === "Connecting" ? I18n.tr("Connecting...") : I18n.tr("Not connected");
        const strength = Math.round(Number(Network.wifi.strength || 0));
        return Network.activeSsid + " · " + strength + "%";
    }
    readonly property string btSubtitle: BluetoothPower.blocked ? I18n.tr("Blocked")
        : !BluetoothPower.available ? I18n.tr("No adapter")
        : !BluetoothPower.enabled ? I18n.tr("Off")
        : connectedBt.length === 1 ? BtLink.label(connectedBt[0])
        : connectedBt.length > 1 ? I18n.tr("%1 connected").arg(connectedBt.length)
        : I18n.tr("On")

    readonly property var powerLabels: ({
        "power-saver": I18n.tr("Low Power"),
        "balanced": I18n.tr("Automatic"),
        "performance": I18n.tr("High Power")
    })

    readonly property real detailHeight: Math.round(460 * s)
    readonly property real fittedHeight: pad * 2 + headerRow.height + gap
        + (detail ? detailHeight : overviewCol.implicitHeight)

    implicitWidth: Math.min(availableWidth > 0 ? availableWidth : 568 * s, Math.round(568 * s))
    implicitHeight: Math.min(availableHeight > 0 ? availableHeight : fittedHeight, fittedHeight)

    MacPalette { id: pal }

    SystemMonitor {
        id: sysMon
        active: root.overviewActive
    }

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
        enabled: root.active
    }

    Kit.SidebarPlugins {
        id: pluginHost
        active: root.active && root.pluginsEnabled
    }

    onPluginsEnabledChanged: if (!pluginsEnabled && requestedPage === "plugins") home()
    onActiveChanged: {
        PowerProfiles.setActive(root, root.active);
        syncBrightnessProbes();
    }
    Component.onCompleted: {
        PowerProfiles.setActive(root, root.active);
        syncBrightnessProbes();
    }
    Component.onDestruction: {
        PowerProfiles.setActive(root, false);
        writeBrightness();
        Devices.stopProbes(root);
    }

    function home(): void { SidebarState.selectTab(root.screen, "controls"); }
    function showPage(p): void { SidebarState.selectTab(root.screen, p); }
    function runSession(action): void {
        root.closeRequested();
        SessionActions.run(action);
    }

    function formatUptime(sec): string {
        const mins = Math.max(0, Math.floor(sec / 60));
        if (mins < 60) return I18n.tr("Up %1m").arg(mins);
        const hrs = Math.floor(mins / 60);
        if (hrs < 24) return I18n.tr("Up %1h %2m").arg(hrs).arg(mins % 60);
        return I18n.tr("Up %1d %2h").arg(Math.floor(hrs / 24)).arg(hrs % 24);
    }

    function syncBrightnessProbes(): void {
        if (root.active && root.showBrightness) {
            Devices.startProbes(root);
            ddcDelay.restart();
        } else {
            ddcDelay.stop();
            root.volumeOpen = false;
            root.brightnessOpen = false;
            writeBrightness();
            ddcProc.running = false;
            Devices.stopProbes(root);
        }
    }

    function readExternalBrightness(): void {
        if (!root.active || !root.showBrightness || root.ddcBus === "" || ddcProc.running)
            return;
        ddcProc.command = ["timeout", "3", "ddcutil", "getvcp", "10", "--brief", "--bus", root.ddcBus];
        ddcProc.running = true;
    }

    function setBrightness(val): void {
        root.pendingBrightness = Math.max(root.ddcBus !== "" ? 0.05 : 0.01, Math.min(1, val));
        if (root.ddcBus !== "")
            root.externalBrightness = Math.round(root.pendingBrightness * 100);
        else
            Devices.backlightPct = Math.round(root.pendingBrightness * 100);
        brightnessWriteTimer.restart();
    }

    function writeBrightness(): void {
        if (root.pendingBrightness < 0) return;
        const pct = Math.round(root.pendingBrightness * 100);
        if (root.ddcBus !== "") {
            Devices.setBrightness(root.ddcBus, pct);
            root.externalBrightness = pct;
        } else if (Devices.backlightAvailable) {
            Devices.setBacklight(pct);
        }
        root.pendingBrightness = -1;
        brightnessWriteTimer.stop();
    }

    Process {
        id: ddcProc
        stdout: StdioCollector {
            onStreamFinished: {
                const v = Devices.parseBrightness(text);
                if (root.active && v >= 0)
                    root.externalBrightness = v;
            }
        }
    }
    Timer { id: ddcDelay; interval: 250; onTriggered: root.readExternalBrightness() }
    Timer { id: brightnessWriteTimer; interval: 90; onTriggered: root.writeBrightness() }

    // Outer Smoked-Dark Frosted macOS Tahoe Shell
    Rectangle {
        id: shell
        anchors.fill: parent
        radius: Math.round(22 * root.s)
        color: pal.shellBg
        border.width: 1
        border.color: pal.shellBorder

        // Subtle concentric inner rim
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, parent.radius - 1)
            color: "transparent"
            border.width: 1
            border.color: pal.shellInnerRim
        }

        // Top Header: Identity + Clock + Circular Utility Buttons
        Item {
            id: headerRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: root.pad
            anchors.rightMargin: root.pad
            anchors.topMargin: root.pad
            height: Math.round(40 * root.s)

            // Back button + page title on detail views (Wi-Fi / Bluetooth / Extensions)
            Row {
                visible: root.detail
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(8 * root.s)

                Rectangle {
                    width: Math.round(28 * root.s)
                    height: width
                    radius: width / 2
                    color: backArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.09)

                    Text {
                        anchors.centerIn: parent
                        text: "arrow_back"
                        color: pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(15 * root.s)
                    }
                    MouseArea {
                        id: backArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.home()
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.page === "wifi" ? I18n.tr("Wi-Fi")
                        : root.page === "bluetooth" ? I18n.tr("Bluetooth")
                        : I18n.tr("Extensions")
                    color: pal.inkPrimary
                    font.family: pal.uiFont
                    font.pixelSize: Math.round(14 * root.s)
                    font.weight: Font.DemiBold
                }
            }

            // Main view identity badge (Avatar + user@host + uptime/load)
            Row {
                visible: !root.detail
                anchors.left: parent.left
                anchors.right: rightHeader.left
                anchors.rightMargin: Math.round(10 * root.s)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(10 * root.s)

                Rectangle {
                    width: Math.round(34 * root.s)
                    height: width
                    radius: width / 2
                    color: Qt.rgba(1, 1, 1, 0.11)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.14)
                    clip: true

                    AvatarImage {
                        id: userAvatar
                        anchors.fill: parent
                        userName: sysMon.userName
                        home: Quickshell.env("HOME") || ""
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !userAvatar.hasImage
                        text: sysMon.userName.length > 0 ? sysMon.userName.slice(0, 1).toUpperCase() : "U"
                        color: pal.inkPrimary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(13 * root.s)
                        font.weight: Font.DemiBold
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Math.round(1 * root.s)

                    Text {
                        text: sysMon.userName.length > 0
                            ? (sysMon.userName + "@" + sysMon.hostName)
                            : I18n.tr("Control Center")
                        color: pal.inkPrimary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(13 * root.s)
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: sysMon.sampleCount > 0
                            ? (root.formatUptime(sysMon.uptimeSeconds) + " · Load " + sysMon.loadAverage.toFixed(2))
                            : Qt.formatDate(clock.date, "ddd, MMM d")
                        color: pal.inkSecondary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(11 * root.s)
                        font.weight: Font.Medium
                    }
                }
            }

            // Right header: Clock + circular utility buttons
            Row {
                id: rightHeader
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(8 * root.s)

                Column {
                    visible: !root.detail
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 0

                    Text {
                        anchors.right: parent.right
                        text: Qt.formatTime(clock.date, "HH:mm")
                        color: pal.inkPrimary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(16 * root.s)
                        font.weight: Font.DemiBold
                    }
                    Text {
                        anchors.right: parent.right
                        text: Qt.formatDate(clock.date, "ddd, MMM d")
                        color: pal.inkSecondary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(10 * root.s)
                        font.weight: Font.Medium
                    }
                }

                Rectangle {
                    visible: !root.detail
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: Math.round(22 * root.s)
                    color: pal.divider
                }

                // Extensions button (only when plugins exist)
                Rectangle {
                    visible: root.pluginsEnabled && root.pluginCards.length > 0
                    width: Math.round(28 * root.s)
                    height: width
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: root.page === "plugins" ? pal.accentBlue
                        : (extArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg)

                    Text {
                        anchors.centerIn: parent
                        text: "extension"
                        color: root.page === "plugins" ? "#ffffff" : pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(15 * root.s)
                    }
                    MouseArea {
                        id: extArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: SidebarState.selectTab(root.screen, root.page === "plugins" ? "controls" : "plugins")
                    }
                }

                // Ryoku Hub Settings button
                Rectangle {
                    width: Math.round(28 * root.s)
                    height: width
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: hubArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg

                    Text {
                        anchors.centerIn: parent
                        text: "tune"
                        color: pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(15 * root.s)
                    }
                    MouseArea {
                        id: hubArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.closeRequested();
                            Spawn.run(["ryoku-shell", "hub", "open", "controls"]);
                        }
                    }
                }

                // Close button
                Rectangle {
                    width: Math.round(28 * root.s)
                    height: width
                    radius: width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: closeArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg

                    Text {
                        anchors.centerIn: parent
                        text: "close"
                        color: pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(15 * root.s)
                    }
                    MouseArea {
                        id: closeArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.closeRequested()
                    }
                }
            }
        }

        // Main Control Center Scroll Body
        Flickable {
            id: overviewFlick
            visible: !root.detail
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: headerRow.bottom
            anchors.bottom: parent.bottom
            anchors.leftMargin: root.pad
            anchors.rightMargin: root.pad
            anchors.topMargin: root.gap
            anchors.bottomMargin: root.pad
            clip: true
            contentWidth: width
            contentHeight: overviewCol.implicitHeight
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: overviewCol
                width: overviewFlick.width
                spacing: root.gap

                Repeater {
                    model: SidebarState.visibleSections

                    delegate: Loader {
                        required property var modelData
                        width: overviewCol.width
                        active: !root.detail
                        sourceComponent: modelData.id === "vitals" ? vitalsComp
                            : modelData.id === "connections" ? connectionsComp
                            : modelData.id === "powerProfile" ? powerProfileComp
                            : modelData.id === "media" ? mediaComp
                            : modelData.id === "levels" ? levelsComp
                            : bottomDockComp
                        height: item ? item.implicitHeight : 0
                    }
                }
            }
        }

        // Detail Pages (Wi-Fi / Bluetooth / Extensions)
        Loader {
            id: detailLoader
            visible: root.detail
            active: root.detail
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: headerRow.bottom
            anchors.bottom: parent.bottom
            anchors.leftMargin: root.pad
            anchors.rightMargin: root.pad
            anchors.topMargin: root.gap
            anchors.bottomMargin: root.pad
            sourceComponent: root.page === "plugins" ? extensionsComp : detailBoardComp
        }
    }

    // 1. Activity Monitor Telemetry
    Component {
        id: vitalsComp
        MacHero {
            width: overviewCol.width
            s: root.s
            pal: pal
            monitor: sysMon
            active: root.overviewActive
        }
    }

    // 2. macOS Control Center Wi-Fi & Bluetooth Connectivity Tiles
    Component {
        id: connectionsComp
        Row {
            id: connRow
            width: overviewCol.width
            spacing: root.gap
            readonly property bool showNetPill: (root.showEthernet && Network.kind === "ethernet")
                || (root.showVpn && Network.vpnActive)
            readonly property int cols: (root.showWifi ? 1 : 0) + (root.showBluetooth ? 1 : 0) + (showNetPill ? 1 : 0)
            readonly property real colW: cols > 0 ? (width - spacing * (cols - 1)) / cols : 0
            readonly property real rowH: cols > 0 ? Math.round(58 * root.s) : 0
            height: rowH

            // Wi-Fi Tile
            Rectangle {
                visible: root.showWifi
                width: connRow.colW
                height: connRow.rowH
                radius: Math.round(14 * root.s)
                color: wifiTileArea.containsMouse ? pal.tileHover : pal.tileBg
                border.width: 1
                border.color: wifiTileArea.containsMouse ? pal.tileBorderHover : pal.tileBorder

                Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                MouseArea {
                    id: wifiTileArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.showPage("wifi")
                }

                // 34px circular macOS radio toggle button
                Rectangle {
                    id: wifiCircle
                    anchors.left: parent.left
                    anchors.leftMargin: Math.round(12 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.round(34 * root.s)
                    height: width
                    radius: width / 2
                    color: Network.wifiRadio ? pal.accentBlue : pal.circleIdleBg

                    Behavior on color { ColorAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: Network.wifiRadio ? "wifi" : "wifi_off"
                        color: Network.wifiRadio ? "#ffffff" : pal.inkSecondary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(17 * root.s)
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            mouse.accepted = true;
                            Toggles.toggleWifi();
                        }
                    }
                }

                Column {
                    anchors.left: wifiCircle.right
                    anchors.leftMargin: Math.round(10 * root.s)
                    anchors.right: wifiChev.left
                    anchors.rightMargin: Math.round(6 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Math.round(1 * root.s)

                    Text {
                        width: parent.width
                        text: I18n.tr("Wi-Fi")
                        color: pal.inkPrimary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(13 * root.s)
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: root.wifiSubtitle
                        color: pal.inkSecondary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(11 * root.s)
                        elide: Text.ElideRight
                    }
                }

                Text {
                    id: wifiChev
                    anchors.right: parent.right
                    anchors.rightMargin: Math.round(10 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    text: "chevron_right"
                    color: pal.inkSecondary
                    font.family: pal.iconFont
                    font.pixelSize: Math.round(16 * root.s)
                }
            }

            // Bluetooth Tile
            Rectangle {
                visible: root.showBluetooth
                width: connRow.colW
                height: connRow.rowH
                radius: Math.round(14 * root.s)
                color: btTileArea.containsMouse ? pal.tileHover : pal.tileBg
                border.width: 1
                border.color: btTileArea.containsMouse ? pal.tileBorderHover : pal.tileBorder

                Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }

                MouseArea {
                    id: btTileArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.showPage("bluetooth")
                }

                Rectangle {
                    id: btCircle
                    anchors.left: parent.left
                    anchors.leftMargin: Math.round(12 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.round(34 * root.s)
                    height: width
                    radius: width / 2
                    color: BluetoothPower.enabled ? pal.accentBlue : pal.circleIdleBg

                    Behavior on color { ColorAnimation { duration: 130; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: BluetoothPower.enabled ? "bluetooth" : "bluetooth_disabled"
                        color: BluetoothPower.enabled ? "#ffffff" : pal.inkSecondary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(17 * root.s)
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            mouse.accepted = true;
                            Toggles.toggleBt();
                        }
                    }
                }

                Column {
                    anchors.left: btCircle.right
                    anchors.leftMargin: Math.round(10 * root.s)
                    anchors.right: btChev.left
                    anchors.rightMargin: Math.round(6 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Math.round(1 * root.s)

                    Text {
                        width: parent.width
                        text: I18n.tr("Bluetooth")
                        color: pal.inkPrimary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(13 * root.s)
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: root.btSubtitle
                        color: pal.inkSecondary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(11 * root.s)
                        elide: Text.ElideRight
                    }
                }

                Text {
                    id: btChev
                    anchors.right: parent.right
                    anchors.rightMargin: Math.round(10 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    text: "chevron_right"
                    color: pal.inkSecondary
                    font.family: pal.iconFont
                    font.pixelSize: Math.round(16 * root.s)
                }
            }

            // Optional Ethernet / VPN status tile
            Rectangle {
                visible: connRow.showNetPill
                width: connRow.colW
                height: connRow.rowH
                radius: Math.round(14 * root.s)
                color: pal.tileBg
                border.width: 1
                border.color: pal.tileBorder

                Rectangle {
                    id: ethCircle
                    anchors.left: parent.left
                    anchors.leftMargin: Math.round(12 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.round(34 * root.s)
                    height: width
                    radius: width / 2
                    color: pal.accentGreen

                    Text {
                        anchors.centerIn: parent
                        text: Network.vpnActive ? "vpn_lock" : "lan"
                        color: pal.inkOnWhite
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(17 * root.s)
                    }
                }

                Column {
                    anchors.left: ethCircle.right
                    anchors.leftMargin: Math.round(10 * root.s)
                    anchors.right: parent.right
                    anchors.rightMargin: Math.round(10 * root.s)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Math.round(1 * root.s)

                    Text {
                        width: parent.width
                        text: Network.vpnActive ? (Network.vpnName || "VPN") : I18n.tr("Ethernet")
                        color: pal.inkPrimary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(13 * root.s)
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: I18n.tr("Connected")
                        color: pal.inkSecondary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(11 * root.s)
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }

    // 3. macOS Native Segmented Power Profile Tile
    Component {
        id: powerProfileComp
        Rectangle {
            id: ppTile
            width: overviewCol.width
            implicitHeight: Math.round(70 * root.s)
            radius: Math.round(14 * root.s)
            color: pal.tileBg
            border.width: 1
            border.color: pal.tileBorder

            readonly property var opts: PowerProfiles.available ? PowerProfiles.profiles : []
            readonly property int activeIdx: Math.max(0, opts.indexOf(PowerProfiles.profile))

            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Math.round(12 * root.s)
                anchors.rightMargin: Math.round(12 * root.s)
                spacing: Math.round(7 * root.s)

                Item {
                    width: parent.width
                    height: Math.round(16 * root.s)

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: I18n.tr("Energy Mode")
                        color: pal.inkPrimary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(12 * root.s)
                        font.weight: Font.DemiBold
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: PowerProfiles.available ? I18n.tr("System Power") : I18n.tr("Unavailable")
                        color: pal.inkSecondary
                        font.family: pal.uiFont
                        font.pixelSize: Math.round(11 * root.s)
                        font.weight: Font.Medium
                    }
                }

                // Recessed macOS Segmented Control
                Rectangle {
                    id: segTrack
                    visible: PowerProfiles.available && ppTile.opts.length > 0
                    width: parent.width
                    height: Math.round(28 * root.s)
                    radius: Math.round(9 * root.s)
                    color: pal.recessedBg
                    border.width: 1
                    border.color: pal.recessedBorder

                    readonly property real segW: ppTile.opts.length > 0
                        ? (width - 6) / ppTile.opts.length : 0

                    // Sliding macOS elevated pill (smooth OutCubic, zero bounce)
                    Rectangle {
                        x: 3 + ppTile.activeIdx * segTrack.segW
                        y: 3
                        width: Math.max(0, segTrack.segW)
                        height: segTrack.height - 6
                        radius: Math.round(6 * root.s)
                        color: pal.pillActiveBg
                        border.width: 1
                        border.color: pal.pillActiveBorder

                        Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                    }

                    Row {
                        anchors.fill: parent
                        anchors.margins: 3

                        Repeater {
                            model: ppTile.opts
                            delegate: Item {
                                required property string modelData
                                required property int index
                                width: segTrack.segW
                                height: segTrack.height - 6

                                readonly property bool selected: modelData === PowerProfiles.profile

                                Text {
                                    anchors.centerIn: parent
                                    text: root.powerLabels[modelData] || modelData
                                    color: selected ? pal.inkPrimary : pal.inkSecondary
                                    font.family: pal.uiFont
                                    font.pixelSize: Math.round(11 * root.s)
                                    font.weight: selected ? Font.DemiBold : Font.Medium
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: PowerProfiles.setProfile(modelData)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // 4. Optional Media Card
    Component {
        id: mediaComp
        Rectangle {
            id: mediaCard
            width: overviewCol.width
            implicitHeight: Math.round(64 * root.s)
            radius: Math.round(14 * root.s)
            color: pal.tileBg
            border.width: 1
            border.color: pal.tileBorder

            readonly property var player: root.overviewActive ? Media.player : null
            readonly property string artists: player ? Theme.joinArtists(player.trackArtists, player.trackArtist) : ""

            ClippingRectangle {
                id: mArt
                anchors.left: parent.left
                anchors.leftMargin: Math.round(10 * root.s)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(44 * root.s)
                height: width
                radius: Math.round(9 * root.s)
                color: Qt.rgba(1, 1, 1, 0.08)

                Image {
                    id: mCover
                    anchors.fill: parent
                    source: Music.coverFor(mediaCard.player)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }
                Text {
                    anchors.centerIn: parent
                    visible: mCover.status !== Image.Ready
                    text: "music_note"
                    color: pal.inkSecondary
                    font.family: pal.iconFont
                    font.pixelSize: Math.round(18 * root.s)
                }
            }

            Column {
                anchors.left: mArt.right
                anchors.leftMargin: Math.round(10 * root.s)
                anchors.right: mBtns.left
                anchors.rightMargin: Math.round(10 * root.s)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(2 * root.s)

                Text {
                    width: parent.width
                    text: mediaCard.player && mediaCard.player.trackTitle
                        ? mediaCard.player.trackTitle : I18n.tr("Nothing playing")
                    color: pal.inkPrimary
                    font.family: pal.uiFont
                    font.pixelSize: Math.round(12 * root.s)
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: mediaCard.artists !== "" ? mediaCard.artists : I18n.tr("Media")
                    color: pal.inkSecondary
                    font.family: pal.uiFont
                    font.pixelSize: Math.round(11 * root.s)
                    elide: Text.ElideRight
                }
            }

            Row {
                id: mBtns
                anchors.right: parent.right
                anchors.rightMargin: Math.round(10 * root.s)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(6 * root.s)

                Repeater {
                    model: [
                        { glyph: "skip_previous", act: "prev" },
                        { glyph: Media.playing ? "pause" : "play_arrow", act: "toggle" },
                        { glyph: "skip_next", act: "next" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: Math.round(28 * root.s)
                        height: width
                        radius: width / 2
                        color: modelData.act === "toggle" ? pal.pillActiveBg : pal.circleIdleBg
                        Text {
                            anchors.centerIn: parent
                            text: modelData.glyph
                            color: pal.inkPrimary
                            font.family: pal.iconFont
                            font.pixelSize: Math.round(16 * root.s)
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (modelData.act === "toggle") Media.toggle();
                                else if (modelData.act === "prev" && Media.player) Media.player.previous();
                                else if (modelData.act === "next" && Media.player) Media.player.next();
                            }
                        }
                    }
                }
            }
        }
    }

    // 5. macOS Control Center Sound & Display Capsule Sliders + Expandable Drawers
    Component {
        id: levelsComp
        Column {
            id: lvlCol
            width: overviewCol.width
            spacing: Math.round(8 * root.s)

            MacSlider {
                visible: root.showVolume
                width: parent.width
                s: root.s
                pal: pal
                label: I18n.tr("Sound")
                glyph: root.volumeMuted ? "volume_off"
                    : root.volumeValue <= 0 ? "volume_mute"
                    : root.volumeValue < 0.5 ? "volume_down" : "volume_up"
                value: root.volumeValue
                available: root.volumeAvailable
                muted: root.volumeMuted
                muteEnabled: true
                expanded: root.volumeOpen
                onAdjusted: v => {
                    if (!root.volumeAvailable) return;
                    Audio.sink.audio.volume = v;
                    if (v > 0) Audio.sink.audio.muted = false;
                }
                onMuteRequested: if (root.volumeAvailable) Audio.sink.audio.muted = !Audio.sink.audio.muted
                onExpandedRequested: open => {
                    root.volumeOpen = open;
                    if (open) root.brightnessOpen = false;
                }
            }

            Item {
                width: parent.width
                height: root.volumeOpen ? mixerDrawer.implicitHeight : 0
                opacity: root.volumeOpen ? 1 : 0
                clip: true
                Behavior on height { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Kit.MixerDrawer {
                    id: mixerDrawer
                    width: parent.width
                    s: root.s
                    active: root.overviewActive && root.volumeOpen
                }
            }

            MacSlider {
                visible: root.showBrightness
                width: parent.width
                s: root.s
                pal: pal
                label: I18n.tr("Display")
                glyph: root.brightnessValue < 0.34 ? "brightness_low"
                    : root.brightnessValue < 0.67 ? "brightness_medium" : "brightness_high"
                value: root.brightnessValue
                from: root.ddcBus !== "" ? 0.05 : 0.01
                available: root.brightnessAvailable
                expanded: root.brightnessOpen
                onAdjusted: v => root.setBrightness(v)
                onExpandedRequested: open => {
                    root.brightnessOpen = open;
                    if (open) root.volumeOpen = false;
                }
            }

            Item {
                width: parent.width
                height: root.brightnessOpen ? brightDrawer.implicitHeight : 0
                opacity: root.brightnessOpen ? 1 : 0
                clip: true
                Behavior on height { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                Kit.BrightnessDrawer {
                    id: brightDrawer
                    width: parent.width
                    s: root.s
                    screen: root.screen
                    active: root.overviewActive && root.brightnessOpen
                    onLevelChanged: (name, pct) => {
                        if (name === root.outputName)
                            root.externalBrightness = pct;
                    }
                }
            }
        }
    }

    // 6. Bottom Dock Bar: Hold-to-Confirm Session Actions + Semantic Quick Toggles + Settings Gear
    Component {
        id: bottomDockComp
        Rectangle {
            id: dockBar
            width: overviewCol.width
            implicitHeight: Math.round(48 * root.s)
            radius: Math.round(14 * root.s)
            color: pal.tileBg
            border.width: 1
            border.color: pal.tileBorder

            readonly property var sessionList: [
                { id: "lock", action: "lock", glyph: "lock", label: I18n.tr("Locking..."), tip: I18n.tr("Hold to Lock"), danger: false },
                { id: "sleep", action: "suspend", glyph: "dark_mode", label: I18n.tr("Sleeping..."), tip: I18n.tr("Hold to Sleep"), danger: false },
                { id: "logout", action: "logout", glyph: "logout", label: I18n.tr("Logging out..."), tip: I18n.tr("Hold to Log Out"), danger: false },
                { id: "restart", action: "reboot", glyph: "restart_alt", label: I18n.tr("Restarting..."), tip: I18n.tr("Hold to Restart"), danger: true },
                { id: "powerOff", action: "shutdown", glyph: "power_settings_new", label: I18n.tr("Shutting down..."), tip: I18n.tr("Hold to Shut Down"), danger: true }
            ].filter(e => SidebarState.elementVisible(e.id))

            Row {
                anchors.left: parent.left
                anchors.leftMargin: Math.round(8 * root.s)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(6 * root.s)

                Repeater {
                    model: dockBar.sessionList
                    delegate: MacHoldButton {
                        required property var modelData
                        s: root.s
                        pal: pal
                        glyph: modelData.glyph
                        label: modelData.label
                        tip: modelData.tip
                        destructive: modelData.danger
                        onHeld: root.runSession(modelData.action)
                    }
                }
            }

            // Right group: semantic macOS toggle circles + panel settings gear
            Row {
                anchors.right: parent.right
                anchors.rightMargin: Math.round(8 * root.s)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.round(6 * root.s)

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 1
                    height: Math.round(22 * root.s)
                    color: pal.divider
                }

                // Night Shift
                Rectangle {
                    visible: SidebarState.elementVisible("nightLight") && Wm.caps.nightLight === true
                    width: Math.round(32 * root.s)
                    height: width
                    radius: width / 2
                    color: Toggles.nightOn ? pal.accentAmber : (nlArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg)
                    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Text {
                        anchors.centerIn: parent
                        text: Toggles.nightOn ? "bedtime" : "light_mode"
                        color: Toggles.nightOn ? pal.inkOnWhite : pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(16 * root.s)
                    }
                    MouseArea {
                        id: nlArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Toggles.toggleNight()
                    }
                }

                // Keep Awake / Caffeine
                Rectangle {
                    visible: SidebarState.elementVisible("keepAwake")
                    width: Math.round(32 * root.s)
                    height: width
                    radius: width / 2
                    color: Toggles.keepAwake ? pal.accentAmber : (cafArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg)
                    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Text {
                        anchors.centerIn: parent
                        text: "coffee"
                        color: Toggles.keepAwake ? pal.inkOnWhite : pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(16 * root.s)
                    }
                    MouseArea {
                        id: cafArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Toggles.toggleCaffeine()
                    }
                }

                // Focus / Do Not Disturb
                Rectangle {
                    visible: SidebarState.elementVisible("doNotDisturb")
                    width: Math.round(32 * root.s)
                    height: width
                    radius: width / 2
                    color: Toggles.dnd ? pal.accentIndigo : (dndArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg)
                    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Text {
                        anchors.centerIn: parent
                        text: "notifications_off"
                        color: Toggles.dnd ? "#ffffff" : pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(16 * root.s)
                    }
                    MouseArea {
                        id: dndArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Toggles.toggleDnd()
                    }
                }

                // Microphone Mute
                Rectangle {
                    visible: SidebarState.elementVisible("micMute")
                    width: Math.round(32 * root.s)
                    height: width
                    radius: width / 2
                    opacity: !!(Audio.source && Audio.source.audio) ? 1.0 : 0.4
                    color: Toggles.micMuted ? pal.accentRed : (micArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg)
                    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Text {
                        anchors.centerIn: parent
                        text: Toggles.micMuted ? "mic_off" : "mic"
                        color: Toggles.micMuted ? "#ffffff" : pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(16 * root.s)
                    }
                    MouseArea {
                        id: micArea
                        anchors.fill: parent
                        enabled: !!(Audio.source && Audio.source.audio)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Toggles.toggleMic()
                    }
                }

                // Gaming Mode
                Rectangle {
                    visible: SidebarState.elementVisible("gamingMode") && (Wm.caps.liveConfigEval === true || Toggles.gameMode)
                    width: Math.round(32 * root.s)
                    height: width
                    radius: width / 2
                    color: Toggles.gameMode ? pal.accentGreen : (gmArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg)
                    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Text {
                        anchors.centerIn: parent
                        text: "sports_esports"
                        color: Toggles.gameMode ? pal.inkOnWhite : pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(16 * root.s)
                    }
                    MouseArea {
                        id: gmArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Toggles.toggleGame()
                    }
                }

                // Panel Settings Gear
                Rectangle {
                    visible: SidebarState.elementVisible("panelSettings")
                    width: Math.round(32 * root.s)
                    height: width
                    radius: width / 2
                    color: panelSettingsPop.opened ? pal.pillActiveBg
                        : (gearArea.containsMouse ? pal.circleIdleHover : pal.circleIdleBg)
                    Behavior on color { ColorAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Text {
                        anchors.centerIn: parent
                        text: "settings"
                        color: pal.inkPrimary
                        font.family: pal.iconFont
                        font.pixelSize: Math.round(16 * root.s)
                    }
                    MouseArea {
                        id: gearArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panelSettingsPop.opened ? panelSettingsPop.close() : panelSettingsPop.open()
                    }
                }
            }

            Kit.ControlsSettingsPopup {
                id: panelSettingsPop
                parent: dockBar
                x: Math.max(0, dockBar.width - width)
                y: -height - Math.round(8 * root.s)
                s: root.s
                active: root.active
                onAboutToShow: maxHeight = Math.max(120, shell.height - dockBar.height - Math.round(32 * root.s))
                onOpenExtensions: root.showPage("plugins")
                onRequestClose: root.closeRequested()
            }
        }
    }

    // Detail Pages backed by Ryoku's native Wi-Fi / Bluetooth / Extensions components
    Component {
        id: detailBoardComp
        Kit.ControlsBoard {
            s: root.s
            screen: root.screen
            card: shell
            active: root.active && root.detail && root.page !== "plugins"
            page: root.page
            onRequestClose: root.closeRequested()
        }
    }
    Component {
        id: extensionsComp
        Kit.ExtensionsBoard {
            s: root.s
            plugins: pluginHost.cards()
            active: root.active && root.page === "plugins"
            onRequestClose: root.closeRequested()
        }
    }
}
