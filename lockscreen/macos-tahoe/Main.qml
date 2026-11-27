import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

Item {
    id: root
    width: Screen.width
    height: Screen.height
    focus: true

    // Bound automatically by qylock lock_shell.qml when present on root
    property bool clock24h: true
    property var clockLocale: Qt.locale()

    // Responsive scale relative to 1080p desktop while staying balanced on smaller/4K panels
    readonly property real s: Math.max(0.75, Math.min(1.5, Math.min(width / 1920, height / 1080)))
    readonly property string homeDir: Quickshell.env("HOME") || "/home/zsnow"

    // Font family resolution (mirrors Gokko Fonts.js Open Runde rule)
    FontLoader { id: fRoundedReg; source: "fonts/OpenRunde-Regular.otf" }
    FontLoader { id: fRoundedSemi; source: "fonts/OpenRunde-Semibold.otf" }

    function resolveUiFamily(weight) {
        if (Number(weight) >= 600 && fRoundedSemi.status === FontLoader.Ready)
            return fRoundedSemi.name;
        if (fRoundedReg.status === FontLoader.Ready)
            return fRoundedReg.name;
        return "Inter Display";
    }

    function resolveClockFamily(styleFont, weight) {
        if (styleFont === "serif") return "Noto Serif";
        if (styleFont === "inter") return "Inter Display";
        if (Number(weight) >= 600 && fRoundedSemi.status === FontLoader.Ready)
            return fRoundedSemi.name;
        if (fRoundedReg.status === FontLoader.Ready)
            return fRoundedReg.name;
        return "Inter Display";
    }

    // ── Live user preferences from ~/.config/macbar/settings.json ──
    property string cfgWallpaperPath: ""
    property bool hasCfgUse24h: false
    property bool cfgUse24h: false
    property bool showBatteryPercent: true
    property bool lockArtBackground: true
    property string lockClockFont: "rounded"
    property int lockClockWeight: 680
    property string lockClockMaterial: "glass"   // "glass" | "solid"
    property real lockClockIntensity: 0.6
    property color lockClockTint: "#FFFFFF"
    property string lockClockDate: "long"        // "long" | "short"

    readonly property bool effective24h: hasCfgUse24h ? cfgUse24h : root.clock24h
    readonly property string stateWallpaperPath: wallpaperFile.text().trim()
    readonly property string activeWallpaperPath: stateWallpaperPath.length > 0 ? stateWallpaperPath : cfgWallpaperPath
    readonly property string activeWallpaperUrl: activeWallpaperPath.length > 0 ? ("file://" + encodeURI(activeWallpaperPath)) : ""

    function applySettingsJson(raw) {
        if (!raw || !raw.trim()) return;
        try {
            var d = JSON.parse(raw);
            if (typeof d.wallpaperPath === "string") cfgWallpaperPath = d.wallpaperPath;
            if (typeof d.use24h === "boolean") { cfgUse24h = d.use24h; hasCfgUse24h = true; }
            if (typeof d.showBatteryPercent === "boolean") showBatteryPercent = d.showBatteryPercent;
            if (typeof d.lockArtBackground === "boolean") lockArtBackground = d.lockArtBackground;
            if (typeof d.lockClockFont === "string") lockClockFont = d.lockClockFont;
            if (typeof d.lockClockWeight === "number") lockClockWeight = Math.round(d.lockClockWeight);
            if (typeof d.lockClockMaterial === "string") lockClockMaterial = d.lockClockMaterial;
            if (typeof d.lockClockIntensity === "number") lockClockIntensity = Math.max(0, Math.min(1, d.lockClockIntensity));
            if (typeof d.lockClockTint === "string" && d.lockClockTint.length > 0) lockClockTint = d.lockClockTint;
            if (typeof d.lockClockDate === "string") lockClockDate = d.lockClockDate;
        } catch (e) {}
    }

    FileView {
        id: wallpaperFile
        path: root.homeDir + "/.local/state/ryoku-wallpaper"
        watchChanges: true
        onFileChanged: reload()
    }

    FileView {
        id: settingsFile
        path: root.homeDir + "/.config/macbar/settings.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.applySettingsJson(text())
        onTextChanged: root.applySettingsJson(text())
    }

    // Privacy-safe unread notification summary written by MacBar.qml
    property var lockNotifs: []
    property bool notifsExpanded: false
    function applyNotifsJson(raw) {
        if (!raw || !raw.trim()) { lockNotifs = []; return; }
        try {
            var arr = JSON.parse(raw);
            lockNotifs = Array.isArray(arr) ? arr.slice(0, 4) : [];
        } catch (e) {
            lockNotifs = [];
        }
    }

    function notifIconUrl(raw) {
        var s = raw || "";
        if (s.length === 0) {
            return svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M12 2.5a6 6 0 0 0-6 6v3.8l-1.5 2.7c-.3.5.1 1.1.7 1.1h13.6c.6 0 1-.6.7-1.1L18 12.3V8.5a6 6 0 0 0-6-6zm-2.3 15.8a2.5 2.5 0 0 0 4.6 0' fill='none' stroke='#FFFFFF' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'/></svg>");
        }
        if (s.indexOf("://") >= 0) return s;
        return s.indexOf("/") === 0 ? "file://" + s : Quickshell.iconPath(s, true);
    }

    function formatNotifTime(ts) {
        var n = Number(ts);
        if (isNaN(n) || n <= 0) return String(ts || "");
        var diffMin = Math.floor((root.now.getTime() - n) / 60000);
        if (diffMin < 1) return "now";
        if (diffMin < 60) return diffMin + "m ago";
        var d = new Date(n);
        if (root.effective24h) return Qt.formatTime(d, "HH:mm");
        var h = d.getHours() % 12;
        if (h === 0) h = 12;
        var m = d.getMinutes();
        var ap = d.getHours() >= 12 ? "PM" : "AM";
        return h + ":" + (m < 10 ? "0" + m : m) + " " + ap;
    }

    FileView {
        id: notifsFile
        path: root.homeDir + "/.cache/macshell/lock-notifs.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.applyNotifsJson(text())
        onTextChanged: root.applyNotifsJson(text())
    }

    // ── Live Hardware Telemetry (Battery, Wi-Fi, Keyboard Layout, Real Name) ──
    property int batteryPercent: -1
    property bool batteryCharging: false
    property bool wifiConnected: true
    property string kbLayout: "US"
    property string realUserName: ""

    Process {
        id: statusProbe
        command: [
            "sh", "-c",
            "bat=-1; chg=0; " +
            "for b in /sys/class/power_supply/BAT*; do " +
            "  [ -r \"$b/capacity\" ] && bat=$(cat \"$b/capacity\" 2>/dev/null) && " +
            "  st=$(cat \"$b/status\" 2>/dev/null) && " +
            "  [ \"$st\" = Charging -o \"$st\" = Full ] && chg=1; break; " +
            "done; " +
            "ac=$(cat /sys/class/power_supply/ADP*/online 2>/dev/null | head -n1); " +
            "[ \"$ac\" = 1 ] && chg=1; " +
            "wifi=0; " +
            "if command -v nmcli >/dev/null 2>&1; then " +
            "  nmcli -t -f TYPE,STATE dev 2>/dev/null | grep -q '^wifi:connected' && wifi=1; " +
            "else " +
            "  grep -q 'up' /sys/class/net/wl*/operstate 2>/dev/null && wifi=1; " +
            "fi; " +
            "lay='US'; " +
            "if command -v hyprctl >/dev/null 2>&1; then " +
            "  k=$(hyprctl devices -j 2>/dev/null | python3 -c \"import sys,json; d=json.load(sys.stdin); kb=[x for x in d.get('keyboards',[]) if x.get('main')]; print(kb[0].get('active_keymap','') if kb else '')\" 2>/dev/null); " +
            "  case \"$k\" in *Spanish*|*Español*) lay='ES';; *Latin*) lay='LA';; *French*) lay='FR';; *German*) lay='DE';; *English*) lay='US';; '') ;; *) lay=$(printf '%.2s' \"$k\" | tr '[:lower:]' '[:upper:]');; esac; " +
            "fi; " +
            "printf '%s|%s|%s|%s' \"$bat\" \"$chg\" \"$wifi\" \"$lay\""
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                var p = this.text.trim().split("|");
                if (p.length >= 4) {
                    var b = parseInt(p[0], 10);
                    root.batteryPercent = isNaN(b) ? -1 : b;
                    root.batteryCharging = p[1] === "1";
                    root.wifiConnected = p[2] === "1";
                    if (p[3].length > 0) root.kbLayout = p[3];
                }
            }
        }
    }

    Process {
        id: gecosProbe
        command: [
            "sh", "-c",
            "getent passwd \"${USER:-$(id -un)}\" 2>/dev/null | cut -d: -f5 | cut -d, -f1"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                var name = this.text.trim();
                if (name.length > 0) root.realUserName = name;
            }
        }
    }

    Timer {
        interval: 5000
        running: true
        repeat: true
        onTriggered: if (!statusProbe.running) statusProbe.running = true
    }

    // ── Active Media (MPRIS) for macOS Lock Screen Now Playing ──
    readonly property var activePlayer: {
        var list = Mpris.players.values;
        if (!list || list.length === 0) return null;
        for (var i = 0; i < list.length; i++) {
            if (list[i] && list[i].isPlaying) return list[i];
        }
        for (var j = 0; j < list.length; j++) {
            if (list[j] && (list[j].trackTitle || "").length > 0) return list[j];
        }
        return null;
    }
    readonly property bool hasMedia: activePlayer !== null && ((activePlayer.trackTitle || "").length > 0 || activePlayer.isPlaying)
    property bool expandedArtwork: false
    onHasMediaChanged: if (!hasMedia) expandedArtwork = false

    // ── Time & Date ──
    property date now: new Date()
    Timer { interval: 1000; running: true; repeat: true; onTriggered: root.now = new Date() }

    function formattedClockTime() {
        if (root.effective24h)
            return Qt.formatTime(root.now, "HH:mm");
        var h = root.now.getHours() % 12;
        if (h === 0) h = 12;
        var m = root.now.getMinutes();
        return h + ":" + (m < 10 ? "0" + m : m);
    }

    function formattedClockDate() {
        var loc = root.clockLocale || Qt.locale();
        var fmt = root.lockClockDate === "short" ? "ddd, MMM d" : "dddd, MMMM d";
        var str = loc.toString(root.now, fmt);
        return str.length > 0 ? (str.charAt(0).toUpperCase() + str.slice(1)) : "";
    }

    // ── SDDM / Auth State ──
    readonly property string loginUser: (typeof userModel !== "undefined" && userModel && userModel.lastUser)
        ? userModel.lastUser
        : (Quickshell.env("USER") || "zsnow")
    readonly property string displayUser: root.realUserName.length > 0 ? root.realUserName : root.loginUser
    readonly property int sessionIndex: (typeof sessionModel !== "undefined" && sessionModel && sessionModel.lastIndex >= 0)
        ? sessionModel.lastIndex : 0
    readonly property string avatarUrl: "file://" + encodeURI(root.homeDir + "/.face")
    property bool avatarMissing: false
    readonly property bool hasFingerprint: typeof sddm !== "undefined" && sddm && sddm.fingerprintReady === true
    property bool verifying: false
    property bool unlockFading: false
    property bool localCapsLock: false
    readonly property bool capsActive: ((typeof keyboard !== "undefined" && keyboard && keyboard.capsLock === true) || localCapsLock)
    property string authHint: ""
    property string confirmPowerAction: ""   // "" | "reboot" | "powerOff"

    Timer {
        id: verifyWatchdog
        interval: 8000
        onTriggered: {
            root.verifying = false;
            root.authHint = "";
        }
    }

    Timer {
        id: errorResetTimer
        interval: 2600
        onTriggered: root.authHint = ""
    }

    Timer {
        id: revealFocusTimer
        interval: 80
        running: true
        onTriggered: pwd.forceActiveFocus()
    }

    SequentialAnimation {
        id: wrongShake
        NumberAnimation { target: pwdPill; property: "x"; to: 11 * root.s; duration: 48; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdPill; property: "x"; to: -11 * root.s; duration: 54; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdPill; property: "x"; to: 8 * root.s; duration: 50; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdPill; property: "x"; to: -7 * root.s; duration: 48; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdPill; property: "x"; to: 4 * root.s; duration: 44; easing.type: Easing.InOutQuad }
        NumberAnimation { target: pwdPill; property: "x"; to: 0; duration: 44; easing.type: Easing.OutQuad }
    }

    Connections {
        target: typeof sddm !== "undefined" ? sddm : null
        function onSurfaceRevealed() {
            root.verifying = false;
            root.unlockFading = false;
            pwd.forceActiveFocus();
        }
        function onLoginFailed() {
            verifyWatchdog.stop();
            root.verifying = false;
            pwd.text = "";
            root.authHint = "Incorrect password";
            errorResetTimer.restart();
            wrongShake.restart();
            pwd.forceActiveFocus();
        }
        function onLoginSucceeded() {
            verifyWatchdog.stop();
            root.verifying = false;
            root.authHint = "";
            root.unlockFading = true;
        }
        function onErrorMessage(msg) {
            if (msg && msg.length > 0) {
                root.authHint = msg;
                errorResetTimer.restart();
            }
        }
    }

    function submitPassword() {
        if (root.verifying || pwd.text.length === 0) return;
        if (typeof sddm === "undefined" || !sddm) return;
        root.verifying = true;
        root.authHint = "";
        verifyWatchdog.restart();
        sddm.login(root.loginUser, pwd.text, root.sessionIndex);
    }

    // SVG icon helper returning crisp data URI
    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    // Subtle unlock / reveal scale & opacity animation
    property real revealProgress: 0
    Behavior on revealProgress { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
    Component.onCompleted: {
        revealProgress = 1;
        statusProbe.running = true;
        gecosProbe.running = true;
    }

    Rectangle {
        anchors.fill: parent
        color: "#090B0E"
    }

    // ── Backdrop Layer (Wallpaper + optional blurred album art mode) ──
    Item {
        id: wallpaperLayer
        anchors.fill: parent
        scale: root.unlockFading ? 1.03 : (1.015 - 0.015 * root.revealProgress)
        opacity: root.unlockFading ? 0.0 : root.revealProgress
        Behavior on scale { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        // Soft fallback gradient matching macOS Sequoia/Tahoe if wallpaper path unavailable
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#1C324B" }
                GradientStop { position: 0.52; color: "#284B6E" }
                GradientStop { position: 1.0; color: "#121D2D" }
            }
        }

        Image {
            id: wallpaperImg
            anchors.fill: parent
            visible: root.activeWallpaperUrl.length > 0
            source: root.activeWallpaperUrl
            fillMode: Image.PreserveAspectCrop
            smooth: true
            mipmap: true
            asynchronous: true
            cache: true
        }

        // Expanded Now Playing ambient album art background (macOS Lock Screen music mode)
        Item {
            id: albumBackdropWrap
            anchors.fill: parent
            readonly property string artUrl: (root.activePlayer && root.activePlayer.trackArtUrl) ? root.activePlayer.trackArtUrl : ""
            readonly property bool showAlbumBg: root.hasMedia && root.expandedArtwork && root.lockArtBackground && artUrl.length > 0
            opacity: showAlbumBg ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 360; easing.type: Easing.InOutCubic } }

            Image {
                id: albumBgImg
                anchors.fill: parent
                source: albumBackdropWrap.artUrl
                fillMode: Image.PreserveAspectCrop
                smooth: true
                asynchronous: true
                visible: false
            }

            MultiEffect {
                anchors.fill: parent
                source: albumBgImg
                blurEnabled: true
                blur: 1.0
                blurMax: 72
                saturation: 0.2
                brightness: -0.18
            }

            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(0, 0, 0, 0.36)
            }
        }

        // Top & bottom contrast vignettes for legible status glyphs and login pill on any wallpaper
        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 110 * root.s
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.30) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.0) }
            }
        }

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 240 * root.s
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.0) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.42) }
            }
        }
    }

    // Tap anywhere outside interactive controls to focus the password input
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: {
            if (root.confirmPowerAction.length > 0)
                root.confirmPowerAction = "";
            pwd.forceActiveFocus();
        }
    }

    // ── Top-Right macOS Lock Screen Status Icons ──
    Item {
        id: topStatusCluster
        anchors.top: parent.top
        anchors.topMargin: 15 * root.s
        anchors.right: parent.right
        anchors.rightMargin: 24 * root.s
        width: statusRow.implicitWidth
        height: statusRow.implicitHeight
        opacity: root.unlockFading ? 0.0 : root.revealProgress
        Behavior on opacity { NumberAnimation { duration: 200 } }
        layer.enabled: true
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: Qt.rgba(0, 0, 0, 0.45)
            shadowBlur: 0.40
            shadowVerticalOffset: 1 * root.s
        }

        Row {
            id: statusRow
            spacing: 14 * root.s

            // Input Source indicator (e.g. US)
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.kbLayout.length > 0
                text: root.kbLayout
                font.family: root.resolveUiFamily(500)
                font.pixelSize: 12.5 * root.s
                font.weight: Font.Medium
                color: Qt.rgba(1, 1, 1, 0.94)
                style: Text.Raised
                styleColor: Qt.rgba(0, 0, 0, 0.35)
            }

            // macOS Wi-Fi SF-style vector icon
            Item {
                anchors.verticalCenter: parent.verticalCenter
                width: 18 * root.s
                height: 14 * root.s
                Image {
                    anchors.fill: parent
                    source: root.svgUri(
                        "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 18'>" +
                        (root.wifiConnected
                            ? "<path d='M12 14.2a1.75 1.75 0 1 0 0 3.5 1.75 1.75 0 0 0 0-3.5zm-4.1-3.1a5.8 5.8 0 0 1 8.2 0 .95.95 0 0 1-1.35 1.35 3.9 3.9 0 0 0-5.5 0 .95.95 0 1 1-1.35-1.35zm-3.6-3.55a10.9 10.9 0 0 1 15.4 0 .95.95 0 0 1-1.35 1.35 9 9 0 0 0-12.7 0 .95.95 0 0 1-1.35-1.35zM1 4.1a15.55 15.55 0 0 1 22 0 .95.95 0 0 1-1.35 1.35 13.65 13.65 0 0 0-19.3 0A.95.95 0 1 1 1 4.1z' fill='#FFFFFF'/>"
                            : "<path d='M12 14.2a1.75 1.75 0 1 0 0 3.5 1.75 1.75 0 0 0 0-3.5zm-4.1-3.1a5.8 5.8 0 0 1 8.2 0' fill='none' stroke='rgba(255,255,255,0.45)' stroke-width='1.8' stroke-linecap='round'/><path d='M3.2 2.5L20.8 16.5' stroke='#FFFFFF' stroke-width='1.9' stroke-linecap='round'/>") +
                        "</svg>"
                    )
                    sourceSize.width: Math.round(36 * root.s)
                    sourceSize.height: Math.round(28 * root.s)
                    smooth: true
                }
            }

            // macOS Battery Percentage + Capsule Icon
            Row {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.batteryPercent >= 0
                spacing: 6 * root.s

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.showBatteryPercent
                    text: root.batteryPercent + "%"
                    font.family: root.resolveUiFamily(600)
                    font.pixelSize: 12.5 * root.s
                    font.weight: Font.DemiBold
                    color: Qt.rgba(1, 1, 1, 0.94)
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.35)
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28 * root.s
                    height: 13 * root.s

                    Rectangle {
                        id: batBody
                        x: 0
                        y: 0
                        width: 24.5 * root.s
                        height: 13 * root.s
                        radius: 4 * root.s
                        color: Qt.rgba(0, 0, 0, 0.14)
                        border.width: Math.max(1, 1.25 * root.s)
                        border.color: Qt.rgba(1, 1, 1, 0.72)

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.margins: 2.2 * root.s
                            radius: 2 * root.s
                            width: Math.max(2 * root.s, (parent.width - 4.4 * root.s) * Math.max(0, Math.min(1, root.batteryPercent / 100)))
                            color: root.batteryCharging
                                ? "#30D158"
                                : (root.batteryPercent <= 18 ? "#FF453A" : Qt.rgba(1, 1, 1, 0.96))
                        }

                        // Charging lightning bolt overlay inside capsule
                        Image {
                            visible: root.batteryCharging
                            anchors.centerIn: parent
                            width: 9 * root.s
                            height: 10 * root.s
                            source: root.svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 12 16'><path d='M7.2 0.8L1.6 8.8H5.8L4.6 15.2L10.4 7.0H6.2Z' fill='#FFFFFF' stroke='#102418' stroke-width='0.9' stroke-linejoin='round'/></svg>")
                            sourceSize.width: Math.round(18 * root.s)
                            sourceSize.height: Math.round(20 * root.s)
                        }
                    }

                    // Positive terminal nub
                    Rectangle {
                        x: batBody.width + 1 * root.s
                        anchors.verticalCenter: batBody.verticalCenter
                        width: 2 * root.s
                        height: 4.5 * root.s
                        radius: 1 * root.s
                        color: Qt.rgba(1, 1, 1, 0.65)
                    }
                }
            }
        }
    }

    // ── Upper-Center macOS Sonoma / Sequoia / Tahoe Lock Clock Block ──
    Item {
        id: heroClockBlock
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(parent.height * 0.088)
        width: Math.max(dateLine.implicitWidth, clockDigitsBox.width)
        height: dateLine.implicitHeight + clockDigitsBox.height - 20 * root.s
        opacity: root.unlockFading ? 0.0 : root.revealProgress
        scale: root.unlockFading ? 0.96 : 1.0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

        // Date directly above hero clock
        Text {
            id: dateLine
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            text: root.formattedClockDate()
            font.family: root.resolveUiFamily(600)
            font.pixelSize: Math.round(22 * root.s)
            font.weight: Font.DemiBold
            font.letterSpacing: -0.2 * root.s
            color: Qt.rgba(root.lockClockTint.r, root.lockClockTint.g, root.lockClockTint.b, 0.92)
            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: Qt.rgba(0, 0, 0, 0.40)
                shadowBlur: 0.45
                shadowVerticalOffset: 2 * root.s
            }
        }

        // Hero clock digits container (supports macOS Tahoe Liquid Glass refraction & Solid vibrancy)
        Item {
            id: clockDigitsBox
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: dateLine.bottom
            anchors.topMargin: -22 * root.s
            width: Math.max(260 * root.s, clockTextMetrics.implicitWidth + 24 * root.s)
            height: clockTextMetrics.implicitHeight

            readonly property string clockString: root.formattedClockTime()
            readonly property string clockFamily: root.resolveClockFamily(root.lockClockFont, root.lockClockWeight)
            readonly property int clockPx: Math.round(122 * root.s)
            readonly property bool isGlass: root.lockClockMaterial !== "solid"

            // Offscreen reference text for geometry and mask clipping
            Text {
                id: clockTextMetrics
                anchors.centerIn: parent
                text: clockDigitsBox.clockString
                font.family: clockDigitsBox.clockFamily
                font.pixelSize: clockDigitsBox.clockPx
                font.weight: Math.max(100, Math.min(900, root.lockClockWeight))
                font.variableAxes: ({ "wght": Math.max(100, Math.min(900, root.lockClockWeight)) })
                font.letterSpacing: -2.2 * root.s
                color: "#FFFFFF"
                visible: false
            }

            ShaderEffectSource {
                id: clockMaskSrc
                sourceItem: clockTextMetrics
                hideSource: true
                live: true
            }

            // 1. Soft ambient depth shadow behind glyphs
            Text {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 3 * root.s
                text: clockDigitsBox.clockString
                font: clockTextMetrics.font
                color: Qt.rgba(0, 0, 0, 0.22)
                layer.enabled: true
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blur: 0.50
                    blurMax: 22
                }
            }

            // 2. Live refracted & frosted wallpaper inside glyphs (Liquid Glass core)
            ShaderEffectSource {
                id: clockBackdropSrc
                sourceItem: wallpaperLayer
                sourceRect: Qt.rect(
                    Math.max(0, heroClockBlock.x + clockDigitsBox.x),
                    Math.max(0, heroClockBlock.y + clockDigitsBox.y),
                    clockDigitsBox.width,
                    clockDigitsBox.height
                )
                live: true
                visible: false
            }

            MultiEffect {
                anchors.fill: parent
                visible: clockDigitsBox.isGlass
                source: clockBackdropSrc
                blurEnabled: true
                blur: 0.30 + root.lockClockIntensity * 0.50
                blurMax: 38
                brightness: 0.28 + root.lockClockIntensity * 0.14
                saturation: 0.30
                maskEnabled: true
                maskSource: clockMaskSrc
                maskThresholdMin: 0.35
                maskSpreadAtMin: 0.45
            }

            // 3. Primary vibrancy tint fill (clean edges without ghosting)
            Text {
                anchors.centerIn: parent
                text: clockDigitsBox.clockString
                font: clockTextMetrics.font
                color: {
                    var a = clockDigitsBox.isGlass
                        ? (0.28 + root.lockClockIntensity * 0.44)
                        : (0.50 + root.lockClockIntensity * 0.44);
                    return Qt.rgba(root.lockClockTint.r, root.lockClockTint.g, root.lockClockTint.b, a);
                }
            }
        }
    }

    // ── Expanded Center Artwork Card (only when user expands Now Playing) ──
    Item {
        id: expandedMediaCard
        readonly property bool shown: root.hasMedia && root.expandedArtwork && !root.unlockFading
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: 10 * root.s
        width: 280 * root.s
        height: 280 * root.s
        visible: opacity > 0.01
        opacity: shown ? 1.0 : 0.0
        scale: shown ? 1.0 : 0.90
        Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

        Item {
            id: expandedArtMask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            Rectangle { anchors.fill: parent; radius: 26 * root.s; color: "black" }
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 12 * root.s
            width: parent.width
            height: parent.height
            radius: 26 * root.s
            color: Qt.rgba(0, 0, 0, 0.44)
            layer.enabled: true
            layer.effect: MultiEffect { blurEnabled: true; blur: 0.85; blurMax: 42 }
        }
        Rectangle {
            anchors.fill: parent
            radius: 26 * root.s
            color: Qt.rgba(1, 1, 1, 0.14)
        }
        Image {
            id: expandedArtImg
            anchors.fill: parent
            source: (root.activePlayer && root.activePlayer.trackArtUrl) ? root.activePlayer.trackArtUrl : ""
            fillMode: Image.PreserveAspectCrop
            smooth: true
            asynchronous: true
            layer.enabled: true
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: expandedArtMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.expandedArtwork = false
        }
    }

    // ── Lower-Middle Area: Unread Notifications + Compact Now Playing Glass Pill ──
    Column {
        id: middleCardsCol
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: loginCluster.top
        anchors.bottomMargin: 24 * root.s
        spacing: 10 * root.s
        width: 344 * root.s
        opacity: root.unlockFading ? 0.0 : root.revealProgress
        Behavior on opacity { NumberAnimation { duration: 200 } }

        // Privacy-safe unread notification deck (~/.cache/macshell/lock-notifs.json)
        // Collapsed cleanly into a stacked macOS deck by default; tap to expand
        Item {
            visible: !root.expandedArtwork && root.lockNotifs.length > 0 && !root.notifsExpanded
            width: middleCardsCol.width
            height: root.lockNotifs.length > 1 ? 62 * root.s : 54 * root.s

            // Stacked deck peek card underneath when multiple notifications exist
            Rectangle {
                visible: root.lockNotifs.length > 1
                anchors.horizontalCenter: parent.horizontalCenter
                y: 8 * root.s
                width: parent.width - 22 * root.s
                height: 52 * root.s
                radius: 16 * root.s
                color: Qt.rgba(0.10, 0.11, 0.14, 0.28)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.18)
            }

            Rectangle {
                id: topNotifCard
                readonly property var itemData: root.lockNotifs.length > 0 ? root.lockNotifs[0] : ({})
                readonly property string rawIcon: itemData.icon || ""
                width: parent.width
                height: 54 * root.s
                radius: 17 * root.s
                color: Qt.rgba(0.11, 0.12, 0.16, 0.42)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.26)

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 13 * root.s
                    anchors.rightMargin: 14 * root.s
                    spacing: 11 * root.s

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 32 * root.s
                        height: 32 * root.s
                        radius: 9 * root.s
                        color: Qt.rgba(1, 1, 1, 0.16)
                        Image {
                            anchors.centerIn: parent
                            width: 19 * root.s
                            height: 19 * root.s
                            source: root.notifIconUrl(topNotifCard.rawIcon)
                            smooth: true
                            mipmap: true
                        }
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 54 * root.s
                        spacing: 1 * root.s
                        Row {
                            width: parent.width
                            Text {
                                width: parent.width - deckTimeLbl.implicitWidth - 8 * root.s
                                text: topNotifCard.itemData.app || "Notification"
                                elide: Text.ElideRight
                                font.family: root.resolveUiFamily(600)
                                font.pixelSize: 12.5 * root.s
                                font.weight: Font.DemiBold
                                color: "#FFFFFF"
                            }
                            Text {
                                id: deckTimeLbl
                                text: root.formatNotifTime(topNotifCard.itemData.time)
                                font.family: root.resolveUiFamily(400)
                                font.pixelSize: 11 * root.s
                                color: Qt.rgba(1, 1, 1, 0.68)
                            }
                        }
                        Text {
                            text: root.lockNotifs.length > 1
                                ? (root.lockNotifs.length + " notifications")
                                : "Notification"
                            font.family: root.resolveUiFamily(400)
                            font.pixelSize: 11.5 * root.s
                            color: Qt.rgba(1, 1, 1, 0.80)
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.lockNotifs.length > 1) root.notifsExpanded = true
                }
            }
        }

        Repeater {
            model: (!root.expandedArtwork && root.notifsExpanded) ? root.lockNotifs : []
            delegate: Rectangle {
                required property var modelData
                readonly property string rawIcon: modelData.icon || ""
                width: middleCardsCol.width
                height: 52 * root.s
                radius: 16 * root.s
                color: Qt.rgba(0.11, 0.12, 0.16, 0.44)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.24)

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: 13 * root.s
                    anchors.rightMargin: 14 * root.s
                    spacing: 11 * root.s

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 30 * root.s
                        height: 30 * root.s
                        radius: 8 * root.s
                        color: Qt.rgba(1, 1, 1, 0.16)
                        Image {
                            anchors.centerIn: parent
                            width: 18 * root.s
                            height: 18 * root.s
                            source: root.notifIconUrl(rawIcon)
                            smooth: true
                            mipmap: true
                        }
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 52 * root.s
                        spacing: 1 * root.s
                        Row {
                            width: parent.width
                            Text {
                                width: parent.width - timeLbl.implicitWidth - 8 * root.s
                                text: modelData.app || "Notification"
                                elide: Text.ElideRight
                                font.family: root.resolveUiFamily(600)
                                font.pixelSize: 12.5 * root.s
                                font.weight: Font.DemiBold
                                color: "#FFFFFF"
                            }
                            Text {
                                id: timeLbl
                                text: root.formatNotifTime(modelData.time)
                                font.family: root.resolveUiFamily(400)
                                font.pixelSize: 11 * root.s
                                color: Qt.rgba(1, 1, 1, 0.68)
                            }
                        }
                        Text {
                            text: "Notification"
                            font.family: root.resolveUiFamily(400)
                            font.pixelSize: 11.5 * root.s
                            color: Qt.rgba(1, 1, 1, 0.78)
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.notifsExpanded = false
                }
            }
        }

        // Compact macOS Lock Screen Now Playing Liquid Glass Pill
        Item {
            id: mediaPill
            visible: root.hasMedia
            width: middleCardsCol.width
            height: 70 * root.s

            Item {
                id: mediaPillMask
                anchors.fill: parent
                visible: false
                layer.enabled: true
                Rectangle { anchors.fill: parent; radius: 20 * root.s; color: "black" }
            }
            ShaderEffectSource {
                id: mediaBackdropSrc
                sourceItem: wallpaperLayer
                sourceRect: Qt.rect(
                    Math.max(0, middleCardsCol.x),
                    Math.max(0, middleCardsCol.y + mediaPill.y),
                    mediaPill.width,
                    mediaPill.height
                )
                live: true
                visible: false
            }
            MultiEffect {
                anchors.fill: parent
                source: mediaBackdropSrc
                blurEnabled: true
                blur: 0.95
                blurMax: 44
                brightness: -0.10
                maskEnabled: true
                maskSource: mediaPillMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }
            Rectangle {
                anchors.fill: parent
                radius: 20 * root.s
                color: Qt.rgba(0.12, 0.13, 0.16, 0.36)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.28)
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: 12 * root.s
                anchors.rightMargin: 14 * root.s
                spacing: 12 * root.s

                // Clickable Album Cover Art
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 46 * root.s
                    height: 46 * root.s

                    Item {
                        id: miniArtMask
                        anchors.fill: parent
                        visible: false
                        layer.enabled: true
                        Rectangle { anchors.fill: parent; radius: 10 * root.s; color: "black" }
                    }
                    Rectangle {
                        anchors.fill: parent
                        radius: 10 * root.s
                        color: Qt.rgba(1, 1, 1, 0.14)
                    }
                    Image {
                        id: miniArtImg
                        anchors.fill: parent
                        opacity: (root.activePlayer && root.activePlayer.trackArtUrl || "").length > 0 && status === Image.Ready ? 1.0 : 0.0
                        source: (root.activePlayer && root.activePlayer.trackArtUrl) ? root.activePlayer.trackArtUrl : ""
                        fillMode: Image.PreserveAspectCrop
                        smooth: true
                        layer.enabled: true
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: miniArtMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1.0
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.activePlayer && (root.activePlayer.trackArtUrl || "").length > 0) root.expandedArtwork = !root.expandedArtwork
                    }
                }

                // Track Title & Artist
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 154 * root.s
                    spacing: 2 * root.s
                    Text {
                        width: parent.width
                        text: (root.activePlayer && root.activePlayer.trackTitle) ? root.activePlayer.trackTitle : "Now Playing"
                        elide: Text.ElideRight
                        font.family: root.resolveUiFamily(600)
                        font.pixelSize: 13 * root.s
                        font.weight: Font.DemiBold
                        color: "#FFFFFF"
                    }
                    Text {
                        width: parent.width
                        text: (root.activePlayer && root.activePlayer.trackArtist) ? root.activePlayer.trackArtist : ""
                        visible: text.length > 0
                        elide: Text.ElideRight
                        font.family: root.resolveUiFamily(400)
                        font.pixelSize: 11.5 * root.s
                        color: Qt.rgba(1, 1, 1, 0.72)
                    }
                }

                // Transport buttons: Previous, Play/Pause, Next
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6 * root.s

                    Item {
                        width: 28 * root.s; height: 28 * root.s
                        Image {
                            anchors.centerIn: parent
                            width: 14 * root.s; height: 14 * root.s
                            source: root.svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M11 19V5l-9 7 9 7zm11 0V5l-9 7 9 7z' fill='#FFFFFF'/></svg>")
                            opacity: prevMa.pressed ? 0.6 : 0.92
                        }
                        MouseArea {
                            id: prevMa
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (root.activePlayer && root.activePlayer.canGoPrevious) root.activePlayer.previous()
                        }
                    }

                    Item {
                        width: 30 * root.s; height: 30 * root.s
                        Image {
                            anchors.centerIn: parent
                            width: 16 * root.s; height: 16 * root.s
                            source: (root.activePlayer && root.activePlayer.isPlaying)
                                ? root.svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><rect x='5' y='4' width='5' height='16' rx='1.5' fill='#FFFFFF'/><rect x='14' y='4' width='5' height='16' rx='1.5' fill='#FFFFFF'/></svg>")
                                : root.svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M7 4.5v15l12.5-7.5L7 4.5z' fill='#FFFFFF'/></svg>")
                            opacity: playMa.pressed ? 0.6 : 0.98
                        }
                        MouseArea {
                            id: playMa
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (root.activePlayer && root.activePlayer.canTogglePlaying) root.activePlayer.togglePlaying()
                        }
                    }

                    Item {
                        width: 28 * root.s; height: 28 * root.s
                        Image {
                            anchors.centerIn: parent
                            width: 14 * root.s; height: 14 * root.s
                            source: root.svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M13 5v14l9-7-9-7zM2 5v14l9-7-9-7z' fill='#FFFFFF'/></svg>")
                            opacity: nextMa.pressed ? 0.6 : 0.92
                        }
                        MouseArea {
                            id: nextMa
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (root.activePlayer && root.activePlayer.canGoNext) root.activePlayer.next()
                        }
                    }
                }
            }
        }
    }

    // ── Bottom-Center Authentic macOS User Login Cluster ──
    Column {
        id: loginCluster
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 82 * root.s
        spacing: 9 * root.s
        opacity: root.unlockFading ? 0.0 : root.revealProgress
        scale: root.unlockFading ? 1.03 : 1.0
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

        // Circular User Avatar (~58px) with soft elevation & hairline ring
        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 58 * root.s
            height: 58 * root.s

            Item {
                id: avatarCircleMask
                anchors.fill: parent
                visible: false
                layer.enabled: true
                Rectangle { anchors.fill: parent; radius: width / 2; color: "black" }
            }

            // Soft circular drop shadow behind avatar (avoids square shadow from unmasked source)
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 3 * root.s
                width: parent.width
                height: parent.height
                radius: width / 2
                color: Qt.rgba(0, 0, 0, 0.34)
                layer.enabled: true
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blur: 0.65
                    blurMax: 24
                }
            }

            // Fallback initials avatar
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                visible: root.avatarMissing || avatarImg.status === Image.Error
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#7B8798" }
                    GradientStop { position: 1.0; color: "#4E5766" }
                }
                Text {
                    anchors.centerIn: parent
                    text: root.displayUser.length > 0 ? root.displayUser.charAt(0).toUpperCase() : "U"
                    font.family: root.resolveUiFamily(600)
                    font.pixelSize: 24 * root.s
                    font.weight: Font.DemiBold
                    color: "#FFFFFF"
                }
            }

            Image {
                id: avatarImg
                anchors.fill: parent
                opacity: (!root.avatarMissing && status === Image.Ready) ? 1.0 : 0.0
                source: root.avatarUrl
                sourceSize: Qt.size(Math.round(width * 2), Math.round(height * 2))
                fillMode: Image.PreserveAspectCrop
                smooth: true
                mipmap: true
                asynchronous: true
                onStatusChanged: if (status === Image.Error) root.avatarMissing = true
                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: avatarCircleMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }
            }

            // Delicate outer translucent ring matching macOS avatar frame
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: "transparent"
                border.width: Math.max(1, 1.2 * root.s)
                border.color: Qt.rgba(1, 1, 1, 0.34)
            }
        }

        // User Display Name
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.displayUser
            font.family: root.resolveUiFamily(600)
            font.pixelSize: 15 * root.s
            font.weight: Font.DemiBold
            font.letterSpacing: -0.1 * root.s
            color: "#FFFFFF"
            style: Text.Raised
            styleColor: Qt.rgba(0, 0, 0, 0.42)
        }

        // Animated shake wrapper around the Frosted Password Pill
        Item {
            id: pwdPillWrap
            anchors.horizontalCenter: parent.horizontalCenter
            width: 204 * root.s
            height: 33 * root.s

            Item {
                id: pwdPill
                x: 0
                y: 0
                width: parent.width
                height: parent.height

                Item {
                    id: pwdMaskRect
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    Rectangle { anchors.fill: parent; radius: height / 2; color: "black" }
                }
                ShaderEffectSource {
                    id: pwdBackdropSrc
                    sourceItem: wallpaperLayer
                    sourceRect: Qt.rect(
                        Math.max(0, loginCluster.x + pwdPillWrap.x + pwdPill.x),
                        Math.max(0, loginCluster.y + pwdPillWrap.y + pwdPill.y),
                        pwdPill.width,
                        pwdPill.height
                    )
                    live: true
                    visible: false
                }

                MultiEffect {
                    anchors.fill: parent
                    source: pwdBackdropSrc
                    blurEnabled: true
                    blur: 0.95
                    blurMax: 38
                    brightness: 0.08
                    maskEnabled: true
                    maskSource: pwdMaskRect
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }

                Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    color: root.authHint.length > 0
                        ? Qt.rgba(0.55, 0.14, 0.16, 0.36)
                        : Qt.rgba(1, 1, 1, pwd.activeFocus ? 0.23 : 0.18)
                    border.width: Math.max(1, 1.0 * root.s)
                    border.color: root.authHint.length > 0
                        ? Qt.rgba(1, 0.42, 0.42, 0.65)
                        : Qt.rgba(1, 1, 1, pwd.activeFocus ? 0.48 : 0.32)
                    Behavior on color { ColorAnimation { duration: 150 } }
                    Behavior on border.color { ColorAnimation { duration: 150 } }
                }

                // Centered "Enter Password" placeholder visible until typing starts (1:1 macOS)
                Text {
                    anchors.centerIn: parent
                    visible: pwd.text.length === 0
                    text: root.verifying ? "Unlocking…" : "Enter Password"
                    font.family: root.resolveUiFamily(500)
                    font.pixelSize: 12.5 * root.s
                    font.weight: Font.Medium
                    color: Qt.rgba(1, 1, 1, 0.72)
                }

                TextInput {
                    id: pwd
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: (pwd.text.length > 0 || root.capsActive) ? 28 * root.s : 14 * root.s
                    anchors.right: parent.right
                    anchors.rightMargin: (pwd.text.length > 0 ? 30 * root.s : 14 * root.s) + (root.capsActive ? 22 * root.s : 0)
                    echoMode: TextInput.Password
                    passwordCharacter: "•"
                    passwordMaskDelay: 0
                    color: "#FFFFFF"
                    selectionColor: Qt.rgba(1, 1, 1, 0.35)
                    cursorVisible: pwd.text.length > 0 && pwd.activeFocus && !root.verifying
                    cursorDelegate: Rectangle {
                        width: pwd.text.length > 0 ? 1.5 * root.s : 0
                        color: Qt.rgba(1, 1, 1, 0.90)
                        opacity: (pwd.text.length > 0 && pwd.cursorVisible) ? 1.0 : 0.0
                    }
                    horizontalAlignment: TextInput.AlignHCenter
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: root.resolveUiFamily(500)
                    font.pixelSize: 15 * root.s
                    font.letterSpacing: 1.2 * root.s
                    enabled: !root.verifying
                    focus: true

                    Keys.onPressed: function (ev) {
                        if (ev.key === Qt.Key_CapsLock)
                            root.localCapsLock = !root.localCapsLock;
                        if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) {
                            ev.accepted = true;
                            root.submitPassword();
                        } else if (ev.key === Qt.Key_Escape) {
                            ev.accepted = true;
                            pwd.text = "";
                            root.authHint = "";
                        }
                    }
                }

                // Right-side Caps Lock glyph badge
                Rectangle {
                    id: capsBadge
                    visible: root.capsActive
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: submitBtn.visible ? submitBtn.left : parent.right
                    anchors.rightMargin: submitBtn.visible ? 4 * root.s : 6 * root.s
                    width: 18 * root.s
                    height: 18 * root.s
                    radius: 9 * root.s
                    color: Qt.rgba(1, 1, 1, 0.22)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.36)

                    Image {
                        anchors.centerIn: parent
                        width: 10 * root.s
                        height: 10 * root.s
                        source: root.svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path d='M8 2L2.5 8h3.2v3.5h4.6V8h3.2L8 2zM4 13h8v1.5H4V13z' fill='#FFFFFF'/></svg>")
                    }
                }

                // Right circular submit arrow button (appears as soon as user types)
                Rectangle {
                    id: submitBtn
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: 5 * root.s
                    width: 23 * root.s
                    height: 23 * root.s
                    radius: width / 2
                    readonly property bool shown: pwd.text.length > 0 && !root.verifying
                    visible: opacity > 0.01
                    opacity: shown ? 1.0 : 0.0
                    scale: shown ? 1.0 : 0.72
                    color: submitMa.containsMouse ? Qt.rgba(1, 1, 1, 0.38) : Qt.rgba(1, 1, 1, 0.24)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.35)
                    Behavior on opacity { NumberAnimation { duration: 140 } }
                    Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }

                    Image {
                        anchors.centerIn: parent
                        width: 12 * root.s
                        height: 12 * root.s
                        source: root.svgUri("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path d='M3 8h9m0 0L8.2 4.2M12 8l-3.8 3.8' stroke='#FFFFFF' stroke-width='1.9' stroke-linecap='round' stroke-linejoin='round' fill='none'/></svg>")
                    }

                    MouseArea {
                        id: submitMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.submitPassword()
                    }
                }
            }
        }

        // Micro caption below password pill
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: {
                if (root.verifying) return "Checking password…";
                if (root.authHint.length > 0) return root.authHint;
                if (root.hasFingerprint) return "Touch ID or Enter Password";
                return "Your password is required to unlock";
            }
            font.family: root.resolveUiFamily(500)
            font.pixelSize: 11.5 * root.s
            font.weight: Font.Medium
            color: root.authHint.length > 0 ? "#FFD2D0" : Qt.rgba(1, 1, 1, 0.78)
            style: Text.Raised
            styleColor: Qt.rgba(0, 0, 0, 0.38)
        }
    }

    // ── Bottom-Center Subtle macOS Power Controls (Sleep · Restart · Shut Down) ──
    Row {
        id: powerActionsRow
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 18 * root.s
        spacing: 22 * root.s
        opacity: root.unlockFading ? 0.0 : (powerHoverHandler.hovered ? 1.0 : 0.72) * root.revealProgress
        Behavior on opacity { NumberAnimation { duration: 180 } }

        HoverHandler { id: powerHoverHandler }

        Repeater {
            model: [
                {
                    id: "suspend",
                    label: "Sleep",
                    svg: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M20.2 14.9A8.5 8.5 0 0 1 9.1 3.8a8.5 8.5 0 1 0 11.1 11.1z' fill='none' stroke='#FFFFFF' stroke-width='1.9' stroke-linecap='round' stroke-linejoin='round'/></svg>"
                },
                {
                    id: "reboot",
                    label: "Restart",
                    svg: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M20 12a8 8 0 1 1-2.34-5.66L20 8.5M20 4v4.5h-4.5' fill='none' stroke='#FFFFFF' stroke-width='1.9' stroke-linecap='round' stroke-linejoin='round'/></svg>"
                },
                {
                    id: "powerOff",
                    label: "Shut Down",
                    svg: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M12 3v8M17.66 6.34a8 8 0 1 1-11.32 0' fill='none' stroke='#FFFFFF' stroke-width='1.9' stroke-linecap='round'/></svg>"
                }
            ]
            delegate: Column {
                required property var modelData
                spacing: 4 * root.s

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 30 * root.s
                    height: 30 * root.s
                    radius: width / 2
                    color: pMa.containsMouse ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(1, 1, 1, 0.16)
                    border.width: 1
                    border.color: Qt.rgba(1, 1, 1, 0.28)
                    scale: pMa.pressed ? 0.92 : 1.0
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on scale { NumberAnimation { duration: 120 } }

                    Image {
                        anchors.centerIn: parent
                        width: 14 * root.s
                        height: 14 * root.s
                        source: root.svgUri(modelData.svg)
                    }

                    MouseArea {
                        id: pMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (modelData.id === "suspend") {
                                if (typeof sddm !== "undefined" && sddm) sddm.suspend();
                            } else {
                                root.confirmPowerAction = modelData.id;
                            }
                        }
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: modelData.label
                    font.family: root.resolveUiFamily(500)
                    font.pixelSize: 10.5 * root.s
                    font.weight: Font.Medium
                    color: Qt.rgba(1, 1, 1, 0.85)
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.38)
                }
            }
        }
    }

    // ── macOS-Style Safe Power Confirmation Overlay (Restart / Shut Down) ──
    Item {
        id: confirmModal
        anchors.fill: parent
        visible: root.confirmPowerAction.length > 0
        z: 50

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.36)
            MouseArea { anchors.fill: parent; onClicked: root.confirmPowerAction = "" }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 310 * root.s
            height: confirmCol.implicitHeight + 36 * root.s
            radius: 20 * root.s
            color: Qt.rgba(0.14, 0.15, 0.18, 0.86)
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.24)

            Column {
                id: confirmCol
                anchors.centerIn: parent
                width: parent.width - 36 * root.s
                spacing: 14 * root.s

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.confirmPowerAction === "reboot"
                        ? "Are you sure you want to restart now?"
                        : "Are you sure you want to shut down now?"
                    wrapMode: Text.WordWrap
                    font.family: root.resolveUiFamily(600)
                    font.pixelSize: 14 * root.s
                    font.weight: Font.DemiBold
                    color: "#FFFFFF"
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 10 * root.s

                    Rectangle {
                        width: 124 * root.s
                        height: 30 * root.s
                        radius: 15 * root.s
                        color: cancelMa.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.14)
                        Text {
                            anchors.centerIn: parent
                            text: "Cancel"
                            font.family: root.resolveUiFamily(500)
                            font.pixelSize: 12.5 * root.s
                            font.weight: Font.Medium
                            color: "#FFFFFF"
                        }
                        MouseArea {
                            id: cancelMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.confirmPowerAction = "";
                                pwd.forceActiveFocus();
                            }
                        }
                    }

                    Rectangle {
                        width: 124 * root.s
                        height: 30 * root.s
                        radius: 15 * root.s
                        color: confirmActMa.containsMouse ? "#0A84FF" : "#007AFF"
                        Text {
                            anchors.centerIn: parent
                            text: root.confirmPowerAction === "reboot" ? "Restart" : "Shut Down"
                            font.family: root.resolveUiFamily(600)
                            font.pixelSize: 12.5 * root.s
                            font.weight: Font.DemiBold
                            color: "#FFFFFF"
                        }
                        MouseArea {
                            id: confirmActMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                var act = root.confirmPowerAction;
                                root.confirmPowerAction = "";
                                if (typeof sddm !== "undefined" && sddm) {
                                    if (act === "reboot") sddm.reboot();
                                    else if (act === "powerOff") sddm.powerOff();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
