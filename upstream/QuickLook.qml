import QtQuick
import QtQuick.Controls
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "." as MacParts

Scope {
    id: ql

    property var hub: null
    property var bar: null
    property var macWm: null

    property bool shown: false
    property bool loading: false
    property string currentPath: ""
    property var fileList: []
    property int fileIndex: -1
    property var meta: null
    property int pdfPage: 1
    property real zoomFactor: 1.0
    property string copiedBadge: ""

    readonly property bool dark: bar ? bar.panelDarkMode : true
    readonly property color accent: bar ? bar.accent : "#0A84FF"
    readonly property string fam: bar ? bar.fontFamily : "Open Runde"
    readonly property color fg: dark ? "#FFFFFF" : "#111111"
    readonly property color fg2: dark ? Qt.rgba(1, 1, 1, 0.68) : Qt.rgba(0, 0, 0, 0.60)
    readonly property color fg3: dark ? Qt.rgba(1, 1, 1, 0.44) : Qt.rgba(0, 0, 0, 0.40)
    readonly property color sep: dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.10)
    readonly property color pillBg: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06)
    readonly property color pillHover: dark ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(0, 0, 0, 0.12)

    readonly property string inspectScript: decodeURIComponent(
        Qt.resolvedUrl("quicklook-inspect.py").toString().replace(/^file:\/\//, ""))

    readonly property var targetScreen: {
        var list = Quickshell.screens;
        if (macWm && macWm.focusedMonitor && macWm.focusedMonitor.name) {
            var fn = String(macWm.focusedMonitor.name);
            for (var i = 0; i < list.length; i++) {
                if (list[i].name === fn) return list[i];
            }
        }
        return Quickshell.primaryScreen ?? (list.length > 0 ? list[0] : null);
    }

    function fWeight(w) {
        if (bar && typeof bar.fontForWeight === "function") return bar.fontForWeight(w, fam);
        return fam;
    }

    function fileUrl(p) {
        if (!p) return "";
        var s = String(p);
        if (s.indexOf("file://") === 0) return s;
        return "file://" + encodeURI(s).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }

    function normalizePath(p) {
        if (!p) return "";
        var s = String(p).trim();
        if (s.indexOf("file://") === 0) s = decodeURIComponent(s.replace(/^file:\/\//, ""));
        return s;
    }

    function stopMedia() {
        if (videoPlayer.playbackState !== MediaPlayer.StoppedState) videoPlayer.stop();
        if (audioPlayer.playbackState !== MediaPlayer.StoppedState) audioPlayer.stop();
    }

    function open(path) {
        var clean = normalizePath(path);
        if (clean === "") return;
        stopMedia();
        meta = null;
        currentPath = clean;
        fileList = [];
        fileIndex = -1;
        pdfPage = 1;
        zoomFactor = 1.0;
        copiedBadge = "";
        shown = true;
        runInspect(clean, 1, true);
    }

    function toggle(path) {
        var clean = normalizePath(path);
        if (shown && (clean === "" || clean === currentPath)) {
            close();
            return;
        }
        if (clean !== "") open(clean);
    }

    function openList(paths, index) {
        var arr = Array.isArray(paths) ? paths.map(normalizePath).filter(function (x) { return x !== ""; }) : [];
        if (arr.length === 0) return;
        var idx = Math.max(0, Math.min(Number(index || 0), arr.length - 1));
        stopMedia();
        meta = null;
        fileList = arr;
        fileIndex = idx;
        currentPath = arr[idx];
        pdfPage = 1;
        zoomFactor = 1.0;
        copiedBadge = "";
        shown = true;
        runInspect(currentPath, 1, false);
    }

    function openListJson(pathsJson, index) {
        try {
            var arr = JSON.parse(String(pathsJson || "[]"));
            openList(arr, index);
        } catch (e) {}
    }

    function close() {
        stopMedia();
        shown = false;
    }

    function stepFile(delta) {
        if (!fileList || fileList.length <= 1 || fileIndex < 0) return;
        var next = (fileIndex + delta + fileList.length) % fileList.length;
        stopMedia();
        meta = null;
        fileIndex = next;
        currentPath = fileList[next];
        pdfPage = 1;
        zoomFactor = 1.0;
        copiedBadge = "";
        runInspect(currentPath, 1, false);
    }

    function stepPdf(delta) {
        if (!meta || meta.kind !== "pdf") return;
        var total = Number(meta.pageCount || 1);
        var next = Math.max(1, Math.min(total, pdfPage + delta));
        if (next === pdfPage) return;
        pdfPage = next;
        runInspect(currentPath, next, false);
    }

    function runInspect(path, page, withSiblings) {
        if (inspectProc.running) inspectProc.running = false;
        loading = true;
        var cmd = ["python3", inspectScript, path, "--page", String(page || 1)];
        if (withSiblings) cmd.push("--siblings");
        inspectProc.command = cmd;
        inspectProc.running = true;
    }

    function openExternally() {
        if (!currentPath) return;
        var p = currentPath;
        close();
        Quickshell.execDetached(["xdg-open", p]);
    }

    function revealParent() {
        if (!meta || !meta.parent) return;
        var dir = meta.parent;
        close();
        Quickshell.execDetached(["xdg-open", dir]);
    }

    function shareAirDrop() {
        if (!currentPath || !bar) return;
        var p = currentPath;
        var sn = targetScreen ? targetScreen.name : "";
        close();
        bar.airdropPendingFiles = [p];
        bar.scanAirdrop();
        bar.airdropUiRequest(sn);
    }

    function copyCurrent() {
        if (!currentPath) return;
        var k = meta ? meta.kind : "";
        var ext = meta ? String(meta.ext || "").toLowerCase() : "";
        if (k === "image" && (ext === "png" || ext === "jpg" || ext === "jpeg" || ext === "webp")) {
            var mime = ext === "png" ? "image/png" : (ext === "webp" ? "image/webp" : "image/jpeg");
            Quickshell.execDetached(["sh", "-c", "wl-copy --type \"$1\" < \"$2\"", "sh", mime, currentPath]);
            showCopied("Image copied");
        } else if (k === "text" && meta && meta.textContent) {
            Quickshell.execDetached(["wl-copy", meta.textContent]);
            showCopied("Text copied");
        } else {
            Quickshell.execDetached(["wl-copy", currentPath]);
            showCopied("Path copied");
        }
    }

    function showCopied(label) {
        copiedBadge = label;
        copiedTimer.restart();
    }

    function fmtTime(ms) {
        var s = Math.max(0, Math.floor(Number(ms || 0) / 1000));
        var m = Math.floor(s / 60);
        var rem = s % 60;
        return m + ":" + (rem < 10 ? "0" : "") + rem;
    }

    Timer { id: copiedTimer; interval: 1800; onTriggered: ql.copiedBadge = "" }

    Process {
        id: inspectProc
        stdout: StdioCollector {
            onStreamFinished: {
                ql.loading = false;
                try {
                    var res = JSON.parse(text);
                    ql.meta = res;
                    if (res && Array.isArray(res.siblings) && res.siblings.length > 0 && ql.fileList.length === 0) {
                        ql.fileList = res.siblings;
                        ql.fileIndex = Number(res.siblingIndex >= 0 ? res.siblingIndex : 0);
                    }
                    if (res && res.ok) {
                        if (res.kind === "video") {
                            videoPlayer.source = ql.fileUrl(res.path);
                            videoPlayer.play();
                        } else if (res.kind === "audio") {
                            audioPlayer.source = ql.fileUrl(res.path);
                            audioPlayer.play();
                        }
                    }
                } catch (e) {
                    ql.meta = { ok: false, error: "Could not inspect file", path: ql.currentPath, name: ql.currentPath };
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                if (text.trim() !== "") console.warn("[quicklook]", text.trim());
            }
        }
    }

    MediaPlayer {
        id: videoPlayer
        audioOutput: AudioOutput { id: videoAudio }
        videoOutput: videoSurface
    }

    MediaPlayer {
        id: audioPlayer
        audioOutput: AudioOutput { id: audioAudio }
    }

    PanelWindow {
        id: win
        screen: ql.targetScreen
        readonly property bool openish: ql.shown || card.vis > 0.004
        visible: openish
        anchors { left: true; right: true; top: true; bottom: true }
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "macquicklook"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: ql.shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        mask: Region { item: win.openish ? rootArea : emptyMask }
        Item { id: emptyMask; width: 0; height: 0 }

        Item {
            id: rootArea
            anchors.fill: parent
            focus: ql.shown

            Keys.onPressed: ev => {
                var k = ev.key;
                if (k === Qt.Key_Escape || k === Qt.Key_Space) {
                    ql.close();
                    ev.accepted = true;
                } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                    ql.openExternally();
                    ev.accepted = true;
                } else if (k === Qt.Key_Left) {
                    if (ql.fileList.length > 1) ql.stepFile(-1);
                    else ql.stepPdf(-1);
                    ev.accepted = true;
                } else if (k === Qt.Key_Right) {
                    if (ql.fileList.length > 1) ql.stepFile(1);
                    else ql.stepPdf(1);
                    ev.accepted = true;
                } else if (k === Qt.Key_PageUp || k === Qt.Key_BracketLeft) {
                    ql.stepPdf(-1);
                    ev.accepted = true;
                } else if (k === Qt.Key_PageDown || k === Qt.Key_BracketRight) {
                    ql.stepPdf(1);
                    ev.accepted = true;
                } else if (k === Qt.Key_Up && ql.meta && ql.meta.kind === "pdf") {
                    ql.stepPdf(-1);
                    ev.accepted = true;
                } else if (k === Qt.Key_Down && ql.meta && ql.meta.kind === "pdf") {
                    ql.stepPdf(1);
                    ev.accepted = true;
                } else if (k === Qt.Key_K) {
                    if (ql.meta && ql.meta.kind === "video") {
                        if (videoPlayer.playbackState === MediaPlayer.PlayingState) videoPlayer.pause();
                        else videoPlayer.play();
                        ev.accepted = true;
                    } else if (ql.meta && ql.meta.kind === "audio") {
                        if (audioPlayer.playbackState === MediaPlayer.PlayingState) audioPlayer.pause();
                        else audioPlayer.play();
                        ev.accepted = true;
                    }
                } else if (k === Qt.Key_Plus || k === Qt.Key_Equal) {
                    ql.zoomFactor = Math.min(3.0, Math.round((ql.zoomFactor + 0.25) * 100) / 100);
                    ev.accepted = true;
                } else if (k === Qt.Key_Minus) {
                    ql.zoomFactor = Math.max(0.5, Math.round((ql.zoomFactor - 0.25) * 100) / 100);
                    ev.accepted = true;
                } else if (k === Qt.Key_0) {
                    ql.zoomFactor = 1.0;
                    ev.accepted = true;
                } else if (k === Qt.Key_Y && (ev.modifiers & Qt.ControlModifier)) {
                    ql.close();
                    ev.accepted = true;
                }
            }

            // Subtle backdrop scrim; click outside closes Quick Look
            Rectangle {
                anchors.fill: parent
                color: ql.dark ? Qt.rgba(0, 0, 0, 0.36 * card.vis) : Qt.rgba(0, 0, 0, 0.18 * card.vis)
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.AllButtons
                    onPressed: ql.close()
                }
            }

            Item {
                id: card
                property real vis: ql.shown ? 1 : 0
                Behavior on vis { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                readonly property string kind: (ql.meta && ql.meta.kind) ? ql.meta.kind : "binary"

                width: Math.min(880, Math.round(rootArea.width * 0.72))
                height: Math.min(640, Math.round(rootArea.height * 0.76))
                x: Math.round((rootArea.width - width) / 2)
                y: Math.round((rootArea.height - height) / 2)
                opacity: vis
                scale: ql.shown ? 1.0 : 0.96
                transformOrigin: Item.Center
                Behavior on scale { NumberAnimation { duration: 135; easing.type: Easing.OutCubic } }

                // Absorb clicks inside the window
                MouseArea { anchors.fill: parent }

                Rectangle {
                    id: cardBg
                    anchors.fill: parent
                    radius: 18
                    color: ql.dark ? Qt.rgba(0.11, 0.11, 0.13, 0.94) : Qt.rgba(0.96, 0.96, 0.98, 0.95)
                    border.width: 1
                    border.color: ql.dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.14)
                    clip: true

                    // ── Title bar ──
                    Item {
                        id: headerBar
                        x: 0; y: 0; width: parent.width; height: 46

                        Row {
                            id: leftHeader
                            x: 14; anchors.verticalCenter: parent.verticalCenter; spacing: 10

                            // Traffic light close button
                            Rectangle {
                                width: 13; height: 13; radius: 6.5
                                anchors.verticalCenter: parent.verticalCenter
                                color: closeMa.containsMouse ? "#FF6E67" : "#FF5F57"
                                border.width: 0.5; border.color: Qt.rgba(0, 0, 0, 0.25)
                                Text {
                                    visible: closeMa.containsMouse
                                    anchors.centerIn: parent
                                    text: "\u00D7"; font.pixelSize: 10; font.bold: true; color: "#4D0000"
                                }
                                MouseArea { id: closeMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.close() }
                            }

                            // Sibling Prev / Next stepper
                            Row {
                                visible: ql.fileList.length > 1
                                spacing: 4
                                anchors.verticalCenter: parent.verticalCenter
                                Rectangle {
                                    width: 24; height: 24; radius: 7
                                    color: prevMa.containsMouse ? ql.pillHover : ql.pillBg
                                    Text { anchors.centerIn: parent; text: "\u2039"; color: ql.fg; font.pixelSize: 15; font.family: ql.fWeight(Font.Medium) }
                                    MouseArea { id: prevMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.stepFile(-1) }
                                }
                                Rectangle {
                                    width: 24; height: 24; radius: 7
                                    color: nextMa.containsMouse ? ql.pillHover : ql.pillBg
                                    Text { anchors.centerIn: parent; text: "\u203A"; color: ql.fg; font.pixelSize: 15; font.family: ql.fWeight(Font.Medium) }
                                    MouseArea { id: nextMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.stepFile(1) }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: (ql.fileIndex + 1) + "/" + ql.fileList.length
                                    color: ql.fg3; font.pixelSize: 11; font.family: ql.fam
                                }
                            }
                        }

                        // Center filename + metadata
                        Column {
                            anchors.centerIn: parent
                            width: Math.max(120, headerBar.width - leftHeader.width - rightActions.width - 56)
                            spacing: 0
                            Text {
                                width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideMiddle
                                text: (ql.meta && ql.meta.name) ? ql.meta.name : (ql.currentPath ? ql.currentPath.split("/").pop() : "Quick Look")
                                color: ql.fg; font.pixelSize: 13; font.weight: Font.DemiBold; font.family: ql.fWeight(Font.DemiBold)
                            }
                            Text {
                                width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                                text: {
                                    if (ql.copiedBadge !== "") return ql.copiedBadge;
                                    if (ql.loading && !ql.meta) return "Loading\u2026";
                                    if (!ql.meta || !ql.meta.ok) return ql.meta ? (ql.meta.error || "Unavailable") : "";
                                    var parts = [];
                                    if (ql.meta.ext) parts.push(String(ql.meta.ext).toUpperCase());
                                    else if (ql.meta.kind === "dir") parts.push("Folder");
                                    if (ql.meta.width > 0 && ql.meta.height > 0) parts.push(ql.meta.width + "\u00D7" + ql.meta.height);
                                    if (ql.meta.kind === "pdf") parts.push("Page " + ql.meta.page + "/" + ql.meta.pageCount);
                                    if (ql.meta.durationDisplay) parts.push(ql.meta.durationDisplay);
                                    if (ql.meta.sizeDisplay) parts.push(ql.meta.sizeDisplay);
                                    return parts.join(" \u00B7 ");
                                }
                                color: ql.copiedBadge !== "" ? ql.accent : ql.fg2
                                font.pixelSize: 11; font.family: ql.fam
                            }
                        }

                        // Right action buttons
                        Row {
                            id: rightActions
                            anchors.right: parent.right; anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            // AirDrop share
                            Rectangle {
                                visible: ql.bar !== null && ql.meta && ql.meta.ok && card.kind !== "dir"
                                width: 28; height: 26; radius: 7
                                color: adMa.containsMouse ? ql.pillHover : ql.pillBg
                                MacParts.MacGlyph { anchors.centerIn: parent; width: 15; height: 15; kind: "airdrop"; color: ql.fg }
                                MouseArea { id: adMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.shareAirDrop() }
                            }

                            // Copy
                            Rectangle {
                                visible: ql.meta && ql.meta.ok
                                width: cpLbl.implicitWidth + 14; height: 26; radius: 7
                                color: cpMa.containsMouse ? ql.pillHover : ql.pillBg
                                Text { id: cpLbl; anchors.centerIn: parent; text: "Copy"; color: ql.fg; font.pixelSize: 12; font.family: ql.fam }
                                MouseArea { id: cpMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.copyCurrent() }
                            }

                            // Open externally
                            Rectangle {
                                visible: ql.meta && ql.meta.ok
                                width: opLbl.implicitWidth + 16; height: 26; radius: 7
                                color: opMa.containsMouse ? ql.accent : ql.pillBg
                                Text {
                                    id: opLbl; anchors.centerIn: parent; text: "Open \u21B5"
                                    color: opMa.containsMouse ? "white" : ql.fg
                                    font.pixelSize: 12; font.weight: Font.Medium; font.family: ql.fWeight(Font.Medium)
                                }
                                MouseArea { id: opMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.openExternally() }
                            }
                        }

                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: ql.sep }
                    }

                    // ── Content body ──
                    Item {
                        id: body
                        x: 0; y: headerBar.height
                        width: parent.width
                        height: parent.height - headerBar.height

                        // 1. IMAGE PREVIEW (static & animated GIF)
                        Flickable {
                            id: imgFlick
                            visible: ql.meta && ql.meta.ok && card.kind === "image"
                            anchors.fill: parent; anchors.margins: 10
                            clip: true
                            contentWidth: Math.max(width, Math.round(width * ql.zoomFactor))
                            contentHeight: Math.max(height, Math.round(height * ql.zoomFactor))
                            boundsBehavior: Flickable.StopAtBounds

                            Image {
                                visible: !(ql.meta && ql.meta.animated)
                                width: imgFlick.contentWidth; height: imgFlick.contentHeight
                                source: (ql.meta && ql.meta.ok && card.kind === "image" && !ql.meta.animated) ? ql.fileUrl(ql.meta.path) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true; smooth: true; mipmap: true
                            }
                            AnimatedImage {
                                visible: !!(ql.meta && ql.meta.animated)
                                width: imgFlick.contentWidth; height: imgFlick.contentHeight
                                source: (ql.meta && ql.meta.ok && card.kind === "image" && ql.meta.animated) ? ql.fileUrl(ql.meta.path) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true; smooth: true
                            }
                        }

                        // 2. VIDEO PREVIEW
                        Item {
                            visible: ql.meta && ql.meta.ok && card.kind === "video"
                            anchors.fill: parent
                            Rectangle { anchors.fill: parent; color: "#000000" }
                            VideoOutput {
                                id: videoSurface
                                anchors.fill: parent
                                fillMode: VideoOutput.PreserveAspectFit
                            }
                            // Floating macOS playback bar
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom; anchors.bottomMargin: 14
                                width: Math.min(parent.width - 36, 460); height: 42; radius: 21
                                color: Qt.rgba(0.10, 0.10, 0.12, 0.78)
                                border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.18)

                                Row {
                                    anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14; spacing: 10
                                    Rectangle {
                                        width: 26; height: 26; radius: 13; anchors.verticalCenter: parent.verticalCenter
                                        color: vPlayMa.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.10)
                                        Text {
                                            anchors.centerIn: parent
                                            text: videoPlayer.playbackState === MediaPlayer.PlayingState ? "\u275A\u275A" : "\u25B6"
                                            color: "white"; font.pixelSize: 10
                                        }
                                        MouseArea {
                                            id: vPlayMa; anchors.fill: parent; hoverEnabled: true
                                            onClicked: {
                                                if (videoPlayer.playbackState === MediaPlayer.PlayingState) videoPlayer.pause();
                                                else videoPlayer.play();
                                            }
                                        }
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: ql.fmtTime(videoPlayer.position)
                                        color: Qt.rgba(1, 1, 1, 0.85); font.pixelSize: 11; font.family: ql.fam
                                    }
                                    Slider {
                                        id: vSeek
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 150
                                        from: 0; to: Math.max(1, videoPlayer.duration)
                                        value: videoPlayer.position
                                        onMoved: videoPlayer.position = value
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: ql.fmtTime(videoPlayer.duration)
                                        color: Qt.rgba(1, 1, 1, 0.65); font.pixelSize: 11; font.family: ql.fam
                                    }
                                    Rectangle {
                                        width: 26; height: 26; radius: 13; anchors.verticalCenter: parent.verticalCenter
                                        color: vMuteMa.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : "transparent"
                                        MacParts.MacGlyph {
                                            anchors.centerIn: parent; width: 14; height: 14
                                            kind: "speaker"; level: videoAudio.muted ? 0 : 2; color: "white"
                                        }
                                        MouseArea { id: vMuteMa; anchors.fill: parent; hoverEnabled: true; onClicked: videoAudio.muted = !videoAudio.muted }
                                    }
                                }
                            }
                        }

                        // 3. AUDIO PREVIEW
                        Column {
                            visible: ql.meta && ql.meta.ok && card.kind === "audio"
                            anchors.centerIn: parent
                            width: parent.width - 48
                            spacing: 14

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 136; height: 136; radius: 18
                                color: ql.dark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.06)
                                border.width: 1; border.color: ql.sep
                                clip: true
                                Image {
                                    visible: !!(ql.meta && ql.meta.albumArt)
                                    anchors.fill: parent
                                    source: (ql.meta && ql.meta.albumArt) ? ql.fileUrl(ql.meta.albumArt) : ""
                                    fillMode: Image.PreserveAspectCrop; asynchronous: true; smooth: true
                                }
                                Text {
                                    visible: !(ql.meta && ql.meta.albumArt)
                                    anchors.centerIn: parent
                                    text: "\u266B"; font.pixelSize: 48; color: ql.accent
                                }
                            }

                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter; spacing: 10
                                width: Math.min(parent.width, 360)
                                Rectangle {
                                    width: 32; height: 32; radius: 16; anchors.verticalCenter: parent.verticalCenter
                                    color: aPlayMa.containsMouse ? ql.accent : ql.pillBg
                                    Text {
                                        anchors.centerIn: parent
                                        text: audioPlayer.playbackState === MediaPlayer.PlayingState ? "\u275A\u275A" : "\u25B6"
                                        color: aPlayMa.containsMouse ? "white" : ql.fg; font.pixelSize: 11
                                    }
                                    MouseArea {
                                        id: aPlayMa; anchors.fill: parent; hoverEnabled: true
                                        onClicked: {
                                            if (audioPlayer.playbackState === MediaPlayer.PlayingState) audioPlayer.pause();
                                            else audioPlayer.play();
                                        }
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: ql.fmtTime(audioPlayer.position)
                                    color: ql.fg2; font.pixelSize: 11; font.family: ql.fam
                                }
                                Slider {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 128
                                    from: 0; to: Math.max(1, audioPlayer.duration)
                                    value: audioPlayer.position
                                    onMoved: audioPlayer.position = value
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: ql.fmtTime(audioPlayer.duration)
                                    color: ql.fg2; font.pixelSize: 11; font.family: ql.fam
                                }
                            }
                        }

                        // 4. PDF PREVIEW
                        Item {
                            visible: ql.meta && ql.meta.ok && card.kind === "pdf"
                            anchors.fill: parent

                            Flickable {
                                id: pdfFlick
                                anchors.fill: parent; anchors.margins: 12; anchors.bottomMargin: 52
                                clip: true
                                contentWidth: Math.max(width, Math.round(width * ql.zoomFactor))
                                contentHeight: Math.max(height, Math.round(height * ql.zoomFactor))
                                boundsBehavior: Flickable.StopAtBounds

                                Image {
                                    width: pdfFlick.contentWidth; height: pdfFlick.contentHeight
                                    source: (ql.meta && ql.meta.pageImage) ? ql.fileUrl(ql.meta.pageImage) : ""
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true; smooth: true; mipmap: true
                                }
                            }

                            // PDF Page & Zoom bar
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom; anchors.bottomMargin: 10
                                width: pdfBarRow.implicitWidth + 24; height: 34; radius: 17
                                color: ql.dark ? Qt.rgba(0.16, 0.16, 0.18, 0.90) : Qt.rgba(0.98, 0.98, 1.0, 0.92)
                                border.width: 1; border.color: ql.sep

                                Row {
                                    id: pdfBarRow
                                    anchors.centerIn: parent; spacing: 8
                                    Rectangle {
                                        width: 24; height: 24; radius: 12
                                        color: ppMa.containsMouse ? ql.pillHover : "transparent"
                                        Text { anchors.centerIn: parent; text: "\u2039"; color: ql.pdfPage > 1 ? ql.fg : ql.fg3; font.pixelSize: 15 }
                                        MouseArea { id: ppMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.stepPdf(-1) }
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Page " + ql.pdfPage + " / " + (ql.meta ? ql.meta.pageCount : 1)
                                        color: ql.fg; font.pixelSize: 12; font.family: ql.fam
                                    }
                                    Rectangle {
                                        width: 24; height: 24; radius: 12
                                        color: pnMa.containsMouse ? ql.pillHover : "transparent"
                                        Text { anchors.centerIn: parent; text: "\u203A"; color: (ql.meta && ql.pdfPage < ql.meta.pageCount) ? ql.fg : ql.fg3; font.pixelSize: 15 }
                                        MouseArea { id: pnMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.stepPdf(1) }
                                    }
                                    Rectangle { width: 1; height: 16; anchors.verticalCenter: parent.verticalCenter; color: ql.sep }
                                    Rectangle {
                                        width: 24; height: 24; radius: 12
                                        color: zmMa.containsMouse ? ql.pillHover : "transparent"
                                        Text { anchors.centerIn: parent; text: "\u2212"; color: ql.fg; font.pixelSize: 13 }
                                        MouseArea { id: zmMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.zoomFactor = Math.max(0.5, ql.zoomFactor - 0.25) }
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: Math.round(ql.zoomFactor * 100) + "%"
                                        color: ql.fg2; font.pixelSize: 11; font.family: ql.fam
                                    }
                                    Rectangle {
                                        width: 24; height: 24; radius: 12
                                        color: zpMa.containsMouse ? ql.pillHover : "transparent"
                                        Text { anchors.centerIn: parent; text: "+"; color: ql.fg; font.pixelSize: 13 }
                                        MouseArea { id: zpMa; anchors.fill: parent; hoverEnabled: true; onClicked: ql.zoomFactor = Math.min(3.0, ql.zoomFactor + 0.25) }
                                    }
                                }
                            }
                        }

                        // 5. TEXT / CODE PREVIEW
                        Item {
                            visible: ql.meta && ql.meta.ok && card.kind === "text"
                            anchors.fill: parent

                            ScrollView {
                                anchors.fill: parent; anchors.margins: 12; anchors.bottomMargin: (ql.meta && ql.meta.truncated) ? 32 : 12
                                clip: true
                                TextArea {
                                    readOnly: true
                                    selectByMouse: true
                                    wrapMode: TextEdit.Wrap
                                    text: (ql.meta && ql.meta.textContent) ? ql.meta.textContent : ""
                                    color: ql.fg
                                    selectionColor: ql.accent
                                    selectedTextColor: "white"
                                    font.family: "monospace"
                                    font.pixelSize: 13
                                    background: Item {}
                                }
                            }

                            Text {
                                visible: !!(ql.meta && ql.meta.truncated)
                                anchors.bottom: parent.bottom; anchors.bottomMargin: 8; anchors.horizontalCenter: parent.horizontalCenter
                                text: "Preview truncated at 64 KB \u00B7 Press Return to open full file"
                                color: ql.fg3; font.pixelSize: 11; font.family: ql.fam
                            }
                        }

                        // 6. DIRECTORY / ARCHIVE PREVIEW
                        Item {
                            visible: ql.meta && ql.meta.ok && (card.kind === "dir" || card.kind === "archive")
                            anchors.fill: parent

                            ListView {
                                anchors.fill: parent; anchors.margins: 12
                                clip: true; boundsBehavior: Flickable.StopAtBounds
                                model: (ql.meta && ql.meta.entries) ? ql.meta.entries : []
                                delegate: Item {
                                    id: entRow
                                    required property var modelData
                                    width: ListView.view.width; height: 32
                                    Rectangle {
                                        anchors.fill: parent; radius: 8
                                        color: entMa.containsMouse ? ql.pillHover : "transparent"
                                    }
                                    MacParts.MacGlyph {
                                        x: 10; anchors.verticalCenter: parent.verticalCenter
                                        width: 16; height: 16
                                        kind: entRow.modelData.isDir ? "folder" : "doc"
                                        color: entRow.modelData.isDir ? ql.accent : ql.fg2
                                    }
                                    Text {
                                        x: 34; anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 110; elide: Text.ElideMiddle
                                        text: entRow.modelData.name || ""
                                        color: ql.fg; font.pixelSize: 13; font.family: ql.fam
                                    }
                                    Text {
                                        anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
                                        text: entRow.modelData.sizeDisplay || ""
                                        color: ql.fg3; font.pixelSize: 11; font.family: ql.fam
                                    }
                                    MouseArea {
                                        id: entMa; anchors.fill: parent; hoverEnabled: true
                                        onClicked: {
                                            if (entRow.modelData.path && entRow.modelData.path !== "") {
                                                ql.open(entRow.modelData.path);
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 7. FALLBACK / BINARY / ERROR INFO CARD
                        Column {
                            visible: !ql.loading && (!ql.meta || !ql.meta.ok || card.kind === "binary")
                            anchors.centerIn: parent
                            width: parent.width - 60
                            spacing: 10

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 64; height: 64; radius: 16
                                color: ql.pillBg; border.width: 1; border.color: ql.sep
                                MacParts.MacGlyph { anchors.centerIn: parent; width: 30; height: 30; kind: "doc"; color: ql.accent }
                            }
                            Text {
                                width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideMiddle
                                text: (ql.meta && ql.meta.ok) ? (ql.meta.mime || "Binary file") : ((ql.meta && ql.meta.error) ? ql.meta.error : "Cannot preview file")
                                color: ql.fg; font.pixelSize: 14; font.weight: Font.DemiBold; font.family: ql.fWeight(Font.DemiBold)
                            }
                            Text {
                                visible: !!(ql.meta && ql.meta.ok)
                                width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WrapAnywhere
                                text: ql.meta ? (ql.meta.sizeDisplay + "  \u00B7  " + (ql.meta.perms || "") + "  \u00B7  " + (ql.meta.mtime || "")) : ""
                                color: ql.fg2; font.pixelSize: 12; font.family: ql.fam
                            }
                            Text {
                                width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WrapAnywhere; elide: Text.ElideMiddle; maximumLineCount: 2
                                text: ql.currentPath
                                color: ql.fg3; font.pixelSize: 11; font.family: ql.fam
                            }
                        }
                    }
                }
            }
        }
    }
}
