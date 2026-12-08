import QtQuick
import QtQuick.Effects

// Pure Qt6 SDDM Greeter twin of macos-tahoe lockscreen (zero Quickshell dependencies)
FocusScope {
    id: root
    width: Screen.width
    height: Screen.height
    focus: true

    onActiveFocusChanged: {
        if (activeFocus && !pwd.activeFocus) {
            pwd.forceActiveFocus();
        }
    }

    function refreshBackdrops() {
        if (typeof clockBackdropSrc !== "undefined") clockBackdropSrc.scheduleUpdate();
        if (typeof pwdBackdropSrc !== "undefined") pwdBackdropSrc.scheduleUpdate();
    }

    onWidthChanged: backdropTimer.restart()
    onHeightChanged: backdropTimer.restart()

    Timer {
        id: backdropTimer
        interval: 120
        repeat: false
        onTriggered: root.refreshBackdrops()
    }

    // Bound automatically by /usr/share/sddm/themes/ryoku/Main.qml host
    property bool clock24h: true
    property var clockLocale: Qt.locale("es_ES")

    readonly property real s: Math.max(0.75, Math.min(1.5, Math.min(width / 1920, height / 1080)))
    readonly property real lockClockIntensity: 0.62
    readonly property int lockClockWeight: 680

    FontLoader { id: fRoundedReg; source: "fonts/OpenRunde-Regular.otf" }
    FontLoader { id: fRoundedSemi; source: "fonts/OpenRunde-Semibold.otf" }
    FontLoader { id: fSfReg; source: "fonts/SF-Pro-Text-Regular.otf" }
    FontLoader { id: fSfMed; source: "fonts/SF-Pro-Text-Medium.otf" }
    FontLoader { id: fSfSemi; source: "fonts/SF-Pro-Text-Semibold.otf" }

    function resolveUiFamily(weight) {
        if (Number(weight) >= 600 && fSfSemi.status === FontLoader.Ready) return fSfSemi.name;
        if (Number(weight) >= 500 && fSfMed.status === FontLoader.Ready) return fSfMed.name;
        if (fSfReg.status === FontLoader.Ready) return fSfReg.name;
        if (Number(weight) >= 600 && fRoundedSemi.status === FontLoader.Ready) return fRoundedSemi.name;
        return fRoundedReg.status === FontLoader.Ready ? fRoundedReg.name : "sans-serif";
    }

    function resolveClockFamily() {
        if (fRoundedSemi.status === FontLoader.Ready) return fRoundedSemi.name;
        if (fRoundedReg.status === FontLoader.Ready) return fRoundedReg.name;
        return resolveUiFamily(600);
    }

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    // Live clock
    property date now: new Date()
    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: root.now = new Date()
    }

    function formattedDate() {
        var loc = Qt.locale("es_ES");
        var txt = loc.toString(root.now, "dddd, d 'de' MMMM");
        return txt.length > 0 ? (txt.charAt(0).toUpperCase() + txt.slice(1)) : txt;
    }

    function formattedClockTime() {
        if (root.clock24h) return Qt.formatTime(root.now, "HH:mm");
        return Qt.formatTime(root.now, "h:mm");
    }

    // SDDM user & session resolution (using SDDM's QAbstractListModel safely)
    readonly property int userIndex: (typeof userModel !== "undefined" && userModel && userModel.lastIndex >= 0)
        ? userModel.lastIndex : 0
    readonly property int sessionIndex: (typeof sessionModel !== "undefined" && sessionModel && sessionModel.lastIndex >= 0)
        ? sessionModel.lastIndex : 0

    ListView {
        id: userHelper
        model: typeof userModel !== "undefined" ? userModel : null
        currentIndex: root.userIndex
        visible: false
        width: 1
        height: 1
        delegate: Item {
            property string uName: (model.realName && String(model.realName).trim().length > 0)
                ? String(model.realName).trim() : (model.name || "")
            property string uLogin: model.name || ""
        }
    }

    readonly property string loginUser: (userHelper.currentItem && userHelper.currentItem.uLogin)
        ? userHelper.currentItem.uLogin
        : ((typeof userModel !== "undefined" && userModel && userModel.lastUser) ? String(userModel.lastUser) : "zsnow")
    readonly property string displayUser: (userHelper.currentItem && userHelper.currentItem.uName)
        ? userHelper.currentItem.uName : loginUser

    property bool verifying: false
    property string authHint: ""
    property bool capsActive: false
    property string confirmPowerAction: ""

    function submitPassword() {
        if (root.verifying) return;
        if (pwd.text.length === 0) {
            shakeAnim.restart();
            return;
        }
        root.verifying = true;
        root.authHint = "";
        if (typeof sddm !== "undefined" && sddm) {
            sddm.login(root.loginUser, pwd.text, root.sessionIndex);
        }
    }

    Connections {
        target: typeof sddm !== "undefined" ? sddm : null
        ignoreUnknownSignals: true
        function onLoginFailed() {
            root.verifying = false;
            root.authHint = "Contraseña incorrecta";
            pwd.text = "";
            shakeAnim.restart();
            pwd.forceActiveFocus();
        }
        function onLoginSucceeded() {
            root.verifying = false;
            root.authHint = "";
        }
    }

    Component.onCompleted: {
        Qt.callLater(function () {
            pwd.forceActiveFocus();
            root.refreshBackdrops();
        });
        backdropTimer.restart();
    }

    // ── Background Wallpaper Layer ──
    Item {
        id: wallpaperLayer
        anchors.fill: parent

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#141926" }
                GradientStop { position: 0.5; color: "#1e273a" }
                GradientStop { position: 1.0; color: "#0f121a" }
            }
        }

        Image {
            id: wallpaperImg
            anchors.fill: parent
            source: Qt.resolvedUrl("wallpaper.jpg")
            fillMode: Image.PreserveAspectCrop
            smooth: true
            asynchronous: false
            visible: status === Image.Ready
            onStatusChanged: {
                if (status === Image.Ready) backdropTimer.restart();
            }
        }

        // Top & bottom subtle contrast vignettes matching macOS Tahoe Lock Screen
        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: parent.height * 0.34
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.32) }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: parent.height * 0.36
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.44) }
            }
        }
    }

    // Clicking anywhere focuses the password input
    MouseArea {
        anchors.fill: parent
        z: 1
        onClicked: pwd.forceActiveFocus()
    }

    // ── Hero Date + macOS Tahoe Liquid Glass Clock ──
    Item {
        id: heroClockBlock
        z: 5
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(parent.height * 0.095)
        width: Math.max(dateLine.implicitWidth, clockDigitsBox.width)
        height: dateLine.implicitHeight + clockDigitsBox.height

        Text {
            id: dateLine
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            text: root.formattedDate()
            font.family: root.resolveUiFamily(600)
            font.pixelSize: Math.round(23 * root.s)
            font.weight: Font.DemiBold
            font.letterSpacing: -0.2 * root.s
            color: Qt.rgba(1, 1, 1, 0.92)
            style: Text.Raised
            styleColor: Qt.rgba(0, 0, 0, 0.35)
        }

        Item {
            id: clockDigitsBox
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: dateLine.bottom
            anchors.topMargin: -16 * root.s
            width: Math.max(260 * root.s, clockTextMetrics.implicitWidth + 24 * root.s)
            height: clockTextMetrics.implicitHeight

            readonly property string clockString: root.formattedClockTime()
            readonly property string clockFamily: root.resolveClockFamily()
            readonly property int clockPx: Math.round(122 * root.s)

            Text {
                id: clockTextMetrics
                anchors.centerIn: parent
                text: clockDigitsBox.clockString
                font.family: clockDigitsBox.clockFamily
                font.pixelSize: clockDigitsBox.clockPx
                font.weight: root.lockClockWeight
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

            // 2. Frosted wallpaper refraction inside glyphs (Liquid Glass clock)
            ShaderEffectSource {
                id: clockBackdropSrc
                sourceItem: wallpaperLayer
                sourceRect: Qt.rect(
                    Math.max(0, heroClockBlock.x + clockDigitsBox.x),
                    Math.max(0, heroClockBlock.y + clockDigitsBox.y),
                    clockDigitsBox.width,
                    clockDigitsBox.height
                )
                live: false
                visible: false
            }

            MultiEffect {
                anchors.fill: parent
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

            // 3. Primary vibrancy tint fill
            Text {
                anchors.centerIn: parent
                text: clockDigitsBox.clockString
                font: clockTextMetrics.font
                color: Qt.rgba(1, 1, 1, 0.28 + root.lockClockIntensity * 0.44)
            }
        }
    }

    // ── Bottom-Center macOS Login Cluster (Avatar + Name + Frosted Password Pill) ──
    Column {
        id: loginCluster
        z: 10
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: powerRow.top
        anchors.bottomMargin: 28 * root.s
        spacing: 10 * root.s

        // Circular User Avatar
        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 56 * root.s
            height: 56 * root.s

            Item {
                id: avatarMask
                anchors.fill: parent
                visible: false
                layer.enabled: true
                Rectangle { anchors.fill: parent; radius: width / 2; color: "black" }
            }

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Qt.rgba(1, 1, 1, 0.20)
                visible: avatarImg.status !== Image.Ready
                Text {
                    anchors.centerIn: parent
                    text: root.displayUser.length > 0 ? root.displayUser.charAt(0).toUpperCase() : "Z"
                    font.family: root.resolveUiFamily(600)
                    font.pixelSize: 24 * root.s
                    font.weight: Font.DemiBold
                    color: "#FFFFFF"
                }
            }

            Image {
                id: avatarImg
                anchors.fill: parent
                source: Qt.resolvedUrl("avatar.png")
                fillMode: Image.PreserveAspectCrop
                smooth: true
                visible: false
            }

            MultiEffect {
                anchors.fill: parent
                visible: avatarImg.status === Image.Ready
                source: avatarImg
                maskEnabled: true
                maskSource: avatarMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: "transparent"
                border.width: Math.max(1, 1.2 * root.s)
                border.color: Qt.rgba(1, 1, 1, 0.36)
            }
        }

        // Display Name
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

        // Frosted Glass Password Pill
        Item {
            id: pwdPillWrap
            anchors.horizontalCenter: parent.horizontalCenter
            width: 214 * root.s
            height: 34 * root.s

            Item {
                id: pwdPill
                x: 0; y: 0
                width: parent.width
                height: parent.height

                SequentialAnimation {
                    id: shakeAnim
                    NumberAnimation { target: pwdPill; property: "x"; to: -10 * root.s; duration: 55; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: pwdPill; property: "x"; to: 10 * root.s; duration: 55; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: pwdPill; property: "x"; to: -6 * root.s; duration: 50; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: pwdPill; property: "x"; to: 6 * root.s; duration: 50; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: pwdPill; property: "x"; to: 0; duration: 45; easing.type: Easing.OutQuad }
                }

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
                        Math.max(0, loginCluster.x + pwdPillWrap.x),
                        Math.max(0, loginCluster.y + pwdPillWrap.y),
                        pwdPill.width,
                        pwdPill.height
                    )
                    live: false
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

                Text {
                    anchors.centerIn: parent
                    visible: pwd.text.length === 0
                    text: root.verifying ? "Desbloqueando…" : "Introduce tu contraseña"
                    font.family: root.resolveUiFamily(500)
                    font.pixelSize: 12.5 * root.s
                    font.weight: Font.Medium
                    color: Qt.rgba(1, 1, 1, 0.75)
                }

                TextInput {
                    id: pwd
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: pwd.text.length > 0 ? 28 * root.s : 14 * root.s
                    anchors.right: parent.right
                    anchors.rightMargin: pwd.text.length > 0 ? 30 * root.s : 14 * root.s
                    echoMode: TextInput.Password
                    passwordCharacter: "•"
                    passwordMaskDelay: 0
                    color: "#FFFFFF"
                    selectionColor: Qt.rgba(1, 1, 1, 0.35)
                    cursorVisible: pwd.text.length > 0 && pwd.activeFocus && !root.verifying
                    horizontalAlignment: TextInput.AlignHCenter
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: root.resolveUiFamily(500)
                    font.pixelSize: 15 * root.s
                    font.letterSpacing: 1.2 * root.s
                    enabled: !root.verifying
                    focus: true

                    Keys.onPressed: function (ev) {
                        if (ev.key === Qt.Key_CapsLock)
                            root.capsActive = !root.capsActive;
                        if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) {
                            ev.accepted = true;
                            root.submitPassword();
                        } else if (ev.key === Qt.Key_Escape) {
                            ev.accepted = true;
                            if (root.confirmPowerAction.length > 0) {
                                root.confirmPowerAction = "";
                            } else {
                                pwd.text = "";
                                root.authHint = "";
                            }
                        }
                    }
                }

                Rectangle {
                    id: submitBtn
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: 5 * root.s
                    width: 24 * root.s
                    height: 24 * root.s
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

        // Error hint
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: root.authHint.length > 0
            text: root.authHint
            font.family: root.resolveUiFamily(500)
            font.pixelSize: 12 * root.s
            font.weight: Font.Medium
            color: "#FF6961"
            style: Text.Raised
            styleColor: Qt.rgba(0, 0, 0, 0.45)
        }
    }

    // ── Bottom Power Actions (Sleep / Restart / Shut Down) ──
    Row {
        id: powerRow
        z: 10
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 28 * root.s
        spacing: 28 * root.s

        Repeater {
            model: [
                {
                    id: "suspend",
                    label: "Reposo",
                    svg: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M20.2 14.9A8.5 8.5 0 0 1 9.1 3.8a8.5 8.5 0 1 0 11.1 11.1z' fill='none' stroke='#FFFFFF' stroke-width='1.9' stroke-linecap='round' stroke-linejoin='round'/></svg>"
                },
                {
                    id: "reboot",
                    label: "Reiniciar",
                    svg: "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24'><path d='M20 12a8 8 0 1 1-2.34-5.66L20 8.5M20 4v4.5h-4.5' fill='none' stroke='#FFFFFF' stroke-width='1.9' stroke-linecap='round' stroke-linejoin='round'/></svg>"
                },
                {
                    id: "powerOff",
                    label: "Apagar",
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

    // ── Power Confirmation Modal ──
    Item {
        id: confirmModal
        anchors.fill: parent
        visible: root.confirmPowerAction.length > 0
        z: 50

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.38)
            MouseArea { anchors.fill: parent; onClicked: root.confirmPowerAction = "" }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 310 * root.s
            height: confirmCol.implicitHeight + 36 * root.s
            radius: 20 * root.s
            color: Qt.rgba(0.14, 0.15, 0.18, 0.88)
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
                        ? "¿Seguro que quieres reiniciar ahora?"
                        : "¿Seguro que quieres apagar el equipo?"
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
                            text: "Cancelar"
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
                            onClicked: { root.confirmPowerAction = ""; pwd.forceActiveFocus(); }
                        }
                    }

                    Rectangle {
                        width: 124 * root.s
                        height: 30 * root.s
                        radius: 15 * root.s
                        color: confirmActMa.containsMouse ? "#0A84FF" : "#007AFF"
                        Text {
                            anchors.centerIn: parent
                            text: root.confirmPowerAction === "reboot" ? "Reiniciar" : "Apagar"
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
