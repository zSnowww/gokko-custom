// macbar — a macOS Tahoe style menu bar for Hyprland, built on Quickshell.
//
// Part of the combined macbar + macdock shell (see shell.qml). Keep this file, MacDock.qml, shell.qml,
// liquidglass.frag and apple-logo-*.svg / nixos-logo-*.svg together in ~/.config/quickshell/macbar/ and run:  qs -c macbar
//
// Settings live in ~/.config/macbar/settings.json (Apple menu → System Settings…, or Control Center → Edit Controls).
// On first run, appearance (dark mode, accent, font, glass tuning, wallpaper) is inherited from macdock's settings.json.
//
// Hyprland (hyprland.conf syntax):
//   windowrule = float, title:^(macbar Settings)$
//   windowrule = center, title:^(macbar Settings)$
//   layerrule  = blur, macspot          (Spotlight is its own layer; the bar itself needs no blur rule)
//   layerrule  = ignorealpha 0.05, macspot
//   # the bar's background is its own layer ("macbarbg", under the bar): blur it with Hyprland like this
//   layerrule  = blur, macbarbg
//   layerrule  = ignorealpha 0.05, macbarbg
// Hyprland (Lua):
//   hl.layer_rule({ name = "macspot", match = { namespace = "macspot" }, blur = true, ignore_alpha = 0.05, no_anim = true })
//   hl.layer_rule({ name = "macbarbg", match = { namespace = "macbarbg" }, blur = true, ignore_alpha = 0.05, no_anim = true })
//
// Optional tools used by the Control Center:
//   nmcli (Wi-Fi / VPN / Ethernet), pactl (audio device routing), hyprctl (keyboard layouts), pw-dump (privacy dots),
//   wf-recorder (screen recording), hyprpicker (color picker), bluetoothctl (Bluetooth), brightnessctl (Display), hyprsunset (Night Shift),
//   systemd-inhibit (Keep Awake), grim + slurp + wl-copy + notify-send (File → Screenshot),
//   man / xdg-open (Help), wl-clipboard + cliphist (Spotlight → Clipboard, Emoji),
//   wtype (only if you set keysViaWtype: true; menu shortcuts are otherwise sent with Hyprland's sendshortcut),
//   rfkill (Airplane mode), dunstctl / makoctl / swaync-client (Focus). Missing tools just do nothing.
//
// Wi-Fi: click the Wi-Fi icon in the bar (or the Wi-Fi tile in Control Center) for a list of nearby networks (nmcli).
//
// Notifications: the bar is also a notification daemon (org.freedesktop.Notifications). Stop dunst / mako / swaync first,
// e.g. `systemctl --user disable --now dunst`, otherwise only one of them can own the D-Bus name. Popups appear top right in
// Liquid Glass; the bell in the bar opens the "Notification system" panel (history, delete, Clear All, Do Not Disturb).
// Test with: notify-send "Fitness" "Move goal achieved"
//
// The search icon opens Ryoku's currently selected app launcher (`ryoku-shell launcher`).
// Gokko's former embedded Spotlight is shipped separately as the Gokko Spotlight launcher in RyoStore.
// Wallpapers: Ctrl+Alt+W opens the wallpaper picker (Liquid Glass). Bind it with:
//   hl.bind("CTRL + ALT + W", hl.dsp.exec_cmd("qs -c macbar ipc call wallpapers toggle"))
//   (hyprlang:  bind = CTRL ALT, W, exec, qs -c macbar ipc call wallpapers toggle)
// Folder: ~/Pictures/Wallpapers by default (change it inside the picker, or "wallpaperDir" in settings.json).
// Star a wallpaper to pin it to the top. Applied through Noctalia / awww / swww / hyprpaper, or your own "wallpaperCmd" ({} = image path).
// Clipboard history and Emoji remain available inside the separate Gokko Spotlight launcher.
// That launcher reads the same ~/.config/macbar/settings.json; no second settings screen or launcher-specific config is used.
//
// Screenshots (Print key): the screen freezes and dims, drag to select an area (a size badge follows the pointer), release to capture.
// Return/Space = whole screen, Esc or right-click = cancel. Where it is saved (and clipboard / notification) is in System Settings → Menu Bar.
//   bind = , Print, exec, qs -c macbar ipc call screenshot region
//   bind = SHIFT, Print, exec, qs -c macbar ipc call screenshot screen
//   bind = ALT, Print, exec, qs -c macbar ipc call screenshot window
// Hyprland (Lua):
//   hl.bind("Print", hl.dsp.exec_cmd("qs -c macbar ipc call screenshot region"))
// Optional (no fade on the picker):  layerrule = noanim, macshot   (Lua: hl.layer_rule({ name = "macshot", match = { namespace = "macshot" }, no_anim = true }))
// Needs grim (and wl-clipboard for the clipboard copy).

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.UPower
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import shell.services
import shell.services as Shell
import shell.barkit as BarKit
import "EmojiData.js" as EmojiData
import "I18n.js" as I18n
import "Fonts.js" as Fonts
import "." as MacParts

Scope {
    MacParts.MacWmBridge { id: macWm }

    id: root

    // shared helpers from shell.qml (window geometry poller, wallpaper lookup)
    property var hub: null
    // The bar normally gets the native-backdrop capability through MacRoot's shared hub. The launcher runs independently,
    // so fall back to its own WM provider when no hub is supplied (notably for Niri's output screencopy).
    readonly property bool nativeBackdrop: root.hub ? !!root.hub.nativeBackdrop : macWm.provider === "niri"
    // true while a screen recording / screen share runs: the glass's live window captures sit out (see shell.qml: hub.captureQuiet)
    readonly property bool captureQuiet: hub ? hub.captureQuiet : recording
    // windows opening / closing: the glass's live captures pause (it keeps its last frame; the source stays attached) - see shell.qml: hub.glassHold
    readonly property bool captureHeld: hub ? hub.glassHold : false

    // ───────────── CONFIG (all persisted to settings.json) ─────────────
    // launcherOnly is true only when this component is hosted by the separate RyoStore app launcher.
    // That instance reuses the Spotlight UI/shaders and Gokko's settings, without displaying a second bar.
    property bool launcherOnly: false
    property bool perfNoFocus: false
    property string launcherMonitor: ""
    property bool launcherOpenRequested: false
    property string launcherQuery: ""
    signal launcherDismissed()
    signal launcherOpenModeRequested()
    // every part of the shell can be switched off on its own (the installer's feature picker writes these too)
    property bool barEnabled: true           // the menu bar strip itself
    property bool spotlightEnabled: true     // persisted for compatibility; the embedded panel is no longer shown in Gokko's bar
    property bool ccEnabled: true            // Control Center
    property string ccStyle: "tiles"         // tiles = every control its own glass | macos = one frosted panel behind them
    property bool notificationsEnabled: true // banners + Notification Center (off = no D-Bus daemon at all, so mako/dunst can take over)
    property bool clockAppEnabled: true      // the Clock app (alarms and timers still ring while it is on)
    readonly property bool barLayerNeeded: launcherOnly || barEnabled || ccEnabled || notificationsEnabled
    property bool darkMode: true             // the resolved look (true = dark); follows appearanceMode
    property string appearanceMode: "dark"   // light | dark | auto (auto = light by day, dark by night)
    readonly property bool panelDarkMode: darkMode   // Spotlight and the top bar menus follow the one Light / Dark / Auto setting
    property color accent: "#0A84FF"
    // The UI font defaults to Open Runde (bundled in assets/fonts), or any installed system font (e.g. SF Pro Text / SF Pro Display / Inter).
    property string fontFamily: "Open Runde"
    readonly property string boldFontFamily: fontFamily === "Open Runde" ? (hub && hub.boldFontFamily ? hub.boldFontFamily : "Open Runde Semibold") : fontFamily
    // Open Runde: bold text uses its Semibold face; another selected font keeps its own family (and real bold weight)
    function fontForWeight(weight, regularFamily) { return (Number(weight) >= Font.DemiBold && regularFamily === "Open Runde") ? (hub && hub.boldFontFamily ? hub.boldFontFamily : "Open Runde Semibold") : regularFamily; }
    property int barHeight: 28
    // The bar changed size: tiled windows move, so everything that captures the wallpaper / apps behind the bar and its popovers
    // (window geometry, the live backdrop, the screen snapshot, the measured tone behind panels) is refreshed once Hyprland has settled.
    signal barRelayout()
    onBarHeightChanged: { if (settingsReady) barRelayoutT.restart(); }
    Timer {
        id: barRelayoutT; interval: 180
        property int pass: 0
        onTriggered: {
            if (root.hub && root.hub.kickGeo) root.hub.kickGeo();
            root.barRelayout();
            pass++;
            if (pass < 2) restart(); else pass = 0;      // a second pass ~0.5 s later, after the windows finished re-tiling
        }
    }
    property string barLogoMode: hub ? "auto" : "arch"       // "arch", "apple", or "custom"
    property string barCustomLogoPath: ""     // absolute path, ~/path, or file URL for the custom menu-bar logo
    // Distro identity comes from os-release, not a hard-coded Arch glyph.
    property string distroId: "linux"
    FileView {
        path: "/etc/os-release"
        blockLoading: true
        printErrors: false
        onLoaded: {
            const match = text().match(/(?:^|\n)ID=\"?([^\"\n]+)\"?/);
            if (match) root.distroId = match[1].trim().toLowerCase();
        }
    }
    readonly property string effectiveLogoMode: barLogoMode === "auto" ? "distro" : barLogoMode
    // NixOS "auto" uses the bundled nixos-logo-*.svg (like the apple logo) instead of the icon-theme snowflake.
    readonly property bool useNixosLogo: effectiveLogoMode === "distro" && distroId === "nixos"
    readonly property string distroIcon: distroId === "nixos" ? "nix-snowflake"
        : distroId === "fedora" ? "fedora-logo-icon"
        : distroId === "void" ? "void-logo" : distroId === "arch" ? "archlinux-logo" : "distributor-logo"
    readonly property string distroFallback: distroId === "nixos" ? "❄"
        : distroId === "fedora" ? "f" : distroId === "void" ? "V" : distroId === "arch" ? "A" : "◆"
    // Keep crisp 1:1 macOS typography between 28–34px (notched-bar breathing room), scaling outside that range.
    readonly property real barWidgetScale: (barHeight >= 28 && barHeight <= 34) ? 1.0 : Math.max(0.6, Math.min(1.55, barHeight / 28))
    // popovers and the Control Center scale with the same slider (smaller bar -> smaller panels, down to 70 %)
    readonly property real barPopupScale: Math.max(0.7, Math.min(1.25, 1 + (barHeight - 28) / 60))
    property real glassOpacity: 0.42
    property string barStyle: "liquid"        // "liquid" = Apple Liquid Glass popovers, "blur" = flat translucent
    property real glassRim: 0.45
    property real glassGrain: 0.015
    property real glassLiquid: 1.0
    property real glassBlur: 5
    // ── Keyboard / Mouse / Trackpad (Settings): applied live to Hyprland with `hyprctl eval`, remembered here ──
    property int kbRepeatRate: 35
    property int kbRepeatDelay: 250
    property real mouseSens: 0
    property bool mouseNatural: false
    property bool tpNatural: true
    property bool tpTap: true
    property bool tpDwt: true
    property real tpScroll: 0.7
    readonly property string inputSig: [kbRepeatRate, kbRepeatDelay, mouseSens, mouseNatural, tpNatural, tpTap, tpDwt, tpScroll].join("|")
    onInputSigChanged: if (settingsReady) inputApplyT.restart()
    Timer { id: inputApplyT; interval: 150; onTriggered: root.applyInput() }
    function applyInput() {
        if (macWm.provider !== "hyprland") return;
        function b(v) { return v ? "true" : "false"; }
        Quickshell.execDetached(["hyprctl", "eval", "hl.config({ input = { repeat_rate = " + Math.round(kbRepeatRate) + ", repeat_delay = " + Math.round(kbRepeatDelay)
            + ", sensitivity = " + mouseSens.toFixed(2) + ", natural_scroll = " + b(mouseNatural)
            + ", touchpad = { natural_scroll = " + b(tpNatural) + ", tap_to_click = " + b(tpTap) + ", disable_while_typing = " + b(tpDwt)
            + ", scroll_factor = " + tpScroll.toFixed(2) + " } } })"]);
    }
    // measure brightness behind a screen rect (logical coords): one tiny grim grab, mean luminance
    function measureTone(sx, sy, sw, sh) {
        if (!autoContrast || toneProc.running) return;
        // perceived brightness of the sRGB means (a "gray" conversion in ImageMagick is linear-light and reads mid-tones far too dark)
        toneProc.command = ["sh", "-c", "grim -s 0.08 -g \"$1,$2 $3x$4\" - 2>/dev/null | magick - -format '%[fx:0.299*mean.r+0.587*mean.g+0.114*mean.b]' info: 2>/dev/null",
                            "sh", String(Math.round(sx)), String(Math.round(sy)), String(Math.max(8, Math.round(sw))), String(Math.max(8, Math.round(sh)))];
        toneProc.running = true;
    }
    Process {
        id: toneProc
        stdout: StdioCollector {
            onStreamFinished: {
                var v = parseFloat(text);
                if (isNaN(v)) return;
                // Only change anything when the normal text would NOT be readable. v is perceived (gamma) brightness of
                // what's behind; turn it into relative luminance, put the panel's own tint over it, and test the WCAG
                // contrast of the normal text colour. Below 3:1 → flip to the other style; otherwise keep the user's.
                var L = Math.pow(Math.max(0, Math.min(1, v)), 2.2);
                var tint = Math.min(0.6, root.glassOpacity * 0.55 + 0.05);
                if (root.darkMode) {
                    var effD = L * (1 - tint) + 0.004 * tint;                 // dark glass tint
                    root.bgTone = (1.05 / (effD + 0.05)) < 3 ? 1 : 0;        // white text unreadable → dark text
                } else {
                    var effL = L * (1 - tint) + 1.0 * tint;                   // light glass tint
                    root.bgTone = ((effL + 0.05) / 0.062) < 3 ? -1 : 0;       // dark text unreadable → white text
                }
            }
        }
    }
    // ── bar text colour: measure what is behind the bar strip (wallpaper + windows + the bar's own glass) ──
    // Hysteresis around mid grey (the point where white and dark text read equally well), so the text never flickers.
    function measureBar() {
        if (!autoContrast || !barEnabled || barToneProc.running) return;
        var sc = Quickshell.screens && Quickshell.screens.length ? Quickshell.screens[0] : null;
        if (!sc) return;
        barToneProc.command = ["sh", "-c", "grim -s 0.25 -g \"$1,$2 $3x$4\" - 2>/dev/null | magick - -format '%[fx:0.299*mean.r+0.587*mean.g+0.114*mean.b]' info: 2>/dev/null",
                               "sh", String(Math.round(sc.x)), String(Math.round(sc.y)), String(Math.max(8, Math.round(sc.width))), String(Math.max(8, Math.round(barHeight)))];
        barToneProc.running = true;
    }
    Timer { id: barToneT; interval: 350; onTriggered: root.measureBar() }          // debounce: after a resize / wallpaper / window change settles
    Timer { interval: 2500; repeat: true; running: root.autoContrast && root.barEnabled && !root.gaming; onTriggered: root.measureBar() }
    Connections {
        target: root
        function onBarHeightChanged() { barToneT.restart(); }
        function onDarkModeChanged() { barToneT.restart(); }
        function onBarEnabledChanged() { if (root.barEnabled) barToneT.restart(); }
        function onWallpaperAccentChanged() { barToneT.restart(); }
        function onGlassClientsChanged() { barToneT.restart(); }
        function onAutoContrastChanged() { if (root.autoContrast) barToneT.restart(); else { root.barTone = 0; root.bgTone = 0; } }
    }
    Process {
        id: barToneProc
        stdout: StdioCollector {
            onStreamFinished: {
                var v = parseFloat(text);
                if (isNaN(v)) return;
                if (v > 0.56) root.barTone = 1;
                else if (v < 0.44) root.barTone = -1;
                else if (root.barTone === 0) root.barTone = root.darkMode ? -1 : 1;
            }
        }
    }
    property bool lockArtBackground: true     // lock screen: blurred album art as the background while the cover is enlarged
    // lock screen clock (Settings → Lock Screen → Clock); MacLock reads these when it starts
    property string lockClockStyle: "glass"   // preset last picked: glass | classic | serif | liquid | thin | custom
    property string lockClockFont: "rounded"   // rounded | serif | inter
    property int lockClockWeight: 680
    property string lockClockMaterial: "glass"   // solid (Apple's vibrancy) | glass (Liquid Glass)
    property real lockClockIntensity: 0.6        // solid: how bright / opaque; glass: clear (0) … frosted (1)
    property string lockClockTint: "#FFFFFF"
    property string lockClockDate: "long"        // long ("Friday, October 16") | short ("Fri Oct 16")
    readonly property var lockClockPresets: ({
        glass:   { f: "rounded",   w: 680, m: "glass", i: 0.6,  d: "long" },
        classic: { f: "rounded",   w: 600, m: "solid", i: 0.8,  d: "long" },
        serif:   { f: "serif",     w: 560, m: "solid", i: 0.85, d: "short" },
        liquid:  { f: "rounded",   w: 560, m: "glass", i: 0.12, d: "short" },
        thin:    { f: "rounded",   w: 200, m: "solid", i: 0.6,  d: "short" }
    })
    // the Condensed font is gone: saved settings that still name it move to Rounded
    onLockClockFontChanged: if (lockClockFont === "condensed") Qt.callLater(function () { lockClockFont = "rounded"; })
    // settings saved before Solid / Glass existed: move them over (presets keep their name, the rest map across)
    onLockClockMaterialChanged: Qt.callLater(function () {
        if (lockClockMaterial !== "frosted" && lockClockMaterial !== "liquid") return;
        if (lockClockPresets[lockClockStyle]) { applyLockClockPreset(lockClockStyle); return; }
        lockClockIntensity = lockClockMaterial === "liquid" ? 0.12 : 0.6;
        lockClockMaterial = "glass";
    })
    function applyLockClockPreset(name) {
        var p = lockClockPresets[name]; if (!p) return;
        lockClockFont = p.f; lockClockWeight = p.w; lockClockMaterial = p.m; lockClockIntensity = p.i; lockClockDate = p.d;
        lockClockStyle = name;
    }
    property bool uiSounds: true              // Apple-style UI sounds (volume pop, notification, screenshot, charger, lock)
    property bool gamingMode: false           // Game Mode switched on by hand
    property bool gamingAuto: true            // Game Mode turns itself on while a game is fullscreen
    property bool gamingAutoActive: false
    readonly property bool gaming: gamingMode || gamingAutoActive
    property bool ccMigGame: false            // one-time: add the Game Mode tile to an existing Control Center layout
    property bool ccMigPods: false            // one-time: add the AirPods tile to an existing Control Center layout
    property bool ccMigAirdrop: false         // one-time: add the AirDrop (LocalSend) tile to Control Center
    property bool airdropEnabled: true        // keep AirDrop (localsend-cli) background receiver active
    property var airdropTrusted: []           // auto-accept transfers from trusted device aliases
    property bool barGlass: true              // the bar strip itself is Liquid Glass (needs barStyle "liquid")
    property bool barSolidBlack: false        // pure #000000 macOS notched-style menu bar without glass wash or bottom divider
    property bool trayMonochrome: false       // render system tray icons as crisp monochrome template icons
    property bool trayCollapsed: false        // hide secondary tray icons behind the collapse toggle
    property var trayHidden: []               // lowercase substrings of tray item ids/titles/icons to hide (e.g. ["spotifast"])
    function trayItemVisible(item) {
        if (!item) return false;
        if (!trayHidden || !trayHidden.length) return true;
        var hay = (String(item.id || "") + " " + String(item.title || "") + " " + String(item.iconName || "") + " " + String(item.service || "")).toLowerCase();
        for (var i = 0; i < trayHidden.length; i++) {
            var pat = String(trayHidden[i] || "").trim().toLowerCase();
            if (pat !== "" && hay.indexOf(pat) >= 0) return false;
        }
        return true;
    }
    function isSymbolicTray(item) {
        if (!item) return false;
        var n = String(item.iconName || "").toLowerCase();
        var p = String(item.iconPath || "").toLowerCase();
        return n.indexOf("symbolic") >= 0 || p.indexOf("symbolic") >= 0;
    }
    property real barBgOpacity: 0.10          // fill of the separate "macbarbg" layer (0 = layer hidden). Must stay above the layerrule's ignore_alpha (0.05) for Hyprland to blur it
    property bool glassRealtime: false        // live-capture every window all the time; off by default now that popovers refract a screen snapshot       // keep every window capture live all the time (no wallpaper-first delay when a popover opens)
    // Animated wallpaper inside the Liquid Glass (bar, Dock, widgets, Settings): OFF by default. Off = no video decoder exists at all and the
    // glass refracts a still frame of the wallpaper (the wallpaper itself still plays through mpvpaper). On = the glass plays a small
    // low-resolution copy (see glassVideo) so it stays cheap.
    property bool liveWallGlass: false
    property bool glassDebug: false
    property string wallpaperPath: ""
    property bool use24h: true
    property string language: "auto"        // "auto" = the system language, or a code with a table in lang/
    onLanguageChanged: Qt.uiLanguage = language === "auto" ? "" : language
    property bool showDate: true
    property bool showSeconds: false
    property bool showBatteryPercent: true
    property bool showTray: true
    property bool showSearch: true
    property bool weekStartsMonday: false
    property string terminal: "kitty"
    property string launcher: ""              // "" = built-in Spotlight; set a command (rofi, fuzzel, ...) to use an external launcher instead
    property string filesCmd: "xdg-open \"$HOME\""
    property string clipboardCmd: "cliphist list | (fuzzel --dmenu || wofi --dmenu || rofi -dmenu) | cliphist decode | wl-copy"
    property var appUsage: ({})               // launch counts, feeds the "Suggestions" row in Spotlight
    property bool clipHistory: true           // keep a clipboard history for Spotlight → Clipboard (needs wl-clipboard + cliphist)
    property bool clipAutoPaste: true         // after picking a clipboard entry / emoji, paste it into the focused app
    property var emojiRecent: []              // recently used emoji, newest first
    property string screenshotDir: ""         // where screenshots are saved ("" = ~/Pictures/Screenshots)
    property bool screenshotSave: true        // save the PNG to screenshotDir
    property bool screenshotClipboard: true   // also copy it to the clipboard
    property bool screenshotNotify: true      // "Screenshot saved" notification
    property int spotRequest: 0
    property string spotWant: "home"          // which Spotlight panel the next request opens: home | clip | emoji | apps
    readonly property int nightTemp: Nightlight.temperature
    // Control Center: ids of the enabled controls, in order (edit with Control Center → Edit Controls)
    property var ccControls: ["wifi", "nowplaying", "bluetooth", "airplane", "focus", "record", "nightshift", "keepawake", "display", "sound"]
    property var ccPos: []
    property var ccSizes: []
    property bool ccEditing: false             // Control Center is in "Edit Controls" mode (shows empty cells and spare rows)
    property bool ccMigRec: false              // one-time: add the Screen Recording tile to an existing Control Center layout
    property bool recording: false
    property int recSecs: 0
    property var otherConnections: []
    property string keyboardLayout: "EN"      // two-letter label shown in the bar
    property var kbLayouts: []                // configured layouts of the main keyboard: [{ code, name }]
    property int kbIndex: 0                   // index of the active one
    property string kbMain: ""                // name of the main keyboard (Hyprland)
    property string recordFile: ""
    property string fileQuery: ""
    property string fileSearchFor: ""
    property bool fileSearchPending: false
    property var fileHits: []
    property var devProjects: []

    readonly property var settingKeys: ["barEnabled", "darkMode", "appearanceMode", "accent", "fontFamily", "barHeight", "glassOpacity",
        "barStyle", "barGlass", "barSolidBlack", "trayMonochrome", "trayCollapsed", "trayHidden", "glassRim", "glassGrain", "glassLiquid", "glassBlur", "barBgOpacity", "glassRealtime", "liveWallGlass", "glassDebug", "wallpaperPath", "use24h", "language", "showDate",
        "showSeconds", "showBatteryPercent", "showTray", "showSearch",
        "spotlightEnabled", "ccEnabled", "notificationsEnabled", "clockAppEnabled", "ccStyle", "barLogoMode", "barCustomLogoPath", "barWidgets", "weekStartsMonday", "terminal", "launcher",
        "filesCmd", "clipboardCmd", "appUsage", "clipHistory", "clipAutoPaste", "emojiRecent", "screenshotDir", "screenshotSave", "screenshotClipboard", "screenshotNotify", "ccControls", "ccPos", "ccSizes", "ccMigRec", "ccMigPods", "ccMigAirdrop", "airdropEnabled", "airdropTrusted", "podsCacheLeft", "podsCacheRight", "podsCacheCase", "podsCacheAt", "podsAutoPopup", "wallpaperDir", "wallpaperFavs", "wallpaperCmd", "wallpaperVideo", "wpRestorePath", "uiSounds", "gamingMode", "gamingAuto", "ccMigGame", "lockArtBackground",
        "lockClockStyle", "switcherStyle", "lockClockFont", "lockClockWeight", "lockClockMaterial", "lockClockIntensity", "lockClockTint", "lockClockDate", "autoContrast", "wallpaperAppearance", "wpPairLight", "wpPairDark",
        "notifDnd", "dnd", "keepAwake",
        "kbRepeatRate", "kbRepeatDelay", "mouseSens", "mouseNatural", "tpNatural", "tpTap", "tpDwt", "tpScroll"]
    // Optional bar widgets; tray and Spotlight use their existing showTray/showSearch settings.
    property var barWidgets: ["appleMenu", "appMenus", "workspaces", "volume", "keyboard", "notifications", "wifi", "bluetooth", "privacy", "controlCenter", "clock"]
    function barWidgetEnabled(id) { return barWidgets.indexOf(id) >= 0; }
    function resolvedBarLogoUrl() {
        var p = String(barCustomLogoPath || "").trim();
        if (p === "") return "";
        if (p.indexOf("://") >= 0) return p;
        var home = Quickshell.env("HOME") || "";
        if (p === "~") p = home;
        else if (p.indexOf("~/") === 0) p = home + p.substring(1);
        else if (p.charAt(0) !== "/") p = home + "/" + p;
        return "file://" + encodeURI(p).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }
    readonly property string barCustomLogoUrl: resolvedBarLogoUrl()
    function setBarWidget(id, enabled) {
        var next = [];
        for (var i = 0; i < barWidgets.length; i++) if (barWidgets[i] !== id) next.push(barWidgets[i]);
        if (enabled) next.push(id);
        barWidgets = next;
    }
    readonly property var accentChoices: [
        { name: "Blue", c: "#0a84ff" }, { name: "Purple", c: "#bf5af2" }, { name: "Pink", c: "#ff375f" },
        { name: "Red", c: "#ff453a" }, { name: "Orange", c: "#ff9f0a" }, { name: "Yellow", c: "#ffd60a" },
        { name: "Green", c: "#30d158" }, { name: "Graphite", c: "#8e8e93" }
    ]

    // ═════════════ CONTROL CENTER LAYOUT ═════════════
    // The Control Center is a 4-column grid. Every control has a size in grid cells; the enabled ones keep their
    // saved slot in `ccPos` and custom size in `ccSizes` (resized only while in Edit Controls mode).
    readonly property var ccBtnSizes: [[1, 1], [2, 1], [2, 2]]
    readonly property var ccCatalog: [
        { id: "wifi",       label: I18n.tr("Wi-Fi"),            glyph: "wifi",       w: 2, h: 1, sizes: ccBtnSizes },
        { id: "bluetooth",  label: I18n.tr("Bluetooth"),        glyph: "bluetooth",  w: 2, h: 1, sizes: ccBtnSizes },
        { id: "airpods",    label: I18n.tr("AirPods"),          glyph: "airpods",    w: 2, h: 1, sizes: ccBtnSizes },
        { id: "airdrop",    label: I18n.tr("AirDrop"),          glyph: "airdrop",    w: 2, h: 1, sizes: ccBtnSizes },
        { id: "airplane",   label: I18n.tr("Airplane Mode"),    glyph: "airplane",   w: 1, h: 1, sizes: ccBtnSizes },
        { id: "focus",      label: I18n.tr("Focus"),            glyph: "moon",       w: 2, h: 1, sizes: ccBtnSizes },
        { id: "nightshift", label: I18n.tr("Night Shift"),      glyph: "nightshift", w: 1, h: 1, sizes: ccBtnSizes },
        { id: "keepawake",  label: I18n.tr("Keep Awake"),       glyph: "coffee",     w: 1, h: 1, sizes: ccBtnSizes },
        { id: "darkmode",   label: I18n.tr("Dark Mode"),        glyph: "contrast",   w: 1, h: 1, sizes: ccBtnSizes },
        { id: "gaming",     label: I18n.tr("Game Mode"),        glyph: "gamepad",    w: 2, h: 1, sizes: ccBtnSizes },
        { id: "record",     label: I18n.tr("Screen Recording"), glyph: "record",     w: 2, h: 1, sizes: ccBtnSizes },
        { id: "nowplaying", label: I18n.tr("Now Playing"),      glyph: "note",       w: 2, h: 2, sizes: [[2, 2], [4, 1], [4, 2]] },
        { id: "display",    label: I18n.tr("Display"),          glyph: "sun",        w: 4, h: 1, sizes: [[2, 1], [4, 1]] },
        { id: "sound",      label: I18n.tr("Sound"),            glyph: "speaker",    w: 4, h: 1, sizes: [[2, 1], [4, 1]] }
    ]
    readonly property var ccDefault: ["wifi", "nowplaying", "bluetooth", "airpods", "airdrop", "airplane", "focus", "record", "nightshift", "keepawake", "display", "sound"]
    function ccDef(id) {
        for (var i = 0; i < ccCatalog.length; i++) {
            var b = ccCatalog[i];
            if (b.id !== id) continue;
            var w = b.w, h = b.h;
            for (var k = 0; k < ccSizes.length; k++) {
                var pp = String(ccSizes[k]).split(":");
                if (pp.length !== 3 || pp[0] !== id) continue;
                var sw = parseInt(pp[1]), sh = parseInt(pp[2]);
                for (var j = 0; j < b.sizes.length; j++) if (b.sizes[j][0] === sw && b.sizes[j][1] === sh) { w = sw; h = sh; }
            }
            return { id: b.id, label: b.label, glyph: b.glyph, w: w, h: h, sizes: b.sizes };
        }
        return null;
    }
    function ccLayout(ids, extra, posList) {
        var cols = 4, occ = [], out = [], seen = {}, rows = 0, posOf = {};
        var pl = posList || ccPos;
        for (var pi = 0; pi < pl.length; pi++) {
            var pp = String(pl[pi]).split(":");
            if (pp.length === 3) posOf[pp[0]] = { col: parseInt(pp[1]), row: parseInt(pp[2]) };
        }
        function isFree(r, c, w, h) {
            for (var y = r; y < r + h; y++) for (var x = c; x < c + w; x++) if (occ[y] && occ[y][x]) return false;
            return true;
        }
        function mark(r, c, w, h) {
            for (var y = r; y < r + h; y++) { if (!occ[y]) occ[y] = []; for (var x = c; x < c + w; x++) occ[y][x] = true; }
        }
        function put(d, r, c) {
            mark(r, c, d.w, d.h);
            out.push({ id: d.id, col: c, row: r, w: d.w, h: d.h });
            rows = Math.max(rows, r + d.h);
        }
        var rest = [];
        for (var i = 0; i < ids.length; i++) {
            var d = ccDef(ids[i]);
            if (!d || seen[d.id]) continue;
            seen[d.id] = true;
            var ps = posOf[d.id];
            if (ps && !isNaN(ps.col) && !isNaN(ps.row) && ps.col >= 0 && ps.row >= 0 && ps.col + d.w <= cols && isFree(ps.row, ps.col, d.w, d.h)) put(d, ps.row, ps.col);
            else rest.push(d);
        }
        for (var j = 0; j < rest.length; j++) {
            var placed = false;
            for (var r = 0; !placed; r++) {
                for (var c = 0; c + rest[j].w <= cols; c++) {
                    if (isFree(r, c, rest[j].w, rest[j].h)) { put(rest[j], r, c); placed = true; break; }
                }
            }
        }
        var gridRows = Math.max(rows, Math.min(ccMaxRows, rows + (extra || 0)));
        // pixel layout: tiles sit ccGap apart; the two slider tiles (Display, Sound) keep the wider ccSliderGap around them
        var sliderRow = [], ys = [];
        for (var k = 0; k < out.length; k++) {
            if (out[k].id === "display" || out[k].id === "sound")
                for (var rr = out[k].row; rr < out[k].row + out[k].h; rr++) sliderRow[rr] = true;
        }
        for (var r2 = 0; r2 < gridRows; r2++)
            ys[r2] = r2 === 0 ? 0 : ys[r2 - 1] + ccCellH + ((sliderRow[r2] || sliderRow[r2 - 1]) ? ccSliderGap : ccGap);
        for (var m = 0; m < out.length; m++) {
            out[m].y = ys[out[m].row];
            out[m].hpx = ys[out[m].row + out[m].h - 1] + ccCellH - ys[out[m].row];
        }
        var free = [];
        if (extra > 0)
            for (var fr = 0; fr < gridRows; fr++)
                for (var fc = 0; fc < cols; fc++) if (!(occ[fr] && occ[fr][fc])) free.push({ col: fc, row: fr, y: ys[fr] });
        return { items: out, rows: rows, gridRows: gridRows, ys: ys, free: free, total: gridRows > 0 ? ys[gridRows - 1] + ccCellH : 0 };
    }
    readonly property real ccCellH: 66
    readonly property int ccMaxRows: 8
    readonly property real ccGap: 6
    readonly property real ccSliderGap: 10
    readonly property var ccPlan: ccLayout(ccControls, ccEditing ? 2 : 0)
    function ccFreeze(plan, skipId, moveId, mc, mr) {
        var o = [];
        for (var i = 0; i < plan.items.length; i++) {
            var it = plan.items[i];
            if (it.id === skipId) continue;
            o.push(it.id + ":" + (it.id === moveId ? mc : it.col) + ":" + (it.id === moveId ? mr : it.row));
        }
        return o;
    }
    function ccCanAdd(id) {
        if (ccControls.indexOf(id) >= 0) return false;
        var frozen = ccFreeze(ccLayout(ccControls, 0));
        return ccLayout(ccControls.concat([id]), 0, frozen).rows <= ccMaxRows;
    }
    function ccAdd(id) {
        if (ccControls.indexOf(id) >= 0) return;
        if (!ccCanAdd(id)) return;
        ccControls = ccControls.concat([id]);
        ccPos = ccFreeze(ccLayout(ccControls, 0));
    }
    function ccRemove(id) {
        ccPos = ccFreeze(ccLayout(ccControls, 0), id);
        ccControls = ccControls.filter(function (x) { return x !== id; });
    }
    function ccSnap(id, tx, ty, cw) {
        var plan = ccPlan, d = ccDef(id);
        if (!d) return null;
        var best = null, bd = 1e18;
        for (var r = 0; r + d.h <= plan.gridRows; r++) {
            for (var c = 0; c + d.w <= 4; c++) {
                var ok = true;
                for (var i = 0; i < plan.items.length && ok; i++) {
                    var o = plan.items[i];
                    if (o.id === id) continue;
                    if (c < o.col + o.w && c + d.w > o.col && r < o.row + o.h && r + d.h > o.row) ok = false;
                }
                if (!ok) continue;
                var x = c * (cw + ccGap), y = plan.ys[r];
                var dd = (x - tx) * (x - tx) + (y - ty) * (y - ty);
                if (dd < bd) {
                    bd = dd;
                    best = { col: c, row: r, x: x, y: y, w: d.w * cw + (d.w - 1) * ccGap, h: plan.ys[r + d.h - 1] + ccCellH - y };
                }
            }
        }
        return best;
    }
    function ccMove(id, snap) {
        if (!snap) return;
        ccPos = ccFreeze(ccPlan, "", id, snap.col, snap.row);
    }
    function ccFitsSize(id, w, h) {
        var plan = ccLayout(ccControls, 0), me = null;
        for (var i = 0; i < plan.items.length; i++) if (plan.items[i].id === id) me = plan.items[i];
        if (!me || me.col + w > 4 || me.row + h > ccMaxRows) return false;
        for (var j = 0; j < plan.items.length; j++) {
            var o = plan.items[j];
            if (o.id === id) continue;
            if (me.col < o.col + o.w && me.col + w > o.col && me.row < o.row + o.h && me.row + h > o.row) return false;
        }
        return true;
    }
    function ccSizeForDrag(id, wantCols, wantRows) {
        var d = ccDef(id);
        if (!d) return null;
        var best = [d.w, d.h], bd = 1e18;
        for (var i = 0; i < d.sizes.length; i++) {
            var sz = d.sizes[i];
            if (!(sz[0] === d.w && sz[1] === d.h) && !ccFitsSize(id, sz[0], sz[1])) continue;
            var dd = (sz[0] - wantCols) * (sz[0] - wantCols) + (sz[1] - wantRows) * (sz[1] - wantRows);
            if (dd < bd) { bd = dd; best = sz; }
        }
        return best;
    }
    function ccResize(id, w, h) {
        var d = ccDef(id);
        if (!d || (d.w === w && d.h === h) || !ccFitsSize(id, w, h)) return;
        var frozen = ccFreeze(ccLayout(ccControls, 0));
        var next = [];
        for (var i = 0; i < ccSizes.length; i++) if (String(ccSizes[i]).split(":")[0] !== id) next.push(ccSizes[i]);
        next.push(id + ":" + w + ":" + h);
        ccPos = frozen;
        ccSizes = next;
    }
    function ccSizeLabel(sz) {
        if (!sz || sz.length < 2) return "";
        if (sz[0] === 1 && sz[1] === 1) return I18n.tr("Small (1×1)");
        if (sz[0] === 2 && sz[1] === 1) return I18n.tr("Medium (2×1)");
        if (sz[0] === 2 && sz[1] === 2) return I18n.tr("Large (2×2)");
        if (sz[0] === 4 && sz[1] === 1) return I18n.tr("Wide (4×1)");
        if (sz[0] === 4 && sz[1] === 2) return I18n.tr("Extra Large (4×2)");
        return sz[0] + "×" + sz[1];
    }
    function ccBarWidgetFor(id) {
        if (id === "wifi" || id === "bluetooth" || id === "nowplaying") return id;
        if (id === "sound") return "volume";
        if (id === "keepawake") return "keepAwake";
        return "";
    }

    readonly property string configDir: Quickshell.env("HOME") + "/.config/macbar"
    readonly property string dockConfigDir: Quickshell.env("HOME") + "/.config/macdock"
    readonly property int popRoom: 900

    function sh(cmd) { Quickshell.execDetached(["sh", "-c", cmd]); }
    // Log out of Hyprland. 0.55+ (Lua) takes a Lua expression; UWSM sessions are stopped through uwsm so the session ends cleanly.
    // Lock Screen: starts MacLock via IPC helper; does nothing if already locked
    // The Ryoku daemon owns session termination and the fail-closed lock path.
    function lockScreen() { SessionActions.run("lock") }
    function sleepMachine() { SessionActions.run("suspend") }
    function logOut() { SessionActions.run("logout") }

    // ═════════════ PALETTE ═════════════
    // Auto contrast: what's behind an opening panel is measured (bgTone: 1 bright, -1 dark, 0 unknown) and the panel
    // switches to dark text / light glass on bright backgrounds and the reverse on dark ones; colours cross-fade.
    property bool autoContrast: true
    property int bgTone: 0
    // System look (Settings → Appearance: Light / Dark / Auto): every panel follows it, like a normal OS, the Control Center
    // included (ccDark / ccPal are now just aliases of it, no longer measured from what is behind the panel).
    readonly property bool effDark: darkMode
    property real dk: effDark ? 1 : 0
    Behavior on dk { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    function mixc(l, d) { return Qt.rgba(l.r + (d.r - l.r) * dk, l.g + (d.g - l.g) * dk, l.b + (d.b - l.b) * dk, l.a + (d.a - l.a) * dk); }
    // ── Dynamic text colour (top bar, menus / popovers, Spotlight) ──
    // The bar is clear glass over the wallpaper and the windows, so its text follows what is measured BEHIND it (barTone) and flips
    // light/dark by itself. Menus and Spotlight keep their glass tint but flip their text when the measured backdrop would make the
    // normal colour unreadable (bgTone). Colours cross-fade (ptk / btk: 1 = white text, 0 = dark text).
    property int barTone: 0                   // measured behind the bar strip: 1 bright, -1 dark, 0 not measured yet
    readonly property bool barDarkScrim: barSolidBlack || (effDark && ((barGlass && liquidActive && !nativeBackdrop) || barBgOpacity > 0.001))
    readonly property bool barTextDark: barDarkScrim ? false : (barTone === 1 ? true : (barTone === -1 ? false : !darkMode))
    property real btk: barTextDark ? 0 : 1
    Behavior on btk { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
    function mixb(l, d) { return Qt.rgba(l.r + (d.r - l.r) * btk, l.g + (d.g - l.g) * btk, l.b + (d.b - l.b) * btk, l.a + (d.a - l.a) * btk); }
    readonly property bool panelTextDark: darkMode ? (bgTone === 1) : (bgTone !== -1)
    property real ptk: panelTextDark ? 0 : 1
    Behavior on ptk { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
    function mixp(l, d) { return Qt.rgba(l.r + (d.r - l.r) * ptk, l.g + (d.g - l.g) * ptk, l.b + (d.b - l.b) * ptk, l.a + (d.a - l.a) * ptk); }
    // Control Center keeps one fixed look (dark): switching the system between Light and Dark does not change its colours
    readonly property bool ccDark: true
    property real ccDk: ccDark ? 1 : 0
    Behavior on ccDk { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    function ccMix(l, d) { return Qt.rgba(l.r + (d.r - l.r) * ccDk, l.g + (d.g - l.g) * ccDk, l.b + (d.b - l.b) * ccDk, l.a + (d.a - l.a) * ccDk); }

    // Appearance: light / dark / auto. darkMode is the resolved look; the Dock window is kept in step.
    function autoIsDark() { var h = new Date().getHours(); return h < 7 || h >= 19; }
    function setAppearance(mode) {
        if (["light", "dark", "auto"].indexOf(mode) < 0) return;
        appearanceMode = mode;
        darkMode = mode === "auto" ? autoIsDark() : mode === "dark";
        try { if (hub && hub.dock) { hub.dock.appearanceMode = mode; hub.dock.darkMode = darkMode; } } catch (e) {}
        try { if (hub && hub.about) { hub.about.darkMode = darkMode; } } catch (e2) {}
        Quickshell.execDetached(["gsettings", "set", "org.gnome.desktop.interface", "color-scheme", darkMode ? "prefer-dark" : "prefer-light"]);
    }
    Timer {
        interval: 60000; repeat: true; triggeredOnStart: true
        running: root.appearanceMode === "auto"
        onTriggered: { var d = root.autoIsDark(); if (d !== root.darkMode) root.setAppearance("auto"); }
    }
    Process {
        id: gsettingsSchemeProc
        command: ["gsettings", "get", "org.gnome.desktop.interface", "color-scheme"]
        stdout: StdioCollector {
            onStreamFinished: {
                var s = text.trim();
                if (s.indexOf("prefer-light") >= 0 && root.darkMode && root.appearanceMode !== "dark") {
                    root.darkMode = false;
                    try { if (hub && hub.dock) hub.dock.darkMode = false; } catch(e){}
                    try { if (hub && hub.about) hub.about.darkMode = false; } catch(e2){}
                } else if (s.indexOf("prefer-dark") >= 0 && !root.darkMode && root.appearanceMode !== "light") {
                    root.darkMode = true;
                    try { if (hub && hub.dock) hub.dock.darkMode = true; } catch(e){}
                    try { if (hub && hub.about) hub.about.darkMode = true; } catch(e2){}
                }
            }
        }
    }
    Timer {
        interval: 3000; repeat: true; running: true; triggeredOnStart: true
        onTriggered: if (!gsettingsSchemeProc.running) gsettingsSchemeProc.running = true
    }
    QtObject {
        id: bpal
        readonly property bool dark: !root.barTextDark
        readonly property string fam: root.fontFamily
        readonly property color accent: root.accent
        readonly property color fg: root.mixb(Qt.color("#1D1D1F"), Qt.color("#FFFFFF"))
        readonly property color fg2: root.mixb(Qt.rgba(0, 0, 0, 0.55), Qt.rgba(1, 1, 1, 0.74))
        readonly property color fg3: root.mixb(Qt.rgba(0, 0, 0, 0.32), Qt.rgba(1, 1, 1, 0.50))
        readonly property color tile: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.42)
        readonly property color tileBorder: dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.70)
        readonly property color btnOff: dark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.10)
        readonly property color btnHover: dark ? Qt.rgba(1, 1, 1, 0.30) : Qt.rgba(0, 0, 0, 0.16)
        readonly property color hover: root.mixb(Qt.rgba(0, 0, 0, 0.09), Qt.rgba(1, 1, 1, 0.14))
        readonly property color sep: dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.12)
        readonly property color track: dark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.12)
        readonly property color content: dark ? "#1E1E1E" : "#F5F5F7"
        readonly property color card: dark ? "#2B2B2D" : "#FFFFFF"
        readonly property color cardBorder: dark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(0, 0, 0, 0.08)
        readonly property color switchOff: dark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.16)
    }
    QtObject {
        id: panelPal
        readonly property bool dark: root.panelDarkMode
        readonly property string fam: root.fontFamily
        readonly property color accent: root.accent
        readonly property color fg: root.mixp(Qt.color("#1D1D1F"), Qt.color("#FFFFFF"))
        readonly property color fg2: root.mixp(Qt.rgba(0, 0, 0, 0.55), Qt.rgba(1, 1, 1, 0.62))
        readonly property color fg3: root.mixp(Qt.rgba(0, 0, 0, 0.32), Qt.rgba(1, 1, 1, 0.34))
        readonly property color tile: dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.42)
        readonly property color tileBorder: dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.70)
        readonly property color btnOff: dark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.10)
        readonly property color btnHover: dark ? Qt.rgba(1, 1, 1, 0.30) : Qt.rgba(0, 0, 0, 0.16)
        readonly property color hover: root.mixp(Qt.rgba(0, 0, 0, 0.09), Qt.rgba(1, 1, 1, 0.14))
        readonly property color sep: root.mixp(Qt.rgba(0, 0, 0, 0.12), Qt.rgba(1, 1, 1, 0.14))
        readonly property color track: dark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.12)
        readonly property color content: dark ? "#1E1E1E" : "#F5F5F7"
        readonly property color card: dark ? "#2B2B2D" : "#FFFFFF"
        readonly property color cardBorder: dark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(0, 0, 0, 0.08)
        readonly property color switchOff: dark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.16)
    }
    QtObject {
        id: pal
        readonly property bool dark: root.effDark
        readonly property string fam: root.fontFamily
        readonly property color accent: root.accent
        readonly property color fg: root.mixp(Qt.color("#1D1D1F"), Qt.color("#FFFFFF"))
        readonly property color fg2: root.mixp(Qt.rgba(0, 0, 0, 0.55), Qt.rgba(1, 1, 1, 0.62))
        readonly property color fg3: root.mixp(Qt.rgba(0, 0, 0, 0.32), Qt.rgba(1, 1, 1, 0.34))
        readonly property color tile: root.mixc(Qt.rgba(1, 1, 1, 0.42), Qt.rgba(1, 1, 1, 0.10))
        readonly property color tileBorder: root.mixc(Qt.rgba(1, 1, 1, 0.70), Qt.rgba(1, 1, 1, 0.16))
        readonly property color btnOff: root.mixc(Qt.rgba(0, 0, 0, 0.10), Qt.rgba(1, 1, 1, 0.20))
        readonly property color btnHover: root.mixc(Qt.rgba(0, 0, 0, 0.16), Qt.rgba(1, 1, 1, 0.30))
        readonly property color hover: root.mixp(Qt.rgba(0, 0, 0, 0.09), Qt.rgba(1, 1, 1, 0.14))
        readonly property color sep: root.mixp(Qt.rgba(0, 0, 0, 0.12), Qt.rgba(1, 1, 1, 0.14))
        readonly property color track: root.mixp(Qt.rgba(0, 0, 0, 0.12), Qt.rgba(1, 1, 1, 0.20))
        readonly property color content: dark ? "#1E1E1E" : "#F5F5F7"
        readonly property color card: dark ? "#2B2B2D" : "#FFFFFF"
        readonly property color cardBorder: root.mixc(Qt.rgba(0, 0, 0, 0.08), Qt.rgba(1, 1, 1, 0.07))
        readonly property color switchOff: root.mixc(Qt.rgba(0, 0, 0, 0.16), Qt.rgba(1, 1, 1, 0.22))
    }
    QtObject {
        id: ccPal
        readonly property bool dark: root.ccDark
        // the Control Center follows the selected UI font like everything else (Open Runde by default)
        readonly property string fam: root.fontFamily
        readonly property color accent: root.accent
        readonly property color fg: root.ccMix(Qt.color("#1D1D1F"), Qt.color("#FFFFFF"))
        readonly property color fg2: root.ccMix(Qt.rgba(0, 0, 0, 0.55), Qt.rgba(1, 1, 1, 0.62))
        readonly property color fg3: root.ccMix(Qt.rgba(0, 0, 0, 0.32), Qt.rgba(1, 1, 1, 0.34))
        readonly property color tile: root.ccMix(Qt.rgba(1, 1, 1, 0.42), Qt.rgba(1, 1, 1, 0.10))
        readonly property color tileBorder: root.ccMix(Qt.rgba(1, 1, 1, 0.70), Qt.rgba(1, 1, 1, 0.16))
        readonly property color btnOff: root.ccMix(Qt.rgba(0, 0, 0, 0.10), Qt.rgba(1, 1, 1, 0.20))
        readonly property color btnHover: root.ccMix(Qt.rgba(0, 0, 0, 0.16), Qt.rgba(1, 1, 1, 0.30))
        readonly property color hover: root.ccMix(Qt.rgba(0, 0, 0, 0.09), Qt.rgba(1, 1, 1, 0.14))
        readonly property color sep: root.ccMix(Qt.rgba(0, 0, 0, 0.12), Qt.rgba(1, 1, 1, 0.14))
        readonly property color track: root.ccMix(Qt.rgba(0, 0, 0, 0.12), Qt.rgba(1, 1, 1, 0.20))
        readonly property color content: dark ? "#1E1E1E" : "#F5F5F7"
        readonly property color card: dark ? "#2B2B2D" : "#FFFFFF"
        readonly property color cardBorder: root.ccMix(Qt.rgba(0, 0, 0, 0.08), Qt.rgba(1, 1, 1, 0.07))
        readonly property color switchOff: root.ccMix(Qt.rgba(0, 0, 0, 0.16), Qt.rgba(1, 1, 1, 0.22))
    }

    // ═════════════ REUSABLE COMPONENTS ═════════════
    // (inline components don't see ids of this file, so everything arrives through properties / `t` = palette)

    // Hand-drawn monochrome glyphs on an 18×18 grid (no icon theme needed)
    component Glyph: Canvas {
        id: gl
        property string kind: ""
        property color color: "white"
        property real level: 3          // speaker / sun intensity 0..3, wifi bars 0..3, battery 0..100
        property bool flag: false       // "disabled" slash for wifi / bluetooth
        width: 18; height: 18
        antialiasing: true
        onKindChanged: requestPaint()
        onColorChanged: requestPaint()
        onLevelChanged: requestPaint()
        onFlagChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            var ctx = getContext("2d");
            ctx.reset();
            var s = Math.min(width, height) / 18;
            ctx.scale(s, s);
            ctx.strokeStyle = color;
            ctx.fillStyle = color;
            ctx.lineWidth = 1.5;
            ctx.lineCap = "round";
            ctx.lineJoin = "round";
            var PI = Math.PI;
            function circ(x, y, r) { ctx.beginPath(); ctx.arc(x, y, r, 0, PI * 2); }
            function line(x1, y1, x2, y2) { ctx.beginPath(); ctx.moveTo(x1, y1); ctx.lineTo(x2, y2); ctx.stroke(); }
            function poly(p, fill) {
                ctx.beginPath(); ctx.moveTo(p[0], p[1]);
                for (var i = 2; i < p.length; i += 2) ctx.lineTo(p[i], p[i + 1]);
                if (fill) { ctx.closePath(); ctx.fill(); } else ctx.stroke();
            }
            // filled polygon with rounded corners (radius r), used by the media icons
            function rpoly(p, r) {
                var n = p.length / 2;
                ctx.beginPath();
                ctx.moveTo((p[0] + p[2 * (n - 1)]) / 2, (p[1] + p[2 * (n - 1) + 1]) / 2);
                for (var q = 0; q < n; q++) {
                    var x = p[2 * q], y = p[2 * q + 1];
                    var nx = p[2 * ((q + 1) % n)], ny = p[2 * ((q + 1) % n) + 1];
                    ctx.arcTo(x, y, (x + nx) / 2, (y + ny) / 2, r);
                }
                ctx.closePath(); ctx.fill();
            }
            function rrect(x, y, w, h, r) {
                ctx.beginPath(); ctx.moveTo(x + r, y); ctx.lineTo(x + w - r, y); ctx.arcTo(x + w, y, x + w, y + r, r);
                ctx.lineTo(x + w, y + h - r); ctx.arcTo(x + w, y + h, x + w - r, y + h, r);
                ctx.lineTo(x + r, y + h); ctx.arcTo(x, y + h, x, y + h - r, r);
                ctx.lineTo(x, y + r); ctx.arcTo(x, y, x + r, y, r); ctx.closePath();
            }
            var k = kind, i2;

            if (k === "arch") {
                ctx.translate(0.43, 0);
                ctx.beginPath();
                ctx.moveTo(8.54, 0.45);
                ctx.bezierCurveTo(7.78, 2.32, 7.32, 3.54, 6.48, 5.35);
                ctx.bezierCurveTo(7, 5.9, 7.63, 6.54, 8.67, 7.26);
                ctx.bezierCurveTo(7.56, 6.81, 6.8, 6.35, 6.23, 5.87);
                ctx.bezierCurveTo(5.15, 8.13, 3.45, 11.35, 0, 17.55);
                ctx.bezierCurveTo(2.71, 15.98, 4.81, 15.02, 6.77, 14.65);
                ctx.lineTo(6.64, 13.49);
                ctx.lineTo(6.64, 13.4);
                ctx.bezierCurveTo(6.68, 11.67, 7.59, 10.33, 8.66, 10.42);
                ctx.bezierCurveTo(9.72, 10.51, 10.56, 12, 10.51, 13.73);
                ctx.lineTo(10.4, 14.66);
                ctx.bezierCurveTo(12.34, 15.04, 14.44, 16, 17.13, 17.55);
                ctx.bezierCurveTo(16.6, 16.58, 16.12, 15.71, 15.67, 14.88);
                ctx.bezierCurveTo(14.96, 14.33, 14.22, 13.61, 12.75, 12.86);
                ctx.bezierCurveTo(13.77, 13.13, 14.51, 13.44, 15.08, 13.78);
                ctx.bezierCurveTo(10.24, 6.35, 9.4, 3.82, 8.54, 0.45);
                ctx.closePath();
                ctx.fill();
            } else if (k === "wifi") {
                var radii = [3.8, 7.2, 10.6];
                for (i2 = 0; i2 < 3; i2++) {
                    if (i2 >= level) ctx.globalAlpha = 0.3; else ctx.globalAlpha = 1;
                    ctx.beginPath(); ctx.arc(9, 14.6, radii[i2], -PI * 0.75, -PI * 0.25); ctx.stroke();
                }
                ctx.globalAlpha = 1;
                circ(9, 14.6, 1.3); ctx.fill();
                if (flag) line(2.5, 2.5, 15.5, 15.5);
            } else if (k === "bluetooth") {
                poly([5, 5.5, 13, 12.5, 9, 16, 9, 2, 13, 5.5, 5, 12.5], false);
                if (flag) line(2.5, 2.5, 15.5, 15.5);
            } else if (k === "airdrop") {
                var gap = PI * 0.28;
                ctx.beginPath(); ctx.arc(9, 9.6, 6.8, PI * 0.5 + gap, PI * 2.5 - gap, false); ctx.stroke();
                ctx.beginPath(); ctx.arc(9, 9.6, 4.4, PI * 0.5 + gap * 1.05, PI * 2.5 - gap * 1.05, false); ctx.stroke();
                ctx.beginPath(); ctx.arc(9, 9.6, 2.1, PI * 0.5 + gap * 1.15, PI * 2.5 - gap * 1.15, false); ctx.stroke();
                circ(9, 9.6, 1.0); ctx.fill();
            } else if (k === "airplane") {
                line(9, 1.8, 9, 16.2);
                poly([2, 10.5, 9, 7, 16, 10.5], false);
                poly([6, 15.5, 9, 13.5, 12, 15.5], false);
            } else if (k === "moon") {
                circ(9, 9, 6.8); ctx.fill();
                ctx.globalCompositeOperation = "destination-out";
                circ(12.2, 6.4, 5.6); ctx.fill();
                ctx.globalCompositeOperation = "source-over";
            } else if (k === "sun") {
                var r = 2.2 + level * 0.5, a = r + 2.2, b = a + 1.2 + level * 0.4;
                circ(9, 9, r); ctx.stroke();
                for (i2 = 0; i2 < 8; i2++) {
                    var ang = i2 * PI / 4;
                    line(9 + Math.cos(ang) * a, 9 + Math.sin(ang) * a, 9 + Math.cos(ang) * b, 9 + Math.sin(ang) * b);
                }
            } else if (k === "nightshift") {
                ctx.beginPath(); ctx.arc(9, 11, 4, PI, PI * 2); ctx.stroke();
                line(2, 11, 16, 11);
                line(5.5, 14.5, 12.5, 14.5);
                line(9, 3.2, 9, 5);
                line(3.6, 5.6, 4.9, 6.9);
                line(14.4, 5.6, 13.1, 6.9);
            } else if (k === "coffee") {
                ctx.beginPath(); ctx.moveTo(3.5, 7.5); ctx.lineTo(12, 7.5); ctx.lineTo(12, 11.5);
                ctx.quadraticCurveTo(12, 15, 7.75, 15); ctx.quadraticCurveTo(3.5, 15, 3.5, 11.5); ctx.closePath(); ctx.stroke();
                ctx.beginPath(); ctx.arc(12.4, 10, 2.2, -PI * 0.5, PI * 0.5); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(6, 2.6); ctx.quadraticCurveTo(7.2, 4, 6, 5.4); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(9.4, 2.6); ctx.quadraticCurveTo(10.6, 4, 9.4, 5.4); ctx.stroke();
            } else if (k === "speaker") {
                poly([2.2, 7, 5.4, 7, 9.2, 3.6, 9.2, 14.4, 5.4, 11, 2.2, 11], true);
                if (level <= 0) {
                    line(12, 6.8, 16, 11.2); line(16, 6.8, 12, 11.2);
                } else {
                    for (i2 = 1; i2 <= Math.min(2, Math.ceil(level / 1.5)); i2++) {
                        ctx.beginPath(); ctx.arc(9.2, 9, 2.4 + i2 * 3.0, -0.62, 0.62); ctx.stroke();
                    }
                }
            } else if (k === "record") {
                circ(9, 9, 7); ctx.stroke();
                circ(9, 9, 3.7); ctx.fill();
            } else if (k === "stoprec") {
                circ(9, 9, 7); ctx.stroke();
                rrect(5.9, 5.9, 6.2, 6.2, 1.6); ctx.fill();
            } else if (k === "mic") {
                rrect(6.5, 1.8, 5, 8.6, 2.5); ctx.stroke();
                ctx.beginPath(); ctx.arc(9, 8.4, 5, 0.12, PI - 0.12, false); ctx.stroke();
                line(9, 13.4, 9, 16); line(6.2, 16, 11.8, 16);
                if (flag) line(2.5, 2.5, 15.5, 15.5);
            } else if (k === "headphones") {
                ctx.beginPath(); ctx.arc(9, 9.8, 5.9, PI, 0, false); ctx.stroke();
                rrect(2.5, 9.4, 3.3, 5.8, 1.5); ctx.fill();
                rrect(12.2, 9.4, 3.3, 5.8, 1.5); ctx.fill();
            } else if (k === "monitor") {
                rrect(2, 3, 14, 9.4, 1.8); ctx.stroke();
                line(6.4, 15.4, 11.6, 15.4); line(9, 12.4, 9, 15.4);
            } else if (k === "camera") {
                rrect(2, 4.6, 14, 9.6, 2.2); ctx.stroke();
                circ(9, 9.4, 2.7); ctx.stroke();
                line(6.8, 3, 11.2, 3);
            } else if (k === "gamepad") {
                // game controller: rounded body, d-pad, two buttons
                ctx.beginPath();
                ctx.moveTo(5, 5); ctx.lineTo(13, 5);
                ctx.bezierCurveTo(16.4, 5, 17.4, 9.5, 16.6, 12.6); ctx.bezierCurveTo(16.1, 14.4, 14.2, 14.6, 13.1, 13.2);
                ctx.lineTo(11.8, 11.6); ctx.lineTo(6.2, 11.6); ctx.lineTo(4.9, 13.2);
                ctx.bezierCurveTo(3.8, 14.6, 1.9, 14.4, 1.4, 12.6); ctx.bezierCurveTo(0.6, 9.5, 1.6, 5, 5, 5);
                ctx.closePath(); ctx.stroke();
                line(5.3, 7.4, 5.3, 10.2); line(3.9, 8.8, 6.7, 8.8);
                circ(12.4, 8.0, 0.9); ctx.fill();
                circ(14.0, 9.6, 0.9); ctx.fill();
            } else if (k === "ethernet") {
                // Apple's Ethernet symbol: <···>
                poly([5.2, 4.6, 1.6, 9, 5.2, 13.4], false);
                poly([12.8, 4.6, 16.4, 9, 12.8, 13.4], false);
                circ(6.5, 9, 1.1); ctx.fill();
                circ(9, 9, 1.1); ctx.fill();
                circ(11.5, 9, 1.1); ctx.fill();
            } else if (k === "play") {
                rpoly([5, 3.2, 15, 9, 5, 14.8], 0.8);
            } else if (k === "pause") {
                rrect(4.2, 3.4, 3.4, 11.2, 0.7); ctx.fill();
                rrect(10.4, 3.4, 3.4, 11.2, 0.7); ctx.fill();
            } else if (k === "next") {
                rpoly([1.8, 4, 8.6, 9, 1.8, 14], 0.6);
                rpoly([9.4, 4, 16.2, 9, 9.4, 14], 0.6);
            } else if (k === "prev") {
                rpoly([16.2, 4, 9.4, 9, 16.2, 14], 0.6);
                rpoly([8.6, 4, 1.8, 9, 8.6, 14], 0.6);
            } else if (k === "note") {
                line(7, 12.5, 7, 3.5); line(7, 3.5, 14, 2.2); line(14, 2.2, 14, 11);
                circ(5.2, 13, 2); ctx.fill();
                circ(12.2, 11.6, 2); ctx.fill();
            } else if (k === "search") {
                circ(7.6, 7.6, 4.8); ctx.stroke();
                line(11.2, 11.2, 15.4, 15.4);
            } else if (k === "cc") {
                // Authentic macOS switch.2: top capsule outlined (knob right), bottom capsule filled (knob left cut out)
                ctx.lineWidth = 1.3;
                rrect(2.2, 3.0, 13.6, 5.2, 2.6); ctx.stroke();
                circ(13.0, 5.6, 1.55); ctx.fill();
                rrect(2.2, 9.8, 13.6, 5.2, 2.6); ctx.fill();
                ctx.globalCompositeOperation = "destination-out";
                circ(5.0, 12.4, 1.55); ctx.fill();
                ctx.globalCompositeOperation = "source-over";
            } else if (k === "volume") {
                poly([2.2, 7, 5.4, 7, 9.2, 3.6, 9.2, 14.4, 5.4, 11, 2.2, 11], true);
                ctx.beginPath(); ctx.arc(9.2, 9, 4.4, -0.62, 0.62); ctx.stroke();
                ctx.beginPath(); ctx.arc(9.2, 9, 7.4, -0.62, 0.62); ctx.stroke();
            } else if (k === "bolt") {
                poly([10, 1.5, 4.5, 10, 8.4, 10, 7.6, 16.5, 13.5, 7.6, 9.6, 7.6], true);
            } else if (k === "appstore") {
                line(9, 2.8, 3.8, 14.6);
                line(9, 2.8, 14.2, 14.6);
                line(5.4, 11.2, 12.6, 11.2);
            } else if (k === "folder") {
                ctx.beginPath();
                ctx.moveTo(2.2, 13);
                ctx.lineTo(2.2, 5.6);
                ctx.arcTo(2.2, 3.8, 4, 3.8, 1.8);
                ctx.lineTo(6.6, 3.8);
                ctx.lineTo(8.2, 5.8);
                ctx.lineTo(14, 5.8);
                ctx.arcTo(15.8, 5.8, 15.8, 7.6, 1.8);
                ctx.lineTo(15.8, 13);
                ctx.arcTo(15.8, 15.2, 13.6, 15.2, 2.2);
                ctx.lineTo(4.4, 15.2);
                ctx.arcTo(2.2, 15.2, 2.2, 13, 2.2);
                ctx.closePath(); ctx.stroke();
            } else if (k === "layers") {
                ctx.beginPath(); ctx.moveTo(9, 2.4); ctx.lineTo(15.6, 5.8); ctx.lineTo(9, 9.2); ctx.lineTo(2.4, 5.8); ctx.closePath(); ctx.stroke();
                poly([2.4, 9.2, 9, 12.6, 15.6, 9.2], false);
                poly([2.4, 12.4, 9, 15.8, 15.6, 12.4], false);
            } else if (k === "clipboard") {
                rrect(3.6, 3.4, 10.8, 12.6, 2); ctx.stroke();
                rrect(6.4, 1.9, 5.2, 3.4, 1.2); ctx.stroke();
                line(6.4, 9, 11.6, 9);
                line(6.4, 12, 10, 12);
            } else if (k === "smile") {
                circ(9, 9, 6.6); ctx.stroke();
                circ(6.7, 7.5, 0.95); ctx.fill();
                circ(11.3, 7.5, 0.95); ctx.fill();
                ctx.beginPath(); ctx.arc(9, 9.2, 3.7, 0.25, PI - 0.25, false); ctx.stroke();
            } else if (k === "doc") {
                ctx.beginPath(); ctx.moveTo(4.6, 2.2); ctx.lineTo(10.2, 2.2); ctx.lineTo(13.8, 5.8); ctx.lineTo(13.8, 15.8); ctx.lineTo(4.6, 15.8); ctx.closePath(); ctx.stroke();
                poly([10.2, 2.2, 10.2, 5.8, 13.8, 5.8], false);
                line(6.8, 9.6, 11.6, 9.6);
                line(6.8, 12.4, 11.6, 12.4);
            } else if (k === "link") {
                ctx.save(); ctx.translate(9, 9); ctx.rotate(-PI / 4);
                rrect(-7.2, -2.7, 8.2, 5.4, 2.7); ctx.stroke();
                rrect(-1, -2.7, 8.2, 5.4, 2.7); ctx.stroke();
                ctx.restore();
            } else if (k === "photo") {
                rrect(2.4, 3.4, 13.2, 11.2, 2.2); ctx.stroke();
                circ(6.4, 7.4, 1.3); ctx.fill();
                poly([3.2, 13.4, 7.6, 9.4, 10.4, 12, 12.4, 10.2, 14.8, 13.4], false);
            } else if (k === "return") {
                poly([14.5, 4, 14.5, 10, 4.5, 10], false);
                poly([7.5, 7, 4.5, 10, 7.5, 13], false);
            } else if (k === "dots") {
                circ(3.6, 9, 1.35); ctx.fill();
                circ(9, 9, 1.35); ctx.fill();
                circ(14.4, 9, 1.35); ctx.fill();
            } else if (k === "lock") {
                rrect(3.6, 8, 10.8, 7.8, 2); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(6, 8); ctx.lineTo(6, 6); ctx.arc(9, 6, 3, PI, 0, false); ctx.lineTo(12, 8); ctx.stroke();
            } else if (k === "power") {
                ctx.beginPath(); ctx.arc(9, 9.6, 6, -PI / 2 + 0.65, -PI / 2 - 0.65 + PI * 2, false); ctx.stroke();
                line(9, 2.2, 9, 8.4);
            } else if (k === "restart") {
                ctx.beginPath(); ctx.arc(9, 9, 5.8, -1.0, 4.4, false); ctx.stroke();
                poly([9.7, 2.7, 6.6, 1.6, 7.8, 5.4], true);
            } else if (k === "logout") {
                poly([9, 3, 3.5, 3, 3.5, 15, 9, 15], false);
                line(7.5, 9, 15.5, 9);
                poly([12.5, 6, 15.5, 9, 12.5, 12], false);
            } else if (k === "contrast") {
                circ(9, 9, 6.5); ctx.stroke();
                ctx.beginPath(); ctx.arc(9, 9, 6.5, -PI / 2, PI / 2, false); ctx.closePath(); ctx.fill();
            } else if (k === "check") {
                poly([3.5, 9.5, 7.5, 13.5, 14.5, 4.5], false);
            } else if (k === "chevL") {
                poly([11, 3.5, 5.5, 9, 11, 14.5], false);
            } else if (k === "chevR") {
                poly([7, 3.5, 12.5, 9, 7, 14.5], false);
            } else if (k === "bell") {
                ctx.beginPath(); ctx.moveTo(3.4, 12.9);
                ctx.bezierCurveTo(4.6, 11.8, 5.0, 10.6, 5.0, 8.2);
                ctx.bezierCurveTo(5.0, 5.6, 6.8, 3.9, 9.0, 3.9);
                ctx.bezierCurveTo(11.2, 3.9, 13.0, 5.6, 13.0, 8.2);
                ctx.bezierCurveTo(13.0, 10.6, 13.4, 11.8, 14.6, 12.9);
                ctx.closePath(); ctx.stroke();
                line(9, 2.2, 9, 3.9);
                ctx.beginPath(); ctx.arc(9, 14.3, 1.7, 0.25, PI - 0.25); ctx.stroke();
            } else if (k === "close") {
                line(5, 5, 13, 13); line(13, 5, 5, 13);
            } else if (k === "gear") {
                circ(9, 9, 2.6); ctx.stroke();
                for (i2 = 0; i2 < 8; i2++) {
                    var g2 = i2 * PI / 4;
                    line(9 + Math.cos(g2) * 5.6, 9 + Math.sin(g2) * 5.6, 9 + Math.cos(g2) * 7.6, 9 + Math.sin(g2) * 7.6);
                }
                circ(9, 9, 5.6); ctx.stroke();
            } else if (k === "airpods") {
                // Paired earbuds silhouettes (left & right stems)
                ctx.lineWidth = 1.4;
                rrect(2.3, 3.2, 4.8, 5.2, 2.4); ctx.fill();
                rrect(10.9, 3.2, 4.8, 5.2, 2.4); ctx.fill();
                line(5.4, 7.8, 6.2, 15.2);
                line(12.6, 7.8, 11.8, 15.2);
            } else if (k === "noise_off") {
                circ(9, 9, 5.8); ctx.stroke();
                circ(9, 9, 1.9); ctx.fill();
            } else if (k === "anc") {
                circ(9, 9, 6.4); ctx.stroke();
                circ(9, 9, 3.1); ctx.fill();
            } else if (k === "transparency") {
                circ(9, 9, 2.7); ctx.stroke();
                ctx.beginPath(); ctx.arc(9, 9, 6.2, -0.45 * PI, 0.45 * PI, false); ctx.stroke();
                ctx.beginPath(); ctx.arc(9, 9, 6.2, 0.55 * PI, 1.45 * PI, false); ctx.stroke();
            } else if (k === "adaptive") {
                circ(9, 9, 2.6); ctx.fill();
                ctx.beginPath(); ctx.arc(9, 9, 6.2, 0.42 * PI, 1.38 * PI, false); ctx.stroke();
                ctx.beginPath(); ctx.arc(9, 9, 6.2, -0.32 * PI, 0.25 * PI, false); ctx.stroke();
                line(13.8, 2.4, 13.8, 5.6);
                line(12.2, 4.0, 15.4, 4.0);
            } else if (k === "pencil") {
                poly([3.2, 14.8, 4.0, 11.4, 12.2, 3.2, 14.8, 5.8, 6.6, 14.0], false);
                line(10.6, 4.8, 13.2, 7.4);
            } else if (k === "playcircle") {
                // macOS Now Playing menu bar glyph: clean ring with centered play triangle
                ctx.lineWidth = 1.35;
                circ(9, 9, 6.7); ctx.stroke();
                rpoly([7.4, 5.8, 12.6, 9, 7.4, 12.2], 0.45);
            } else if (k === "screenshare") {
                // macOS Screen Sharing / presenting pill icon: display + presenter silhouette
                ctx.lineWidth = 1.35;
                rrect(2.0, 3.2, 14.0, 9.8, 1.8); ctx.stroke();
                line(5.2, 15.2, 10.0, 15.2);
                circ(12.2, 9.1, 1.65); ctx.fill();
                ctx.beginPath();
                ctx.arc(12.2, 13.7, 2.7, PI * 1.05, PI * 1.95, false);
                ctx.closePath(); ctx.fill();
            } else if (k === "user") {
                // macOS Fast User Switching silhouette
                circ(9, 6.0, 2.9); ctx.fill();
                ctx.beginPath();
                ctx.arc(9, 15.6, 5.6, PI * 1.08, PI * 1.92, false);
                ctx.closePath(); ctx.fill();
            } else if (k === "coffee_solid") {
                // Amphetamine-style steaming espresso cup & saucer
                ctx.lineWidth = 1.35;
                ctx.beginPath();
                ctx.moveTo(3.4, 7.2); ctx.lineTo(12.2, 7.2); ctx.lineTo(11.8, 11.1);
                ctx.quadraticCurveTo(11.4, 13.5, 7.8, 13.5);
                ctx.quadraticCurveTo(4.2, 13.5, 3.8, 11.1);
                ctx.closePath(); ctx.fill();
                ctx.beginPath(); ctx.arc(12.2, 9.7, 2.0, -PI * 0.48, PI * 0.48); ctx.stroke();
                line(2.8, 15.0, 13.2, 15.0);
                ctx.lineWidth = 1.25;
                ctx.beginPath(); ctx.moveTo(6.0, 5.2); ctx.quadraticCurveTo(5.3, 3.8, 6.4, 2.4); ctx.stroke();
                ctx.beginPath(); ctx.moveTo(9.4, 5.2); ctx.quadraticCurveTo(8.7, 3.8, 9.8, 2.4); ctx.stroke();
            } else if (k.indexOf("m_") === 0) {
                // ── Apple-menu icons (drawn after the macOS ones; 18x18 grid, 1.5 px strokes) ──
                ctx.lineWidth = 1.4;
                var ell = function (cx, cy, rx, ry, fill) {
                    ctx.save(); ctx.translate(cx, cy); ctx.scale(rx, ry); ctx.beginPath(); ctx.arc(0, 0, 1, 0, PI * 2); ctx.restore();
                    if (fill) ctx.fill(); else ctx.stroke();
                };
                if (k === "m_about") {                       // Linux penguin (Tux), outline
                    ell(9, 9.2, 4.6, 6.6, false);
                    ctx.lineWidth = 1.1; ell(9, 11.6, 2.7, 3.5, false); ctx.lineWidth = 1.4;
                    circ(7.5, 6.2, 0.85); ctx.fill(); circ(10.5, 6.2, 0.85); ctx.fill();
                    poly([7.7, 7.6, 10.3, 7.6, 9, 9.1], true);
                    ell(6.1, 16.3, 2.1, 0.95, true); ell(11.9, 16.3, 2.1, 0.95, true);
                    line(4.5, 10, 3.1, 13.6); line(13.5, 10, 14.9, 13.6);
                } else if (k === "m_settings") {             // System Settings: ring with a half-disc
                    circ(9, 9, 6.7); ctx.stroke();
                    ctx.beginPath(); ctx.arc(9, 9, 3.2, -PI / 2, PI / 2, false); ctx.closePath(); ctx.fill();
                    line(9, 5.6, 9, 12.4);
                } else if (k === "m_sleep") {                // Sleep: ring, lower half filled
                    circ(9, 9, 6.7); ctx.stroke();
                    ctx.beginPath(); ctx.arc(9, 9, 6.7, 0, PI, false); ctx.closePath(); ctx.fill();
                } else if (k === "m_restart") {              // Restart: left-pointing triangle
                    ctx.lineWidth = 1.5;
                    poly([12.6, 3.6, 4.6, 9, 12.6, 14.4, 12.6, 3.6], false);
                } else if (k === "m_power") {                // Shut Down
                    ctx.beginPath(); ctx.arc(9, 9.6, 5.8, -PI / 2 + 0.7, -PI / 2 - 0.7 + PI * 2, false); ctx.stroke();
                    line(9, 2.6, 9, 8.4);
                } else if (k === "m_lock") {                 // Lock Screen: padlock
                    rrect(4, 8, 10, 7.6, 1.8); ctx.stroke();
                    ctx.beginPath(); ctx.moveTo(6.4, 8); ctx.lineTo(6.4, 6.4); ctx.arc(9, 6.4, 2.6, PI, 0, false); ctx.lineTo(11.6, 8); ctx.stroke();
                    circ(9, 11.8, 1.1); ctx.fill();
                } else if (k === "m_logout") {               // Log Out: ring with a person
                    circ(9, 9, 6.7); ctx.stroke();
                    circ(9, 7.2, 1.9); ctx.fill();
                    ctx.beginPath(); ctx.arc(9, 14.4, 4.2, PI * 1.22, PI * 1.78, false); ctx.stroke();
                }
            }
        }
    }

    // Liquid Glass slab (liquidglass.frag) or a flat translucent fallback
    component LGlass: Item {
        id: g
        property Item backdrop: null
        property url shaderUrl: ""
        property bool liquid: false
        property bool dark: true
        property real bx: 0                 // position of this slab inside the backdrop item
        property real by: 0
        property real cornerR: 20
        property real tint: 0.4             // 0..1, from the translucency setting
        property real thickness: 30
        property real strength: 1.0         // liquid glass strength multiplier
        property real rim: 0.45
        property real rimTint: 0            // 1 = rim + border line take a brighter shade of the glass's own local colour
        property real shadowAmt: 1          // outer drop shadow (0 = none)
        property real flatInner: 0          // 1 = no darker inner edge shading (needs the rebuilt liquidglass shader)
        property real ringW: 0              // width (px) of the thin border line along the edge, 0 = none
        property real grain: 0.03
        property real blur: 5               // backdrop blur radius, px (settings slider)
        property bool debug: false
        signal shaderError()

        Rectangle {
            visible: !g.liquid
            anchors.fill: parent
            radius: g.cornerR
            color: g.dark ? Qt.rgba(0.12, 0.12, 0.13, 0.30 + g.tint * 0.9) : Qt.rgba(1, 1, 1, 0.30 + g.tint * 0.7)
            border.width: 1
            border.color: g.dark ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(1, 1, 1, 0.55)
        }
        Loader {
            anchors.fill: parent
            active: g.liquid && g.backdrop !== null && g.visible
            sourceComponent: Item {
                id: lg
                readonly property real m: 72     // extra backdrop captured around the slab (refraction + blur reach)
                readonly property real p: 10     // shader padding (drop shadow)
                // Light pre-smoothing only: the shader handles interior frosted blur while keeping
                // the curved bezel sharp enough so lines behind the glass visibly bend and refract.
                readonly property real ds: 1.0
                readonly property real bn: Math.min(0.14, (1.5 + g.blur * 0.14) / 64.0)
                ShaderEffectSource {
                    id: bsrc
                    sourceItem: g.backdrop
                    hideSource: true
                    live: true
                    visible: false
                    sourceRect: Qt.rect(g.bx - lg.p - lg.m, g.by - lg.p - lg.m,
                                        g.width + 2 * (lg.p + lg.m), g.height + 2 * (lg.p + lg.m))
                    textureSize: Qt.size(Math.max(1, Math.round(sourceRect.width * lg.ds)), Math.max(1, Math.round(sourceRect.height * lg.ds)))
                }
                MultiEffect {
                    id: bblurFx
                    source: bsrc
                    width: bsrc.sourceRect.width * lg.ds; height: bsrc.sourceRect.height * lg.ds
                    blurEnabled: true
                    blurMax: 64
                    blur: Math.min(1.0, lg.bn)
                    autoPaddingEnabled: false
                    visible: false
                }
                // real Gaussian pre-blur of the backdrop (Qt MultiEffect): the glass shader refracts THIS texture,
                // so there are no sampled copies of the background any more
                ShaderEffectSource {
                    id: bblur
                    sourceItem: bblurFx
                    live: true
                    mipmap: true
                    visible: false
                }
                MultiEffect {
                    id: bblur2Fx
                    source: bblur
                    width: bsrc.sourceRect.width * lg.ds; height: bsrc.sourceRect.height * lg.ds
                    blurEnabled: lg.bn > 1.0
                    blurMax: 64
                    blur: Math.max(0.0, Math.min(1.0, lg.bn - 1.0))
                    autoPaddingEnabled: false
                    visible: false
                }
                // second Gaussian pass: only active when the slider goes past a single pass's 64 px limit
                ShaderEffectSource {
                    id: bblur2
                    // the 2nd pass is a pure copy unless the blur radius exceeds one pass: skip it then (same pixels, one GPU pass less)
                    sourceItem: lg.bn > 1.0 ? bblur2Fx : null
                    live: true
                    mipmap: true
                    visible: false
                }
                ShaderEffect {
                    id: fx
                    x: -lg.p; y: -lg.p
                    width: g.width + 2 * lg.p
                    height: g.height + 2 * lg.p
                    fragmentShader: g.shaderUrl
                    onStatusChanged: {
                        console.log("[macbar-glass] shader status:", status, "(0 = compiled, 1 = uncompiled, 2 = error)", log);
                        if (status === ShaderEffect.Error) g.shaderError();
                    }
                    property variant src: lg.bn > 1.0 ? bblur2 : bblur
                    property real padPx: lg.p
                    property vector2d itemSize: Qt.vector2d(width, height)
                    property vector2d glassSize: Qt.vector2d(g.width, g.height)
                    property vector2d srcSize: Qt.vector2d(bsrc.sourceRect.width, bsrc.sourceRect.height)
                    property vector2d srcOffset: Qt.vector2d(lg.m, lg.m)
                    property real pad: lg.p
                    property real radius: g.cornerR
                    property real bezel: Math.min(g.height * 0.34, 22)
                    property real thickness: g.thickness * g.strength * 0.95
                    property real dispersion: 0.055 * g.strength
                    property real magnify: 0.045 * g.strength
                    property real rim: Math.max(0.45, g.rim)
                    property real grain: g.grain * 0.25
                    property real blurPx: 2.5 + Math.min(18.0, g.blur * 0.36)
                    property real tintMix: g.tint * 0.45
                    property real saturation: 1.32
                    property real dark: g.dark ? 1 : 0
                    property real debug: g.debug ? 1 : 0
                    property real shadowAmt: g.shadowAmt
                    property real flatInner: 1
                    property real rimTint: g.rimTint
                    property real ringW: g.ringW
                }
            }
        }
    }

    // Context for a group of glass slabs that all read ONE shared backdrop texture, so a whole panel full of
    // tiles and buttons costs a single backdrop capture instead of one per slab.
    component GlassCtx: QtObject {
        property var src: null                          // the ShaderEffectSource holding the backdrop
        property rect srcRect: Qt.rect(0, 0, 1, 1)      // where that texture sits, in `frame` coordinates
        property Item frame: null                       // coordinate space of srcRect (the popover layer)
        property bool liquid: false
        property url shaderUrl: ""
        property bool dark: true
        property real tint: 0.4
        property real strength: 1.0
        property real blur: 5               // base backdrop blur radius, px (settings slider)
        property real blurMul: 1.0          // scales the backdrop blur radius of every slab in this context
        property real liquidMul: 1.0        // scales refraction / dispersion / magnify of every slab in this context
        property real paneOpacity: 1.0      // <1 lets the compositor blur show through the shader pane
        property real rim: 0.45
        property real rimTint: 0            // 1 = rim + border line take a brighter shade of the glass's own local colour
        property real ringW: 0              // width (px) of the thin border line along the edge, 0 = none
        property color borderTint: "#8A9AB5"   // wallpaper's dominant colour, for the MenuBorder drawn over each slab
        property real borderAmount: 1          // strength of that MenuBorder
        property bool whiteEdge: true       // the light inner ring of the non-liquid pane (off for Spotlight: dark outline only)
        property real grain: 0.03
        property bool debug: false
        signal failed()
    }

    // Glass context for a bar popover, built the way the Control Center builds its own (blurred copy of the backdrop around the
    // popover + a GlassCtx), so the popover's background is drawn by the same GGlass / CornerBorder as the Control Center pages.
    component PopGlassCtx: Item {
        id: pg
        required property Item pop
        required property Item frame
        required property var source
        property real fullW: pop.width
        property real fullH: pop.height
        property bool fromCC: false                 // opened from the Control Center: keeps the global blur setting
        readonly property real topBarBlur: 42       // opened from the top bar: the stronger blur of the old version
        property alias ctx: pgc
        readonly property real m: 64 * root.barPopupScale
        ShaderEffectSource {
            id: pgSrc
            sourceItem: pg.source
            hideSource: true
            live: pg.pop.visible
            visible: false
            sourceRect: Qt.rect(pg.pop.x - pg.m, pg.pop.y - pg.m, pg.fullW * root.barPopupScale + 2 * pg.m, pg.fullH * root.barPopupScale + 2 * pg.m)
        }
        MultiEffect {
            id: pgFx
            source: pgSrc
            width: pgSrc.sourceRect.width; height: pgSrc.sourceRect.height
            blurEnabled: true
            blurMax: 64
            blur: Math.min(0.16, (1.5 + (pgc.blur * pgc.blurMul) * 0.16) / 64.0)
            autoPaddingEnabled: false
            visible: false
        }
        ShaderEffectSource {
            id: pgBlur
            sourceItem: pgFx
            live: pg.pop.visible
            mipmap: true
            visible: false
        }
        GlassCtx {
            id: pgc
            src: pgBlur
            srcRect: pgSrc.sourceRect
            frame: pg.frame
            liquid: root.liquidActive
            shaderUrl: root.glassShaderUrl
            dark: root.effDark
            tint: root.glassOpacity * 0.72
            strength: root.glassLiquid
            rim: root.glassRim * 1.15
            rimTint: 1
            ringW: 0
            borderTint: root.menuBorderColor
            borderAmount: 1
            whiteEdge: false
            grain: root.glassGrain
            blur: pg.fromCC ? Math.max(10, root.glassBlur) : Math.max(14, root.glassBlur)
            debug: root.glassDebug
            onFailed: root.glassState = "failed"
        }
    }

    // One Liquid Glass slab (tile, button, pill, panel) sampling the shared backdrop of its GlassCtx
    component GGlass: Item {
        id: gg
        required property var gx
        property real cornerR: 22
        property real thickness: 24
        property real strengthMul: 1.0
        property real tintMul: 1.0
        property real shadowAmt: 0.5
        property real flatInner: 0          // 1 = drop the darker inner edge shading (needs the rebuilt liquidglass shader)
        readonly property real pad: 10

        // position inside the popover layer; reads every ancestor's x/y so it re-evaluates when anything moves
        function framePos() {
            var px = 0, py = 0, it = gg;
            while (it && it !== gx.frame) { px += it.x; py += it.y; it = it.parent; }
            return Qt.point(px, py);
        }
        readonly property point fp: framePos()

        Rectangle {
            visible: !gg.gx.liquid
            anchors.fill: parent
            radius: gg.cornerR
            // identical to the Dock's "Normal Blur" pane: a translucent tint over the compositor blur
            color: gg.gx.dark ? Qt.rgba(0.10, 0.10, 0.11, gg.gx.niriTiles === true ? 0.72 : gg.gx.tint) : Qt.rgba(1, 1, 1, gg.gx.niriTiles === true ? 0.75 : gg.gx.tint * 0.55)
            border.width: 1
            border.color: gg.gx.dark ? Qt.rgba(0, 0, 0, 0.45) : Qt.rgba(0, 0, 0, 0.12)
            Rectangle {
                anchors.fill: parent
                visible: gg.gx.whiteEdge
                anchors.margins: 1
                radius: parent.radius - 1
                color: "transparent"
                border.width: 1
                border.color: gg.gx.dark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.45)
            }
        }
        Loader {
            anchors.fill: parent
            active: gg.gx.liquid && gg.gx.src !== null && gg.visible
            sourceComponent: Item {
                ShaderEffect {
                    x: -gg.pad; y: -gg.pad
                    width: gg.width + 2 * gg.pad
                    height: gg.height + 2 * gg.pad
                    fragmentShader: gg.gx.shaderUrl
                    onStatusChanged: if (status === ShaderEffect.Error) gg.gx.failed()
                    opacity: gg.gx.paneOpacity
                    property variant src: gg.gx.src
                    property vector2d itemSize: Qt.vector2d(width, height)
                    property vector2d glassSize: Qt.vector2d(gg.width, gg.height)
                    property vector2d srcSize: Qt.vector2d(gg.gx.srcRect.width, gg.gx.srcRect.height)
                    property vector2d srcOffset: Qt.vector2d(gg.fp.x - gg.pad - gg.gx.srcRect.x,
                                                             gg.fp.y - gg.pad - gg.gx.srcRect.y)
                    property real pad: gg.pad
                    property real radius: gg.cornerR
                    property real bezel: Math.min(gg.height * 0.34, 22)
                    property real thickness: gg.thickness * gg.gx.strength * gg.strengthMul * gg.gx.liquidMul * 0.95
                    property real dispersion: 0.055 * gg.gx.strength * gg.strengthMul * gg.gx.liquidMul
                    property real magnify: 0.045 * gg.gx.strength * gg.strengthMul * gg.gx.liquidMul
                    property real rim: gg.gx.rim
                    property real grain: gg.gx.grain * 0.25
                    property real blurPx: 2.5 + Math.min(18.0, gg.gx.blur * gg.gx.blurMul * 0.36)
                    property real tintMix: gg.gx.tint * 0.45 * gg.tintMul
                    property real saturation: 1.32
                    property real dark: gg.gx.dark ? 1 : 0
                    property real debug: gg.gx.debug ? 1 : 0
                    property real shadowAmt: gg.shadowAmt
                    property real flatInner: 1
                    property real rimTint: gg.gx.rimTint
                    property real ringW: gg.gx.ringW
                }
            }
        }
    }

    // Control Center tile: its own Liquid Glass slab (children are laid on top of it)
    component CCTile: Item {
        id: tile
        required property var t
        required property var gx
        property real radius: 34
        // the whole tile is the button: a click anywhere fires clicked(); the round icon inside only shows the on / off state
        property bool on: false
        property string onTint: ""
        property bool clickable: false
        readonly property bool hovered: tma.containsMouse
        readonly property bool pressed: tma.pressed
        // small icon-only tiles (the "circle buttons"): when on, the whole tile turns white. Wide tiles keep their glass
        // (only the round icon inside them turns white), so their text colours stay as they are.
        readonly property bool whole: on && width <= 110
        readonly property color fg: whole ? Qt.rgba(0.07, 0.07, 0.09, 1) : t.fg
        readonly property color fg2: whole ? Qt.rgba(0.07, 0.07, 0.09, 0.55) : t.fg2
        signal clicked()
        scale: (clickable && tma.pressed) ? 0.97 : 1
        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack; easing.overshoot: 2.4 } }
        GGlass { anchors.fill: parent; gx: tile.gx; cornerR: tile.radius; thickness: 22; shadowAmt: 0; flatInner: 1 }
        Rectangle {     // enabled (small tiles only): the whole tile background is solid white
            anchors.fill: parent
            radius: tile.radius
            color: "white"
            opacity: tile.whole ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
        }
        Rectangle {
            anchors.fill: parent
            radius: tile.radius
            color: (tile.clickable && tma.containsMouse) ? (tile.t.dark ? Qt.rgba(1, 1, 1, 0.025) : Qt.rgba(1, 1, 1, 0.07)) : Qt.rgba(1, 1, 1, 0)
            Behavior on color { ColorAnimation { duration: 320; easing.type: Easing.OutCubic } }
        }
        MacParts.CornerBorder { z: 2; anchors.fill: parent; cornerR: tile.radius; dark: tile.gx.dark; tint: tile.gx.borderTint; amount: tile.gx.borderAmount; lineW: 0.8 }
        MouseArea { id: tma; anchors.fill: parent; enabled: tile.clickable; hoverEnabled: true; onClicked: tile.clicked() }
    }

    // Resizable Control Center button: 1x1 circle, 2x1 pill, or 2x2 square depending on cell size.
    component CCButton: Item {
        id: btn
        required property var t
        required property var gx
        property bool on: false
        property string onTint: ""
        property bool splitIconClick: false
        signal clicked()
        signal iconClicked()
        readonly property bool hovered: tile.hovered
        readonly property bool whole: on && width <= 110
        readonly property color fg: whole ? Qt.rgba(0.07, 0.07, 0.09, 1) : t.fg
        readonly property color fg2: whole ? Qt.rgba(0.07, 0.07, 0.09, 0.55) : t.fg2
        scale: tile.pressed ? 0.97 : 1
        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack; easing.overshoot: 2.4 } }
        CCTile {
            id: tile
            anchors.fill: parent
            t: btn.t; gx: btn.gx
            on: btn.on; onTint: btn.onTint
            clickable: true
            radius: btn.radius
            scale: 1
            onClicked: btn.clicked()
        }
        property string kind: ""
        property real level: 3
        property string title: ""
        property string subtitle: ""
        property bool hasArrow: false
        signal arrowClicked()
        readonly property bool isSmall: width <= 110
        readonly property bool isBig: !isSmall && height > 100
        readonly property bool isWide: !isSmall && !isBig
        readonly property bool arrowOn: hasArrow && !isSmall
        readonly property real radius: isBig ? 30 : 34

        CCBtn {
            id: btnIcon
            plain: !btn.splitIconClick || btn.isSmall
            t: btn.t; gx: btn.gx
            d: btn.isBig ? 44 : 40
            x: btn.isSmall ? (btn.width - width) / 2 : 12
            y: btn.isBig ? 12 : (btn.height - height) / 2
            kind: btn.kind; level: btn.level
            on: btn.on; onTint: btn.onTint
            z: btn.splitIconClick && !btn.isSmall ? 3 : 0
            onClicked: if (btn.splitIconClick && !btn.isSmall) btn.iconClicked();
        }
        Column {
            visible: !btn.isSmall
            x: btn.isBig ? 14 : 62
            y: btn.isBig ? btn.height - height - 13 : (btn.height - height) / 2
            width: btn.width - x - (btn.arrowOn && btn.isWide ? 28 : 12)
            spacing: 1
            MacParts.MorphText {
                animateWidth: false; duration: 420
                width: parent.width; elide: Text.ElideRight
                text: btn.title; color: btn.fg
                font.family: root.fontForWeight(Font.DemiBold, btn.t.fam); font.pixelSize: 13; font.weight: Font.DemiBold
            }
            MacParts.MorphText {
                animateWidth: false; duration: 420
                width: parent.width; elide: Text.ElideRight
                visible: btn.subtitle !== ""
                text: btn.subtitle; color: btn.fg2
                font.family: root.fontForWeight(Font.Normal, btn.t.fam); font.pixelSize: 12
            }
        }
        Item {
            id: btnArrow
            visible: btn.arrowOn
            width: 34
            height: btn.isBig ? 44 + 24 : btn.height
            x: btn.width - width; y: 0
            opacity: btn.hovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            Glyph {
                width: 12; height: 12
                x: parent.width - 10 - width
                y: btn.isBig ? 12 + (44 - height) / 2 : (parent.height - height) / 2
                kind: "chevR"
                color: btn.fg2
                scale: arrowMa.containsMouse ? 1.18 : 1
                Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack; easing.overshoot: 2.4 } }
            }
            MouseArea {
                id: arrowMa
                anchors.fill: parent
                enabled: btnArrow.opacity > 0.2
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: btn.arrowClicked()
            }
        }
    }

    // small glass pill button ("Edit Controls", "Done", "Reset")
    component CCPill: Item {
        id: pl
        required property var t
        required property var gx
        property string text: ""
        property bool strong: false
        signal clicked()
        width: plText.implicitWidth + 32; height: 28
        GGlass { anchors.fill: parent; gx: pl.gx; cornerR: 14; thickness: 14; strengthMul: 0.6; shadowAmt: 0; flatInner: 1 }
        MacParts.CornerBorder { z: 2; anchors.fill: parent; cornerR: 14; dark: pl.gx.dark; tint: pl.gx.borderTint; amount: pl.gx.borderAmount; lineW: 0.8 }
        Rectangle {
            anchors.fill: parent; radius: 14
            color: pla.containsMouse ? (pl.t.dark ? Qt.rgba(1, 1, 1, 0.04) : Qt.rgba(1, 1, 1, 0.09)) : Qt.rgba(1, 1, 1, 0)
        }
        Text {
            id: plText
            anchors.centerIn: parent
            text: pl.text
            color: pl.t.fg; font.family: root.fontForWeight(pl.strong ? Font.DemiBold : Font.Normal, pl.t.fam); font.pixelSize: 12
            font.weight: pl.strong ? Font.DemiBold : Font.Normal
        }
        MouseArea { id: pla; anchors.fill: parent; hoverEnabled: true; onClicked: pl.clicked() }
    }

    // round glyph button: Liquid Glass disc, accent-coloured glass when "on"
    // Contour glow (hover): a thin light line along the rounded outline + soft halo, brightest near the cursor
    component ContourGlow: ShaderEffect {
        id: cgl
        property real cornerR: 24
        property bool hovered: false
        property point at: Qt.point(width / 2, height / 2)      // cursor, in the shape's coordinates
        property real pad: 14
        property color glowColor: "white"
        anchors.fill: parent
        anchors.margins: -pad
        fragmentShader: Qt.resolvedUrl("contourglow.frag.qsb")
        property vector2d itemSize: Qt.vector2d(width, height)
        property vector2d mouse: Qt.vector2d(at.x, at.y)
        property real cornerRadius: cornerR
        property real amount: hovered ? 1 : 0
        Behavior on amount { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
        property real spread: Math.max(40, Math.min(width, height) * 0.9)
        property vector4d tint: Qt.vector4d(glowColor.r, glowColor.g, glowColor.b, 1)
        visible: amount > 0.005
    }

    component CCBtn: Item {
        id: b
        required property var t
        required property var gx
        property string kind: ""
        property bool on: false
        property real level: 3
        property bool flag: false
        property string onTint: ""
        property real d: 40
        property real shadow: 0
        signal clicked()
        property bool bounce: false
        property bool glass: true       // false: a flat circle instead of a Liquid Glass disc
        property bool matchMenuBorder: false // use the same outline primitive as Spotlight's search pill
        property bool plain: false      // icon only: no glass disc and no click area of its own (the tile is the button)
        readonly property bool inWide: plain && parent && parent.width > 110     // icon on a wide (two-cell) tile
        // icon on a small (one-cell) tile = a "circle button": a little smaller circle with a bigger icon
        readonly property bool circleBtn: plain && parent && parent.width <= 110
        width: circleBtn ? 21 : d; height: width
        scale: (bounce && bma.pressed) ? 0.88 : 1
        Behavior on scale { NumberAnimation { duration: 230; easing.type: Easing.OutBack; easing.overshoot: 3.2 } }
        GGlass { visible: !b.plain && b.glass; anchors.fill: parent; gx: b.gx; cornerR: b.d / 2; thickness: 14; strengthMul: 0.6; shadowAmt: 0; flatInner: 1 }
        MacParts.CornerBorder { visible: !b.plain && b.glass && !b.matchMenuBorder; z: 2; anchors.fill: parent; cornerR: b.d / 2; dark: b.gx.dark; tint: b.gx.borderTint; amount: b.gx.borderAmount; lineW: 0.8 }
        MacParts.MenuBorder { visible: !b.plain && b.glass && b.matchMenuBorder; z: 2; anchors.fill: parent; cornerR: b.d / 2; dark: root.panelDarkMode; tint: root.menuBorderColor; amount: 0.5 }
        Rectangle {
            anchors.fill: parent
            radius: b.width / 2
            // enabled: solid white fill (the icon carries the accent colour); off: grey circle only on wide tiles
            color: b.on ? "white"
                        : (b.plain ? (b.inWide ? (b.t.dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.14))      // wide tile: grey circle while off
                                               : Qt.rgba(1, 1, 1, 0))                                                 // small tile: none
                                   : (!b.glass ? (b.t.dark ? Qt.rgba(1, 1, 1, bma.containsMouse ? 0.22 : 0.16) : Qt.rgba(0, 0, 0, bma.containsMouse ? 0.18 : 0.14))   // flat, no glass
                                               : (bma.containsMouse ? (b.t.dark ? Qt.rgba(1, 1, 1, 0.04) : Qt.rgba(1, 1, 1, 0.09)) : Qt.rgba(1, 1, 1, 0))))
            Behavior on color { ColorAnimation { duration: 320; easing.type: Easing.OutCubic } }
        }
        // state flip: the icon dips, turns a touch and springs back (motion), while the fill fades
        property real pop: 0
        onOnChanged: popAnim.restart()
        SequentialAnimation {
            id: popAnim
            NumberAnimation { target: b; property: "pop"; to: 1; duration: 120; easing.type: Easing.OutCubic }
            NumberAnimation { target: b; property: "pop"; to: 0; duration: 420; easing.type: Easing.OutQuint }
        }
        Glyph {
            scale: 1 - 0.22 * b.pop
            rotation: (b.on ? -14 : 14) * b.pop
            anchors.centerIn: parent
            width: b.circleBtn ? 23 : b.width * 0.46; height: width
            kind: b.kind; level: b.level; flag: b.flag
            color: b.on ? (b.onTint !== "" ? Qt.color(b.onTint) : b.t.accent) : b.t.fg
            Behavior on color { ColorAnimation { duration: 320; easing.type: Easing.OutCubic } }
        }
        MouseArea { id: bma; anchors.fill: parent; enabled: !b.plain; hoverEnabled: true; onClicked: b.clicked() }
    }

    // thin-line slider: icon at each end, slim rounded track between them
    component CCSlider: Item {
        id: s
        required property var t
        property real value: 0
        property string leftKind: "sun"
        property string rightKind: "sun"
        property real leftLevel: 1
        property real rightLevel: 3
        property var gx: null               // glass context: when set, the knob turns into Liquid Glass while it is held
        property real glassMul: 1.0         // refraction boost for the knob (the macOS-style panel runs its glass very softly)
        signal moved(real v)
        height: 28
        property bool tileHover: false        // the pointer is anywhere over the tile that holds this slider
        readonly property bool hovering: sma.containsMouse || sma.pressed || tileHover
        // knob animation state: hover pops a rounded square in, holding it springs it bigger and turns it to glass
        property real hoverT: hovering ? 1 : 0
        Behavior on hoverT { NumberAnimation { duration: 220; easing.type: Easing.OutBack; easing.overshoot: 2.2 } }
        property real pressT: sma.pressed ? 1 : 0
        Behavior on pressT { NumberAnimation { duration: sma.pressed ? 420 : 300; easing.type: Easing.OutBack; easing.overshoot: 3.0 } }
        readonly property real trackX: 28
        readonly property real trackW: Math.max(1, s.width - 28 - 26)
        // jiggle: the knob stretches, leans and wobbles when the value moves; how hard depends on how fast it moves.
        // `vel` is the smoothed speed (px/ms); `jig` chases a target set from it through a spring, so it overshoots and rings
        // out after the movement stops (the target goes back to 0 shortly after the last change).
        property real vel: 0
        property real jig: 0
        property real lastV: value
        property real lastT: 0
        Behavior on jig { SpringAnimation { spring: 3.4; damping: 0.2; epsilon: 0.004 } }
        onValueChanged: {
            var now = Date.now();
            if (lastT > 0) {
                var dt = Math.max(1, now - lastT);
                vel = vel * 0.45 + ((value - lastV) * trackW / dt) * 0.55;
                jig = Math.max(-1.5, Math.min(1.5, vel * 0.6));
            }
            lastV = value; lastT = now;
            jigIdle.restart();
        }
        Timer { id: jigIdle; interval: 70; onTriggered: { s.vel = 0; s.jig = 0; } }
        Glyph {
            x: 4; anchors.verticalCenter: parent.verticalCenter
            width: 16; height: 16
            kind: s.leftKind; level: s.leftLevel
            color: s.t.fg
        }
        Rectangle {
            x: s.trackX; width: s.trackW; height: 4; radius: 2
            anchors.verticalCenter: parent.verticalCenter
            color: s.t.track
        }
        Rectangle {
            x: s.trackX
            width: Math.max(0, Math.min(1, s.value)) * s.trackW
            height: 4; radius: 2
            anchors.verticalCenter: parent.verticalCenter
            color: s.t.fg
        }
        Glyph {
            x: s.width - 20; anchors.verticalCenter: parent.verticalCenter
            width: 16; height: 16
            kind: s.rightKind; level: s.rightLevel
            color: s.t.fg2
        }
        // the knob: a rounded square on hover; held, it grows with a little spring and becomes Liquid Glass
        Item {
            id: knob
            readonly property real kw: 21 + 6 * s.pressT
            readonly property real kh: 14 + 3 * s.pressT
            width: Math.max(1, kw); height: Math.max(1, kh)
            x: s.trackX + Math.max(0, Math.min(1, s.value)) * s.trackW - width / 2 - s.jig * 3     // trails a little behind when moving
            anchors.verticalCenter: parent.verticalCenter
            visible: s.hoverT > 0.01
            opacity: Math.min(1, s.hoverT * 1.6)
            scale: 0.5 + 0.5 * s.hoverT
            rotation: s.jig * 7
            transform: Scale {      // squash and stretch along the movement: longer and flatter the faster it goes
                origin.x: knob.width / 2; origin.y: knob.height / 2
                xScale: 1 + 0.32 * Math.min(1.5, Math.abs(s.jig))
                yScale: 1 - 0.16 * Math.min(1.5, Math.abs(s.jig))
            }
            readonly property real rad: Math.max(2, Math.min(height / 2, 8 + 3 * s.pressT))
            // solid white-ish square (fades out while the glass takes over)
            Rectangle {
                anchors.fill: parent
                radius: knob.rad
                color: s.t.fg
                opacity: s.gx ? Math.max(0, 1 - s.pressT * 1.4) : 1
            }
            Loader {
                anchors.fill: parent
                active: s.gx !== null && s.pressT > 0.02
                opacity: Math.min(1, s.pressT * 1.6)
                sourceComponent: Item {
                    GGlass { anchors.fill: parent; gx: s.gx; cornerR: knob.rad; thickness: 16; strengthMul: s.glassMul * 0.85; shadowAmt: 0.5 }
                    // the slider bar seen through the glass: the part of the track that lies under the knob
                    Item {
                        anchors.fill: parent
                        clip: true
                        Rectangle {
                            x: s.trackX - knob.x; width: s.trackW; height: 4; radius: 2
                            anchors.verticalCenter: parent.verticalCenter
                            color: Qt.rgba(s.t.fg.r, s.t.fg.g, s.t.fg.b, 0.35)
                        }
                        Rectangle {
                            x: s.trackX - knob.x
                            width: Math.max(0, Math.min(1, s.value)) * s.trackW
                            height: 4; radius: 2
                            anchors.verticalCenter: parent.verticalCenter
                            color: Qt.rgba(s.t.fg.r, s.t.fg.g, s.t.fg.b, 0.9)
                        }
                    }
                    // edge: the same border as the Control Center buttons (thin, brighter shade of the background, fading out at the top-right and bottom-left corners, a bit translucent)
                    MacParts.CornerBorder { z: 2; anchors.fill: parent; cornerR: knob.rad; dark: s.gx.dark; tint: s.gx.borderTint; amount: s.gx.borderAmount; lineW: 0.8 }
                    // glassy sheen: a soft specular highlight along the top, fading out towards the middle
                    Rectangle {
                        anchors.fill: parent
                        radius: knob.rad
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, s.t.dark ? 0.12 : 0.2) }
                            GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.02) }
                            GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, s.t.dark ? 0.04 : 0.08) }
                        }
                    }
                }
            }
        }
        MouseArea {
            id: sma
            anchors.fill: parent
            hoverEnabled: true
            preventStealing: true
            function setFrom(mx) { s.moved(Math.max(0, Math.min(1, (mx - s.trackX) / s.trackW))); }
            onPressed: mouse => setFrom(mouse.x)
            onPositionChanged: mouse => { if (pressed) setFrom(mouse.x); }
        }
    }

    // one device row of the sound popover: round icon (accent when it is the active device), name, optional second line
    component AudioRow: Item {
        id: ar
        required property var t
        property string title: ""
        property string sub: ""
        property string kind: "speaker"
        property bool selected: false
        signal clicked()
        width: parent ? parent.width : 300
        height: 46
        Rectangle {
            anchors.fill: parent
            radius: 12
            color: ar.t.hover
            opacity: arMa.containsMouse ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 90 } }
        }
        Rectangle {
            x: 8
            anchors.verticalCenter: parent.verticalCenter
            width: 32; height: 32; radius: 16
            color: ar.selected ? ar.t.accent : ar.t.btnOff
            Behavior on color { ColorAnimation { duration: 120 } }
            Glyph { anchors.centerIn: parent; width: 16; height: 16; kind: ar.kind; level: 3; color: ar.selected ? "white" : ar.t.fg }
        }
        Column {
            x: 50
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 50 - 14
            spacing: 1
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: ar.title
                color: ar.t.fg
                font.family: root.fontForWeight(ar.selected ? Font.DemiBold : Font.Normal, ar.t.fam); font.pixelSize: 13
                font.weight: ar.selected ? Font.DemiBold : Font.Normal
            }
            Text {
                visible: ar.sub !== ""
                width: parent.width
                elide: Text.ElideRight
                text: ar.sub
                color: ar.t.fg2
                font.family: root.fontForWeight(Font.Normal, ar.t.fam); font.pixelSize: 11
            }
        }
        MouseArea { id: arMa; anchors.fill: parent; hoverEnabled: true; onClicked: ar.clicked() }
    }

    // ── notification card contents (used by the popups and by the notification centre) ──
    component NotifBody: Item {
        id: nb
        required property var t
        property string app: ""
        property string summary: ""
        property string body: ""
        property string icon: ""
        property int urgency: 1
        property real stamp: 0
        property real nowMs: 0
        property bool showClose: false
        property bool showTime: false
        property bool compactShot: false
        signal closeClicked()
        width: parent ? parent.width : 340
        height: compactShot ? 58 : Math.max(74, textCol.height + 30)

        readonly property string agoText: {
            var m = Math.floor((nb.nowMs - nb.stamp) / 60000);
            return m < 1 ? "now" : (m < 60 ? m + "m ago" : (m < 1440 ? Math.floor(m / 60) + "h ago" : Math.floor(m / 1440) + "d ago"));
        }

        Item {
            x: nb.compactShot ? 10 : 14
            y: nb.compactShot ? 9 : 15
            width: nb.compactShot ? 40 : 44
            height: nb.compactShot ? 40 : 44
            Rectangle {
                id: nthumbMask
                anchors.fill: parent
                radius: nb.compactShot ? 9 : 10
                visible: false
                layer.enabled: true
            }
            Rectangle {
                anchors.fill: parent; radius: nb.compactShot ? 9 : 10
                visible: nimg.status !== Image.Ready
                color: nb.t.accent
                Glyph { anchors.centerIn: parent; width: nb.compactShot ? 20 : 24; height: nb.compactShot ? 20 : 24; kind: nb.compactShot ? "photo" : "bell"; color: "white" }
            }
            Image {
                id: nimg
                anchors.fill: parent
                visible: status === Image.Ready
                source: nb.icon
                sourceSize.width: 96; sourceSize.height: 96
                fillMode: nb.compactShot ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                asynchronous: true; smooth: true
                layer.enabled: nb.compactShot && status === Image.Ready
                layer.smooth: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: nthumbMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }
            }
        }
        Column {
            id: textCol
            // a notification updated in place (same id, new text): blur out, refocus on the new wording
            property real refocus: 0
            layer.enabled: refocus > 0.001
            layer.effect: MultiEffect { blurEnabled: true; blurMax: 32; blur: textCol.refocus; autoPaddingEnabled: true }
            opacity: 1 - 0.5 * refocus
            NumberAnimation { id: refocusAnim; target: textCol; property: "refocus"; from: 1; to: 0; duration: 460; easing.type: Easing.OutQuint }
            Connections {
                target: nb
                function onSummaryChanged() { refocusAnim.restart(); }
                function onBodyChanged() { refocusAnim.restart(); }
            }
            x: nb.compactShot ? 60 : 70
            y: nb.compactShot ? Math.max(8, Math.round((nb.height - height) / 2)) : 14
            width: parent.width - (nb.compactShot ? 60 : 70) - 42
            spacing: 1
            Text {
                width: parent.width
                text: nb.urgency === 2 ? I18n.tr("TIME SENSITIVE") : nb.app
                horizontalAlignment: /[\u0590-\u08ff]/.test(text) ? Text.AlignRight : Text.AlignLeft
                visible: !nb.compactShot && text !== ""
                color: nb.urgency === 2 ? nb.t.fg2 : nb.t.fg
                font.family: root.fontForWeight(Font.DemiBold, nb.t.fam); font.pixelSize: nb.urgency === 2 ? 12 : 14
                font.weight: Font.DemiBold
                font.letterSpacing: nb.urgency === 2 ? 0.4 : 0
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                text: nb.summary
                horizontalAlignment: /[\u0590-\u08ff]/.test(text) ? Text.AlignRight : Text.AlignLeft
                visible: text !== ""
                color: nb.t.fg
                font.family: root.fontForWeight(Font.Bold, nb.t.fam); font.pixelSize: nb.compactShot ? 13 : 14; font.weight: Font.Bold
                wrapMode: nb.compactShot ? Text.NoWrap : Text.Wrap; maximumLineCount: nb.compactShot ? 1 : 2; elide: Text.ElideRight
            }
            Text {
                width: parent.width
                text: nb.compactShot ? root.shotDisplaySub(nb.body) : nb.body
                horizontalAlignment: /[\u0590-\u08ff]/.test(text) ? Text.AlignRight : Text.AlignLeft
                visible: text !== ""
                color: nb.compactShot ? nb.t.fg2 : nb.t.fg
                font.family: root.fontForWeight(Font.Normal, nb.t.fam); font.pixelSize: nb.compactShot ? 11.5 : 13
                wrapMode: nb.compactShot ? Text.NoWrap : Text.Wrap
                maximumLineCount: nb.compactShot ? 1 : 3
                elide: nb.compactShot ? Text.ElideMiddle : Text.ElideRight
            }
        }
        Text {
            visible: nb.showTime && !nb.showClose
            anchors.right: parent.right; anchors.rightMargin: 14
            y: 15
            text: nb.agoText
            color: nb.t.fg2
            font.family: root.fontForWeight(Font.Normal, nb.t.fam); font.pixelSize: 12
        }
        Rectangle {
            id: xbtn
            z: 5
            visible: nb.showClose || nb.compactShot
            anchors.right: parent.right; anchors.rightMargin: nb.compactShot ? 10 : 10
            y: nb.compactShot ? Math.round((parent.height - height) / 2) : 10
            width: 24; height: 24; radius: 12
            color: xma.containsMouse ? nb.t.btnHover : nb.t.btnOff
            opacity: (nb.showClose || xma.containsMouse) ? 1 : 0.72
            Glyph { anchors.centerIn: parent; width: 11; height: 11; kind: "close"; color: nb.t.fg }
            MouseArea { id: xma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: nb.closeClicked() }
        }
    }

    // ── settings window pieces ──
    component PRow: Item {
        id: r
        required property var t
        property string title: ""
        default property alias control: slot.data
        width: parent ? parent.width : 0
        height: 42
        Rectangle { visible: r.y > 0.5; x: 14; width: parent.width - 14; height: 1; color: r.t.sep }
        Text {
            x: 14; anchors.verticalCenter: parent.verticalCenter
            text: r.title; color: r.t.dark ? "#F5F5F7" : "#1D1D1F"
            font.family: root.fontForWeight(Font.Normal, r.t.fam); font.pixelSize: 13
        }
        Item {
            id: slot
            anchors.right: parent.right; anchors.rightMargin: 14
            anchors.verticalCenter: parent.verticalCenter
            width: childrenRect.width; height: childrenRect.height
        }
    }
    component PCard: Rectangle {
        required property var t
        default property alias content: pcol.data
        width: parent ? parent.width : 0
        height: pcol.implicitHeight
        radius: 10
        color: t.card
        border.width: 1
        border.color: t.cardBorder
        Column { id: pcol; width: parent.width }
    }
    component PSwitch: MacParts.GlassSwitch {
        required property var t
        accentColor: "#30D158"
        offColor: t.switchOff
        dark: t.dark
        baseColor: t.dark ? "#2B2B2D" : "#FFFFFF"
        glass: root.liquidActive
        shaderUrl: root.glassShaderUrl
        glassLiquid: root.glassLiquid
        glassRim: root.glassRim
        glassGrain: root.glassGrain
        glassTint: root.glassOpacity
        borderTint: root.menuBorderColor
        onGlassFailed: root.glassState = "failed"
    }
    // same slider as the Control Center (see GlassSlider.qml)
    component PSlider: MacParts.GlassSlider {
        required property var t
        decimals: 2
        width: 190
        fg: t.fg
        trackColor: t.track
        labelColor: t.fg2
        fontFamily: t.fam
        dark: t.dark
        baseColor: t.dark ? "#2B2B2D" : "#FFFFFF"
        glass: root.liquidActive
        shaderUrl: root.glassShaderUrl
        glassLiquid: root.glassLiquid
        glassRim: root.glassRim
        glassGrain: root.glassGrain
        glassTint: root.glassOpacity
        borderTint: root.menuBorderColor
        onGlassFailed: root.glassState = "failed"
    }
    component PSeg: Item {
        id: sg
        required property var t
        property var model: []
        property int current: 0
        property real segWidth: 100
        signal picked(int index)
        width: model.length * segWidth + 4; height: 26
        Rectangle { anchors.fill: parent; radius: 7; color: sg.t.btnOff }
        Rectangle {
            y: 2; x: 2 + sg.current * sg.segWidth; width: sg.segWidth; height: parent.height - 4; radius: 5
            color: sg.t.dark ? "#636366" : "#FFFFFF"
            Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        }
        Row {
            x: 2; y: 2
            Repeater {
                model: sg.model
                delegate: Item {
                    required property var modelData
                    required property int index
                    width: sg.segWidth; height: sg.height - 4
                    Text {
                        anchors.centerIn: parent; text: I18n.tr(parent.modelData)
                        color: sg.t.dark ? "#F5F5F7" : "#1D1D1F"
                        font.family: root.fontForWeight(Font.Normal, sg.t.fam); font.pixelSize: 12
                    }
                    MouseArea { anchors.fill: parent; onClicked: sg.picked(parent.index) }
                }
            }
        }
    }

    // ═════════════ STATE & DATA SOURCES ═════════════
    SystemClock { id: clock; precision: root.showSeconds ? SystemClock.Seconds : SystemClock.Minutes }

    readonly property string clockText: {
        var d = clock.date;
        var tf = root.use24h ? (root.showSeconds ? "HH:mm:ss" : "HH:mm") : (root.showSeconds ? "h:mm:ss AP" : "h:mm AP");
        var t = Qt.formatDateTime(d, tf);
        if (!root.showDate) return t;
        var ds = I18n.locale().toString(d, "ddd d MMM").replace(/\./g, "");
        if (ds.length > 0) ds = ds.charAt(0).toUpperCase() + ds.slice(1);
        return ds + " " + t;
    }

    // active app
    function lookup(appId) {
        if (!appId) return null;
        var e = DesktopEntries.byId(appId);
        if (!e && DesktopEntries.heuristicLookup) e = DesktopEntries.heuristicLookup(appId);
        return e;
    }
    readonly property var activeTl: ToplevelManager.activeToplevel
    readonly property string activeAppId: activeTl ? (activeTl.appId || "") : ""
    readonly property string appName: {
        if (activeAppId === "") return I18n.tr("Desktop");
        // MacShell's own windows (all "org.quickshell")
        if (activeAppId === "org.quickshell") return (activeTl.title === "Clock" || activeTl.title === "App Store") ? I18n.tr(activeTl.title)
                                                     : (activeTl.title === "macshell Settings" ? I18n.tr("System Settings") : "MacShell");
        var e = lookup(activeAppId);
        if (e) return e.name;
        var low = activeAppId.toLowerCase();
        if (low.indexOf("whatsapp") >= 0) return "WhatsApp";
        var pwa = activeAppId.match(/^(?:chrome|chromium|brave|vivaldi|edge)-([a-z0-9.-]+?)__/i);
        if (pwa && pwa[1]) {
            var host = pwa[1].replace(/^(?:web|app|www)\./i, "").split(".")[0];
            if (host.length > 0) return host.charAt(0).toUpperCase() + host.slice(1);
        }
        return activeAppId;
    }
    // Hyprland's view of the focused window (floating / fullscreen / pinned / pid ...), refreshed when a menu opens
    // Preserve Hyprland's extra metadata; other WMs use Ryoku's opaque window IDs.
    property var nativeActiveWin: null
    readonly property var activeWin: macWm.provider === "hyprland"
        ? nativeActiveWin : macWm.focusedClient
    readonly property int activePid: (activeWin && activeWin.pid) ? Number(activeWin.pid) : 0
    function refreshActive() {
        if (macWm.provider === "hyprland" && !awProc.running) awProc.running = true
    }
    onActiveTlChanged: { refreshActive(); swTrack(); }
    onActivePidChanged: syncAppMenuFocus()
    onActiveAppIdChanged: syncAppMenuFocus()
    Process {
        id: awProc
        command: ["hyprctl", "-j", "activewindow"]
        stdout: StdioCollector {
            onStreamFinished: {
                var o = null;
                try { o = JSON.parse(text); } catch (err) { o = null; }
                root.nativeActiveWin = (o && o.address) ? o : null;
            }
        }
    }

    // ── Global Menu (com.canonical.AppMenu.Registrar + com.canonical.dbusmenu) ──
    property var dbusMenuTitles: []
    property int dbusMenuPid: 0
    property string dbusMenuService: ""
    property string dbusMenuPath: ""
    property var dbusSubmenuCache: ({})
    signal dbusSubmenuReady(string menuKey)

    function trMenuLabel(lbl) {
        var s = String(lbl || "");
        if (s === "") return "";
        var norm = s.replace(/\.\.\.$/, "\u2026");
        var t = I18n.tr(norm);
        if (t !== norm) return t;
        return I18n.tr(s);
    }
    function sendAppMenuCmd(obj) {
        if (!appMenuDaemon.running) return;
        try { appMenuDaemon.write(JSON.stringify(obj) + "\n"); } catch (e) {}
    }
    function syncAppMenuFocus() {
        if (root.launcherOnly || !root.barEnabled) return;
        sendAppMenuCmd({ cmd: "focus", pid: root.activePid, appId: root.activeAppId });
    }
    function activateDbusMenuItem(service, path, itemId) {
        sendAppMenuCmd({ cmd: "activate", service: service, path: path, id: itemId });
    }
    function convertDbusItems(rawItems, service, path) {
        var out = [];
        if (!rawItems || !rawItems.length) return out;
        for (var i = 0; i < rawItems.length; i++) {
            var it = rawItems[i];
            if (!it) continue;
            if (it.kind === "sep") {
                out.push(msep());
            } else if (it.kind === "sub") {
                var sub = msub(trMenuLabel(it.label), convertDbusItems(it.items || [], service, path));
                if (it.disabled) sub.disabled = true;
                out.push(sub);
            } else if (it.kind === "item") {
                (function (entry) {
                    var obj = {
                        kind: "item",
                        label: root.trMenuLabel(entry.label),
                        shortcut: entry.shortcut || "",
                        run: function () { root.activateDbusMenuItem(service, path, entry.dbusId); }
                    };
                    if (entry.checked !== undefined) obj.checked = !!entry.checked;
                    if (entry.disabled) obj.disabled = true;
                    out.push(obj);
                })(it);
            }
        }
        return out;
    }
    function requestDbusSubmenu(menuKey) {
        if (!menuKey || menuKey.indexOf("dbus:") !== 0) return;
        var itemId = Number(menuKey.substring(5));
        if (!(itemId > 0) || !dbusMenuService || !dbusMenuPath) return;
        sendAppMenuCmd({ cmd: "open", service: dbusMenuService, path: dbusMenuPath, id: itemId });
    }
    function onAppMenuLine(line) {
        var s = String(line || "").trim();
        if (!s) return;
        var msg = null;
        try { msg = JSON.parse(s); } catch (e) { return; }
        if (!msg || !msg.event) return;
        if (msg.event === "ready") {
            syncAppMenuFocus();
        } else if (msg.event === "menus") {
            if (msg.kind === "dbusmenu" && msg.titles && msg.titles.length > 0) {
                dbusMenuPid = Number(msg.pid) || 0;
                dbusMenuService = String(msg.service || "");
                dbusMenuPath = String(msg.path || "");
                dbusMenuTitles = msg.titles;
                dbusSubmenuCache = ({});
            } else {
                dbusMenuPid = 0;
                dbusMenuService = "";
                dbusMenuPath = "";
                dbusMenuTitles = [];
                dbusSubmenuCache = ({});
            }
        } else if (msg.event === "submenu") {
            var mk = String(msg.menuKey || ("dbus:" + msg.id));
            var items = convertDbusItems(msg.items || [], String(msg.service || dbusMenuService), String(msg.path || dbusMenuPath));
            var next = Object.assign({}, dbusSubmenuCache);
            next[mk] = items;
            dbusSubmenuCache = next;
            dbusSubmenuReady(mk);
        }
    }
    Process {
        id: appMenuDaemon
        running: !root.launcherOnly && root.barEnabled
        command: ["/usr/bin/python3", "-B", "-u", decodeURIComponent(Qt.resolvedUrl("gokko-appmenu.py").toString().replace(/^file:\/\//, ""))]
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => root.onAppMenuLine(line)
        }
        onExited: if (!root.launcherOnly && root.barEnabled) appMenuRestartT.restart()
    }
    Timer {
        id: appMenuRestartT
        interval: 2500
        repeat: false
        onTriggered: if (!root.launcherOnly && root.barEnabled && !appMenuDaemon.running) appMenuDaemon.running = true
    }

    readonly property var menuTitles: {
        var out = [
            { id: "apple", label: "" },
            { id: "app", label: appName, bold: true }
        ];
        if (dbusMenuTitles && dbusMenuTitles.length > 0 && activePid > 0 && dbusMenuPid === activePid) {
            for (var i = 0; i < dbusMenuTitles.length; i++) {
                var dm = dbusMenuTitles[i];
                out.push({ id: dm.id, dbusId: dm.dbusId, label: trMenuLabel(dm.label) });
            }
            return out;
        }
        var kind = appKind(activeAppId.toLowerCase());
        out.push({ id: "file", label: I18n.tr("File") });
        out.push({ id: "edit", label: I18n.tr("Edit") });
        if (kind === "editor") {
            out.push({ id: "selection", label: I18n.tr("Selection") });
            out.push({ id: "view", label: I18n.tr("View") });
            out.push({ id: "go", label: I18n.tr("Go") });
            out.push({ id: "run", label: I18n.tr("Run") });
            out.push({ id: "terminal", label: I18n.tr("Terminal") });
        } else if (kind === "browser") {
            out.push({ id: "view", label: I18n.tr("View") });
            out.push({ id: "tabs", label: I18n.tr("Tabs") });
            out.push({ id: "history", label: I18n.tr("History") });
            out.push({ id: "bookmarks", label: I18n.tr("Bookmarks") });
            out.push({ id: "profiles", label: I18n.tr("Profiles") });
        } else {
            out.push({ id: "view", label: I18n.tr("View") });
        }
        out.push({ id: "window", label: I18n.tr("Window") });
        out.push({ id: "help", label: I18n.tr("Help") });
        return out;
    }

    // audio
    readonly property var sink: Pipewire.defaultAudioSink
    PwObjectTracker { objects: [root.sink] }
    readonly property real volume: (sink && sink.audio) ? sink.audio.volume : 0
    readonly property bool muted: (sink && sink.audio) ? sink.audio.muted : false
    // The OSD mirrors hardware-key changes as well as changes made from this shell.
    property bool osdReady: false
    property bool osdVisible: false
    property string osdKind: "volume"
    property real osdValue: 0
    // The OSD is for hardware keys only: changes made from this shell (Control Center, volume popover, bar scroll,
    // device switching) open a short quiet window for their kind, during which the resulting change is not shown.
    property real osdQuietVolUntil: 0
    property real osdQuietBrightUntil: 0
    function osdQuiet(kind, ms) {
        var t = Date.now() + ms;
        if (kind === "brightness") osdQuietBrightUntil = Math.max(osdQuietBrightUntil, t);
        else osdQuietVolUntil = Math.max(osdQuietVolUntil, t);
    }
    // ── UI sounds (synthesized macOS-style set in ~/.local/share/sounds/macshell, see macshell-make-sounds.py) ──
    readonly property string soundDir: Quickshell.env("HOME") + "/.local/share/sounds/macshell"
    property var soundLast: ({})
    function playSound(name, vol) {
        if (!uiSounds || gaming) return;
        var now = Date.now(), last = soundLast[name] || 0;
        if (now - last < 90) return;                 // a burst of volume steps → one pop per step, not a buzz
        soundLast[name] = now;
        Quickshell.execDetached(["pw-play", "--volume=" + (vol === undefined ? 0.8 : vol), soundDir + "/" + name + ".wav"]);
    }
    onChargingChanged: if (charging && osdReady) playSound("charge")
    function showOsd(kind, value) {
        if (!osdReady) return;
        if (Date.now() < (kind === "brightness" ? osdQuietBrightUntil : osdQuietVolUntil)) return;
        if (kind === "volume") playSound("pop", 0.55 + 0.45 * Math.max(0, Math.min(1, value)));
        osdKind = kind;
        osdValue = Math.max(0, Math.min(1, value));
        osdVisible = true;
        osdTimer.restart();
    }
    onVolumeChanged: showOsd("volume", muted ? 0 : volume)
    onMutedChanged: showOsd("volume", muted ? 0 : volume)
    Timer { id: osdTimer; interval: 1500; onTriggered: root.osdVisible = false }
    Timer { interval: 1200; running: true; repeat: false; onTriggered: root.osdReady = true }
    function setVolume(v) { osdQuiet("volume", 600); if (sink && sink.audio) { sink.audio.muted = false; sink.audio.volume = Math.max(0, Math.min(1, v)); } }
    function toggleMute() { osdQuiet("volume", 600); if (sink && sink.audio) sink.audio.muted = !sink.audio.muted; }
    readonly property var micSource: Pipewire.defaultAudioSource
    PwObjectTracker { objects: [root.micSource] }
    readonly property bool micMuted: (micSource && micSource.audio) ? micSource.audio.muted : true
    function toggleMicMute() { if (micSource && micSource.audio) micSource.audio.muted = !micSource.audio.muted; }
    readonly property real volLevel: muted || volume <= 0.001 ? 0 : (volume < 0.34 ? 1 : (volume < 0.67 ? 2 : 3))
    readonly property real micVolume: (micSource && micSource.audio) ? micSource.audio.volume : 0
    function setMicVolume(v) { if (micSource && micSource.audio) { micSource.audio.muted = false; micSource.audio.volume = Math.max(0, Math.min(1, v)); } }

    // Device lists come straight from the PipeWire graph, so plugging in headphones / a headset updates the picker at once.
    PwObjectTracker { objects: Pipewire.nodes.values }
    function audioDevices(wantOutput) {
        var ns = Pipewire.nodes.values, out = [];
        for (var i = 0; i < ns.length; i++) {
            var n = ns[i];
            if (!n || !n.audio || n.isStream) continue;
            var isOut = n.type !== undefined ? ((n.type & PwNodeType.Sink) !== 0 && (n.type & PwNodeType.Source) === 0) : n.isSink;
            var isIn = n.type !== undefined ? ((n.type & PwNodeType.Source) !== 0 && (n.type & PwNodeType.Sink) === 0) : !n.isSink;
            if (wantOutput ? isOut : isIn) out.push(n);
        }
        out.sort(function (a, b) { return String(a.description || a.name).localeCompare(String(b.description || b.name)); });
        return out;
    }
    // Group playback streams by application: one control per app, even if it owns multiple output streams.
    property int audioTick: 0
    function audioApps() {
        var tick = audioTick, ns = Pipewire.nodes.values, groups = {}, out = [];
        for (var i = 0; i < ns.length; i++) {
            var n = ns[i];
            if (!n || !n.audio || !n.isStream) continue;
            var playback = n.type !== undefined ? ((n.type & PwNodeType.AudioOutStream) !== 0) : !n.isSink;
            if (!playback) continue;
            var p = n.properties || {};
            var name = String(p["application.name"] || p["node.description"] || n.description || p["application.process.binary"] || p["node.name"] || n.name || "App");
            if (name.toLowerCase() === "peak detect") continue;
            var key = String(p["application.id"] || p["application.process.binary"] || name).toLowerCase();
            if (!groups[key]) groups[key] = { key: key, name: name, nodes: [], volume: 0, muted: true };
            var g = groups[key];
            g.nodes.push(n);
            g.volume += Math.max(0, Math.min(1, Number(n.audio.volume) || 0));
            g.muted = g.muted && !!n.audio.muted;
        }
        for (var k in groups) {
            var g = groups[k];
            g.volume /= Math.max(1, g.nodes.length);
            out.push(g);
        }
        out.sort(function (a, b) { return a.name.localeCompare(b.name); });
        return out;
    }
    readonly property var appAudioStreams: audioApps()
    // The list of apps the sliders are built from only changes when an app appears or goes away. appAudioStreams is rebuilt on
    // every volume tick, and feeding it straight to the Repeater destroyed the slider under your finger mid-drag.
    property var appAudioKeys: []
    function syncAppKeys() {
        var k = [], l = appAudioStreams;
        for (var i = 0; i < l.length; i++) k.push(l[i].key);
        if (JSON.stringify(k) !== JSON.stringify(appAudioKeys)) appAudioKeys = k;
    }
    onAppAudioStreamsChanged: syncAppKeys()
    function appByKey(key) {
        var l = appAudioStreams;
        for (var i = 0; i < l.length; i++) if (l[i].key === key) return l[i];
        return null;
    }
    function setAppVolume(app, v) {
        if (!app || !app.nodes) return;
        osdQuiet("volume", 600);
        var value = Math.max(0, Math.min(1, v));
        for (var i = 0; i < app.nodes.length; i++) {
            var n = app.nodes[i];
            if (n && n.audio) { n.audio.muted = false; n.audio.volume = value; }
        }
    }
    readonly property var audioOutputs: audioDevices(true)
    readonly property var audioInputs: audioDevices(false)
    function audioKind(n, isOut) {
        if (!isOut) return "mic";
        var p = n.properties || {}, f = String(p["device.form-factor"] || "").toLowerCase();
        var t = (String(n.description) + " " + String(n.name)).toLowerCase();
        if (f === "headphone" || f === "headset" || /headphone|headset|airpods|buds|bluez/.test(t)) return "headphones";
        if (f === "hdmi" || f === "tv" || f === "monitor" || /hdmi|displayport|display port/.test(t)) return "monitor";
        return "speaker";
    }
    // "Family 17h HD Audio Controller Analog Stereo" -> ["Family 17h HD Audio Controller", "Analog Stereo"]
    function audioSplit(d) {
        d = String(d || "");
        var m = /^(.*?)\s+((?:Analog|Digital|Pro|Stereo|Mono|Speaker|Headphones|Headset|Microphone|Line|HDMI|DisplayPort|S\/PDIF|Surround)\b.*)$/i.exec(d);
        return (m && m[1].length > 2) ? [m[1], m[2]] : [d, ""];
    }
    function chooseAudio(n) {      // make this device the default; wpctl ships with WirePlumber, pactl is the fallback
        if (!n) return;
        osdQuiet("volume", 1500);
        Quickshell.execDetached(["sh", "-c", "wpctl set-default \"$1\" 2>/dev/null || pactl \"$3\" \"$2\"", "sh", String(n.id), String(n.name),
                                 (n.type !== undefined ? ((n.type & PwNodeType.Sink) !== 0) : n.isSink) ? "set-default-sink" : "set-default-source"]);
    }

    // battery
    readonly property var bat: UPower.displayDevice
    readonly property bool hasBattery: bat !== null && bat !== undefined && bat.isPresent
    readonly property real batPct: {
        if (!hasBattery) return 0;
        var p = bat.percentage;
        return Math.round(p <= 1.0 ? p * 100 : p);
    }
    readonly property bool charging: hasBattery && (bat.state === UPowerDeviceState.Charging
                                                     || bat.state === UPowerDeviceState.FullyCharged)
    property bool acOnline: false
    property real batPowerW: 0
    property real acInputW: -1
    property real batVoltageV: 0
    property real batEnergyWh: 0
    property real batFullWh: 0
    property real batDesignWh: 0
    property string batSysStatus: ""
    property bool batConservationMode: false
    property int batChargeLimit: 0
    readonly property bool energyPassthrough: hasBattery && acOnline && (
        batSysStatus === "Not charging"
        || batSysStatus === "Full"
        || bat.state === UPowerDeviceState.PendingCharge
        || bat.state === UPowerDeviceState.FullyCharged
        || (batConservationMode && batPowerW < 0.25)
    )
    readonly property real effectiveBatWatts: batPowerW > 0.01 ? batPowerW : (bat && bat.energyRate > 0.01 ? Math.abs(bat.energyRate) : 0)
    readonly property int batHealthPct: (batDesignWh > 0 && batFullWh > 0) ? Math.min(100, Math.round(batFullWh / batDesignWh * 100)) : 0
    readonly property string batFlowLabel: energyPassthrough
        ? I18n.tr("Battery Bypass")
        : ((batSysStatus === "Charging" || charging) ? I18n.tr("Charging Rate") : I18n.tr("Battery Draw"))
    readonly property string batFlowValue: energyPassthrough
        ? "0.0 W"
        : (((batSysStatus === "Charging" || charging) ? "+" : "-") + effectiveBatWatts.toFixed(1) + " W")
    readonly property string batStatusText: {
        if (!hasBattery) return "";
        if (bat.state === UPowerDeviceState.FullyCharged) return I18n.tr("Fully Charged");
        if (charging) {
            if (bat.timeToFull > 0) {
                var hf = Math.floor(bat.timeToFull / 3600), mf = Math.round((bat.timeToFull % 3600) / 60);
                return I18n.tr("Charging") + " · " + (hf > 0 ? hf + " h " : "") + mf + " " + I18n.tr("min until full");
            }
            return I18n.tr("Charging");
        }
        if (energyPassthrough) {
            var cap = batChargeLimit > 0 ? batChargeLimit : (batConservationMode ? 80 : 0);
            return I18n.tr("Energy Passthrough") + (cap > 0 ? " · " + I18n.tr("Limit ") + cap + "%" : "");
        }
        if (bat.timeToEmpty > 0) {
            var h = Math.floor(bat.timeToEmpty / 3600), m = Math.round((bat.timeToEmpty % 3600) / 60);
            return (h > 0 ? h + " h " : "") + m + I18n.tr(" min remaining");
        }
        return acOnline ? I18n.tr("Connected to AC") : I18n.tr("On Battery");
    }
    property string powerProfile: "balanced"
    function refreshPowerProfile() { if (hasBattery && !ppGetProc.running) ppGetProc.running = true; }
    function refreshBatteryTelemetry() { if (hasBattery && !batStatsProc.running) batStatsProc.running = true; }
    function setPowerProfile(p) {
        powerProfile = p;
        Quickshell.execDetached(["powerprofilesctl", "set", p]);
    }
    Process {
        id: ppGetProc
        running: root.hasBattery
        command: ["powerprofilesctl", "get"]
        stdout: StdioCollector {
            onStreamFinished: {
                var t = text.trim();
                if (t !== "") root.powerProfile = t;
            }
        }
    }
    Process {
        id: batStatsProc
        running: root.hasBattery
        command: ["sh", "-c", [
            "ac_on=0; ac_w=-1; b_st=''; b_pw=0; b_vn=0; b_en=0; b_ef=0; b_ed=0; b_lim=0; cons=0",
            "for d in /sys/class/power_supply/*; do",
            "  [ -r \"$d/type\" ] || continue",
            "  read -r tp < \"$d/type\" 2>/dev/null || continue",
            "  if [ \"$tp\" = 'Mains' ]; then",
            "    [ -r \"$d/online\" ] && read -r on < \"$d/online\" 2>/dev/null && [ \"$on\" = '1' ] && ac_on=1",
            "    if [ -r \"$d/power_now\" ]; then read -r apw < \"$d/power_now\" 2>/dev/null && ac_w=\"$apw\";",
            "    elif [ -r \"$d/current_now\" ] && [ -r \"$d/voltage_now\" ]; then read -r ci < \"$d/current_now\"; read -r vi < \"$d/voltage_now\"; ac_w=$(awk -v c=\"$ci\" -v v=\"$vi\" 'BEGIN{printf \"%.0f\", (c*v)/1000000}'); fi",
            "  elif [ \"$tp\" = 'Battery' ] && [ \"$b_st\" = '' ]; then",
            "    [ -r \"$d/status\" ] && read -r b_st < \"$d/status\" 2>/dev/null",
            "    if [ -r \"$d/power_now\" ]; then read -r b_pw < \"$d/power_now\" 2>/dev/null",
            "    elif [ -r \"$d/current_now\" ] && [ -r \"$d/voltage_now\" ]; then read -r bi < \"$d/current_now\"; read -r bv < \"$d/voltage_now\"; b_pw=$(awk -v c=\"$bi\" -v v=\"$bv\" 'BEGIN{printf \"%.0f\", (c*v)/1000000}'); fi",
            "    [ -r \"$d/voltage_now\" ] && read -r b_vn < \"$d/voltage_now\" 2>/dev/null",
            "    [ -r \"$d/energy_now\" ] && read -r b_en < \"$d/energy_now\" 2>/dev/null",
            "    [ -r \"$d/energy_full\" ] && read -r b_ef < \"$d/energy_full\" 2>/dev/null",
            "    [ -r \"$d/energy_full_design\" ] && read -r b_ed < \"$d/energy_full_design\" 2>/dev/null",
            "    [ -r \"$d/charge_control_end_threshold\" ] && read -r b_lim < \"$d/charge_control_end_threshold\" 2>/dev/null",
            "  fi",
            "done",
            "for cm in /sys/bus/platform/drivers/ideapad_acpi/*/conservation_mode; do [ -r \"$cm\" ] && read -r cons < \"$cm\" 2>/dev/null && break; done",
            "printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\\n' \"$ac_on\" \"$ac_w\" \"$b_st\" \"$b_pw\" \"$b_vn\" \"$b_en\" \"$b_ef\" \"$b_ed\" \"$b_lim\" \"$cons\""
        ].join("\n")]
        stdout: StdioCollector {
            onStreamFinished: {
                var p = text.trim().split("|");
                if (p.length < 10) return;
                root.acOnline = p[0] === "1";
                var acMicro = Number(p[1]);
                root.acInputW = acMicro >= 0 ? Math.abs(acMicro) / 1e6 : -1;
                root.batSysStatus = p[2] || "";
                root.batPowerW = Math.abs(Number(p[3]) || 0) / 1e6;
                root.batVoltageV = (Number(p[4]) || 0) / 1e6;
                root.batEnergyWh = (Number(p[5]) || 0) / 1e6;
                root.batFullWh = (Number(p[6]) || 0) / 1e6;
                root.batDesignWh = (Number(p[7]) || 0) / 1e6;
                root.batChargeLimit = parseInt(p[8], 10) || 0;
                root.batConservationMode = p[9] === "1";
            }
        }
    }

    // media
    property string lastPlayerDbus: ""
    function playerKey(p) {
        return p ? String(p.dbusName || p.identity || p.desktopEntry || "") : "";
    }
    function isIgnoredMediaPlayer(p) {
        if (!p) return true;
        var blob = (String(p.dbusName || "") + " " + String(p.identity || "") + " " + String(p.desktopEntry || "") + " " + String(p.trackTitle || "")).toLowerCase();
        return /whatsapp|com\.zsnow\.whatsapp/i.test(blob);
    }
    readonly property var player: {
        var ps = Mpris.players.values, best = null, bestScore = -1;
        for (var i = 0; i < ps.length; i++) {
            var p = ps[i];
            if (!p || isIgnoredMediaPlayer(p)) continue;
            var k = playerKey(p);
            var hasTrack = (p.trackTitle || "") !== "";
            var paused = p.playbackState === MprisPlaybackState.Paused;
            var playable = p.canPlay === true || p.canPause === true || p.canTogglePlaying === true;
            var sc = 0;
            if (p.isPlaying) sc += 1000;
            if (lastPlayerDbus !== "" && k === lastPlayerDbus && (paused || playable || hasTrack)) sc += 500;
            if (paused) sc += 250;
            if (hasTrack) sc += 150;
            if (playable) sc += 80;
            if (/spotif|vlc|mpv|cider|amberol|elisa|rhythmbox/i.test(k)) sc += 40;
            if (sc > bestScore) { bestScore = sc; best = p; }
        }
        return best;
    }
    onPlayerChanged: {
        var cur = player;
        if (cur && cur.isPlaying) {
            var k = playerKey(cur);
            if (k !== "" && k !== lastPlayerDbus) Qt.callLater(function () { root.lastPlayerDbus = k; });
        }
    }
    // macOS: clicking the Now Playing artwork brings the app that is playing to the front
    // (its window if it has one, MPRIS Raise otherwise, or launches its desktop entry)
    function playerKeys(pl) {
        var out = [];
        function add(v) { v = String(v || "").toLowerCase().trim(); if (v !== "" && out.indexOf(v) < 0) out.push(v); }
        add(pl.desktopEntry);
        add(String(pl.desktopEntry || "").replace(/\.desktop$/, "").split(".").pop());
        add(pl.identity);
        add(String(pl.identity || "").split(" ").pop());
        add(String(pl.dbusName || "").replace(/^org\.mpris\.MediaPlayer2\./, "").replace(/\.instance.*$/, "").replace(/\.instance_.*$/, ""));
        return out;
    }
    function raisePlayer(pl) {
        if (!pl) return false;
        var keys = playerKeys(pl), ts = macWm.toplevels.values, best = null;
        for (var i = 0; i < ts.length && !best; i++) {
            var app = String(ts[i].appId || "").toLowerCase();
            if (app === "") continue;
            for (var k = 0; k < keys.length; k++) {
                if (app === keys[k] || app.split(".").pop() === keys[k]) { best = ts[i]; break; }
            }
        }
        for (var j = 0; j < ts.length && !best; j++) {
            var a2 = String(ts[j].appId || "").toLowerCase();
            if (a2 === "") continue;
            for (var q = 0; q < keys.length; q++)
                if (keys[q].length >= 4 && (a2.indexOf(keys[q]) >= 0 || keys[q].indexOf(a2) >= 0)) { best = ts[j]; break; }
        }
        if (best && best.address) { macWm.focusWindow(best.address); return true; }
        if (pl.canRaise) { try { pl.raise(); return true; } catch (e) { } }
        if (pl.desktopEntry) {
            var ent = null;
            try { ent = DesktopEntries.byId(pl.desktopEntry); } catch (e2) { ent = null; }
            if (ent) { ent.execute(); return true; }
        }
        return false;
    }
    function mediaToggle(pl) {
        if (!pl) return;
        var k = playerKey(pl);
        if (k !== "") lastPlayerDbus = k;
        if (pl.canTogglePlaying === true || (pl.isPlaying ? pl.canPause === true : pl.canPlay === true)) {
            pl.togglePlaying();
        } else {
            var bus = String(pl.dbusName || "").replace(/^org\.mpris\.MediaPlayer2\./, "");
            if (bus !== "") Quickshell.execDetached(["playerctl", "-p", bus, "play-pause"]);
        }
    }

    // wifi
    property bool wifiOn: true
    property string wifiSsid: ""
    property int wifiSignal: 0
    property bool ethernetUp: false             // a wired connection is up (shown with Apple's <···> symbol when Wi-Fi isn't in use)
    readonly property bool showEthernet: ethernetUp && wifiSsid === ""
    readonly property int wifiLevel: !wifiOn ? 0 : (wifiSsid === "" ? 0 : (wifiSignal > 66 ? 3 : (wifiSignal > 33 ? 2 : 1)))
    function refreshWifi() { if (!wifiProc.running) wifiProc.running = true; }
    Process {
        id: wifiProc
        command: ["sh", "-c", "nmcli radio wifi 2>/dev/null; nmcli -t -f ACTIVE,SSID,SIGNAL dev wifi 2>/dev/null | grep '^yes' | head -n1; echo; nmcli -t -f TYPE,STATE dev 2>/dev/null | grep -q '^ethernet:connected$' && echo eth || echo -"]
        stdout: StdioCollector {
            onStreamFinished: {
                var l = text.split("\n");
                root.wifiOn = (l[0] || "").trim() === "enabled";
                root.ethernetUp = l.some(function (x) { return x.trim() === "eth"; });
                var a = (l[1] || "").trim();
                if (a !== "") {
                    var parts = a.split(":");
                    root.wifiSignal = parseInt(parts[parts.length - 1]) || 0;
                    root.wifiSsid = parts.slice(1, parts.length - 1).join(":").replace(/\\/g, "");
                } else { root.wifiSsid = ""; root.wifiSignal = 0; }
            }
        }
    }
    function toggleWifi() {
        root.wifiOn = !root.wifiOn;
        Quickshell.execDetached(["nmcli", "radio", "wifi", root.wifiOn ? "on" : "off"]);
        settleTimer.restart();
    }

    // wifi network list (feeds the Wi-Fi popover)
    property var wifiNets: []                  // [{ ssid, signal, secure, inUse, saved }]
    property var wifiSaved: []                 // [{ uuid, name, ssid, active }]
    property bool wifiScanning: false
    property string wifiBusy: ""               // ssid currently being joined
    property string wifiForgetBusy: ""         // uuid currently being forgotten
    property string wifiError: ""
    function sigLevel(s) { return s > 66 ? 3 : (s > 33 ? 2 : 1); }
    // split an `nmcli -t` line on unescaped colons (and unescape \: and \\)
    function splitNm(line) {
        var out = [], cur = "";
        for (var i = 0; i < line.length; i++) {
            var c = line[i];
            if (c === "\\" && i + 1 < line.length) { cur += line[i + 1]; i++; }
            else if (c === ":") { out.push(cur); cur = ""; }
            else cur += c;
        }
        out.push(cur);
        return out;
    }
    function nmErr(t) {
        var s = (t || "").trim().split("\n")[0].replace(/^Error:\s*/, "");
        if (/secrets were required|no secrets|password/i.test(s)) return "Incorrect password.";
        if (/no network with ssid|not found/i.test(s)) return "Network not found.";
        return s !== "" ? s : "Couldn't join the network.";
    }
    function scanWifi() {
        refreshSavedWifi();
        if (wifiListProc.running) return;
        wifiScanning = true;
        wifiListProc.running = true;
    }
    function refreshSavedWifi() { if (!wifiSavedProc.running) wifiSavedProc.running = true; }
    Process {
        id: wifiSavedProc
        command: ["sh", "-c",
            "nmcli -t -f UUID,NAME,TYPE,ACTIVE connection show 2>/dev/null | while IFS=: read -r u rest; do "
            + "active=${rest##*:}; r2=${rest%:*}; type=${r2##*:}; name=${r2%:*}; "
            + "[ \"$type\" = \"802-11-wireless\" ] || continue; "
            + "ssid=$(nmcli -g 802-11-wireless.ssid connection show uuid \"$u\" 2>/dev/null | head -n1); "
            + "printf 'W:%s\\t%s\\t%s\\t%s\\n' \"$u\" \"$name\" \"$ssid\" \"$active\"; "
            + "done"]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n"), arr = [], i;
                for (i = 0; i < lines.length; i++) {
                    var l = lines[i].replace(/\r$/, "");
                    if (l.indexOf("W:") !== 0) continue;
                    var f = l.substring(2).split("\t");
                    if (f.length < 4 || !f[0]) continue;
                    var name = root.splitNm(f[1]).join(":") || f[1];
                    var ssid = root.splitNm(f[2] || "").join(":");
                    arr.push({ uuid: f[0], name: name, ssid: ssid || name, active: f[3] === "yes" });
                }
                arr.sort(function (a, b) {
                    if (a.active !== b.active) return a.active ? -1 : 1;
                    return a.name.localeCompare(b.name);
                });
                if (JSON.stringify(arr) !== JSON.stringify(root.wifiSaved)) root.wifiSaved = arr;
            }
        }
    }
    Process {
        id: wifiListProc
        command: ["sh", "-c",
            "nmcli dev wifi rescan >/dev/null 2>&1; "
            + "nmcli -t -f NAME,TYPE connection show 2>/dev/null | sed -n 's/:802-11-wireless$//p' | sed 's/^/S:/'; "
            + "nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list --rescan no 2>/dev/null | sed 's/^/N:/'"]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n"), saved = {}, best = {}, i, f;
                for (i = 0; i < lines.length; i++) {
                    if (lines[i].indexOf("S:") === 0) saved[root.splitNm(lines[i].substring(2))[0]] = true;
                }
                for (i = 0; i < lines.length; i++) {
                    if (lines[i].indexOf("N:") !== 0) continue;
                    f = root.splitNm(lines[i].substring(2));
                    if (f.length < 4 || f[1] === "") continue;
                    var ssid = f[1], sig = parseInt(f[2]) || 0, sec = f[3];
                    var n = { ssid: ssid, signal: sig, secure: (sec !== "" && sec !== "--"),
                              inUse: f[0] === "*", saved: saved[ssid] === true };
                    var o = best[ssid];
                    if (!o) best[ssid] = n;
                    else {
                        if (n.signal > o.signal) o.signal = n.signal;
                        if (n.inUse) o.inUse = true;
                    }
                }
                var arr = [];
                for (var k in best) arr.push(best[k]);
                arr.sort(function (a, b) {
                    if (a.inUse !== b.inUse) return a.inUse ? -1 : 1;
                    return b.signal - a.signal;
                });
                if (JSON.stringify(arr) !== JSON.stringify(root.wifiNets)) root.wifiNets = arr;
                root.wifiScanning = false;
            }
        }
        onExited: root.wifiScanning = false
    }
    function connectWifi(ssid, pw) {
        if (wifiConnProc.running) return;
        wifiError = "";
        wifiBusy = ssid;
        var cmd = ["nmcli", "--wait", "25", "dev", "wifi", "connect", ssid];
        if (pw && pw !== "") { cmd.push("password"); cmd.push(pw); }
        wifiConnProc.command = cmd;
        wifiConnProc.running = true;
    }
    Process {
        id: wifiConnProc
        stderr: StdioCollector { onStreamFinished: if (text.trim() !== "") root.wifiError = root.nmErr(text) }
        onExited: (code, status) => {
            root.wifiBusy = "";
            if (code !== 0 && root.wifiError === "") root.wifiError = "Couldn't join the network.";
            if (code === 0) root.wifiError = "";
            wifiAfter.restart();
        }
    }
    function connectSavedWifi(uuid, label) {
        if (wifiConnProc.running || !uuid) return;
        wifiError = "";
        wifiBusy = label || uuid;
        wifiConnProc.command = ["nmcli", "--wait", "25", "connection", "up", "uuid", uuid];
        wifiConnProc.running = true;
    }
    function forgetWifi(uuid) {
        if (wifiForgetProc.running || !uuid) return;
        wifiError = "";
        wifiForgetBusy = uuid;
        wifiForgetProc.command = ["nmcli", "connection", "delete", "uuid", uuid];
        wifiForgetProc.running = true;
    }
    Process {
        id: wifiForgetProc
        stderr: StdioCollector { onStreamFinished: if (text.trim() !== "") root.wifiError = root.nmErr(text) }
        onExited: (code, status) => {
            var uuid = root.wifiForgetBusy;
            root.wifiForgetBusy = "";
            if (code !== 0) {
                if (root.wifiError === "") root.wifiError = "Couldn't forget the network.";
                return;
            }
            root.wifiError = "";
            var remaining = root.wifiSaved.filter(function (x) { return x.uuid !== uuid; });
            if (remaining.length !== root.wifiSaved.length)
                root.wifiSaved = remaining;
            var savedMap = {};
            for (var i = 0; i < remaining.length; i++) {
                if (remaining[i].ssid) savedMap[remaining[i].ssid] = true;
            }
            var nets = root.wifiNets.slice(), changed = false;
            for (var j = 0; j < nets.length; j++) {
                var nowSaved = savedMap[nets[j].ssid] === true;
                if (nets[j].saved !== nowSaved) {
                    nets[j] = { ssid: nets[j].ssid, signal: nets[j].signal, secure: nets[j].secure, inUse: nets[j].inUse, saved: nowSaved };
                    changed = true;
                }
            }
            if (changed) root.wifiNets = nets;
            root.refreshSavedWifi();
            root.refreshWifi();
            root.refreshConnections();
            wifiAfter.restart();
        }
    }
    function disconnectWifi(uuid) {
        if (uuid)
            Quickshell.execDetached(["nmcli", "connection", "down", "uuid", uuid]);
        else
            sh("nmcli -t -f DEVICE,TYPE dev | grep ':wifi$' | cut -d: -f1 | head -n1 | xargs -r nmcli dev disconnect");
        wifiAfter.restart();
    }
    Timer { id: wifiAfter; interval: 1200; onTriggered: { root.scanWifi(); root.refreshWifi(); root.refreshConnections(); } }
    function refreshConnections() { if (!connProc.running) connProc.running = true; }
    Process {
        id: connProc
        command: ["sh", "-c", "nmcli -t -f NAME,TYPE,DEVICE connection show 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                var rows = [], lines = text.split("\n");
                for (var i = 0; i < lines.length; i++) {
                    if (!lines[i]) continue;
                    var f = root.splitNm(lines[i]);
                    if (f.length < 3) continue;
                    var type = f[1];
                    if (type !== "vpn" && type !== "802-3-ethernet") continue;
                    rows.push({ name: f[0], type: type, device: f[2] === "--" ? "" : f[2], active: f[2] !== "--" });
                }
                rows.sort(function (a,b) { return (b.active?1:0)-(a.active?1:0); });
                root.otherConnections = rows;
            }
        }
    }
    function toggleConnection(c) {
        if (!c) return;
        var args = c.active ? ["nmcli", "connection", "down", "id", c.name] : ["nmcli", "connection", "up", "id", c.name];
        Quickshell.execDetached(args); connectionRefresh.restart();
    }
    Timer { id: connectionRefresh; interval: 1200; onTriggered: root.refreshConnections() }

    // ═════════════ BLUETOOTH ═════════════
    property bool btOn: false
    property int btConnected: 0
    property string btConnectedName: ""
    property bool btScanning: false
    property var btDevices: []             // [ { mac, name, icon, connected, paired } ]
    property string btBusy: ""             // mac of device currently connecting/disconnecting/forgetting
    property string btBusyAction: ""       // "connect" | "disconnect" | "forget" | ""
    property string btError: ""

    function btIconFor(name) {
        var n = (name || "").toLowerCase();
        if (n.indexOf("headphone") >= 0 || n.indexOf("headset") >= 0 || n.indexOf("earbud") >= 0 || n.indexOf("airpod") >= 0 || n.indexOf("buds") >= 0 || n.indexOf("wh-") >= 0 || n.indexOf("wf-") >= 0) return "headphones";
        if (n.indexOf("mouse") >= 0 || n.indexOf("trackpad") >= 0 || n.indexOf("magic mouse") >= 0) return "mouse";
        if (n.indexOf("keyboard") >= 0 || n.indexOf("keychron") >= 0) return "keyboard";
        if (n.indexOf("speaker") >= 0 || n.indexOf("soundbar") >= 0 || n.indexOf("echo") >= 0 || n.indexOf("homepod") >= 0) return "speaker";
        if (n.indexOf("controller") >= 0 || n.indexOf("gamepad") >= 0 || n.indexOf("xbox") >= 0 || n.indexOf("dualshock") >= 0 || n.indexOf("dualsense") >= 0) return "gamepad";
        if (n.indexOf("phone") >= 0 || n.indexOf("iphone") >= 0 || n.indexOf("galaxy") >= 0 || n.indexOf("pixel") >= 0) return "phone";
        return "bluetooth";
    }

    function refreshBt() { if (!btProc.running) btProc.running = true; }
    // Query BlueZ directly over D-Bus instead of spawning bluetoothctl per device every 6s
    // (avoids repeated Adv Monitor D-Bus registrations in bluetoothd logs and reduces latency).
    Process {
        id: btProc
        command: ["python3", "-B", "-c",
            "import dbus\n"
            + "try:\n"
            + "    objs = dbus.Interface(dbus.SystemBus().get_object('org.bluez', '/'), 'org.freedesktop.DBus.ObjectManager').GetManagedObjects()\n"
            + "except Exception:\n"
            + "    objs = {}\n"
            + "powered = False\n"
            + "for ifaces in objs.values():\n"
            + "    ad = ifaces.get('org.bluez.Adapter1')\n"
            + "    if ad is not None and bool(ad.get('Powered', False)):\n"
            + "        powered = True\n"
            + "        break\n"
            + "print('P:' + ('yes' if powered else 'no'))\n"
            + "for ifaces in objs.values():\n"
            + "    d = ifaces.get('org.bluez.Device1')\n"
            + "    if not d: continue\n"
            + "    mac = str(d.get('Address', ''))\n"
            + "    if not mac: continue\n"
            + "    pr = 1 if (d.get('Paired', False) or d.get('Bonded', False)) else 0\n"
            + "    c = 1 if d.get('Connected', False) else 0\n"
            + "    b = ifaces.get('org.bluez.Battery1')\n"
            + "    bat = str(int(b['Percentage'])) if (b and 'Percentage' in b) else ''\n"
            + "    name = str(d.get('Alias') or d.get('Name') or mac).replace('\\t', ' ').replace('\\n', ' ')\n"
            + "    print(f'D:{mac}\\t{pr}\\t{c}\\t{bat}\\t{name}')\n"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                function cleanBt(s) { return String(s || "").replace(/\x1b\[[0-9;]*[A-Za-z]/g, "").replace(/[\x00-\x1f\x7f]/g, "").trim(); }
                var lines = text.split("\n"), on = false, devList = [], connCount = 0, firstConnName = "", i;
                for (i = 0; i < lines.length; i++) {
                    var l = lines[i].replace(/\r$/, "");
                    if (!l) continue;
                    if (l.indexOf("P:") === 0) { on = l.toLowerCase().indexOf("yes") >= 0; continue; }
                    if (l.indexOf("D:") !== 0) continue;
                    var f = l.substring(2).split("\t");
                    if (f.length < 5 || !f[0]) continue;
                    var mac = cleanBt(f[0]), isPair = Number(f[1]) > 0, isConn = Number(f[2]) > 0, name = cleanBt(f[4]) || mac;
                    var isMacOnly = /^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$/.test(name);
                    if (isConn) { connCount++; if (!firstConnName) firstConnName = name; }
                    devList.push({ mac: mac, name: name, connected: isConn, paired: isPair, bat: cleanBt(f[3]), icon: root.btIconFor(name), macOnly: isMacOnly });
                }
                root.btOn = on;
                devList.sort(function (a, b) {
                    if (a.connected !== b.connected) return a.connected ? -1 : 1;
                    if (a.paired !== b.paired) return a.paired ? -1 : 1;
                    if (a.macOnly !== b.macOnly) return a.macOnly ? 1 : -1;
                    return a.name.localeCompare(b.name);
                });
                root.btConnected = connCount;
                root.btConnectedName = connCount === 1 ? firstConnName : (connCount > 1 ? connCount + " Connected" : "");
                if (JSON.stringify(devList) !== JSON.stringify(root.btDevices)) root.btDevices = devList;
            }
        }
    }

    // Discovery only lasts while bluetoothctl stays alive (BlueZ stops it when the client exits), so "scan on" has to
    // run for a while with --timeout instead of being fired and forgotten.
    function scanBt() {
        if (!root.btOn || btScanProc.running) return;
        root.btScanning = true;
        btScanProc.running = true;
    }
    Process {
        id: btScanProc
        command: ["sh", "-c", "bluetoothctl --timeout 10 scan on >/dev/null 2>&1 </dev/null; exit 0"]
        onExited: {
            root.btScanning = false;
            root.refreshBt();
        }
    }
    Timer { interval: 2500; repeat: true; running: root.btScanning; onTriggered: root.refreshBt() }

    function connectBt(mac, connected) {
        if (btActionProc.running || !mac) return;
        root.btError = "";
        root.btBusy = mac;
        root.btBusyAction = connected ? "disconnect" : "connect";
        if (connected) {
            btActionProc.command = ["sh", "-c", "bluetoothctl disconnect \"$1\" >/dev/null 2>&1 </dev/null; exit 0", "sh", mac];
        } else {
            // pair first when needed (with a simple agent, no PIN prompt), trust, then connect
            btActionProc.command = ["sh", "-c",
                "d=\"$1\"; "
                + "fail() { m=$(printf '%s\\n' \"$1\" | grep -iE 'fail|error|not available|timeout|rejected|canceled' | tail -n1); "
                + "[ -n \"$m\" ] || m=\"$2\"; echo \"$m\" >&2; exit 1; }; "
                + "if ! bluetoothctl info \"$d\" 2>/dev/null </dev/null | grep -qE 'Paired: yes|Bonded: yes'; then "
                + "o=$(timeout 45 bluetoothctl --agent NoInputNoOutput pair \"$d\" 2>&1 </dev/null); "
                + "printf '%s\\n' \"$o\" | grep -qi 'Pairing successful' || fail \"$o\" 'Could not pair. Put the device in pairing mode and try again.'; "
                + "fi; "
                + "bluetoothctl trust \"$d\" >/dev/null 2>&1 </dev/null; "
                + "o=$(timeout 25 bluetoothctl connect \"$d\" 2>&1 </dev/null); "
                + "printf '%s\\n' \"$o\" | grep -qi 'Connection successful' || fail \"$o\" 'Could not connect to the device.'",
                "sh", mac];
        }
        btActionProc.running = true;
    }
    function forgetBt(mac) {
        if (btActionProc.running || !mac) return;
        root.btError = "";
        root.btBusy = mac;
        root.btBusyAction = "forget";
        btActionProc.command = ["sh", "-c",
            "d=\"$1\"; "
            + "o=$(timeout 10 bluetoothctl remove \"$d\" 2>&1 </dev/null); "
            + "if [ $? -ne 0 ]; then "
            + "m=$(printf '%s\\n' \"$o\" | grep -iE 'fail|error|not available|timeout|rejected|canceled' | tail -n1); "
            + "[ -n \"$m\" ] || m='Could not forget the device.'; echo \"$m\" >&2; exit 1; "
            + "fi",
            "sh", mac];
        btActionProc.running = true;
    }
    Process {
        id: btActionProc
        stderr: StdioCollector { onStreamFinished: if (text.trim() !== "") root.btError = text.trim(); }
        onExited: (code, status) => {
            var act = root.btBusyAction;
            var mac = root.btBusy;
            root.btBusy = "";
            root.btBusyAction = "";
            if (code !== 0) {
                if (root.btError === "")
                    root.btError = act === "forget" ? "Failed to forget device." : "Failed to connect to device.";
                btAfter.restart();
                return;
            }
            if (act === "forget" && mac !== "") {
                var devs = root.btDevices.filter(function (d) { return d.mac !== mac; });
                var connCount = 0, firstConnName = "";
                for (var i = 0; i < devs.length; i++) {
                    if (devs[i].connected) { connCount++; if (!firstConnName) firstConnName = devs[i].name; }
                }
                root.btConnected = connCount;
                root.btConnectedName = connCount === 1 ? firstConnName : (connCount > 1 ? connCount + " Connected" : "");
                root.btDevices = devs;
                root.refreshBt();
                return;
            }
            btAfter.restart();
        }
    }
    Timer { id: btAfter; interval: 800; onTriggered: root.refreshBt() }

    // power: a soft-blocked adapter (rfkill, e.g. after Airplane Mode) refuses "power on", so unblock it first
    function toggleBt() {
        root.btOn = !root.btOn;
        Quickshell.execDetached(["sh", "-c",
            root.btOn ? "rfkill unblock bluetooth 2>/dev/null; sleep 0.3; bluetoothctl power on"
                      : "bluetoothctl power off"]);
        settleTimer.interval = 1500;
        settleTimer.restart();
    }

    // ═════════════ PODCTL (AIRPODS DAEMON + PASSIVE BLE) ═════════════
    property bool podsDaemonUp: false
    property bool podsKnown: false
    property bool podsConnected: false
    property bool podsAapLinked: false
    property string podsAddress: ""
    property string podsName: "AirPods"
    property string podsModel: ""
    property int podsBatLeft: -1
    property int podsBatRight: -1
    property int podsBatCase: -1
    property bool podsChgLeft: false
    property bool podsChgRight: false
    property bool podsChgCase: false
    property int podsBleLeft: -1
    property int podsBleRight: -1
    property int podsBleCase: -1
    property bool podsBleChgLeft: false
    property bool podsBleChgRight: false
    property bool podsBleChgCase: false
    property double podsBleAt: 0
    property int podsCacheLeft: -1
    property int podsCacheRight: -1
    property int podsCacheCase: -1
    property double podsCacheAt: 0
    property double podsNowSec: 0
    property string podsEarLeft: ""
    property string podsEarRight: ""
    property string podsMode: "off"          // off | anc | transparency | adaptive
    property bool podsConvAware: false
    property bool podsEarDetect: false
    property bool podsOneBudAnc: false
    property string podsAutoAnc: "default"   // less-noise | default | more-noise
    property string podsMic: "auto"          // auto | left | right
    property int podsChime: -1               // 0..100 or -1 unknown
    property string podsProfile: "high"      // high | headset | off
    property string podsCodec: ""
    property var podsCodecs: []
    property bool podsIsDefaultSink: false
    property int podsLatency: 0
    property bool podsAutoConnect: true
    property bool podsAutoPopup: true
    property double podsConnectedAtMs: 0
    property double podsLastAutoPopupMs: 0
    property bool podsBleLidKnown: false
    property bool podsBleLidOpen: false
    property bool podsHasOff: true
    property bool podsHasAnc: true
    property bool podsHasTransp: true
    property bool podsHasAdaptive: true
    property bool podsHasConv: true
    property bool podsHasCaseBat: true
    property bool podsBusy: false
    property string podsError: ""
    property var podsCmdQueue: []

    readonly property bool podsBleFresh: podsBleAt > 0 && ((podsNowSec > 0 ? podsNowSec : Date.now() / 1000) - podsBleAt) < 300
    readonly property bool podsBleChgFresh: podsBleAt > 0 && ((podsNowSec > 0 ? podsNowSec : Date.now() / 1000) - podsBleAt) < 120
    readonly property string podsBatSource: (podsConnected && (podsBatLeft >= 0 || podsBatRight >= 0 || podsBatCase >= 0))
        ? "aap"
        : (podsBleFresh && (podsBleLeft >= 0 || podsBleRight >= 0 || podsBleCase >= 0) ? "ble"
           : (podsCacheLeft >= 0 || podsCacheRight >= 0 || podsCacheCase >= 0 ? "cache" : ""))
    readonly property int podsShowLeft: podsBatSource === "aap" ? podsBatLeft
        : (podsBatSource === "ble" ? (podsBleLeft >= 0 ? podsBleLeft : podsCacheLeft) : podsCacheLeft)
    readonly property int podsShowRight: podsBatSource === "aap" ? podsBatRight
        : (podsBatSource === "ble" ? (podsBleRight >= 0 ? podsBleRight : podsCacheRight) : podsCacheRight)
    readonly property int podsShowCase: podsBatSource === "aap"
        ? (podsBatCase >= 0 ? podsBatCase : (podsBleFresh ? podsBleCase : podsCacheCase))
        : (podsBatSource === "ble" ? (podsBleCase >= 0 ? podsBleCase : podsCacheCase) : podsCacheCase)
    readonly property bool podsShowChgLeft: podsBatSource === "aap" ? podsChgLeft : (podsBatSource === "ble" && podsBleChgLeft)
    readonly property bool podsShowChgRight: podsBatSource === "aap" ? podsChgRight : (podsBatSource === "ble" && podsBleChgRight)
    readonly property bool podsShowChgCase: podsBatSource === "aap"
        ? (podsChgCase || (podsBleChgFresh && podsBleChgCase))
        : (podsBatSource === "ble" && podsBleChgCase)

    function podsAvailableModes() {
        if (!root.podsHasAnc) return [];
        var m = [];
        if (root.podsHasOff) m.push("off");
        m.push("anc");
        if (root.podsHasTransp) m.push("transparency");
        if (root.podsHasAdaptive) m.push("adaptive");
        return m;
    }
    function podsModeLabel(m, shortForm) {
        if (m === "anc") return shortForm ? I18n.tr("ANC") : I18n.tr("Noise Cancellation");
        if (m === "transparency") return shortForm ? I18n.tr("Transp.") : I18n.tr("Transparency");
        if (m === "adaptive") return shortForm ? I18n.tr("Adaptive") : I18n.tr("Adaptive Audio");
        return I18n.tr("Off");
    }
    function podsEarLabel(s) {
        if (s === "in_ear") return I18n.tr("In Ear");
        if (s === "in_case") return I18n.tr("In Case");
        if (s === "out" || s === "not_in_ear") return I18n.tr("Out");
        return "";
    }
    function podsModelLabel(m) {
        var map = {
            "pro3": "AirPods Pro 3",
            "pro2_usbc": "AirPods Pro 2 (USB-C)",
            "pro2": "AirPods Pro 2",
            "pro": "AirPods Pro",
            "airpods4_anc": "AirPods 4 (ANC)",
            "airpods4": "AirPods 4",
            "airpods3": "AirPods (3rd gen)",
            "airpods2": "AirPods (2nd gen)",
            "airpods1": "AirPods",
            "max_usbc": "AirPods Max (USB-C)",
            "max": "AirPods Max"
        };
        if (root.podsModel !== "" && map[root.podsModel]) return map[root.podsModel];
        return root.podsModel;
    }
    function podsBatAgeLabel() {
        if (podsBatSource === "aap") return podsBleChgFresh && podsBleChgCase && !podsChgCase ? I18n.tr("Case BLE live") : "";
        if (podsBatSource === "ble") return I18n.tr("BLE live");
        if (podsBatSource === "cache" && podsCacheAt > 0) {
            var nowS = podsNowSec > 0 ? podsNowSec : (Date.now() / 1000);
            var mins = Math.max(1, Math.round((nowS - podsCacheAt) / 60));
            if (mins < 60) return I18n.tr("Last seen ") + mins + "m";
            var hrs = Math.round(mins / 60);
            return I18n.tr("Last seen ") + hrs + "h";
        }
        return "";
    }
    function podsBatSummary(includeCase) {
        var parts = [];
        if (root.podsShowLeft >= 0) parts.push("L " + root.podsShowLeft + "%" + (root.podsShowChgLeft ? "⚡" : ""));
        if (root.podsShowRight >= 0) parts.push("R " + root.podsShowRight + "%" + (root.podsShowChgRight ? "⚡" : ""));
        if (includeCase && root.podsHasCaseBat && root.podsShowCase >= 0)
            parts.push("C " + root.podsShowCase + "%" + (root.podsShowChgCase ? "⚡" : ""));
        return parts.join(" · ");
    }
    function podsTileSubtitle() {
        if (!root.podsDaemonUp && root.podsBatSource !== "ble") return I18n.tr("Daemon Off");
        if (!root.podsConnected) {
            if (root.podsBatSource === "ble") {
                var b = podsBatSummary(true);
                return b !== "" ? ("BLE · " + b) : I18n.tr("Case Nearby");
            }
            if (root.podsBatSource === "cache" && root.podsShowCase >= 0)
                return I18n.tr("Not Connected") + " · C " + root.podsShowCase + "%";
            return root.podsKnown ? I18n.tr("Not Connected") : I18n.tr("No AirPods Paired");
        }
        var bat = podsBatSummary(root.podsShowChgCase);
        var modeTxt = podsModeLabel(root.podsMode, true);
        return bat !== "" ? (modeTxt + " · " + bat) : modeTxt;
    }
    function _podBool(v) {
        return v === true || v === "on" || v === "true" || v === 1;
    }
    function _podBatVal(v) {
        return (v === null || v === undefined || isNaN(Number(v)) || Number(v) < 0) ? -1 : Math.round(Number(v));
    }
    function _savePodsCache(nl, nr, nc, forceSave) {
        var chg = Math.abs(nl - root.podsCacheLeft) >= 5
               || Math.abs(nr - root.podsCacheRight) >= 5
               || Math.abs(nc - root.podsCacheCase) >= 5
               || (root.podsCacheAt <= 0 && (nl >= 0 || nr >= 0 || nc >= 0));
        if (nl >= 0) root.podsCacheLeft = nl;
        if (nr >= 0) root.podsCacheRight = nr;
        if (nc >= 0) root.podsCacheCase = nc;
        if (nl >= 0 || nr >= 0 || nc >= 0) root.podsCacheAt = Math.round(Date.now() / 1000);
        if (forceSave || chg) root.podsNowSec = Date.now() / 1000;
    }
    function applyPodStateData(d) {
        if (!d) return;
        root.podsDaemonUp = true;
        if (d.address) {
            root.podsKnown = true;
            root.podsAddress = String(d.address);
        }
        if (d.name) root.podsName = String(d.name);
        var wasConn = root.podsConnected;
        root.podsConnected = !!d.connected;
        if (root.podsConnected && (!wasConn || root.podsConnectedAtMs <= 0))
            root.podsConnectedAtMs = Date.now();
        else if (!root.podsConnected)
            root.podsConnectedAtMs = 0;
        root.podsAapLinked = !!d.aap_linked;
        if (d.capabilities) {
            var c = d.capabilities;
            if (c.model) root.podsModel = String(c.model);
            if (c.has_off !== undefined) root.podsHasOff = !!c.has_off;
            else if (c.model) root.podsHasOff = String(c.model) !== "pro3";
            if (c.has_anc !== undefined) root.podsHasAnc = !!c.has_anc;
            if (c.has_transparency !== undefined) root.podsHasTransp = !!c.has_transparency;
            if (c.has_adaptive !== undefined) root.podsHasAdaptive = !!c.has_adaptive;
            if (c.has_conv_awareness !== undefined) root.podsHasConv = !!c.has_conv_awareness;
            if (c.has_case_battery !== undefined) root.podsHasCaseBat = !!c.has_case_battery;
        }
        if (d.battery) {
            var b = d.battery;
            root.podsBatLeft = _podBatVal(b.left);
            root.podsBatRight = _podBatVal(b.right);
            root.podsBatCase = _podBatVal(b.case);
            root.podsChgLeft = !!b.left_charging;
            root.podsChgRight = !!b.right_charging;
            root.podsChgCase = !!b.case_charging;
            if (root.podsBatLeft >= 0 || root.podsBatRight >= 0 || root.podsBatCase >= 0)
                _savePodsCache(root.podsBatLeft, root.podsBatRight, root.podsBatCase, wasConn && !root.podsConnected);
        }
        if (d.in_ear) {
            root.podsEarLeft = String(d.in_ear.primary || "");
            root.podsEarRight = String(d.in_ear.secondary || "");
        }
        if (d.settings) {
            var s = d.settings;
            if (s.mode) root.podsMode = String(s.mode);
            if (s.conv_awareness !== undefined && s.conv_awareness !== null) root.podsConvAware = _podBool(s.conv_awareness);
            if (s.ear_detection !== undefined && s.ear_detection !== null) root.podsEarDetect = _podBool(s.ear_detection);
            if (s.one_bud_anc !== undefined && s.one_bud_anc !== null) root.podsOneBudAnc = _podBool(s.one_bud_anc);
            if (s.auto_anc_level) root.podsAutoAnc = String(s.auto_anc_level);
            if (s.mic_selection) root.podsMic = String(s.mic_selection);
            if (s.chime_volume !== undefined && s.chime_volume !== null && !isNaN(Number(s.chime_volume)))
                root.podsChime = Math.round(Number(s.chime_volume));
        }
        if (d.audio) {
            var a = d.audio;
            if (a.profile) root.podsProfile = String(a.profile);
            if (a.codec) root.podsCodec = String(a.codec);
            if (Array.isArray(a.available_codecs)) root.podsCodecs = a.available_codecs.slice();
            if (a.is_default_sink !== undefined) root.podsIsDefaultSink = !!a.is_default_sink;
            if (a.latency_offset_ms !== undefined && a.latency_offset_ms !== null && !isNaN(Number(a.latency_offset_ms)))
                root.podsLatency = Math.round(Number(a.latency_offset_ms));
        }
        if (d.bluetooth && d.bluetooth.auto_connect !== undefined)
            root.podsAutoConnect = !!d.bluetooth.auto_connect;
    }
    function applyPodListData(arr) {
        if (!Array.isArray(arr) || arr.length === 0) {
            if (!root.podsConnected) { root.podsKnown = false; root.podsAddress = ""; }
            return;
        }
        var pick = arr[0];
        for (var i = 0; i < arr.length; i++) if (arr[i].connected) { pick = arr[i]; break; }
        root.podsKnown = true;
        if (pick.address) root.podsAddress = String(pick.address);
        if (pick.name) root.podsName = String(pick.name);
        if (pick.model && root.podsModel === "") root.podsModel = String(pick.model);
        if (pick.trusted !== undefined) root.podsAutoConnect = !!pick.trusted;
        if (!root.podsConnected && pick.connected) root.podsConnected = true;
    }
    function maybeTriggerPodsPopup() {
        if (!root.podsAutoPopup || !root.podsDaemonUp || root.launcherOnly) return;
        var now = Date.now();
        if (root.podsConnectedAtMs > 0 && (now - root.podsConnectedAtMs) < 6000) return;
        if (now - root.podsLastAutoPopupMs < 10000) return;
        root.podsLastAutoPopupMs = now;
        Quickshell.execDetached(["podctl", "popup"]);
    }
    function parsePodBleLine(line) {
        var s = String(line || "").trim();
        if (s === "" || s.charAt(0) !== "{") return;
        try {
            var obj = JSON.parse(s);
            if (!obj || obj.kind !== "ble") return;
            if (root.podsAddress !== "" && obj.address && String(obj.address).toUpperCase() !== root.podsAddress.toUpperCase()) return;
            root.podsBleLeft = _podBatVal(obj.left);
            root.podsBleRight = _podBatVal(obj.right);
            root.podsBleCase = _podBatVal(obj.case);
            root.podsBleChgLeft = !!obj.left_charging;
            root.podsBleChgRight = !!obj.right_charging;
            root.podsBleChgCase = !!obj.case_charging;
            root.podsBleAt = Date.now() / 1000;
            root.podsNowSec = root.podsBleAt;
            if (obj.lid_open !== undefined) {
                var lidNow = !!obj.lid_open;
                if (root.podsBleLidKnown && !root.podsBleLidOpen && lidNow) maybeTriggerPodsPopup();
                root.podsBleLidOpen = lidNow;
                root.podsBleLidKnown = true;
            }
            if (!root.podsConnected) {
                if (obj.left_in_ear !== undefined) root.podsEarLeft = obj.left_in_ear ? "in_ear" : "out";
                if (obj.right_in_ear !== undefined) root.podsEarRight = obj.right_in_ear ? "in_ear" : "out";
            }
            if (!root.podsConnected && (root.podsBleLeft >= 0 || root.podsBleRight >= 0 || root.podsBleCase >= 0))
                _savePodsCache(root.podsBleLeft, root.podsBleRight, root.podsBleCase, false);
        } catch (e) { }
    }
    function parsePodStreamLine(line) {
        var s = String(line || "").trim();
        if (s === "" || s.charAt(0) !== "{") return;
        try {
            var obj = JSON.parse(s);
            if (!obj || !obj.ok) return;
            if (obj.kind === "state") {
                applyPodStateData(obj.data);
            } else if (obj.kind === "list") {
                applyPodListData(obj.data);
            } else if (obj.kind === "event" && obj.data) {
                root.podsDaemonUp = true;
                var ev = obj.data;
                if (ev.mode) root.podsMode = String(ev.mode);
                if (ev.conv_awareness !== undefined) root.podsConvAware = _podBool(ev.conv_awareness);
                if (ev.connected !== undefined) {
                    var wasConn = root.podsConnected;
                    root.podsConnected = !!ev.connected;
                    if (root.podsConnected && !wasConn) root.podsConnectedAtMs = Date.now();
                    else if (!root.podsConnected) root.podsConnectedAtMs = 0;
                }
                if (ev.event === "case_lid" && (ev.open === true || ev.case_lid_open === true || ev.lid_open === true)) {
                    maybeTriggerPodsPopup();
                } else if (ev.event === "battery") {
                    var nlChg = !!ev.left_charging, nrChg = !!ev.right_charging;
                    if (root.podsConnected && ((!root.podsChgLeft && nlChg) || (!root.podsChgRight && nrChg)))
                        maybeTriggerPodsPopup();
                    root.podsChgLeft = nlChg;
                    root.podsChgRight = nrChg;
                    if (ev.case_charging !== undefined) root.podsChgCase = !!ev.case_charging;
                } else if (ev.event === "in_ear") {
                    if ((ev.primary === "in_case" && root.podsEarLeft !== "in_case")
                        || (ev.secondary === "in_case" && root.podsEarRight !== "in_case"))
                        maybeTriggerPodsPopup();
                }
                podsRefreshDebounce.restart();
            }
        } catch (e) { }
    }
    function refreshPods() {
        if (root.launcherOnly) return;
        root.podsNowSec = Date.now() / 1000;
        if (!podStatusProc.running) podStatusProc.running = true;
        if (!podWatchProc.running) podWatchProc.running = true;
        if (root.podsKnown && !podBleProc.running) podBleProc.running = true;
    }
    function runPodCmd(args) {
        if (!args || args.length === 0) return;
        root.podsError = "";
        var q = root.podsCmdQueue.slice();
        q.push(args);
        root.podsCmdQueue = q;
        _pumpPodCmd();
    }
    function _pumpPodCmd() {
        if (podCmdProc.running || root.podsCmdQueue.length === 0) return;
        var q = root.podsCmdQueue.slice();
        var next = q.shift();
        root.podsCmdQueue = q;
        root.podsBusy = true;
        podCmdProc.command = ["podctl"].concat(next);
        podCmdProc.running = true;
    }
    function setPodsMode(m) {
        if (!root.podsConnected || !root.podsDaemonUp) return;
        if (m === "off" && !root.podsHasOff) return;
        root.podsMode = m;
        runPodCmd(["mode", m]);
    }
    function cyclePodsMode() {
        if (!root.podsDaemonUp) { ui.ccPage = "airpods"; return; }
        if (!root.podsConnected) { if (root.podsKnown) togglePodsConnect(); else ui.ccPage = "airpods"; return; }
        var order = [];
        if (root.podsHasAnc) order.push("anc");
        if (root.podsHasTransp) order.push("transparency");
        if (root.podsHasAdaptive) order.push("adaptive");
        if (order.length > 0) {
            var idx = order.indexOf(root.podsMode);
            root.podsMode = order[(idx + 1) % order.length];
        }
        runPodCmd(["mode", "next"]);
    }
    function togglePodsConv() {
        var next = !root.podsConvAware;
        root.podsConvAware = next;
        runPodCmd(["conv", next ? "on" : "off"]);
    }
    function togglePodsEar() {
        var next = !root.podsEarDetect;
        root.podsEarDetect = next;
        runPodCmd(["ear", next ? "on" : "off"]);
    }
    function togglePodsOneBudAnc() {
        var next = !root.podsOneBudAnc;
        root.podsOneBudAnc = next;
        runPodCmd(["one-bud-anc", next ? "on" : "off"]);
    }
    function togglePodsAutoConnect() {
        var next = !root.podsAutoConnect;
        root.podsAutoConnect = next;
        runPodCmd(["auto-connect", next ? "on" : "off"]);
    }
    function setPodsChime(v) {
        root.podsChime = v;
        runPodCmd(["chime", String(v)]);
    }
    function setPodsLatency(ms) {
        root.podsLatency = ms;
        runPodCmd(["latency", String(ms)]);
    }
    function renamePods(newName) {
        var n = String(newName || "").trim();
        if (n === "") return;
        root.podsName = n;
        runPodCmd(["rename", n]);
    }

    // ═════════════ AIRDROP (LOCALSEND HEADLESS + MODAL + TRUST) ═════════════
    property bool airdropOn: false
    property bool airdropBusy: false
    property bool airdropScanning: false
    property bool airdropSending: false
    signal airdropUiRequest(string screenName)
    property string airdropSendTarget: ""
    property string airdropAlias: "LocalSend"
    property var airdropLiveDevices: []
    property var airdropScanDevices: []
    readonly property var airdropDevices: {
        var map = {}, out = [];
        var src = (airdropLiveDevices || []).concat(airdropScanDevices || []);
        for (var i = 0; i < src.length; i++) {
            var d = src[i];
            if (!d || !d.ip) continue;
            if (!map[d.ip]) { map[d.ip] = d; out.push(d); }
        }
        return out;
    }
    property var airdropIncoming: null
    property var airdropPendingFiles: []
    property double _lastAirdropQueueTs: 0
    property bool _airdropResumeAfterSend: false
    property var _queuedSendFiles: []
    property string _queuedSendIp: ""
    property string _queuedSendAlias: ""
    property string _pendingPickIp: ""
    property string _pendingPickAlias: ""
    readonly property string airdropBridgeScript: decodeURIComponent(Qt.resolvedUrl("airdrop-bridge.py").toString().replace("file://", ""))
    readonly property string airdropScanScript: decodeURIComponent(Qt.resolvedUrl("airdrop-scan.py").toString().replace("file://", ""))
    readonly property string airdropQueuePath: (Quickshell.env("HOME") || "/tmp") + "/.cache/macshell/airdrop-queue.json"
    readonly property string airdropDownloadDir: (Quickshell.env("HOME") || "/tmp") + "/Downloads"

    function isAirdropTrusted(alias) {
        if (!alias) return false;
        var a = String(alias).trim().toLowerCase();
        var list = Array.isArray(airdropTrusted) ? airdropTrusted : [];
        for (var i = 0; i < list.length; i++) {
            if (String(list[i]).trim().toLowerCase() === a) return true;
        }
        return false;
    }

    function addAirdropTrust(alias) {
        var clean = String(alias || "").trim();
        if (!clean || isAirdropTrusted(clean)) return;
        var list = Array.isArray(airdropTrusted) ? airdropTrusted.slice() : [];
        list.push(clean);
        airdropTrusted = list;
        saveTimer.restart();
    }

    function removeAirdropTrust(alias) {
        var a = String(alias || "").trim().toLowerCase();
        var list = Array.isArray(airdropTrusted) ? airdropTrusted : [];
        airdropTrusted = list.filter(function (x) { return String(x).trim().toLowerCase() !== a; });
        saveTimer.restart();
    }

    function upsertAirdropLiveDevice(dev) {
        if (!dev || !dev.ip) return;
        var list = Array.isArray(airdropLiveDevices) ? airdropLiveDevices.slice() : [];
        for (var i = 0; i < list.length; i++) {
            if (list[i].ip === dev.ip) {
                list[i] = dev;
                airdropLiveDevices = list;
                return;
            }
        }
        list.push(dev);
        airdropLiveDevices = list;
    }

    Process {
        id: airdropAliasProc
        command: [
            "python3", "-c",
            "import json, pathlib, socket; p=pathlib.Path.home()/'.local/share/org.localsend.localsend_app/shared_preferences.json'; d=json.loads(p.read_text()) if p.exists() else {}; print((d.get('flutter.ls_alias') or socket.gethostname()).strip())"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                var a = text.trim();
                if (a.length > 0) root.airdropAlias = a;
            }
        }
    }

    Process {
        id: airdropDaemonProc
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                var s = line.trim();
                if (!s) return;
                try {
                    var ev = JSON.parse(s);
                    switch (ev.event) {
                    case "ready":
                        root.airdropOn = true;
                        root.airdropBusy = false;
                        if (airdropDaemonProc.running) airdropDaemonProc.write("devices\n");
                        break;
                    case "device":
                        root.upsertAirdropLiveDevice({
                            alias: ev.alias || ev.ip,
                            ip: ev.ip,
                            port: ev.port || 53317,
                            model: ev.model || "LocalSend"
                        });
                        break;
                    case "incoming":
                        airdropSavedHideT.stop();
                        if (root.isAirdropTrusted(ev.sender)) {
                            if (airdropDaemonProc.running) airdropDaemonProc.write("y\n");
                        } else {
                            root.airdropIncoming = {
                                kind: "files",
                                sender: ev.sender || "Unknown Device",
                                files: ev.files || [],
                                fileCount: ev.fileCount || 1,
                                totalSizeDisplay: ev.totalSizeDisplay || ""
                            };
                        }
                        break;
                    case "text":
                        airdropSavedHideT.stop();
                        root.airdropIncoming = {
                            kind: "text",
                            sender: ev.sender || "Unknown Device",
                            text: String(ev.text || "")
                        };
                        break;
                    case "saved":
                        root.airdropIncoming = {
                            kind: "saved",
                            sender: ev.sender || "Received",
                            fileCount: ev.fileCount || 1,
                            sizeDisplay: ev.sizeDisplay || "",
                            outputDir: ev.outputDir || root.airdropDownloadDir,
                            paths: ev.paths || [],
                            names: ev.names || []
                        };
                        airdropSavedHideT.restart();
                        break;
                    case "cancelled":
                        if (root.airdropIncoming && root.airdropIncoming.sender === ev.sender)
                            root.airdropIncoming = null;
                        break;
                    }
                } catch (e) {}
            }
        }
        onExited: (code, status) => {
            root.airdropOn = false;
            root.airdropBusy = false;
            if (root.airdropEnabled && !root.airdropSending && !root.launcherOnly)
                airdropRestartT.restart();
        }
        Component.onDestruction: running = false
    }

    Timer {
        id: airdropRestartT
        interval: 1500
        onTriggered: if (root.airdropEnabled && !root.airdropSending && !airdropDaemonProc.running) root.startAirdropDaemon()
    }

    Timer {
        id: airdropSavedHideT
        interval: 7500
        onTriggered: if (root.airdropIncoming && root.airdropIncoming.kind === "saved") root.airdropIncoming = null
    }

    Process {
        id: airdropSendProc
        stdout: SplitParser {
            onRead: line => {
                var s = line.trim();
                if (!s) return;
                try {
                    var ev = JSON.parse(s);
                    if (ev.event === "done") {
                        Quickshell.execDetached([
                            "notify-send", "-a", "AirDrop",
                            "AirDrop \u00B7 Sent to " + (root.airdropSendTarget || ev.sender || "Device"),
                            (ev.fileCount || 1) + " file(s)" + (ev.sizeDisplay ? (" (" + ev.sizeDisplay + ")") : "")
                        ]);
                    } else if (ev.event === "error") {
                        Quickshell.execDetached([
                            "notify-send", "-a", "AirDrop",
                            "AirDrop Send Failed",
                            String(ev.message || "Transfer failed")
                        ]);
                    }
                } catch (e) {}
            }
        }
        onExited: {
            root.airdropSending = false;
            root.airdropSendTarget = "";
            if (root._airdropResumeAfterSend || root.airdropEnabled) {
                root._airdropResumeAfterSend = false;
                airdropRestartT.restart();
            }
        }
    }

    Timer {
        id: airdropSendDelayT
        interval: 480
        onTriggered: {
            if (!root._queuedSendFiles || root._queuedSendFiles.length === 0) {
                root.airdropSending = false;
                return;
            }
            var cmd = ["python3", root.airdropBridgeScript, "send", "--target", root._queuedSendIp, "--alias", root.airdropAlias];
            for (var i = 0; i < root._queuedSendFiles.length; i++) cmd.push(root._queuedSendFiles[i]);
            root._queuedSendFiles = [];
            airdropSendProc.command = cmd;
            airdropSendProc.running = true;
        }
    }

    Process {
        id: airdropScanProc
        property var foundList: []
        stdout: SplitParser {
            onRead: line => {
                var s = line.trim();
                if (!s) return;
                try {
                    var dev = JSON.parse(s);
                    if (dev && dev.ip) {
                        var arr = airdropScanProc.foundList.slice();
                        var exists = false;
                        for (var i = 0; i < arr.length; i++) {
                            if (arr[i].ip === dev.ip) { exists = true; break; }
                        }
                        if (!exists) {
                            arr.push(dev);
                            airdropScanProc.foundList = arr;
                            root.airdropScanDevices = arr;
                        }
                    }
                } catch (e) {}
            }
        }
        onExited: root.airdropScanning = false
    }

    Process {
        id: airdropPickProc
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n").map(function (x) { return x.trim(); }).filter(function (x) { return x.length > 0; });
                if (lines.length === 0) return;
                if (root._pendingPickIp !== "") {
                    var tip = root._pendingPickIp, tal = root._pendingPickAlias;
                    root._pendingPickIp = ""; root._pendingPickAlias = "";
                    root.sendFilesToAirdropTarget(tip, tal, lines);
                } else {
                    root.airdropPendingFiles = lines;
                    root.scanAirdrop();
                    root.airdropUiRequest("");
                }
            }
        }
    }

    FileView {
        id: airdropQueueFile
        path: root.airdropQueuePath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.consumeAirdropQueue(text())
        onTextChanged: root.consumeAirdropQueue(text())
    }

    function consumeAirdropQueue(raw) {
        if (root.launcherOnly || !raw || !raw.trim()) return;
        try {
            var q = JSON.parse(raw);
            var ts = Number(q.ts || 0);
            if (!q.files || !Array.isArray(q.files) || q.files.length === 0) return;
            if (ts > 0 && ts <= root._lastAirdropQueueTs) return;
            root._lastAirdropQueueTs = ts || Date.now();
            root.airdropPendingFiles = q.files;
            if (!airdropAliasProc.running) airdropAliasProc.running = true;
            root.scanAirdrop();
            root.airdropUiRequest(String(q.screen || ""));
            Quickshell.execDetached(["sh", "-c", "printf '{}' > \"$1\"", "sh", root.airdropQueuePath]);
        } catch (e) {}
    }

    function startAirdropDaemon() {
        if (root.launcherOnly || root.airdropSending || airdropDaemonProc.running) return;
        root.airdropBusy = true;
        if (!airdropAliasProc.running) airdropAliasProc.running = true;
        airdropDaemonProc.command = [
            "sh", "-c",
            "mkdir -p \"$(dirname \"$3\")\"; [ -e \"$3\" ] || printf '{}' > \"$3\"; " +
            "pkill -f '(/|^)localsend(_app|-cli)?([[:space:]]|$)' >/dev/null 2>&1 || true; sleep 0.25; exec python3 \"$1\" receive --output \"$2\"",
            "sh", root.airdropBridgeScript, root.airdropDownloadDir, root.airdropQueuePath
        ];
        airdropDaemonProc.running = true;
    }

    function stopAirdropDaemon() {
        root.airdropBusy = true;
        root.airdropIncoming = null;
        if (airdropDaemonProc.running) airdropDaemonProc.running = false;
        Quickshell.execDetached(["sh", "-c", "pkill -f '(/|^)localsend(_app|-cli)?([[:space:]]|$)' >/dev/null 2>&1 || true"]);
        root.airdropOn = false;
        root.airdropBusy = false;
    }

    function refreshAirdrop() {
        if (!airdropAliasProc.running) airdropAliasProc.running = true;
        if (airdropDaemonProc.running) {
            root.airdropOn = true;
            airdropDaemonProc.write("devices\n");
        } else if (root.airdropEnabled && !root.airdropSending) {
            startAirdropDaemon();
        }
    }

    function toggleAirdrop() {
        if (airdropBusy) return;
        airdropEnabled = !airdropEnabled;
        saveTimer.restart();
        if (airdropEnabled) startAirdropDaemon();
        else stopAirdropDaemon();
    }

    function acceptAirdrop(trustToo) {
        if (!root.airdropIncoming) return;
        var sender = root.airdropIncoming.sender;
        var kind = root.airdropIncoming.kind;
        var txt = root.airdropIncoming.text || "";
        if (trustToo && sender) addAirdropTrust(sender);
        if (kind === "text") {
            Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", txt]);
            Quickshell.execDetached(["notify-send", "-a", "AirDrop", "AirDrop \u00B7 " + sender, "Text copied to clipboard"]);
        } else if (kind === "files" && airdropDaemonProc.running) {
            airdropDaemonProc.write(trustToo ? "p\n" : "y\n");
        }
        root.airdropIncoming = null;
    }

    function openAirdropTextLink() {
        if (!root.airdropIncoming || root.airdropIncoming.kind !== "text") return;
        var url = String(root.airdropIncoming.text || "").trim();
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", url]);
        if (/^https?:\/\//i.test(url)) Quickshell.execDetached(["xdg-open", url]);
        root.airdropIncoming = null;
    }

    function revealAirdropSaved() {
        if (!root.airdropIncoming || root.airdropIncoming.kind !== "saved") return;
        airdropSavedHideT.stop();
        var paths = root.airdropIncoming.paths || [];
        var outDir = root.airdropIncoming.outputDir || root.airdropDownloadDir;
        if (paths.length > 0) {
            Quickshell.execDetached(["nautilus", "--select", paths[0]]);
        } else {
            Quickshell.execDetached(["nautilus", outDir]);
        }
        root.airdropIncoming = null;
    }

    function quickLookAirdropSaved() {
        if (!root.airdropIncoming || root.airdropIncoming.kind !== "saved") return;
        airdropSavedHideT.stop();
        var paths = root.airdropIncoming.paths || [];
        root.airdropIncoming = null;
        if (paths.length > 0 && root.hub && root.hub.quickLook) {
            if (paths.length === 1) root.hub.quickLook.open(paths[0]);
            else root.hub.quickLook.openList(paths, 0);
        }
    }

    function declineAirdrop() {
        airdropSavedHideT.stop();
        if (root.airdropIncoming && root.airdropIncoming.kind === "files" && airdropDaemonProc.running)
            airdropDaemonProc.write("n\n");
        root.airdropIncoming = null;
    }

    function scanAirdrop() {
        if (airdropDaemonProc.running) airdropDaemonProc.write("devices\n");
        if (airdropScanProc.running) airdropScanProc.running = false;
        airdropScanProc.foundList = [];
        airdropScanDevices = [];
        airdropScanning = true;
        airdropScanProc.command = ["python3", airdropScanScript];
        airdropScanProc.running = true;
    }

    function sendFilesToAirdropTarget(targetIp, targetAlias, files) {
        if (!files || files.length === 0 || !targetIp || root.airdropSending) return;
        root.airdropSending = true;
        root.airdropSendTarget = targetAlias || targetIp;
        root.airdropPendingFiles = [];
        root._queuedSendIp = targetIp;
        root._queuedSendAlias = targetAlias || targetIp;
        root._queuedSendFiles = files.slice();
        root._airdropResumeAfterSend = root.airdropEnabled;
        if (airdropDaemonProc.running) airdropDaemonProc.running = false;
        Quickshell.execDetached(["sh", "-c", "pkill -f '(/|^)localsend(_app|-cli)?([[:space:]]|$)' >/dev/null 2>&1 || true"]);
        airdropSendDelayT.restart();
    }

    function openLocalsendApp() {
        root.airdropEnabled = false;
        stopAirdropDaemon();
        Quickshell.execDetached(["sh", "-c", "sleep 0.35; nohup localsend >/dev/null 2>&1 </dev/null &"]);
    }

    function pickAndSendAirdrop(targetIp, targetAlias) {
        if (airdropPickProc.running) return;
        root._pendingPickIp = targetIp || "";
        root._pendingPickAlias = targetAlias || "";
        airdropPickProc.command = [
            "sh", "-c",
            "if command -v zenity >/dev/null 2>&1; then " +
            "  zenity --file-selection --multiple --separator='\n' --title='AirDrop \u2014 Select Files to Send' 2>/dev/null; " +
            "elif command -v kdialog >/dev/null 2>&1; then " +
            "  kdialog --getopenfilename \"$HOME\" --multiple --separate-output 2>/dev/null; " +
            "fi"
        ];
        airdropPickProc.running = true;
    }
    function showPodsPopup() {
        runPodCmd(["popup"]);
    }
    function setPodsAutoAnc(lvl) {
        root.podsAutoAnc = lvl;
        root.podsMode = "adaptive";
        runPodCmd(["auto-anc", lvl]);
    }
    function setPodsMic(m) {
        root.podsMic = m;
        runPodCmd(["mic", m]);
    }
    function setPodsProfile(p) {
        root.podsProfile = p;
        runPodCmd(["profile", p]);
    }
    function setPodsCodec(c) {
        root.podsCodec = c;
        runPodCmd(["codec", c]);
    }
    function setPodsDefaultSink() {
        root.podsIsDefaultSink = true;
        runPodCmd(["default"]);
    }
    function togglePodsConnect() {
        if (!root.podsKnown || root.podsBusy) return;
        runPodCmd([root.podsConnected ? "disconnect" : "connect"]);
    }
    function startPodDaemon() {
        root.podsError = "";
        root.podsBusy = true;
        podDaemonStartProc.running = true;
    }

    Timer { id: podsRefreshDebounce; interval: 140; onTriggered: root.refreshPods() }
    Timer {
        id: podsWatchRetry
        interval: 15000
        repeat: true
        running: !root.launcherOnly && (!podWatchProc.running || (root.podsKnown && !podBleProc.running))
        onTriggered: {
            if (root.launcherOnly) return;
            if (!podWatchProc.running) podWatchProc.running = true;
            if (root.podsKnown && !podBleProc.running) podBleProc.running = true;
        }
    }
    Process {
        id: podWatchProc
        running: !root.launcherOnly
        command: ["podctl", "watch", "--json"]
        stdout: SplitParser {
            onRead: line => root.parsePodStreamLine(line)
        }
        onExited: (code, status) => {
            if (code !== 0) root.podsDaemonUp = false;
        }
        Component.onDestruction: running = false
    }
    Process {
        id: podBleProc
        running: !root.launcherOnly && root.podsKnown
        command: ["python3", "-B", "-u", decodeURIComponent(Qt.resolvedUrl("podble.py").toString().replace("file://", ""))]
        stdout: SplitParser {
            onRead: line => root.parsePodBleLine(line)
        }
        Component.onDestruction: running = false
    }
    Process {
        id: podStatusProc
        command: ["sh", "-c", "podctl status --json 2>/dev/null || true; podctl list --json 2>/dev/null || true"]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.split("\n");
                for (var i = 0; i < lines.length; i++) root.parsePodStreamLine(lines[i]);
            }
        }
    }
    Process {
        id: podCmdProc
        stderr: StdioCollector {
            onStreamFinished: {
                var err = text.trim();
                if (err !== "") root.podsError = err;
            }
        }
        onExited: (code, status) => {
            root.podsBusy = false;
            if (root.podsCmdQueue.length > 0) {
                root._pumpPodCmd();
            } else {
                podsRefreshDebounce.restart();
                btAfter.restart();
            }
        }
    }
    Process {
        id: podDaemonStartProc
        command: ["sh", "-c", "systemctl --user enable --now podctld.service >/dev/null 2>&1"]
        stderr: StdioCollector {
            onStreamFinished: {
                var err = text.trim();
                if (err !== "") root.podsError = err;
            }
        }
        onExited: (code, status) => {
            root.podsBusy = false;
            root.podsDaemonUp = (code === 0);
            podsRefreshDebounce.restart();
            if (!podWatchProc.running) podWatchProc.running = true;
        }
    }
    readonly property bool airplane: !wifiOn && !btOn
    function toggleAirplane() {
        sh(airplane ? "rfkill unblock all; sleep 0.5; bluetoothctl power on" : "rfkill block all");
        wifiOn = airplane; btOn = airplane;
        settleTimer.restart();
    }
    Timer { id: settleTimer; interval: 900; onTriggered: { root.refreshWifi(); root.refreshBt(); } }
    Timer { interval: 6000; repeat: true; running: true; triggeredOnStart: true; onTriggered: { root.refreshWifi(); root.refreshBt(); } }

    // brightness
    property real brightness: 0.5
    function refreshBrightness() { if (!brightProc.running) brightProc.running = true; }
    Process {
        id: brightProc
        command: ["sh", "-c", "brightnessctl -m 2>/dev/null | head -n1"]
        stdout: StdioCollector {
            onStreamFinished: {
                var f = text.trim().split(",");
                if (f.length >= 4) { var p = parseInt(f[3]); if (!isNaN(p)) root.brightness = p / 100; }
            }
        }
    }
    Timer {
        id: brightApply
        interval: 40
        onTriggered: Quickshell.execDetached(["brightnessctl", "-q", "set", Math.max(1, Math.round(root.brightness * 100)) + "%"])
    }
    function setBrightness(v) { osdQuiet("brightness", 1800); brightness = Math.max(0.01, Math.min(1, v)); brightApply.restart(); }
    onBrightnessChanged: showOsd("brightness", brightness)
    // hardware keys: like the sliders, but the on-screen display is shown (no quiet window)
    function hwVolume(d) {
        if (!sink || !sink.audio) return;
        var v = Math.max(0, Math.min(1, Math.round((sink.audio.volume + d) * 100) / 100));
        if (d > 0) sink.audio.muted = false;
        sink.audio.volume = v;
        showOsd("volume", sink.audio.muted ? 0 : v);
    }
    function hwMute() {
        if (!sink || !sink.audio) return;
        sink.audio.muted = !sink.audio.muted;
        showOsd("volume", sink.audio.muted ? 0 : sink.audio.volume);
    }
    function hwMicMute() { if (micSource && micSource.audio) micSource.audio.muted = !micSource.audio.muted; }
    function hwBrightness(d) {
        brightness = Math.max(0.01, Math.min(1, Math.round((brightness + d) * 100) / 100));
        brightApply.restart();
        showOsd("brightness", brightness);
    }
    Timer { interval: 850; repeat: true; running: true; onTriggered: root.refreshBrightness() }
    // ═════════════ KEYBOARD LAYOUT ═════════════
    // Hyprland's event gives an immediate update; a small reconciliation poll handles dropped events and
    // keyboards whose active keymap changes without a usable activelayout payload.
    readonly property var kbNames: ({
        us: "English (US)", gb: "English (UK)", ca: "Canadian", au: "English (Australian)", ie: "Irish", in: "Indian",
        ru: "Russian", ua: "Ukrainian", by: "Belarusian", bg: "Bulgarian", rs: "Serbian", hr: "Croatian", si: "Slovenian", mk: "Macedonian",
        de: "German", at: "German (Austria)", ch: "Swiss", fr: "French", be: "Belgian", es: "Spanish", latam: "Spanish (Latin American)",
        it: "Italian", pt: "Portuguese", br: "Portuguese (Brazil)", nl: "Dutch", se: "Swedish", no: "Norwegian", dk: "Danish", fi: "Finnish",
        is: "Icelandic", pl: "Polish", cz: "Czech", sk: "Slovak", hu: "Hungarian", ro: "Romanian", gr: "Greek", tr: "Turkish",
        il: "Hebrew", ara: "Arabic", ir: "Persian", pk: "Urdu", bd: "Bangla", th: "Thai", vn: "Vietnamese", jp: "Japanese", kr: "Korean",
        cn: "Chinese", tw: "Taiwanese", mn: "Mongolian", ge: "Georgian", am: "Armenian", kz: "Kazakh", ee: "Estonian", lv: "Latvian", lt: "Lithuanian"
    })
    readonly property var kbCodeAliases: ({
        "english": "EN", "us": "US", "uk": "GB", "united kingdom": "GB",
        "swedish": "SV", "svenska": "SV", "se": "SV",
        "german": "DE", "deutsch": "DE", "de": "DE",
        "french": "FR", "français": "FR", "fr": "FR",
        "spanish": "ES", "español": "ES", "es": "ES",
        "italian": "IT", "italiano": "IT", "it": "IT",
        "portuguese": "PT", "português": "PT", "pt": "PT",
        "russian": "RU", "русский": "RU", "ru": "RU",
        "ukrainian": "UA", "українська": "UA", "ua": "UA",
        "polish": "PL", "polski": "PL", "pl": "PL",
        "dutch": "NL", "nederlands": "NL", "nl": "NL",
        "norwegian": "NO", "norsk": "NO", "no": "NO",
        "danish": "DA", "dansk": "DA", "dk": "DA",
        "finnish": "FI", "suomi": "FI", "fi": "FI",
        "japanese": "JA", "jp": "JA",
        "korean": "KO", "kr": "KO",
        "chinese": "ZH", "cn": "ZH",
        "arabic": "AR", "ara": "AR",
        "hebrew": "HE", "il": "HE",
        "turkish": "TR", "tr": "TR",
        "greek": "EL", "gr": "EL"
    })
    function refreshKeyboardLayout() {
        if (macWm.provider !== "hyprland") {
            const current = String(macWm.keyboardLayout || "")
            if (current) keyboardLayout = current.slice(0, 2).toUpperCase()
            return
        }
        if (!kbdProc.running) kbdProc.running = true
    }
    Connections {
        target: macWm
        function onKeyboardLayoutChanged() { root.refreshKeyboardLayout() }
    }
    Timer {
        interval: 1600; repeat: true
        running: root.barEnabled && root.barWidgetEnabled("keyboard") && root.kbLayouts.length > 1
        onTriggered: root.refreshKeyboardLayout()
    }
    Timer { id: kbEventRefresh; interval: 120; onTriggered: root.refreshKeyboardLayout() }
    Process {
        id: kbdProc
        command: ["hyprctl", "-j", "devices"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    var d = JSON.parse(text), ks = d.keyboards || [], k = null, i;
                    for (i = 0; i < ks.length; i++) if (ks[i].main) { k = ks[i]; break; }
                    if (!k && ks.length) k = ks[0];
                    if (!k) return;
                    var codes = String(k.layout || "").split(",");
                    var list = [];
                    for (i = 0; i < codes.length; i++) {
                        var c = codes[i].trim();
                        if (c !== "") list.push({ code: c, name: root.kbNames[c] || c.toUpperCase() });
                    }
                    if (list.length <= 1) {
                        for (var j = 0; j < ks.length; j++) {
                            var otherCodes = String(ks[j].layout || "").split(",");
                            if (otherCodes.length > list.length) {
                                var olist = [];
                                for (var m = 0; m < otherCodes.length; m++) {
                                    var oc = otherCodes[m].trim();
                                    if (oc !== "") olist.push({ code: oc, name: root.kbNames[oc] || oc.toUpperCase() });
                                }
                                if (olist.length > list.length) { list = olist; k = ks[j]; }
                            }
                        }
                    }
                    root.kbMain = k.name || "";
                    root.kbLayouts = list;
                    root.kbSetActive(k.active_keymap || "", k.active_layout_index);
                } catch (err) { }
            }
        }
    }
    function kbSetActive(name, idx) {
        var L = kbLayouts, found = -1, i;
        var n = String(name || "").toLowerCase().trim();
        if (idx !== undefined && idx !== null && idx >= 0 && idx < L.length) found = idx;
        for (i = 0; found < 0 && i < L.length; i++) {
            if (L[i].name.toLowerCase() === n || L[i].code.toLowerCase() === n) found = i;
        }
        for (i = 0; found < 0 && i < L.length; i++) {
            var firstWord = L[i].name.toLowerCase().split(" ")[0];
            if (n !== "" && (n.indexOf(firstWord) === 0 || firstWord.indexOf(n) === 0)) found = i;
        }
        if (found >= 0) {
            kbIndex = found;
            keyboardLayout = L[found].code.substring(0, 2).toUpperCase();
        } else if (n !== "") {
            var words = n.split(/[\s,()_-]+/);
            var mapped = "";
            for (var w = 0; w < words.length; w++) {
                if (root.kbCodeAliases[words[w]]) { mapped = root.kbCodeAliases[words[w]]; break; }
            }
            keyboardLayout = mapped || String(name).replace(/[^A-Za-z]/g, "").substring(0, 2).toUpperCase() || "??";
        }
    }
    function switchKeyboardLayout(i) {
        var n = kbLayouts.length;
        if (n < 2) return;
        i = ((i % n) + n) % n;
        kbIndex = i; keyboardLayout = kbLayouts[i].code.substring(0, 2).toUpperCase();    // show it right away, the event confirms it
        if (macWm.provider !== "hyprland") {
            if (macWm.caps.keyboardLayoutSwitch === true) macWm.cycleKeyboardLayout()
        } else {
            Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", String(i)])
        }
        kbEventRefresh.restart();
    }
    function cycleKeyboardLayout(step) { switchKeyboardLayout(kbIndex + (step === undefined ? 1 : step)); }
    Connections {
        target: macWm
        function onRawEvent(event) {
            if (event.name === "activelayout") {
                var d = String(event.data), c = d.indexOf(",");
                if (c < 0) return;
                var lay = d.substring(c + 1).trim();
                root.kbSetActive(lay, undefined);
                kbEventRefresh.restart();
            } else if (event.name === "configreloaded") root.refreshKeyboardLayout();
        }
    }

    // ═════════════ PRIVACY INDICATORS ═════════════
    // Computed from the live PipeWire graph: a link only counts while it is Active, so the dots appear the moment an app starts
    // using the microphone / a camera / a screen-share and vanish as soon as it stops. No polling, no pw-dump.
    PwObjectTracker { objects: Pipewire.linkGroups.values }
    function computePrivacy() {
        var mic = [], cam = [], share = [], L = Pipewire.linkGroups.values;
        function add(list, name) { if (list.indexOf(name) < 0) list.push(name); }
        for (var i = 0; i < L.length; i++) {
            var g = L[i];
            if (!g || g.state !== PwLinkState.Active) continue;
            var s = g.source, t = g.target;
            if (!s || !t || s.type === undefined) continue;
            var tp = t.properties || {}, sp = s.properties || {};
            var who = String(tp["application.name"] || tp["node.description"] || t.description || tp["node.name"] || t.name || "An app")
                .replace(/\s+(input|output)$/i, "");
            if ((t.type & PwNodeType.AudioInStream) === PwNodeType.AudioInStream) {
                // an app is recording from a real source (a monitor of a sink is "listening to the computer", not a microphone)
                if ((s.type & PwNodeType.Sink) !== 0) continue;
                if (String(tp["media.name"]).toLowerCase() === "peak detect" || String(tp["application.id"]).indexOf("pavucontrol") >= 0) continue;
                add(mic, who);
            } else if ((t.type & PwNodeType.Video) !== 0 && (s.type & PwNodeType.Video) !== 0) {
                var isCam = sp["device.api"] !== undefined || String(sp["media.role"]) === "Camera"
                            || String(sp["node.name"]).indexOf("v4l2") === 0 || String(sp["node.name"]).indexOf("libcamera") === 0;
                add(isCam ? cam : share, who);
            }
        }
        return { mic: mic, cam: cam, share: share };
    }
    readonly property var privacy: computePrivacy()
    readonly property bool privacyAny: privacy.mic.length > 0 || privacy.cam.length > 0 || privacy.share.length > 0 || recording
    readonly property var privacyDots: {
        var a = [];
        if (privacy.mic.length > 0) a.push("#FF9F0A");
        if (privacy.cam.length > 0) a.push("#30D158");
        if (privacy.share.length > 0 || recording) a.push("#BF5AF2");
        return a;
    }
    readonly property var privacyRows: {
        var a = [];
        if (privacy.mic.length > 0) a.push({ k: "mic", glyph: "mic", c: "#FF9F0A", title: I18n.tr("Microphone"), sub: privacy.mic.join(", ") });
        if (privacy.cam.length > 0) a.push({ k: "cam", glyph: "camera", c: "#30D158", title: "Camera", sub: privacy.cam.join(", ") });
        if (privacy.share.length > 0) a.push({ k: "share", glyph: "monitor", c: "#BF5AF2", title: I18n.tr("Screen Sharing"), sub: privacy.share.join(", ") });
        if (recording) a.push({ k: "rec", glyph: "monitor", c: "#BF5AF2", title: I18n.tr("Screen Recording"), sub: I18n.tr("Recording ") + recTime() });
        return a;
    }
    // ── screen recording ──
    // A recorder and the glass's live window captures all pull frames from Hyprland; together they made it cut our Wayland
    // connection ("invalid object NN") and the shell died. So the window captures sit out while recording (hub.captureQuiet),
    // the recorder starts only after they have settled, and it can never outlive the shell: before, every crash left a
    // wf-recorder behind that kept recording (that is where the extra wf-recorder processes came from).
    property bool recRun: false                 // wf-recorder is allowed to run (it follows `recording` after a short delay)
    property real recGuardUntil: 0
    Timer { id: recStartDelay; interval: 900; onTriggered: if (root.recording) root.recRun = true }
    Process {
        id: recordProc
        command: ["sh", "-c", [
            'f="$1"; out="$2"; pf="${XDG_RUNTIME_DIR:-/tmp}/macbar-recorder.pid"; log="${XDG_RUNTIME_DIR:-/tmp}/macbar-recorder.log"',
            'mkdir -p "$(dirname "$f")"',
            '# a recorder left behind by an earlier crash would record forever: finish it first',
            'if [ -f "$pf" ]; then op=$(cat "$pf" 2>/dev/null); if [ -n "$op" ] && [ "$(cat /proc/$op/comm 2>/dev/null)" = wf-recorder ]; then kill -INT "$op" 2>/dev/null; sleep 0.6; fi; fi',
            'echo $$ > "$pf"',
            'set -- -f "$f" -p preset=veryfast -p crf=20',
            '# with more than one monitor wf-recorder stops to ask which one (and fails with no terminal): record the focused one',
            '[ -n "$out" ] && set -- "$@" -o "$out"',
            'exec 2>"$log" </dev/null',
            '# wf-recorder records at the monitor refresh rate (144 fps on a 144 Hz screen): cap it at 60',
            'if wf-recorder --help 2>&1 | grep -q -- "--framerate"; then set -- "$@" -r 60; fi',
            '# --pdeathsig: if the shell dies, the recorder is told to finish (and close the file) instead of running on',
            'if command -v setpriv >/dev/null 2>&1; then exec setpriv --pdeathsig INT wf-recorder "$@"; fi',
            'exec wf-recorder "$@"'
        ].join("\n"), "sh", root.recordFile, macWm.focusedMonitor ? macWm.focusedMonitor.name : ""]
        running: root.recRun
        onExited: (code, status) => {
            root.recRun = false;
            if (root.recording) root.recording = false;
            Quickshell.execDetached(["sh", "-c", "rm -f \"${XDG_RUNTIME_DIR:-/tmp}/macbar-recorder.pid\"; if [ -s \"$1\" ]; then notify-send -a macbar 'Screen Recording Saved' \"$1\"; "
                + "elif ! command -v wf-recorder >/dev/null 2>&1; then notify-send -a macbar 'Screen Recording Failed' 'wf-recorder is not installed'; "
                + "else notify-send -a macbar 'Screen Recording Failed' \"$(grep -v '^\\s*$' \"${XDG_RUNTIME_DIR:-/tmp}/macbar-recorder.log\" 2>/dev/null | tail -n 2)\"; fi", "sh", root.recordFile]);
        }
    }
    function toggleRecording() {
        if (Date.now() < recGuardUntil) return;          // a double click must not start two recorders
        recGuardUntil = Date.now() + 1500;
        if (!recording) {
            recordFile = Quickshell.env("HOME") + "/Videos/Screen-Recording-" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".mp4";
            recSecs = 0;
            recording = true;                            // the glass captures go quiet right away ...
            recStartDelay.restart();                     // ... and the recorder follows once they have
        } else {
            recStartDelay.stop();
            recording = false;
            if (recRun) {
                // ask the recorder to finish (SIGINT: it writes the end of the file); recRun goes false when it has exited
                Quickshell.execDetached(["sh", "-c", "kill -INT \"$(cat \"${XDG_RUNTIME_DIR:-/tmp}/macbar-recorder.pid\" 2>/dev/null)\" 2>/dev/null || pkill -INT -x wf-recorder"]);
                recKill.restart();
            }
        }
    }
    Timer { id: recKill; interval: 10000; onTriggered: root.recRun = false }      // it did not finish by itself: stop the process
    Timer { interval: 1000; repeat: true; running: root.recRun; onTriggered: root.recSecs++ }
    // recorders orphaned by an earlier crash of this shell (their parent is gone) would keep recording: finish them once at start-up
    Process {
        running: true
        command: ["sh", "-c", "for p in $(pgrep -x wf-recorder); do pp=$(ps -o ppid= -p \"$p\" | tr -d ' '); c=$(cat /proc/$pp/comm 2>/dev/null); case \"$c\" in systemd|init) kill -INT \"$p\";; esac; done; exit 0"]
    }
    function recTime() {
        var m = Math.floor(recSecs / 60), r = recSecs % 60;
        return m + ":" + (r < 10 ? "0" : "") + r;
    }
    function pickColor() { sh("c=$(hyprpicker -a) && [ -n \"$c\" ] && notify-send -a macbar 'Color copied' \"$c\""); }
    function openInFirefox(url) {
        var u = String(url || "").trim();
        if (u === "") return;
        Quickshell.execDetached(["sh", "-c", 'if command -v firefox >/dev/null 2>&1; then nohup firefox "$1" >/dev/null 2>&1 & else nohup xdg-open "$1" >/dev/null 2>&1 & fi', "sh", u]);
    }
    function openFolderInTerminal(dir) {
        var d = String(dir || "").trim();
        if (d === "") return;
        Quickshell.execDetached(["sh", "-c", 'cd "$1" && exec ' + root.terminal, "sh", d]);
    }
    function refreshDevProjects() {
        if (!devScanProc.running) devScanProc.running = true;
    }
    Process {
        id: devScanProc
        running: true
        command: ["sh", "-c", "dev=\"$HOME/dev\"; [ -d \"$dev\" ] || exit 0; ls -1At \"$dev\" 2>/dev/null | grep -v '^\\.' | head -n 60 | while IFS= read -r n; do p=\"$dev/$n\"; [ -d \"$p\" ] && printf 'D|%s|%s\\n' \"$n\" \"$p\" || printf 'F|%s|%s\\n' \"$n\" \"$p\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.trim().split("\n"), list = [];
                for (var i = 0; i < lines.length; i++) {
                    var parts = lines[i].split("|");
                    if (parts.length < 3) continue;
                    list.push({ isDir: parts[0] === "D", name: parts[1], path: parts.slice(2).join("|") });
                }
                root.devProjects = list;
            }
        }
    }
    Process {
        id: fileSearchProc
        command: ["sh", "-c", [
            "q=\"$1\"; [ -n \"$q\" ] || exit 0;",
            "{ [ -d \"$HOME/dev\" ] && find \"$HOME/dev\" -maxdepth 4 -iname \"*$q*\" \\( -name '.git' -o -name 'node_modules' -o -name 'target' -o -name 'dist' -o -name '.next' \\) -prune -o -iname \"*$q*\" -print 2>/dev/null;",
            "  find \"$HOME\" -maxdepth 4 \\( -path '*/.cache*' -o -path '*/.local/share/Trash*' -o -path '*/.git*' -o -path '*/node_modules*' -o -path \"$HOME/dev*\" \\) -prune -o -iname \"*$q*\" -print 2>/dev/null; } |",
            "awk '!seen[$0]++' | head -n 12 | while IFS= read -r p; do [ -d \"$p\" ] && printf 'D|%s\\n' \"$p\" || printf 'F|%s\\n' \"$p\"; done"
        ].join(" "), "sh", root.fileQuery]
        stdout: StdioCollector { onStreamFinished: {
            var lines = text.trim().split("\n"), a = [];
            for (var i = 0; i < lines.length; i++) {
                if (lines[i] === "") continue;
                var d = lines[i].indexOf("D|") === 0;
                var p = (d || lines[i].indexOf("F|") === 0) ? lines[i].substring(2) : lines[i];
                a.push({ path: p, isDir: d });
            }
            if (root.fileSearchFor === root.fileQuery) { root.fileHits = a; root.fileSearchPending = false; }
            else fileDebounce.restart();
        } }
        onExited: if (root.fileSearchFor !== root.fileQuery) fileDebounce.restart()
    }
    Timer { id: fileDebounce; interval: 220; onTriggered: {
        if (root.fileQuery.length > 0 && !fileSearchProc.running) { root.fileSearchFor=root.fileQuery; root.fileSearchPending=true; fileSearchProc.running=true; }
    } }
    function updateFileSearch(q) {
        q = (q || "").trim();
        if (q === fileQuery) return;
        fileQuery = q;
        if (q === "") { fileHits = []; fileSearchPending = false; fileDebounce.stop(); return; }
        fileSearchPending = true;
        fileDebounce.restart();
    }

    // focus / night shift / keep awake
    property bool dnd: false
    onNotifDndChanged: if (dnd !== notifDnd) dnd = notifDnd
    onDndChanged: if (notifDnd !== dnd) notifDnd = dnd
    function toggleDnd() {
        dnd = !dnd;
        if (dnd) sh("dunstctl set-paused true 2>/dev/null || makoctl mode -a do-not-disturb 2>/dev/null || swaync-client -dn 2>/dev/null");
        else sh("dunstctl set-paused false 2>/dev/null || makoctl mode -r do-not-disturb 2>/dev/null || swaync-client -df 2>/dev/null");
    }
    readonly property bool nightOn: Nightlight.on
    readonly property int appliedNightTemp: Nightlight.temperature
    function setNightLight(enabled) { Nightlight.setEnabled(enabled === true, Nightlight.temperature); }
    function setNightTemp(temp) {
        const kelvin = Math.max(2500, Math.min(6000, Math.round(temp)));
        Nightlight.setTemperature(kelvin);
    }
    // Use Ryoku's durable caffeine and compositor idle-inhibit services.
    // Do not spawn a second init-specific inhibitor from the Store item.
    property bool keepAwake: Flags.keepAwake
    onKeepAwakeChanged: {
        if (Flags.keepAwake !== keepAwake)
            Flags.keepAwake = keepAwake;
    }
    Connections {
        target: Flags
        function onKeepAwakeChanged() {
            if (root.keepAwake !== Flags.keepAwake)
                root.keepAwake = Flags.keepAwake;
        }
    }

    // ═════════════ MENUS ═════════════
    function mi(label, shortcut, run) { return { kind: "item", label: label, shortcut: shortcut || "", run: run }; }
    function mc(label, run) { return { kind: "item", label: label, shortcut: "", run: run, confirm: true }; }
    function msub(label, items) { return { kind: "sub", label: label, items: items || [] }; }
    function msep() { return { kind: "sep" }; }
    function ico(item, g) { item.glyph = g; return item; }
    // Hyprland 0.55+ is configured and driven in Lua: `hyprctl dispatch` takes a Lua expression (the old "killactive" style strings fail).
    function hlx(expr) {
        if (macWm.provider === "hyprland")
            Quickshell.execDetached(["hyprctl", "dispatch", expr])
        else
            macWm.dispatch(expr)
    }
    function disp(expr) { return function () { root.hlx(expr); }; }
    // Menu shortcuts are sent to the focused window with Hyprland's sendshortcut (no extra tool needed).
    // If some app ignores them, set this to true to type them with wtype instead.
    function keys(mods, k) {
        return function () {
            var targetAddr = root.activeWin ? (root.activeWin.address || "") : "";
            var modMap = {
                "ctrl": "ctrl", "control": "ctrl",
                "shift": "shift",
                "alt": "alt",
                "super": "logo", "win": "logo", "cmd": "logo"
            };
            var wtypeMods = mods.map(function(m) { return modMap[m.toLowerCase()] || m.toLowerCase(); });
            var hyprMods = mods.map(function(m) { return m.toUpperCase(); }).join(" ");
            var luaMods = mods.map(function(m) { return m.toUpperCase(); }).join(" + ");

            var kNorm = k;
            var wtypeK = k;
            if (k === "comma") { kNorm = "comma"; wtypeK = "comma"; }
            else if (k === "equal") { kNorm = "equal"; wtypeK = "equal"; }
            else if (k === "minus") { kNorm = "minus"; wtypeK = "minus"; }
            else if (k === "period") { kNorm = "period"; wtypeK = "period"; }

            var wtypeCmd = "wtype";
            for (var i = 0; i < wtypeMods.length; i++) wtypeCmd += " -M " + wtypeMods[i];
            wtypeCmd += " -k " + wtypeK;
            for (var j = wtypeMods.length - 1; j >= 0; j--) wtypeCmd += " -m " + wtypeMods[j];

            var focusCmd = targetAddr !== "" ? "hyprctl dispatch focuswindow address:" + targetAddr + " >/dev/null 2>&1; sleep 0.04; " : "sleep 0.03; ";
            var sendArg = targetAddr !== "" ? (hyprMods !== "" ? hyprMods + ", " : "") + kNorm + ", address:" + targetAddr
                                           : (hyprMods !== "" ? hyprMods + ", " : "") + kNorm + ", activewindow";

            var fullScript = focusCmd + 'if command -v wtype >/dev/null 2>&1; then ' + wtypeCmd + '; '
                           + 'elif command -v ydotool >/dev/null 2>&1; then ydotool key ' + (mods.length ? mods.join("+") + "+" : "") + kNorm + '; '
                           + 'else hyprctl dispatch sendshortcut "' + sendArg + '" 2>/dev/null || hyprctl dispatch sendshortcut "' + (hyprMods ? hyprMods + ", " : "") + kNorm + ', activewindow" 2>/dev/null || true; fi';

            Quickshell.execDetached(["sh", "-c", fullScript]);
        };
    }
    function mchk(label, shortcut, checked, run) { return { kind: "item", label: label, shortcut: shortcut || "", run: run, checked: checked === true }; }
    function dis(item, off) { if (off) item.disabled = true; return item; }

    // what kind of app is focused, so the menus can offer the right shortcuts
    function appKind(id) {
        var c = (id || "").toLowerCase();
        function any(list) { for (var i = 0; i < list.length; i++) if (c.indexOf(list[i]) >= 0) return true; return false; }
        if (any(["kitty", "alacritty", "foot", "wezterm", "ghostty", "konsole", "terminal", "xterm", "urxvt", "terminator", "tilix", "ptyxis"])) return "terminal";
        if (c === "zen" || any(["firefox", "chromium", "chrome", "brave", "zen-browser", "zen_browser", "vivaldi", "librewolf", "floorp", "waterfox", "opera", "epiphany", "falkon", "helium", "thorium", "microsoft-edge", "qutebrowser"])) return "browser";
        if (any(["nautilus", "dolphin", "thunar", "nemo", "pcmanfm", "caja", "krusader"])) return "files";
        if (any(["code", "codium", "cursor", "antigravity", "dev.zed", "kate", "gedit", "sublime", "geany", "neovide", "emacs", "jetbrains", "pycharm", "intellij", "clion", "webstorm"])) return "editor";
        return "";
    }
    function shot(region) {      // "" = whole screen, "sel" = pick an area (frozen-screen picker), otherwise "x,y WxH"
        if (region === "sel") shotStart();
        else shotFinish(region, "");
    }
    function shotWindow(aw) {
        if (!aw || !aw.at || !aw.size) return;
        shot(Math.round(aw.at[0]) + "," + Math.round(aw.at[1]) + " " + Math.round(aw.size[0]) + "x" + Math.round(aw.size[1]));
    }
    function aboutActive(aw, n) {
        var l = [];
        if (aw) {
            l.push("Class: " + aw["class"]);
            l.push("PID: " + aw.pid);
            if (aw.workspace) l.push("Workspace: " + aw.workspace.name);
            if (aw.title) l.push("Title: " + aw.title);
        } else l.push("Class: " + activeAppId);
        Quickshell.execDetached(["notify-send", "-a", "macbar", "About " + n, l.join("\n")]);
    }
    function forceQuitActive(aw) {
        if (aw && aw.pid > 0) Quickshell.execDetached(["kill", "-9", String(Math.floor(aw.pid))]);
    }
    function helpFor(id, n) {    // man page if there is one, otherwise a web search
        var c = (id || "").toLowerCase().replace(/[^a-z0-9._+-]/g, "");
        if (c === "") return;
        var q = encodeURIComponent(n + " linux help").replace(/'/g, "%27");
        sh("if man -w " + c + " >/dev/null 2>&1; then " + terminal + " -e man " + c + "; else xdg-open 'https://duckduckgo.com/?q=" + q + "'; fi");
    }
    function emoji() {
        sh("for c in emote bemoji smile rofimoji wofi-emoji; do command -v $c >/dev/null 2>&1 && exec $c; done; notify-send -a macbar 'Emoji & Symbols' 'Install emote, bemoji, smile, or rofimoji'");
    }
    function quitActive() {
        var tls = ToplevelManager.toplevels.values;
        for (var i = 0; i < tls.length; i++) if (tls[i].appId === activeAppId) tls[i].close();
    }
    function launchActive() {
        var e = lookup(activeAppId);
        if (e) e.execute();
    }
    function recentAppMenuItems() {
        var usage = appUsage, list = appList, used = [], i;
        for (i = 0; i < list.length; i++) {
            var cnt = usage[list[i].id] || 0;
            if (cnt > 0) used.push({ app: list[i], count: cnt });
        }
        used.sort(function (a, b) {
            return b.count !== a.count ? b.count - a.count : a.app.name.localeCompare(b.app.name);
        });
        if (used.length === 0) return [dis(mi("No Recent Applications", "", null), true)];
        var out = [];
        for (i = 0; i < used.length && i < 10; i++) out.push(mi(used[i].app.name, "", appRunner(used[i].app)));
        out.push(msep());
        out.push(mc("Clear Menu", function () { root.appUsage = ({}); root.saveTimer.restart(); }));
        return out;
    }
    function forceQuitMenuItems() {
        var out = [], seen = {}, cs = glassClients || [], i;
        for (i = 0; i < cs.length; i++) {
            var c = cs[i];
            if (!c || !c.pid || c.pid <= 0 || seen[c.pid]) continue;
            seen[c.pid] = true;
            var entry = lookup(c["class"] || "");
            var label = entry ? entry.name : (c["class"] || "Application");
            (function (pidVal, lbl) {
                out.push(mc(lbl, function () { Quickshell.execDetached(["kill", "-9", String(Math.floor(pidVal))]); }));
            })(c.pid, label);
        }
        if (out.length === 0) {
            var tls = ToplevelManager.toplevels.values;
            for (i = 0; i < tls.length; i++) {
                (function (w) {
                    var cls = w.appId || "";
                    if (cls === "" || seen[cls]) return;
                    seen[cls] = true;
                    var entry = lookup(cls);
                    out.push(mc(entry ? entry.name : cls, function () { w.close(); }));
                })(tls[i]);
            }
        }
        return out.length > 0 ? out : [dis(mi("No Open Applications", "", null), true)];
    }
    function tileActiveWindow(aw, preset) {
        if (!aw) return;
        var mon = null, i;
        for (i = 0; i < monData.length; i++) {
            if (aw.monitor !== undefined ? monData[i].id === aw.monitor : monData[i].focused) { mon = monData[i]; break; }
        }
        if (!mon && monData.length > 0) mon = monData[0];
        if (!mon) {
            var fm = macWm.focusedMonitor;
            if (fm) mon = { x: 0, y: 0, width: fm.width || 1920, height: fm.height || 1080 };
        }
        if (!mon) return;
        var pad = 8, topY = mon.y + barHeight + pad;
        var usW = Math.max(320, mon.width - pad * 2);
        var usH = Math.max(240, mon.height - barHeight - pad * 2);
        var hw = Math.floor((usW - pad) / 2), hh = Math.floor((usH - pad) / 2);
        var x = mon.x + pad, y = topY, w = usW, h = usH;
        if (preset === "left") { w = hw; }
        else if (preset === "right") { w = hw; x = mon.x + mon.width - pad - w; }
        else if (preset === "top") { h = hh; }
        else if (preset === "bottom") { h = hh; y = mon.y + mon.height - pad - h; }
        if (!aw.floating) hlx('hl.dsp.window.float({ action = "enable" })');
        if (preset === "center") { hlx('hl.dsp.window.center()'); return; }
        hlx('hl.dsp.window.resize({ x = ' + Math.round(w) + ', y = ' + Math.round(h) + ', "exact" })');
        hlx('hl.dsp.window.move({ x = ' + Math.round(x) + ', y = ' + Math.round(y) + ', "exact" })');
    }
    function workspaceMoveItems(aw) {
        var out = [], ids = root.wsIds || [], curWs = (aw && aw.workspace) ? aw.workspace.id : -1;
        for (var i = 0; i < ids.length; i++) {
            (function (wsId) {
                out.push(mchk(I18n.tr("Workspace ") + wsId, "", curWs === wsId, disp('hl.dsp.window.move({ workspace = "' + wsId + '", follow = false })')));
            })(ids[i]);
        }
        if (out.length > 0) out.push(msep());
        out.push(mi("Next Workspace", "", disp('hl.dsp.window.move({ workspace = "+1" })')));
        out.push(mi("Previous Workspace", "", disp('hl.dsp.window.move({ workspace = "-1" })')));
        return out;
    }
    // The menu-bar magnifier always opens Ryoku's currently selected app launcher.
    // The standalone Gokko Spotlight launcher opens its own UI through launcherOpenRequested.
    function search() { Quickshell.execDetached(["ryoku-shell", "launcher"]); }
    property bool spotPendingModeOpen: false
    function spotOpen(mode) {
        if (!launcherOnly) {
            if (mode === "clip" || mode === "emoji" || mode === "apps" || mode === "files") {
                Quickshell.execDetached(["qs", "-c", "shell", "ipc", "call", "gokko-spotlight-spotlight-internal", mode]);
            } else {
                search();
            }
            return;
        }
        spotWant = mode;
        if (!launcherOpenRequested) {
            spotPendingModeOpen = true;
            launcherOpenModeRequested();
            spotPendingModeOpen = false;
        }
        spotRequest++;
    }
    function requestLauncherOpen() { launcherOpenRequested = true; }
    function requestLauncherClose() { launcherOpenRequested = false; }
    // qs -c MacShell ipc call controlcenter toggle | open | close   (works with the menu bar switched off too)
    signal ccRequest(bool open)
    IpcHandler {
        target: root.launcherOnly ? "gokko-spotlight-controlcenter-internal" : "macshell-controlcenter"
        function toggle(): void { root.ccRequest(true); }
        function open(): void { root.ccRequest(true); }
        function close(): void { root.ccRequest(false); }
    }
    // Laptop / keyboard hardware keys (volume, mute, brightness). The compositor must bind the keys (the installer's
    // macshell.lua does); the shell then does the work itself, so the numbers, the on-screen display and the UI sounds
    // all stay in step.   qs -c MacShell ipc call hardware volumeUp | volumeDown | mute | micMute | brightnessUp | brightnessDown
    IpcHandler {
        target: root.launcherOnly ? "gokko-spotlight-hardware-internal" : "macshell-hardware"
        function volumeUp(): void { root.hwVolume(0.05); }
        function volumeDown(): void { root.hwVolume(-0.05); }
        function mute(): void { root.hwMute(); }
        function micMute(): void { root.hwMicMute(); }
        function brightnessUp(): void { root.hwBrightness(0.05); }
        function brightnessDown(): void { root.hwBrightness(-0.05); }
    }
    IpcHandler {
        target: root.launcherOnly ? "gokko-spotlight-spotlight-internal" : "macshell-spotlight"
        function toggle(): void { if (root.launcherOnly) root.spotOpen("home"); else root.search(); }
        function clipboard(): void { root.spotOpen("clip"); }
        function emoji(): void { root.spotOpen("emoji"); }
        function apps(): void { root.spotOpen("apps"); }
        function files(): void { root.spotOpen("files"); }
        function openPrefs(pane: string): void { root.openSettings(pane); }
        function setDark(dark: bool): void { root.setAppearance(dark ? "dark" : "light"); }
    }

    // ═════════════ CLIPBOARD HISTORY + EMOJI (Spotlight panels) ═════════════
    // History comes from cliphist; its `wl-paste --watch` watchers are started here (unless you already run them), and every
    // new entry also gets a timestamp in ~/.cache/macbar/clip-times so the list can say "Copied 4:11 pm".
    property string clipState: "unknown"      // unknown | ok | external | missing
    property var clipEntries: []              // newest first
    property bool clipLoading: false
    readonly property string clipDir: Quickshell.env("HOME") + "/.cache/macbar"
    // the system's default colour emoji font (asked from fontconfig); Noto Color Emoji until that answers
    property string emojiFont: "Noto Color Emoji"
    Process {
        running: true
        command: ["sh", "-c", "fc-match -f '%{family[0]}|%{color}' emoji 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                var p = text.trim().split("|");
                if (p.length === 2 && p[0] !== "" && p[1].toLowerCase() === "true") root.emojiFont = p[0];
            }
        }
    }

    readonly property string clipStoreCmd: "cliphist store; id=$(cliphist list | head -n1 | cut -f1); t=\"$HOME/.cache/macbar/clip-times\"; "
        + "[ -n \"$id\" ] && [ \"$id\" != \"$(tail -n1 \"$t\" 2>/dev/null | cut -f1)\" ] && printf '%s\\t%s\\n' \"$id\" \"$(date +%s)\" >> \"$t\""
    readonly property string clipListCmd: [
        "if ! command -v cliphist >/dev/null 2>&1; then echo '@@MISSING@@'; exit 0; fi",
        "d=\"$HOME/.cache/macbar\"; mkdir -p \"$d/clip\"; t=\"$d/clip-times\"; touch \"$t\"",
        "l=$(mktemp); cliphist list 2>/dev/null | head -n 300 > \"$l\"",
        "awk -F'\\t' -v now=\"$(date +%s)\" 'FILENAME==ARGV[1]{s[$1]=1;next} !($1 in s){print $1\"\\t\"now}' \"$t\" \"$l\" >> \"$t\"",
        "tail -n 3000 \"$t\" > \"$t.tmp\" && mv \"$t.tmp\" \"$t\"",
        "awk -F'\\t' '$2 ~ /^\\[\\[ binary data/ {print $1}' \"$l\" | head -n 30 | while read -r id; do [ -s \"$d/clip/$id.img\" ] || cliphist decode \"$id\" > \"$d/clip/$id.img\" 2>/dev/null; done",
        "find \"$d/clip\" -type f -mtime +3 -delete 2>/dev/null",
        "cat \"$l\"; echo '@@TIMES@@'; cat \"$t\"; rm -f \"$l\""
    ].join("\n")

    function clipStart() {
        clipWatchText.running = false;
        clipWatchImg.running = false;
    }
    onSettingsReadyChanged: { clipStart(); emojiEnsure(); }
    onClipHistoryChanged: clipStart()
    Process {
        id: clipProbe
        command: ["sh", "-c",
            "if ! command -v wl-paste >/dev/null 2>&1 || ! command -v cliphist >/dev/null 2>&1; then echo missing; exit 0; fi; "
            + "mkdir -p \"$HOME/.cache/macbar/clip\"; "
            // look at real wl-paste processes only (`pgrep -f` also matched this very shell, so it always answered "external"
            // and the watchers below never started)
            + "ext=0; for p in $(pgrep -x wl-paste 2>/dev/null); do "
            + "if tr '\\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q cliphist; then ext=1; fi; done; "
            + "if [ $ext = 1 ]; then echo external; else echo ok; fi"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.clipState = text.trim();
                if (root.clipState === "ok") { clipWatchText.running = true; clipWatchImg.running = true; }
            }
        }
    }
    Process { id: clipWatchText; command: ["wl-paste", "--type", "text", "--watch", "sh", "-c", root.clipStoreCmd, "sh"] }
    Process { id: clipWatchImg; command: ["wl-paste", "--type", "image", "--watch", "sh", "-c", root.clipStoreCmd, "sh"] }

    function clipRefresh() {
        if (clipLoading) return;
        clipLoading = true;
        clipListProc.running = true;
    }
    Process {
        id: clipListProc
        command: ["sh", "-c", root.clipListCmd]
        stdout: StdioCollector {
            onStreamFinished: {
                root.clipLoading = false;
                if (text.indexOf("@@MISSING@@") === 0) { root.clipState = "missing"; root.clipEntries = []; return; }
                root.clipEntries = root.clipParse(text);
            }
        }
    }
    function clipWhen(ts) {
        if (!ts) return "";
        var d = new Date(ts * 1000), n = new Date();
        var tm = Qt.formatDateTime(d, root.use24h ? "HH:mm" : "h:mm ap");
        var today = new Date(n.getFullYear(), n.getMonth(), n.getDate()).getTime();
        var day = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
        if (day === today) return "Copied " + tm;
        if (day === today - 86400000) return "Copied Yesterday, " + tm;
        return I18n.tr("Copied ") + I18n.locale().toString(d, "d MMM") + ", " + tm;
    }
    function clipEntry(id, txt, ts) {
        var en = { id: id, text: txt, kind: "text", title: txt, label: I18n.tr("Text"), host: "", thumb: "", color: "" };
        var m = /^\[\[ binary data ([\d.]+ \w+) (\w+) (\d+x\d+) \]\]$/.exec(txt);
        if (m) {
            en.kind = "image";
            en.title = "Image " + m[3].replace("x", "\u00D7");
            en.label = "Image \u2022 " + m[2].toUpperCase() + " \u2022 " + m[1];
            en.thumb = "file://" + clipDir + "/clip/" + id + ".img";
        } else if (/^(https?|ftp):\/\/\S+$/i.test(txt) || /^www\.\S+\.\S+$/i.test(txt)) {
            en.kind = "url";
            en.host = txt.replace(/^[a-z]+:\/\//i, "").split(/[\/?#]/)[0];
            en.label = "URL \u2022 " + en.host;
        } else if (/^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$/i.test(txt)) {
            en.kind = "color";
            en.color = txt;
            en.label = "Color";
        }
        var w = clipWhen(ts);
        en.sub = en.label + (w !== "" ? " \u2022 " + w : "");
        return en;
    }
    function clipParse(out) {
        var parts = out.split("@@TIMES@@\n");
        var lines = parts[0].split("\n"), tl = (parts[1] || "").split("\n"), times = {}, res = [], i;
        for (i = 0; i < tl.length; i++) {
            var p = tl[i].split("\t");
            if (p.length >= 2) times[p[0]] = parseInt(p[1]);
        }
        for (i = 0; i < lines.length; i++) {
            var tab = lines[i].indexOf("\t");
            if (tab < 1) continue;
            var id = lines[i].substring(0, tab);
            res.push(clipEntry(id, lines[i].substring(tab + 1), times[id] || 0));
        }
        return res;
    }
    function clipRunner(en) { return function () { root.clipPick(en, undefined); }; }
    function clipFiltered(q) {
        q = (q || "").trim().toLowerCase();
        var src = clipEntries, out = [];
        for (var i = 0; i < src.length && out.length < 150; i++) {
            var en = src[i];
            if (q !== "" && en.text.toLowerCase().indexOf(q) < 0 && en.label.toLowerCase().indexOf(q) < 0) continue;
            var it = {};
            for (var k in en) it[k] = en[k];
            it.confirm = false;
            it.run = clipRunner(en);
            out.push(it);
        }
        return out;
    }
    function clipPick(en, paste) {
        var id = parseInt(en.id);
        if (isNaN(id)) return;
        sh("cliphist decode " + id + " | wl-copy");
        if (paste === undefined ? clipAutoPaste : paste) pasteSoon();
    }
    // a clipboard entry dropped on the desktop: open it (image → viewer, URL → browser, text → editor)
    function clipOpen(en) {
        var id = parseInt(en.id);
        if (isNaN(id)) return;
        if (en.kind === "url") { Quickshell.execDetached(["xdg-open", /^www\./i.test(en.text) ? "https://" + en.text : en.text]); return; }
        var ext = en.kind === "image" ? (/(png|jpe?g|webp|gif|bmp)/i.exec(en.label) || ["png"])[0].toLowerCase() : "txt";
        Quickshell.execDetached(["sh", "-c", 'd="${XDG_RUNTIME_DIR:-/tmp}/macshell-clip"; mkdir -p "$d"; f="$d/clip-$1.$2"; cliphist decode "$1" > "$f" && exec xdg-open "$f"',
                                 "sh", String(id), ext]);
    }
    function clipDelete(en) {
        if (!en) return;
        var id = parseInt(en.id);
        if (isNaN(id)) return;
        clipEntries = clipEntries.filter(function (x) { return x.id !== en.id; });
        sh("printf '%s\\t\\n' " + id + " | cliphist delete; rm -f \"$HOME/.cache/macbar/clip/" + id + ".img\"");
    }
    function clipClear() {
        clipEntries = [];
        sh("cliphist wipe; rm -f \"$HOME/.cache/macbar/clip-times\" \"$HOME/.cache/macbar/clip/\"*");
    }
    // paste into the app that had focus before Spotlight (terminals paste with Ctrl+Shift+V)
    property var pasteFn: null
    function pasteSoon() {
        pasteFn = appKind(activeAppId) === "terminal" ? keys(["ctrl", "shift"], "v") : keys(["ctrl"], "v");
        pasteTimer.restart();
    }
    Timer { id: pasteTimer; interval: 230; onTriggered: if (root.pasteFn) root.pasteFn() }

    // emoji: search by name / keyword, categories, recents
    // Data comes from the system's own Unicode files when they exist (emoji-test.txt = every emoji with its official name and
    // category, CLDR annotations = search keywords), so it always matches your installed emoji font. EmojiData.js is the fallback.
    property var emojiList: EmojiData.list
    property string emojiSource: "bundled"
    property bool emojiTried: false
    readonly property var emojiIndex: {
        var m = {}, L = root.emojiList;
        for (var i = 0; i < L.length; i++) m[L[i][0]] = L[i];
        return m;
    }
    function emojiEnsure() {
        if (emojiTried) return;
        emojiTried = true;
        emojiLoadProc.running = true;
    }
    readonly property string emojiLoadCmd: [
        "t=''; for f in /usr/share/unicode/emoji/emoji-test.txt /usr/share/unicode/ucd/emoji/emoji-test.txt /usr/share/unicode-emoji/emoji-test.txt /usr/local/share/unicode/emoji/emoji-test.txt \"$HOME/.local/share/unicode/emoji-test.txt\"; do [ -r \"$f\" ] && { t=\"$f\"; break; }; done",
        "[ -z \"$t\" ] && t=$(find /usr/share /usr/local/share -maxdepth 6 -name emoji-test.txt 2>/dev/null | head -n1)",
        "[ -z \"$t\" ] && { echo '@@NONE@@'; exit 0; }",
        "echo '@@TEST@@'; grep -E '^(# (sub)?group:|[0-9A-F])' \"$t\"",
        "echo '@@CLDR@@'",
        "for d in annotations annotationsDerived; do f=''; for b in /usr/share/unicode/cldr/common /usr/share/unicode-cldr/common /usr/share/cldr/common /usr/share/unicode/cldr; do [ -r \"$b/$d/en.xml\" ] && { f=\"$b/$d/en.xml\"; break; }; done",
        "  [ -z \"$f\" ] && f=$(find /usr/share /usr/local/share -maxdepth 7 -path \"*/$d/en.xml\" 2>/dev/null | head -n1)",
        "  [ -n \"$f\" ] && grep -h '<annotation ' \"$f\"; done; true"
    ].join("\n")
    Process {
        id: emojiLoadProc
        command: ["sh", "-c", root.emojiLoadCmd]
        stdout: StdioCollector { onStreamFinished: root.emojiLoad(text) }
    }
    function emojiLoad(out) {
        var iT = out.indexOf("@@TEST@@\n"), iC = out.indexOf("@@CLDR@@\n");
        if (iT < 0 || iC < iT) return;                                  // no emoji-test.txt on this system: keep EmojiData.js
        var testTxt = out.substring(iT + 9, iC), cldrTxt = out.substring(iC + 9), m, i;
        function unesc(x) { return x.replace(/&quot;/g, "\"").replace(/&apos;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&"); }
        var kw = {}, re = /<annotation cp="([^"]+)"( type="tts")?>([^<]*)<\/annotation>/g;
        while ((m = re.exec(cldrTxt)) !== null) {
            if (m[2]) continue;
            var key = m[1].replace(/\uFE0F/g, "");
            kw[key] = (kw[key] ? kw[key] + " | " : "") + unesc(m[3]);
        }
        var cats = { "Smileys & Emotion": 0, "People & Body": 1, "Animals & Nature": 2, "Food & Drink": 3, "Travel & Places": 4,
                     "Activities": 5, "Objects": 6, "Symbols": 7, "Flags": 8 };
        var cat = -1, list = [], lines = testTxt.split("\n");
        for (i = 0; i < lines.length; i++) {
            var ln = lines[i];
            if (ln.charAt(0) === "#") {
                m = /^# group: (.+)$/.exec(ln);
                if (m) cat = cats[m[1].trim()] !== undefined ? cats[m[1].trim()] : -1;      // "Component" (skin tones, hair) -> skipped
                continue;
            }
            if (cat < 0) continue;
            m = /^[0-9A-F ]+;\s*(\S+)\s*#\s*(\S+)\s+E\d+(?:\.\d+)?\s+(.+)$/.exec(ln);
            if (!m || m[1] !== "fully-qualified") continue;
            var name = m[3].trim();
            if (name.indexOf("skin tone") >= 0) continue;                  // tone variants would triple the grid; the base emoji is kept
            var extra = (kw[m[2].replace(/\uFE0F/g, "")] || "").replace(/ \| /g, " ");
            list.push([m[2], name, extra, cat, (name + " " + extra).toLowerCase()]);
        }
        if (list.length < 800) return;                                  // looks wrong, keep the bundled list
        root.emojiList = list;
        root.emojiSource = "system";
    }
    function emojiItems(q, cat) {
        var L = root.emojiList, out = [], i;
        q = (q || "").trim().toLowerCase();
        if (q !== "") {
            var hits = [];
            for (i = 0; i < L.length; i++) {
                var p = L[i][4].indexOf(q);
                if (p < 0) continue;
                var nm = L[i][1].toLowerCase();
                // exact name, name starts with it, exact keyword (e.g. "smile" -> grinning face), a word of the name, anything else
                hits.push([nm === q ? 0 : (nm.indexOf(q) === 0 ? 1 : ((" " + L[i][2] + " ").indexOf(" " + q + " ") >= 0 ? 2
                           : (nm.indexOf(" " + q) >= 0 ? 3 : (p === 0 ? 4 : 5)))), i]);
            }
            hits.sort(function (a, b) { return a[0] - b[0] || a[1] - b[1]; });
            for (i = 0; i < hits.length && i < 240; i++) out.push(L[hits[i][1]]);
            return out;
        }
        if (cat === 0) {
            for (i = 0; i < emojiRecent.length; i++) if (emojiIndex[emojiRecent[i]]) out.push(emojiIndex[emojiRecent[i]]);
            return out;
        }
        for (i = 0; i < L.length; i++) if (L[i][3] === cat - 1) out.push(L[i]);
        return out;
    }
    function emojiPick(en) {
        if (!en) return;
        var r = [en[0]];
        for (var i = 0; i < emojiRecent.length && r.length < 24; i++) if (emojiRecent[i] !== en[0]) r.push(emojiRecent[i]);
        emojiRecent = r;
        Quickshell.execDetached(["sh", "-c", "printf %s \"$1\" | wl-copy", "sh", en[0]]);
        if (clipAutoPaste) pasteSoon();
    }

    // the MacShell logo: the icon of MacShell's own windows in the Alt+Tab switcher
    readonly property string logoPath: decodeURIComponent(String(Qt.resolvedUrl("assets/macshell-logo.png")).replace(/^file:\/\//, ""))
    // ── applications for Spotlight ──
    function iconSrc(name) {
        var fb = Quickshell.iconPath("application-x-executable", true);
        if (!name) return fb;
        if (name.indexOf("/") === 0) return "file://" + name;
        var p = Quickshell.iconPath(name, true);
        return p !== "" ? p : fb;
    }
    readonly property var appList: {
        var vals = DesktopEntries.applications.values, out = [];
        for (var i = 0; i < vals.length; i++) if (!vals[i].noDisplay) out.push(vals[i]);
        out.sort(function (a, b) { return a.name.localeCompare(b.name); });
        return out;
    }
    readonly property var appCats: [
        ["Game", "Games"], ["Office", "Productivity & Finance"], ["Finance", "Productivity & Finance"],
        ["Network", "Internet & Social"], ["WebBrowser", "Internet & Social"], ["Development", "Developer Tools"],
        ["Graphics", "Graphics & Design"], ["AudioVideo", "Music & Video"], ["Audio", "Music & Video"],
        ["Video", "Music & Video"], ["Education", "Education & Science"], ["Science", "Education & Science"],
        ["Settings", "System"], ["System", "System"], ["Utility", "Utilities"]
    ]
    readonly property var catOrder: ["Games", "Productivity & Finance", "Internet & Social", "Developer Tools",
                                     "Graphics & Design", "Music & Video", "Education & Science", "Utilities", "System"]
    function appCategory(e) {
        var c = e.categories || [];
        for (var i = 0; i < appCats.length; i++)
            for (var j = 0; j < c.length; j++)
                if (c[j] === appCats[i][0]) return appCats[i][1];
        return "Utilities";
    }
    readonly property var appSections: {
        var list = appList, usage = appUsage, i, j;
        var used = list.filter(function (e) { return (usage[e.id] || 0) > 0; });
        used.sort(function (a, b) { return (usage[b.id] || 0) - (usage[a.id] || 0); });
        var sug = used.slice(0, 10);
        for (i = 0; i < list.length && sug.length < 5; i++) {
            var dup = false;
            for (j = 0; j < sug.length; j++) if (sug[j].id === list[i].id) { dup = true; break; }
            if (!dup) sug.push(list[i]);
        }
        var map = {};
        for (i = 0; i < list.length; i++) {
            var cat = appCategory(list[i]);
            if (!map[cat]) map[cat] = [];
            map[cat].push(list[i]);
        }
        var secs = [{ name: "Suggestions", apps: sug }];
        for (i = 0; i < catOrder.length; i++) if (map[catOrder[i]]) secs.push({ name: catOrder[i], apps: map[catOrder[i]] });
        return secs;
    }
    function searchApps(q) {
        q = (q || "").trim().toLowerCase();
        if (q === "") return [];
        var list = appList, hits = [];
        for (var i = 0; i < list.length; i++) {
            var e = list[i], n = e.name.toLowerCase(), sc = 0;
            if (n === q) sc = 100;
            else if (n.indexOf(q) === 0) sc = 80;
            else if (n.indexOf(" " + q) >= 0) sc = 60;
            else if (n.indexOf(q) >= 0) sc = 40;
            else if ((e.genericName || "").toLowerCase().indexOf(q) >= 0) sc = 25;
            else if ((e.comment || "").toLowerCase().indexOf(q) >= 0) sc = 10;
            else {
                var kw = e.keywords || [];
                for (var k = 0; k < kw.length; k++) if (String(kw[k]).toLowerCase().indexOf(q) >= 0) { sc = 15; break; }
            }
            if (sc > 0) hits.push({ e: e, s: sc + Math.min(appUsage[e.id] || 0, 20) });
        }
        hits.sort(function (a, b) { return b.s - a.s; });
        return hits.map(function (h) { return h.e; });
    }
    function appSearchSection(q) {
        // A single-letter search can match hundreds of desktop entries.
        // Rendering every matching icon in a QML Repeater stalls input.
        var r = searchApps(q);
        if (r.length > 48) r = r.slice(0, 48);
        return r.length > 0 ? [{ name: "Top Hits", apps: r }] : [];
    }
    function launchApp(e) {
        var u = {};
        for (var k in appUsage) u[k] = appUsage[k];
        u[e.id] = (u[e.id] || 0) + 1;
        appUsage = u;
        saveTimer.restart();
        macWm.launchEntry(e, null);
    }
    function appRunner(e) { return function () { launchApp(e); }; }
    function appItems(q, limit) {
        var r = searchApps(q), out = [];
        for (var i = 0; i < r.length && i < limit; i++)
            out.push({ title: r[i].name, sub: r[i].genericName || I18n.tr("Application"), icon: iconSrc(r[i].icon),
                       glyph: "", confirm: false, run: appRunner(r[i]) });
        return out;
    }
    function actionItems(q) {
        var all = [
            { title: root.darkMode ? I18n.tr("Switch to Light Mode") : I18n.tr("Switch to Dark Mode"), kw: "theme appearance dark light mode", sub: I18n.tr("Appearance"), glyph: "contrast", run: function () { root.setAppearance(root.darkMode ? "light" : "dark"); } },
            { title: root.nightOn ? I18n.tr("Turn Off Night Light") : I18n.tr("Turn On Night Light"), kw: "night shift light warm screen", sub: I18n.tr("Display"), glyph: "nightshift", run: function () { root.setNightLight(!root.nightOn); } },
            { title: root.dnd ? I18n.tr("Turn Off Do Not Disturb") : I18n.tr("Turn On Do Not Disturb"), kw: "focus dnd notifications mute", sub: I18n.tr("Focus"), glyph: "bell", run: function () { root.toggleDnd(); } },
            { title: root.keepAwake ? I18n.tr("Turn Off Keep Awake") : I18n.tr("Turn On Keep Awake"), kw: "caffeine sleep inhibit awake", sub: I18n.tr("Power"), glyph: "coffee", run: function () { root.keepAwake = !root.keepAwake; root.saveTimer.restart(); } },
            { title: root.wifiOn ? I18n.tr("Turn Off Wi-Fi") : I18n.tr("Turn On Wi-Fi"), kw: "network wireless internet wifi", sub: I18n.tr("Network"), glyph: "wifi", run: function () { root.toggleWifi(); } },
            { title: root.btOn ? I18n.tr("Turn Off Bluetooth") : I18n.tr("Turn On Bluetooth"), kw: "bluetooth devices wireless", sub: I18n.tr("Bluetooth"), glyph: "bluetooth", run: function () { root.toggleBt(); } },
            { title: I18n.tr("Send Files via AirDrop (LocalSend)\u2026"), kw: "airdrop localsend share send files transfer", sub: I18n.tr("AirDrop"), glyph: "airdrop", run: function () { root.pickAndSendAirdrop("", ""); } },
            { title: root.airdropOn ? I18n.tr("Turn Off AirDrop (LocalSend)") : I18n.tr("Turn On AirDrop (LocalSend)"), kw: "airdrop localsend receive toggle", sub: I18n.tr("AirDrop"), glyph: "airdrop", run: function () { root.toggleAirdrop(); } },
            { title: I18n.tr("Open LocalSend"), kw: "airdrop localsend share", sub: I18n.tr("AirDrop"), glyph: "airdrop", run: function () { root.openLocalsendApp(); } },
            { title: root.muted ? I18n.tr("Unmute Audio") : I18n.tr("Mute Audio"), kw: "sound volume speaker mute", sub: I18n.tr("Sound"), glyph: "speaker", run: function () { root.toggleMute(); } },
            { title: I18n.tr("Energy Mode: Low Power"), kw: "battery power saver profile", sub: I18n.tr("Battery"), glyph: "bolt", run: function () { root.setPowerProfile("power-saver"); } },
            { title: I18n.tr("Energy Mode: Automatic"), kw: "battery balanced power profile", sub: I18n.tr("Battery"), glyph: "bolt", run: function () { root.setPowerProfile("balanced"); } },
            { title: I18n.tr("Energy Mode: High Power"), kw: "battery performance power profile", sub: I18n.tr("Battery"), glyph: "bolt", run: function () { root.setPowerProfile("performance"); } },
            { title: I18n.tr("Clipboard History\u2026"), kw: "copy paste cliphist clipboard", sub: I18n.tr("Spotlight"), glyph: "clipboard", run: function () { root.spotOpen("clip"); } },
            { title: I18n.tr("Emoji & Symbols\u2026"), kw: "emoji symbols picker", sub: I18n.tr("Spotlight"), glyph: "smile", run: function () { root.spotOpen("emoji"); } },
            { title: I18n.tr("Search Files in ~/dev\u2026"), kw: "files projects dev folders", sub: I18n.tr("Spotlight"), glyph: "folder", run: function () { ui.spSetMode("files"); } },
            { title: I18n.tr("Screenshot Selection\u2026"), kw: "capture screen area grim", sub: I18n.tr("Screenshot"), glyph: "photo", run: function () { root.shot("sel"); } },
            { title: I18n.tr("Screenshot Screen"), kw: "capture screen full", sub: I18n.tr("Screenshot"), glyph: "photo", run: function () { root.shot(""); } },
            { title: I18n.tr("Pick Color"), kw: "color dropper hex hyprpicker", sub: I18n.tr("Utilities"), glyph: "camera", run: function () { root.pickColor(); } },
            { title: I18n.tr("Open Terminal"), kw: "shell bash kitty console", sub: I18n.tr("Utilities"), glyph: "layers", run: function () { root.sh(root.terminal); } },
            { title: I18n.tr("System Settings\u2026"), kw: "preferences settings config", sub: I18n.tr("Settings"), glyph: "gear", run: function () { openSettings(); } },
            { title: I18n.tr("Appearance Settings\u2026"), kw: "theme wallpaper glass settings", sub: I18n.tr("Settings"), glyph: "gear", run: function () { openSettings("appearance"); } },
            { title: I18n.tr("Battery Settings\u2026"), kw: "battery power settings", sub: I18n.tr("Settings"), glyph: "gear", run: function () { openSettings("battery"); } },
            { title: I18n.tr("Sound Settings\u2026"), kw: "audio sound output settings", sub: I18n.tr("Settings"), glyph: "gear", run: function () { openSettings("sound"); } },
            { title: I18n.tr("Network Settings\u2026"), kw: "wifi network settings", sub: I18n.tr("Settings"), glyph: "gear", run: function () { openSettings("wifi"); } },
            { title: I18n.tr("Bluetooth Settings\u2026"), kw: "bluetooth settings", sub: I18n.tr("Settings"), glyph: "gear", run: function () { openSettings("bluetooth"); } },
            { title: I18n.tr("Empty Trash"), kw: "trash delete clean bin", sub: I18n.tr("Finder"), glyph: "folder", confirm: true, run: function () { root.sh("rm -rf \"$HOME/.local/share/Trash/files/\"* \"$HOME/.local/share/Trash/info/\"* 2>/dev/null"); } },
            { title: I18n.tr("Lock Screen"), kw: "lock screen security", sub: I18n.tr("System"), glyph: "lock", run: function () { root.lockScreen(); } },
            { title: I18n.tr("Sleep"), kw: "suspend sleep power", sub: I18n.tr("System"), glyph: "moon", run: function () { root.sleepMachine(); } },
            { title: I18n.tr("Log Out"), kw: "logout exit session", sub: I18n.tr("System"), glyph: "logout", confirm: true, run: function () { root.logOut(); } },
            { title: I18n.tr("Restart"), kw: "reboot restart", sub: I18n.tr("System"), glyph: "restart", confirm: true, run: function () { SessionActions.run("reboot"); } },
            { title: I18n.tr("Shut Down"), kw: "poweroff shutdown turn off", sub: I18n.tr("System"), glyph: "power", confirm: true, run: function () { SessionActions.run("shutdown"); } }
        ];
        var s = (q || "").trim().toLowerCase(), out = [];
        for (var i = 0; i < all.length; i++) {
            var a = all[i], tLow = a.title.toLowerCase();
            if (s !== "" && tLow.indexOf(s) < 0 && (a.kw || "").indexOf(s) < 0 && a.sub.toLowerCase().indexOf(s) < 0) continue;
            out.push({
                title: a.title, sub: a.sub, section: "Actions", previewKind: "action",
                icon: "", glyph: a.glyph, detail: a.title + " · " + a.sub,
                confirm: a.confirm === true, run: a.run
            });
        }
        return out;
    }
    function calcValue(expr) {
        var raw = String(expr || "").trim();
        if (raw === "") return null;
        // Percentages: "20% of 150", "150 + 20%", "150 - 15%"
        var pctOf = raw.match(/^(-?\d+(?:\.\d+)?)\s*%\s+(?:of|de)\s+(-?\d+(?:\.\d+)?)$/i);
        if (pctOf) return (Number(pctOf[1]) / 100) * Number(pctOf[2]);
        var pctRel = raw.match(/^(-?\d+(?:\.\d+)?)\s*([+-])\s*(\d+(?:\.\d+)?)\s*%$/);
        if (pctRel) {
            var base = Number(pctRel[1]), p = Number(pctRel[3]) / 100;
            return pctRel[2] === "+" ? base * (1 + p) : base * (1 - p);
        }
        var t = raw.replace(/[xX×]/g, "*").replace(/÷/g, "/").replace(/\^/g, "**");
        var stripped = t.replace(/\b(?:sqrt|abs|round|floor|ceil|sin|cos|tan|log|ln|pow|min|max|pi|e)\b/gi, "");
        if (!/^[0-9+\-*/%.,()\s*]+$/.test(stripped) || !/[0-9]/.test(t)) return null;
        var js = t
            .replace(/\bpi\b/gi, "Math.PI")
            .replace(/\be\b/gi, "Math.E")
            .replace(/\bsqrt\s*\(/gi, "Math.sqrt(")
            .replace(/\babs\s*\(/gi, "Math.abs(")
            .replace(/\bround\s*\(/gi, "Math.round(")
            .replace(/\bfloor\s*\(/gi, "Math.floor(")
            .replace(/\bceil\s*\(/gi, "Math.ceil(")
            .replace(/\bsin\s*\(/gi, "Math.sin(")
            .replace(/\bcos\s*\(/gi, "Math.cos(")
            .replace(/\btan\s*\(/gi, "Math.tan(")
            .replace(/\blog\s*\(/gi, "Math.log10(")
            .replace(/\bln\s*\(/gi, "Math.log(")
            .replace(/\bpow\s*\(/gi, "Math.pow(")
            .replace(/\bmin\s*\(/gi, "Math.min(")
            .replace(/\bmax\s*\(/gi, "Math.max(");
        try {
            var fn = new Function("\"use strict\"; return (" + js + ");");
            var v = fn();
            return (typeof v === "number" && isFinite(v)) ? v : null;
        } catch (err) {
            return null;
        }
    }
    function conversion(q) {
        var m = (q || "").trim().match(/^(-?\d+(?:\.\d+)?)\s*([a-z0-9°/]+)\s+(?:to|in|a|en)\s+([a-z0-9°/]+)$/i);
        if (!m) return null;
        var val = Number(m[1]), a = m[2].toLowerCase(), b = m[3].toLowerCase();
        var units = {
            mm:["len",0.001], cm:["len",0.01], m:["len",1], km:["len",1000], "in":["len",0.0254], ft:["len",0.3048], mi:["len",1609.344],
            mg:["mass",0.000001], g:["mass",0.001], kg:["mass",1], lb:["mass",0.45359237], oz:["mass",0.0283495],
            ml:["vol",0.001], l:["vol",1], gal:["vol",3.78541],
            ms:["time",0.001], s:["time",1], min:["time",60], h:["time",3600], d:["time",86400], day:["time",86400],
            b:["data",1], kb:["data",1000], mb:["data",1e6], gb:["data",1e9], tb:["data",1e12],
            kib:["data",1024], mib:["data",1048576], gib:["data",1073741824], tib:["data",1099511627776],
            "m/s":["spd",1], "km/h":["spd",1/3.6], kmh:["spd",1/3.6], mph:["spd",0.44704],
            deg:["ang",1], rad:["ang",180/Math.PI],
            c:["temp",1], "°c":["temp",1], f:["temp",1], "°f":["temp",1], k:["temp",1]
        };
        if (!units[a] || !units[b] || units[a][0] !== units[b][0]) return null;
        var result;
        if (units[a][0] === "temp") {
            var cel = (a === "f" || a === "°f") ? (val - 32) * 5 / 9 : (a === "k" ? val - 273.15 : val);
            result = (b === "f" || b === "°f") ? cel * 9 / 5 + 32 : (b === "k" ? cel + 273.15 : cel);
        } else {
            result = val * units[a][1] / units[b][1];
        }
        var resStr = String(Number(result.toPrecision(8)));
        return {
            title: resStr + " " + b, sub: I18n.tr("Conversion"), section: "Calculator",
            previewKind: "calc", formula: q.trim(), answer: resStr + " " + b,
            glyph: "link",
            run: function () { Quickshell.execDetached(["wl-copy", resStr]); }
        };
    }
    function windowItems(q) {
        var out = [], s = (q || "").trim().toLowerCase(); if (!s) return out;
        var ts = macWm.toplevels.values;
        for (var i = 0; i < ts.length && out.length < 4; i++) {
            var t = ts[i], o = t.lastIpcObject || {}, title = String(o.title || t.title || ""), cls = String(o["class"] || t.appId || ""), app = root.lookup(cls), label = title || app && app.name || cls;
            if ((label + " " + cls + " " + (app ? app.name : " ")).toLowerCase().indexOf(s) < 0) continue;
            var addr = String(o.address || t.address || ""); if (addr !== "" && addr.indexOf("0x") !== 0) addr = "0x" + addr;
            var wsNum = o.workspace && o.workspace.id > 0 ? o.workspace.id : 0;
            (function (win, addr, workspace, cl, name, icon, appLabel) {
                out.push({
                    title: name, sub: workspace > 0 ? (I18n.tr("Workspace ") + workspace) : I18n.tr("Open Window"),
                    section: "Open Windows", previewKind: "window",
                    detail: (appLabel || cl) + (workspace > 0 ? " · Workspace " + workspace : ""),
                    icon: icon || "", glyph: "layers",
                    run: function () { root.swPending = { addr: addr, ws: workspace, cls: cl }; swFocusTimer.restart(); }
                });
            })(t, addr, wsNum, cls, label, app ? root.iconSrc(app.icon) : "", app ? app.name : "");
        }
        return out;
    }
    function makePathResult(p, isDir, section) {
        var name = p.substring(p.lastIndexOf("/") + 1) || p;
        var home = Quickshell.env("HOME") || "";
        var shortPath = (home !== "" && p.indexOf(home) === 0) ? ("~" + p.substring(home.length)) : p;
        var item = {
            title: name,
            sub: shortPath,
            section: section || "Files",
            previewKind: isDir ? "project" : "file",
            path: shortPath,
            fullPath: p,
            isDir: isDir === true,
            glyph: isDir ? "folder" : "doc",
            run: function () { Quickshell.execDetached(["xdg-open", p]); }
        };
        if (isDir) {
            item.altLabel = I18n.tr("Terminal");
            item.altRun = function () { root.openFolderInTerminal(p); };
        }
        return item;
    }
    function devProjectItems(q, limit) {
        var s = (q || "").trim().toLowerCase(), hits = [], out = [], i;
        for (i = 0; i < devProjects.length; i++) {
            var d = devProjects[i], n = d.name.toLowerCase(), sc = 0;
            if (s === "") sc = 100 - i;
            else if (n === s) sc = 100;
            else if (n.indexOf(s) === 0) sc = 80;
            else if (n.indexOf(s) >= 0) sc = 50;
            if (sc > 0) hits.push({ d: d, sc: sc });
        }
        if (s !== "") hits.sort(function (a, b) { return b.sc - a.sc; });
        for (i = 0; i < hits.length && out.length < (limit || 6); i++)
            out.push(makePathResult(hits[i].d.path, hits[i].d.isDir, "Projects in ~/dev"));
        return out;
    }
    function fileItems(limit) {
        var out = [], seen = {};
        for (var i = 0; i < fileHits.length && out.length < (limit || 6); i++) {
            var h = fileHits[i], p = (typeof h === "string") ? h : h.path, isDir = (typeof h === "object") ? h.isDir === true : false;
            if (!p || seen[p]) continue;
            seen[p] = true;
            out.push(makePathResult(p, isDir, "Files"));
        }
        return out;
    }
    function filesModeItems(q) {
        var out = [], devs = devProjectItems(q, 8), seen = {};
        for (var i = 0; i < devs.length; i++) { out.push(devs[i]); seen[devs[i].fullPath] = true; }
        var s = (q || "").trim();
        if (s !== "") {
            var f = fileItems(10);
            for (var j = 0; j < f.length; j++) {
                if (!seen[f[j].fullPath]) { out.push(f[j]); seen[f[j].fullPath] = true; }
            }
            if (out.length === 0)
                out.push({ title: fileSearchPending ? I18n.tr("Searching files\u2026") : I18n.tr("No matching files"), sub: "~/dev & Home", section: "Files", previewKind: "file", glyph: "folder", run: function () {} });
        }
        return out.slice(0, 14);
    }
    function homeItems(q) {
        var raw = String(q || "").trim(), s = raw.toLowerCase(), out = [];
        // Empty query: macOS-style Suggestions (frequent apps + ~/dev projects + quick actions)
        if (raw === "") {
            var list = appList, usage = appUsage, used = [], i;
            for (i = 0; i < list.length; i++) if ((usage[list[i].id] || 0) > 0) used.push(list[i]);
            used.sort(function (a, b) { return (usage[b.id] || 0) - (usage[a.id] || 0); });
            if (used.length === 0) used = list.slice(0, 3);
            for (i = 0; i < used.length && i < 3; i++) {
                out.push({
                    title: used[i].name, sub: used[i].genericName || I18n.tr("Application"),
                    section: "Suggestions", previewKind: "app",
                    detail: used[i].comment || used[i].genericName || I18n.tr("Application"),
                    icon: iconSrc(used[i].icon), glyph: "", confirm: false, run: appRunner(used[i])
                });
            }
            var devs = devProjectItems("", 4);
            for (i = 0; i < devs.length; i++) out.push(devs[i]);
            var acts = actionItems("");
            for (i = 0; i < acts.length && i < 2; i++) { acts[i].section = "Quick Actions"; out.push(acts[i]); }
            return out;
        }
        // Explicit "file " / "find " prefix: pure file + ~/dev mode
        if (s.indexOf("file ") === 0 || s.indexOf("find ") === 0) {
            var fq = s.replace(/^(file|find)\s+/, "").trim();
            if (fq !== "" && fileQuery !== fq) updateFileSearch(fq);
            out = filesModeItems(fq);
            return out;
        }
        // Calculator / Unit Conversion
        var cv = conversion(raw);
        if (cv) out.push(cv);
        else {
            var expr = raw.replace(/^=\s*/, "");
            var v = calcValue(expr);
            if (v !== null && (raw.charAt(0) === "=" || /[+*/%xX×÷^()]/.test(raw) || /\b(?:of|de|sqrt|sin|cos|tan|log|ln)\b/i.test(raw))) {
                var ans = String(Number(v.toPrecision(10)));
                out.push({
                    title: ans, sub: raw, section: "Calculator",
                    previewKind: "calc", formula: raw, answer: ans, glyph: "search",
                    run: function () { Quickshell.execDetached(["wl-copy", ans]); }
                });
            }
        }
        // Direct URL detection -> Open in Firefox
        if (/^(?:https?:\/\/|localhost:\d+|[a-z0-9-]+(?:\.[a-z0-9-]+)+\b)/i.test(raw) && !/\s/.test(raw) && raw.indexOf("..") < 0) {
            var targetUrl = /^https?:\/\//i.test(raw) ? raw : ("http" + (raw.indexOf("localhost") === 0 ? "" : "s") + "://" + raw);
            out.push({
                title: I18n.tr("Open ") + raw, sub: I18n.tr("Open URL in Firefox"),
                section: "Web", previewKind: "web", detail: targetUrl, glyph: "link",
                run: function () { root.openInFirefox(targetUrl); }
            });
        }
        // Applications
        var apps = searchApps(raw);
        for (i = 0; i < apps.length && i < 4; i++) {
            out.push({
                title: apps[i].name, sub: apps[i].genericName || I18n.tr("Application"),
                section: "Applications", previewKind: "app",
                detail: apps[i].comment || apps[i].genericName || I18n.tr("Application"),
                icon: iconSrc(apps[i].icon), glyph: "", confirm: false, run: appRunner(apps[i])
            });
        }
        // ~/dev Projects (instant)
        var devHits = devProjectItems(raw, 4);
        for (i = 0; i < devHits.length; i++) out.push(devHits[i]);
        // Deep file matches (while already populated)
        var seenPaths = {};
        for (i = 0; i < devHits.length; i++) seenPaths[devHits[i].fullPath] = true;
        var fHits = fileItems(4);
        for (i = 0; i < fHits.length; i++) if (!seenPaths[fHits[i].fullPath]) out.push(fHits[i]);
        // Open Windows
        var wins = windowItems(raw);
        for (i = 0; i < wins.length; i++) out.push(wins[i]);
        // Actions
        var actionHits = actionItems(raw);
        for (i = 0; i < actionHits.length && i < 4; i++) out.push(actionHits[i]);
        // Top Hit promotion
        if (out.length > 0 && out[0].section !== "Calculator" && out[0].section !== "Web") {
            var firstLow = out[0].title.toLowerCase();
            if (firstLow === s || firstLow.indexOf(s) === 0) out[0].section = "Top Hit";
        }
        // Firefox Google Search fallback
        out.push({
            title: I18n.tr("Search Google for \u201c") + raw + "\u201d",
            sub: I18n.tr("Firefox"), section: "Web", previewKind: "web",
            detail: "https://www.google.com/search?q=" + encodeURIComponent(raw),
            glyph: "search",
            run: function () { root.openInFirefox("https://www.google.com/search?q=" + encodeURIComponent(raw)); }
        });
        return out.slice(0, 14);
    }

    function menuModelFor(name) {
        var m = [], i;
        if (String(name || "").indexOf("dbus:") === 0) {
            var cached = dbusSubmenuCache[name];
            if (cached && cached.length > 0) return cached;
            return [dis(mi("Loading\u2026", "", function () {}), true)];
        }
        if (name === "apple") {
            m.push(ico(mi("About This Linux", "", function () {
                if (hub && hub.about) hub.about.open();
                else sh(terminal + " -e sh -c 'fastfetch || neofetch; echo; read -p \"Press Enter\" _'");
            }), "m_about"));
            m.push(msep());
            m.push(ico(mi("System Settings\u2026", "", function () { root.openSettings(); }), "gear"));
            m.push(msub("Recent Items", recentAppMenuItems()));
            m.push(msep());
            m.push(msub("Force Quit\u2026", forceQuitMenuItems()));
            m.push(msep());
            m.push(ico(mi("Sleep", "", function () { root.sleepMachine(); }), "moon"));
            m.push(ico(mc("Restart\u2026", function () { SessionActions.run("reboot"); }), "m_restart"));
            m.push(ico(mc("Shut Down\u2026", function () { SessionActions.run("shutdown"); }), "m_power"));
            m.push(msep());
            m.push(ico(mi("Lock Screen", "", function () { root.lockScreen(); }), "m_lock"));
            m.push(ico(mc("Log Out\u2026", function () { root.logOut(); }), "m_logout"));
        } else {
            var id = activeAppId.toLowerCase(), kind = appKind(id), has = activeAppId !== "";
            var aw = (has && activeWin && String(activeWin["class"]).toLowerCase() === id) ? activeWin : null;
            var term = kind === "terminal", browser = kind === "browser", files = kind === "files", editor = kind === "editor";
            var floating = aw ? aw.floating === true : false, fsMode = aw ? Number(aw.fullscreen) : 0;
            var n = appName;

            if (name === "app") {
                if (!has) {
                    m.push(mi("New Terminal", "", function () { sh(terminal); }));
                    m.push(mi("Open Home Folder", "", function () { sh(filesCmd); }));
                    m.push(msep());
                    m.push(mi("Search\u2026", "", function () { root.search(); }));
                } else {
                    m.push(mi(I18n.tr("About ") + n, "", function () { root.aboutActive(aw, n); }));
                    if (editor || files) {
                        m.push(msep());
                        m.push(mi("Preferences\u2026", "Ctrl+,", keys(["ctrl"], "comma")));
                    }
                    m.push(msep());
                    m.push(mi(I18n.tr("Hide ") + n, "", disp('hl.dsp.window.move({ workspace = "special:hidden", follow = false })')));
                    m.push(mi("Show Hidden Windows", "", disp('hl.dsp.workspace.toggle_special("hidden")')));
                    m.push(msep());
                    m.push(mi(I18n.tr("Quit ") + n, "Ctrl+Q", function () { root.quitActive(); }));
                    m.push(mc("Force Quit " + n, function () { root.forceQuitActive(aw); }));
                }
            } else if (name === "file") {
                if (!has) {
                    m.push(mi("New Terminal", "", function () { sh(terminal); }));
                    m.push(mi("New Files Window", "", function () { sh(filesCmd); }));
                } else if (editor) {
                    m.push(mi("New Text File", "Ctrl+N", keys(["ctrl"], "n")));
                    m.push(mi("New Window", "Ctrl+Shift+N", keys(["ctrl", "shift"], "n")));
                    m.push(msep());
                    m.push(mi("Open File\u2026", "Ctrl+O", keys(["ctrl"], "o")));
                    m.push(mi("Open Recent", "Ctrl+R", keys(["ctrl"], "r")));
                    m.push(msep());
                    m.push(mi("Save", "Ctrl+S", keys(["ctrl"], "s")));
                    m.push(mi("Save As\u2026", "Ctrl+Shift+S", keys(["ctrl", "shift"], "s")));
                    m.push(msep());
                    m.push(mi("Preferences\u2026", "Ctrl+,", keys(["ctrl"], "comma")));
                    m.push(msep());
                    m.push(mi("Close Editor", "Ctrl+W", keys(["ctrl"], "w")));
                    m.push(mi("Close Window", "", disp('hl.dsp.window.close()')));
                } else {
                    m.push(mi("New Window", "", function () { root.launchActive(); }));
                    if (browser) {
                        var ff = /firefox|librewolf|floorp|zen|waterfox/.test(id);
                        m.push(mi("New Private Window", ff ? "Ctrl+Shift+P" : "Ctrl+Shift+N", keys(["ctrl", "shift"], ff ? "p" : "n")));
                    }
                    if (browser || files) m.push(mi("New Tab", "Ctrl+T", keys(["ctrl"], "t")));
                    if (term) m.push(mi("New Tab", "Ctrl+Shift+T", keys(["ctrl", "shift"], "t")));
                    if (browser) m.push(mi("Reopen Closed Tab", "Ctrl+Shift+T", keys(["ctrl", "shift"], "t")));
                    if (!term && !files) m.push(mi("Open\u2026", "Ctrl+O", keys(["ctrl"], "o")));
                    if (!term && !files) {
                        m.push(msep());
                        m.push(mi(browser ? "Save Page As\u2026" : "Save", "Ctrl+S", keys(["ctrl"], "s")));
                        if (!browser) m.push(mi("Save As\u2026", "Ctrl+Shift+S", keys(["ctrl", "shift"], "s")));
                        m.push(mi("Print\u2026", "Ctrl+P", keys(["ctrl"], "p")));
                    }
                    m.push(msep());
                    if (browser || files || editor) m.push(mi("Close Tab", "Ctrl+W", keys(["ctrl"], "w")));
                    if (term) m.push(mi("Close Tab", "Ctrl+Shift+W", keys(["ctrl", "shift"], "w")));
                    m.push(mi("Close Window", "", disp('hl.dsp.window.close()')));
                }
                m.push(msep());
                if (aw) m.push(mi("Screenshot Window", "", function () { root.shotWindow(aw); }));
                m.push(mi("Screenshot Selection\u2026", "", function () { root.shot("sel"); }));
                m.push(mi("Screenshot Screen", "", function () { root.shot(""); }));
                m.push(mi(root.recording ? "Stop Screen Recording" : "Start Screen Recording", "", function () { root.toggleRecording(); }));
                m.push(mi("Pick Color", "", function () { root.pickColor(); }));
            } else if (name === "edit") {
                if (has && term) {
                    m.push(mi("Copy", "Ctrl+Shift+C", keys(["ctrl", "shift"], "c")));
                    m.push(mi("Paste", "Ctrl+Shift+V", keys(["ctrl", "shift"], "v")));
                } else if (has) {
                    m.push(mi("Undo", "Ctrl+Z", keys(["ctrl"], "z")));
                    m.push(mi("Redo", "Ctrl+Shift+Z", keys(["ctrl", "shift"], "z")));
                    m.push(msep());
                    m.push(mi("Cut", "Ctrl+X", keys(["ctrl"], "x")));
                    m.push(mi("Copy", "Ctrl+C", keys(["ctrl"], "c")));
                    m.push(mi("Paste", "Ctrl+V", keys(["ctrl"], "v")));
                    if (browser || editor) m.push(mi("Paste and Match Style", "Ctrl+Shift+V", keys(["ctrl", "shift"], "v")));
                    m.push(mi("Select All", "Ctrl+A", keys(["ctrl"], "a")));
                    m.push(msep());
                    m.push(mi("Find\u2026", "Ctrl+F", keys(["ctrl"], "f")));
                }
                if (has) m.push(msep());
                m.push(ico(mi("Clipboard History\u2026", "", function () { root.spotOpen("clip"); }), "clipboard"));
                m.push(ico(mi("Emoji & Symbols\u2026", "", function () { root.spotOpen("emoji"); }), "smile"));
            } else if (name === "view") {
                if (has) {
                    m.push(mi(fsMode === 2 ? "Exit Full Screen" : "Enter Full Screen", "", disp('hl.dsp.window.fullscreen({ mode = "fullscreen", action = "toggle" })')));
                    m.push(msep());
                    m.push(mchk("Floating", "", floating, disp('hl.dsp.window.float({ action = "toggle" })')));
                    m.push(dis(mchk("Pin to All Workspaces", "", aw && aw.pinned === true, disp('hl.dsp.window.pin({ action = "toggle" })')), !floating));
                    m.push(dis(mi("Center Window", "", disp('hl.dsp.window.center()')), !floating));
                    m.push(dis(mi("Toggle Split Direction", "", disp('hl.dsp.layout("togglesplit")')), floating));
                    if (!term) {
                        m.push(msep());
                        m.push(mi("Actual Size", "Ctrl+0", keys(["ctrl"], "0")));
                        m.push(mi("Zoom In", "Ctrl+=", keys(["ctrl"], "equal")));
                        m.push(mi("Zoom Out", "Ctrl+-", keys(["ctrl"], "minus")));
                    }
                    if (browser || files) {
                        m.push(msep());
                        m.push(mi("Reload", "F5", keys([], "F5")));
                        if (browser) {
                            m.push(mi("Reload Ignoring Cache", "Ctrl+Shift+R", keys(["ctrl", "shift"], "r")));
                            m.push(mi("Developer Tools", "F12", keys([], "F12")));
                        }
                    }
                    m.push(msep());
                }
                m.push(mchk("Dark Mode", "", root.darkMode, function () { root.setAppearance(root.darkMode ? "light" : "dark"); }));
            } else if (name === "window") {
                if (has) {
                    m.push(mi("Minimize", "", disp('hl.dsp.window.move({ workspace = "special:minimized", follow = false })')));
                    m.push(mchk("Zoom", "", fsMode === 1, disp('hl.dsp.window.fullscreen({ mode = "maximized", action = "toggle" })')));
                    m.push(mi(floating ? "Tile Window" : "Float Window", "", disp('hl.dsp.window.float({ action = "toggle" })')));
                    m.push(msub("Move & Resize", [
                        mi("Left Half", "", function () { root.tileActiveWindow(aw, "left"); }),
                        mi("Right Half", "", function () { root.tileActiveWindow(aw, "right"); }),
                        mi("Top Half", "", function () { root.tileActiveWindow(aw, "top"); }),
                        mi("Bottom Half", "", function () { root.tileActiveWindow(aw, "bottom"); }),
                        msep(),
                        mi("Fill", "", function () { root.tileActiveWindow(aw, "fill"); }),
                        mi("Center", "", function () { root.tileActiveWindow(aw, "center"); })
                    ]));
                    m.push(msep());
                    m.push(mi("Move Window Left", "", disp('hl.dsp.window.move({ direction = "left" })')));
                    m.push(mi("Move Window Right", "", disp('hl.dsp.window.move({ direction = "right" })')));
                    m.push(mi("Make Wider", "", disp('hl.dsp.window.resize({ x = 100, y = 0, relative = true })')));
                    m.push(mi("Make Narrower", "", disp('hl.dsp.window.resize({ x = -100, y = 0, relative = true })')));
                    if (Quickshell.screens.length > 1) m.push(mi("Move to Next Monitor", "", disp('hl.dsp.window.move({ monitor = "+1" })')));
                    m.push(msub("Move to Workspace", workspaceMoveItems(aw)));
                    m.push(msep());
                }
                m.push(mi("Show Hidden Windows", "", disp('hl.dsp.workspace.toggle_special("hidden")')));
                m.push(mi("Show Minimized Windows", "", disp('hl.dsp.workspace.toggle_special("minimized")')));
                var tls = ToplevelManager.toplevels.values;
                if (tls.length > 0) m.push(msep());
                for (i = 0; i < tls.length && i < 8; i++) {
                    (function (w) {
                        var t = (w.title && w.title.length > 0) ? w.title : w.appId;
                        m.push(mchk(t, "", w.activated, function () { w.activate(); }));
                    })(tls[i]);
                }
            } else if (name === "tabs") {
                m.push(mi("New Tab", "Ctrl+T", keys(["ctrl"], "t")));
                m.push(mi("Reopen Closed Tab", "Ctrl+Shift+T", keys(["ctrl", "shift"], "t")));
                m.push(msep());
                m.push(mi("Next Tab", "Ctrl+Tab", keys(["ctrl"], "Tab")));
                m.push(mi("Previous Tab", "Ctrl+Shift+Tab", keys(["ctrl", "shift"], "Tab")));
                m.push(msep());
                m.push(mi("Close Tab", "Ctrl+W", keys(["ctrl"], "w")));
            } else if (name === "history") {
                m.push(mi("Back", "Alt+Left", keys(["alt"], "Left")));
                m.push(mi("Forward", "Alt+Right", keys(["alt"], "Right")));
                m.push(msep());
                m.push(mi("Reopen Closed Tab", "Ctrl+Shift+T", keys(["ctrl", "shift"], "t")));
                m.push(mi("Show Full History", "Ctrl+H", keys(["ctrl"], "h")));
            } else if (name === "bookmarks") {
                m.push(mi("Bookmark This Tab\u2026", "Ctrl+D", keys(["ctrl"], "d")));
                m.push(mi("Show Bookmarks Bar", "Ctrl+Shift+B", keys(["ctrl", "shift"], "b")));
                m.push(msep());
                m.push(mi("Bookmark Manager", "Ctrl+Shift+O", keys(["ctrl", "shift"], "o")));
            } else if (name === "profiles") {
                m.push(mi("New Profile Window", "Ctrl+Shift+M", keys(["ctrl", "shift"], "m")));
                m.push(mi("New Private Window", "Ctrl+Shift+N", keys(["ctrl", "shift"], "n")));
                m.push(msep());
                m.push(mi("Manage Profiles\u2026", "", keys(["ctrl", "shift"], "m")));
            } else if (name === "selection") {
                m.push(mi("Select All", "Ctrl+A", keys(["ctrl"], "a")));
                m.push(mi("Expand Selection", "Shift+Alt+Right", keys(["shift", "alt"], "Right")));
                m.push(mi("Shrink Selection", "Shift+Alt+Left", keys(["shift", "alt"], "Left")));
                m.push(msep());
                m.push(mi("Copy Line Up", "Ctrl+Shift+Alt+Up", keys(["ctrl", "shift", "alt"], "Up")));
                m.push(mi("Copy Line Down", "Ctrl+Shift+Alt+Down", keys(["ctrl", "shift", "alt"], "Down")));
                m.push(mi("Move Line Up", "Alt+Up", keys(["alt"], "Up")));
                m.push(mi("Move Line Down", "Alt+Down", keys(["alt"], "Down")));
                m.push(msep());
                m.push(mi("Add Next Occurrence", "Ctrl+D", keys(["ctrl"], "d")));
                m.push(mi("Select All Occurrences", "Ctrl+Shift+L", keys(["ctrl", "shift"], "l")));
            } else if (name === "go") {
                m.push(mi("Back", "Ctrl+Alt+-", keys(["ctrl", "alt"], "minus")));
                m.push(mi("Forward", "Ctrl+Shift+-", keys(["ctrl", "shift"], "minus")));
                m.push(msep());
                m.push(mi("Command Palette\u2026", "Ctrl+Shift+P", keys(["ctrl", "shift"], "p")));
                m.push(mi("Go to File\u2026", "Ctrl+P", keys(["ctrl"], "p")));
                m.push(mi("Go to Symbol in Workspace\u2026", "Ctrl+T", keys(["ctrl"], "t")));
                m.push(mi("Go to Symbol in Editor\u2026", "Ctrl+Shift+O", keys(["ctrl", "shift"], "o")));
                m.push(mi("Go to Line/Column\u2026", "Ctrl+G", keys(["ctrl"], "g")));
                m.push(msep());
                m.push(mi("Go to Definition", "F12", keys([], "F12")));
                m.push(mi("Next Problem", "F8", keys([], "F8")));
            } else if (name === "run") {
                m.push(mi("Start Debugging", "F5", keys([], "F5")));
                m.push(mi("Run Without Debugging", "Ctrl+F5", keys(["ctrl"], "F5")));
                m.push(mi("Stop Debugging", "Shift+F5", keys(["shift"], "F5")));
                m.push(mi("Restart Debugging", "Ctrl+Shift+F5", keys(["ctrl", "shift"], "F5")));
                m.push(msep());
                m.push(mi("Toggle Breakpoint", "F9", keys([], "F9")));
            } else if (name === "terminal") {
                m.push(mi("New Terminal", "Ctrl+Shift+`", keys(["ctrl", "shift"], "grave")));
                m.push(mi("Split Terminal", "Ctrl+Shift+5", keys(["ctrl", "shift"], "5")));
                m.push(msep());
                m.push(mi("Toggle Terminal", "Ctrl+`", keys(["ctrl"], "grave")));
                m.push(mi("Run Build Task\u2026", "Ctrl+Shift+B", keys(["ctrl", "shift"], "b")));
            } else if (name === "user") {
                var uname = Quickshell.env("USER") || "User";
                m.push(dis(mi(uname, "", function () {}), true));
                m.push(msep());
                m.push(ico(mi("Lock Screen", "", function () { root.lockScreen(); }), "m_lock"));
                m.push(ico(mc("Log Out\u2026", function () { root.logOut(); }), "m_logout"));
                m.push(msep());
                m.push(ico(mi("Users & Groups", "", function () { root.openSettings("users"); }), "gear"));
            } else if (name === "help") {
                m.push(mi("Search\u2026", "", function () { root.search(); }));
                if (has) m.push(mi(n + " Help", "", function () { root.helpFor(id, n); }));
                m.push(msep());
                m.push(mi("Quickshell Documentation", "", function () { Quickshell.execDetached(["xdg-open", "https://quickshell.org/docs"]); }));
            }
        }
        return m;
    }

    // ═════════════ SCREENSHOT (Print key) ═════════════
    // Same flow as Noctalia: every output is snapshotted first (grim), the frozen frame is shown dimmed, you drag a region and
    // the final PNG is cropped from that frozen frame, so nothing that moves while you select ends up in the picture.
    property bool shotOpen: false             // the picker overlay is showing
    property bool shotBusy: false             // taking the snapshots
    property int shotId: 0
    readonly property string shotTmp: Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
    readonly property string shotFinishScript: [
        "d=\"$1\"; sv=\"$2\"; cl=\"$3\"; nt=\"$4\"; tmp=\"$5\"; g=\"$6\"",
        "if [ \"$g\" = '@' ]; then :; elif [ -n \"$g\" ]; then grim -g \"$g\" \"$tmp\"; else grim \"$tmp\"; fi || exit 1",
        "[ -s \"$tmp\" ] || exit 1",
        "f=\"$tmp\"",
        "if [ \"$sv\" = 1 ]; then",
        "  [ -z \"$d\" ] && d=\"$HOME/Pictures/Screenshots\"",
        "  case \"$d\" in '~') d=\"$HOME\";; '~/'*) d=\"$HOME/${d#'~/'}\";; esac",
        "  n=\"$d/Screenshot-$(date +%F_%H-%M-%S).png\"",
        "  mkdir -p \"$d\" && mv -f \"$tmp\" \"$n\" && f=\"$n\"",
        "fi",
        "[ \"$cl\" = 1 ] && wl-copy --type image/png < \"$f\"",
        "if [ \"$nt\" = 1 ]; then if [ \"$f\" = \"$tmp\" ]; then notify-send -a macbar 'Screenshot copied' 'Copied to the clipboard'; else notify-send -a macbar -i \"$f\" 'Screenshot saved' \"$f\"; fi; fi",
        "[ \"$f\" = \"$tmp\" ] && rm -f \"$tmp\"",
        "true"
    ].join("\n")
    // geom: "" = whole screen, "x,y WxH" = that area, "@" = `tmpPath` already holds the finished PNG (from the picker)
    function shotFinish(geom, tmpPath) {
        playSound("shutter", 0.8);
        var tmp = tmpPath || (shotTmp + "/macshot-out-" + Date.now() + ".png");
        var save = screenshotSave || !screenshotClipboard;          // never end up with nowhere to put it
        Quickshell.execDetached(["sh", "-c", shotFinishScript, "sh", screenshotDir, save ? "1" : "0", screenshotClipboard ? "1" : "0",
                                 screenshotNotify ? "1" : "0", tmp, geom]);
    }
    function shotStart() {
        if (shotOpen) { shotClose(); return; }
        if (shotBusy) return;
        var scr = Quickshell.screens, names = [];
        for (var i = 0; i < scr.length; i++) names.push(scr[i].name);
        if (names.length === 0) return;
        shotBusy = true;
        shotId++;
        shotSnap.command = ["sh", "-c",
            "d=\"$1\"; i=\"$2\"; shift 2; for n in \"$@\"; do grim -t ppm -o \"$n\" \"$d/macshot-$i-$n.ppm\" & done; wait; "
            + "for n in \"$@\"; do [ -s \"$d/macshot-$i-$n.ppm\" ] || exit 1; done", "sh", shotTmp, String(shotId)].concat(names);
        shotSnap.running = true;
    }
    function shotClose() {
        shotOpen = false;
        Quickshell.execDetached(["sh", "-c", "rm -f \"$1\"/macshot-*.ppm", "sh", shotTmp]);
    }
    Process {
        id: shotSnap
        onExited: (code, status) => {
            root.shotBusy = false;
            if (code === 0) root.shotOpen = true;
            else root.shotClose();
        }
    }
    IpcHandler {
        target: root.launcherOnly ? "gokko-spotlight-screenshot-internal" : "macshell-screenshot"
        function region(): void { root.shotStart(); }
        function screen(): void { root.shotFinish("", ""); }
        function window(): void { root.shotWindow(root.activeWin); }
    }
    Variants {
        model: (!root.launcherOnly && root.shotOpen) ? Quickshell.screens : []
        PanelWindow {
            id: shw
            required property var modelData
            screen: modelData
            anchors { left: true; right: true; top: true; bottom: true }
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            WlrLayershell.namespace: "macshot"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            readonly property url snap: "file://" + root.shotTmp + "/macshot-" + root.shotId + "-" + modelData.name + ".ppm"
            readonly property real k: frozen.implicitWidth > 0 ? frozen.implicitWidth / width : 1     // snapshot pixels per logical pixel
            property real ax: 0
            property real ay: 0
            property real px: 0
            property real py: 0
            property real selX: 0
            property real selY: 0
            property real selW: 0
            property real selH: 0
            property bool dragging: false
            property bool grabbing: false
            readonly property bool hasSel: selW > 1 && selH > 1

            function capture(x, y, w, h) {
                if (grabbing) return;
                grabbing = true;
                selX = Math.round(x); selY = Math.round(y); selW = Math.round(w); selH = Math.round(h);
                grabTimer.restart();
            }
            Timer {
                id: grabTimer
                interval: 40                         // let the cut-out settle at its final size before it is grabbed
                onTriggered: {
                    var out = root.shotTmp + "/macshot-out-" + Date.now() + ".png";
                    var kk = shw.k;
                    var ok = cut.grabToImage(function (res) {
                        var saved = res.saveToFile(out);
                        root.shotClose();
                        if (saved) root.shotFinish("@", out);
                    }, Qt.size(Math.max(1, Math.round(shw.selW * kk)), Math.max(1, Math.round(shw.selH * kk))));
                    if (!ok) root.shotClose();
                }
            }

            Item {
                id: sroot
                anchors.fill: parent
                focus: true
                Component.onCompleted: forceActiveFocus()
                NumberAnimation on opacity { from: 0; to: 1; duration: 120 }
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) { root.shotClose(); event.accepted = true; }
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                        shw.capture(0, 0, shw.width, shw.height);
                        event.accepted = true;
                    }
                }

                Image { id: frozen; anchors.fill: parent; source: shw.snap; fillMode: Image.Stretch; smooth: true }
                Rectangle { anchors.fill: parent; color: "black"; opacity: 0.42 }

                // the selected area, undimmed. This item is what gets cropped, so nothing else may be drawn inside it
                Item {
                    id: cut
                    visible: shw.hasSel
                    x: shw.selX; y: shw.selY; width: shw.selW; height: shw.selH
                    clip: true
                    Image { x: -cut.x; y: -cut.y; width: shw.width; height: shw.height; source: shw.snap; fillMode: Image.Stretch; smooth: true }
                }
                Rectangle {
                    visible: shw.hasSel && !shw.grabbing
                    x: cut.x - 1; y: cut.y - 1; width: cut.width + 2; height: cut.height + 2
                    color: "transparent"
                    border.width: 1.5
                    border.color: "white"
                }

                // size badge follows the pointer while selecting
                Rectangle {
                    visible: shw.hasSel && !shw.grabbing
                    x: Math.max(8, Math.min(shw.width - width - 8, shw.px + 14))
                    y: Math.max(8, Math.min(shw.height - height - 8, shw.py + 18))
                    width: sizeTxt.implicitWidth + 18; height: 24; radius: 12
                    color: Qt.rgba(0, 0, 0, 0.72)
                    Text {
                        id: sizeTxt
                        anchors.centerIn: parent
                        text: Math.round(shw.selW * shw.k) + " \u00D7 " + Math.round(shw.selH * shw.k)
                        color: "white"
                        font.family: root.fontForWeight(Font.Medium, root.fontFamily); font.pixelSize: 12; font.weight: Font.Medium
                    }
                }
                Rectangle {
                    visible: !shw.hasSel && !shw.grabbing
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 56
                    width: hintTxt.implicitWidth + 28; height: 32; radius: 16
                    color: Qt.rgba(0, 0, 0, 0.72)
                    Text {
                        id: hintTxt
                        anchors.centerIn: parent
                        text: I18n.tr("Drag to select an area   \u2022   Return: whole screen   \u2022   Esc: cancel")
                        color: "white"
                        font.family: root.fontForWeight(Font.Normal, root.fontFamily); font.pixelSize: 13
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.CrossCursor
                    onPressed: m => {
                        if (m.button === Qt.RightButton) { root.shotClose(); return; }
                        if (shw.grabbing) return;
                        shw.dragging = true;
                        shw.ax = m.x; shw.ay = m.y; shw.px = m.x; shw.py = m.y;
                        shw.selX = m.x; shw.selY = m.y; shw.selW = 0; shw.selH = 0;
                    }
                    onPositionChanged: m => {
                        shw.px = m.x; shw.py = m.y;
                        if (!shw.dragging) return;
                        var x2 = Math.max(0, Math.min(shw.width, m.x)), y2 = Math.max(0, Math.min(shw.height, m.y));
                        shw.selX = Math.min(shw.ax, x2); shw.selY = Math.min(shw.ay, y2);
                        shw.selW = Math.abs(x2 - shw.ax); shw.selH = Math.abs(y2 - shw.ay);
                    }
                    onReleased: m => {
                        if (!shw.dragging) return;
                        shw.dragging = false;
                        if (shw.selW >= 4 && shw.selH >= 4) shw.capture(shw.selX, shw.selY, shw.selW, shw.selH);
                        else { shw.selW = 0; shw.selH = 0; }
                    }
                }
            }
        }
    }

    // ═════════════ ANIMATED WALLPAPER: decode only what can be seen ═════════════
    // When windows cover a monitor's desktop (or one is fullscreen) its video pauses; it resumes as soon as the desktop
    // shows again. One check per window event (open / close / move / workspace / fullscreen), nothing in between.
    readonly property bool videoWall: wallpaperVideo !== ""
    property var wallPaused: ({})          // output → paused (video wallpaper)
    // output → its desktop is completely hidden behind windows (or one is fullscreen). Always tracked: the desktop
    // widgets stop drawing on covered screens (culling), and a video wallpaper pauses there.
    property var screenCovered: ({})
    // output → a window is FULLSCREEN there: only then do the desktop widgets stop drawing (a focused or tiled
    // window that merely covers the desktop keeps them alive)
    property var screenFullscreen: ({})
    readonly property string wallPauseScript: Quickshell.env("HOME") + "/.config/hypr-macshell/scripts/macshell-wallpause.sh"
    Process {
        id: coverProbe
        command: ["sh", "-c", "printf '{\"m\":'; hyprctl -j monitors; printf ',\"c\":'; hyprctl -j clients; printf '}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                var o; try { o = JSON.parse(text); } catch (e) { return; }
                var next = {}, fullMap = {};
                for (var i = 0; i < o.m.length; i++) {
                    var m = o.m[i], ws = m.activeWorkspace ? m.activeWorkspace.id : -999, mw = m.width / (m.scale || 1), mh = m.height / (m.scale || 1);
                    var area = 0, full = false;
                    for (var j = 0; j < o.c.length; j++) {
                        var c = o.c[j];
                        if (!c.mapped || c.hidden || c.monitor !== m.id || c.workspace.id !== ws) continue;
                        if (c.fullscreen > 0 || c.fullscreen === true) { full = true; break; }
                        if (!c.floating) area += Math.min(c.size[0], mw) * Math.min(c.size[1], mh);
                    }
                    next[m.name] = full || area >= mw * mh * 0.86;
                    fullMap[m.name] = full;
                }
                var sameF = true;
                for (var f in fullMap) if (fullMap[f] !== (root.screenFullscreen[f] === true)) sameF = false;
                if (!sameF) root.screenFullscreen = fullMap;
                var same = true;
                for (var q in next) if (next[q] !== (root.screenCovered[q] === true)) same = false;
                if (!same) root.screenCovered = next;
                if (!root.videoWall) return;
                for (var k in next) if (next[k] !== (root.wallPaused[k] === true))
                    Quickshell.execDetached([root.wallPauseScript, k, next[k] ? "pause" : "resume"]);
                root.wallPaused = next;
            }
        }
    }
    function updateCoverage() {
        if (!macWm.ready) return
        const mons = macWm.monitorRows
        const wins = macWm.clientRows
        var covered = {}, fullscreen = {}
        for (var i = 0; i < mons.length; i++) {
            const m = mons[i]
            const ws = String(m.activeWorkspace.id)
            const total = Math.max(1, m.width * m.height)
            var area = 0, full = false
            for (var j = 0; j < wins.length; j++) {
                const w = wins[j]
                if (w.monitor !== i || String(w.workspace.id) !== ws) continue
                if (w.fullscreen) { full = true; break }
                if (!w.floating) area += Math.min(w.size[0], m.width) * Math.min(w.size[1], m.height)
            }
            covered[m.name] = full || area >= total * 0.86
            fullscreen[m.name] = full
        }
        screenCovered = covered
        screenFullscreen = fullscreen
    }
    Timer { id: coverDelay; interval: 300; onTriggered: root.updateCoverage() }
    Timer { interval: 1500; running: true; onTriggered: coverDelay.restart() }      // first check after start-up
    onVideoWallChanged: { wallPaused = ({}); if (videoWall) coverDelay.restart(); }
    Connections {
        target: macWm
        function onRawEvent(event) {
            var n = event.name;
            if (n === "openwindow" || n === "closewindow" || n === "movewindowv2" || n === "workspacev2" || n === "fullscreen"
                || n === "changefloatingmode" || n === "focusedmonv2" || n === "activespecialv2") coverDelay.restart();
        }
    }

    // ═════════════ ANIMATED WALLPAPER IN THE GLASS: one small copy, never the full video ═════════════
    // Every glass (bar, Dock, Settings, each desktop widget) runs its own decoder. Decoding the original (often 4K) video that many times is
    // what used to take gigabytes. The glass is blurred and refracted anyway, so it plays a 720 px / 30 fps copy instead (cached in
    // ~/.cache/macshell/glass, built once with ffmpeg at low priority). Until that copy exists the glass shows the still picture.
    // Without ffmpeg (or if the build fails) the original video is used, so the switch still works.
    property var glassProxy: ({})              // video path → small copy, ready
    property var glassProxyFailed: ({})        // video path → true when no copy could be made
    property string glassProxyFor: ""          // the video the build process is working on right now
    readonly property int glassProxyWidth: 720
    readonly property int glassProxyFps: 30
    readonly property string glassVideo: {
        if (!liveWallGlass || wallpaperVideo === "") return "";
        var p = glassProxy[wallpaperVideo];
        if (p) return p;
        return glassProxyFailed[wallpaperVideo] === true ? wallpaperVideo : "";
    }
    function glassProxyEnsure() {
        if (!liveWallGlass || wallpaperVideo === "" || glassProxy[wallpaperVideo] || glassProxyFailed[wallpaperVideo] === true) return;
        if (glassProxyBuild.running) return;                      // onExited calls this again for whatever is current by then
        glassProxyFor = wallpaperVideo;
        glassProxyBuild.command = ["sh", "-c", [
            'v="$1"; w="$2"; f="$3"',
            'command -v ffmpeg >/dev/null 2>&1 || exit 1',
            'd="$HOME/.cache/macshell/glass"; mkdir -p "$d"',
            'find "$d" -name "*.mp4" -mtime +60 -delete 2>/dev/null',
            'k="$(printf "%s:%s:%s:%s" "$v" "$(stat -c %Y "$v" 2>/dev/null)" "$w" "$f" | md5sum | cut -c1-16)"',
            'o="$d/$k.mp4"',
            'if [ ! -s "$o" ]; then',
            '  t="$d/$k.part.mp4"',
            '  nice -n 15 ffmpeg -loglevel error -y -i "$v" -an -sn -dn -vf "fps=$f,scale=\'min($w,iw)\':-2" -c:v libx264 -preset veryfast -crf 30 -pix_fmt yuv420p -g 60 -movflags +faststart -f mp4 "$t" </dev/null >/dev/null 2>&1 \\',
            '    && mv -f "$t" "$o" || { rm -f "$t"; exit 1; }',
            'fi',
            'printf "P:%s\\n" "$o"'
        ].join("\n"), "sh", glassProxyFor, String(glassProxyWidth), String(glassProxyFps)];
        glassProxyBuild.running = true;
    }
    Process {
        id: glassProxyBuild
        stdout: StdioCollector {
            onStreamFinished: {
                var m = /^P:(.+)$/m.exec(text);
                var v = root.glassProxyFor;
                if (m) { var ok = Object.assign({}, root.glassProxy); ok[v] = m[1]; root.glassProxy = ok; }
            }
        }
        onExited: (code, status) => {
            var v = root.glassProxyFor;
            if (code !== 0 && !root.glassProxy[v]) { var bad = Object.assign({}, root.glassProxyFailed); bad[v] = true; root.glassProxyFailed = bad; }
            root.glassProxyFor = "";
            root.glassProxyEnsure();
        }
    }
    onLiveWallGlassChanged: glassProxyEnsure()
    onWallpaperVideoChanged: glassProxyEnsure()
    Timer { interval: 2500; running: true; onTriggered: root.glassProxyEnsure() }      // the saved settings are in by now

    // ═════════════ GAME MODE ═════════════
    readonly property string gamingScript: Quickshell.env("HOME") + "/.config/hypr-macshell/scripts/macshell-gaming.sh"
    property bool gamingApplied: false
    onGamingChanged: gamingApply.restart()
    Timer {
        id: gamingApply
        interval: 150
        onTriggered: {
            if (!root.settingsReady || root.gaming === root.gamingApplied) return;
            root.gamingApplied = root.gaming;
            Quickshell.execDetached([root.gamingScript, root.gaming ? "on" : "off"]);
            if (root.uiSounds) Quickshell.execDetached(["pw-play", "--volume=0.6", root.soundDir + "/tink.wav"]);
        }
    }
    // a crash while Game Mode was on leaves Hyprland without blur/animations: put them back at start
    Timer { interval: 1500; running: true; onTriggered: { if (!root.gaming) Quickshell.execDetached([root.gamingScript, "off"]); else gamingApply.restart(); } }
    // Automatic: on while the focused window is a fullscreen game
    readonly property var gameClassRe: /^(steam_app_\d+|gamescope|org\.vinegarhq\.sober|sober|robloxplayer.*|minecraft.*|com\.mojang.*|lutris|heroic|.*\.exe|osu!?|cs2|dota2|hl2_linux|factorio|terraria.*|stardew.*)$/i
    Process {
        id: gameProbe
        command: ["hyprctl", "-j", "activewindow"]
        stdout: StdioCollector {
            onStreamFinished: {
                var w = {};
                try { w = JSON.parse(text || "{}"); } catch (e) { w = {}; }
                var cls = (w["class"] || w.initialClass || "");
                root.gamingAutoActive = root.gamingAuto && (w.fullscreen > 0 || w.fullscreen === true) && root.gameClassRe.test(cls);
            }
        }
    }
    Timer { id: gameProbeDelay; interval: 250; onTriggered: if (!gameProbe.running) gameProbe.running = true }
    Connections {
        target: macWm
        function onRawEvent(event) {
            var n = event.name;
            if (n === "fullscreen" || n === "activewindowv2" || n === "closewindow" || n === "workspacev2") gameProbeDelay.restart();
        }
    }
    onGamingAutoChanged: { if (!gamingAuto) gamingAutoActive = false; else gameProbeDelay.restart(); }

    // ═════════════ SETTINGS PERSISTENCE ═════════════
    readonly property string settingsSig: settingKeys.map(function (k) { return String(root[k]); }).join("|")
    property bool settingsReady: false
    onSettingsSigChanged: if (settingsReady && !launcherOnly) saveTimer.restart()
    Timer { id: saveTimer; interval: 400; onTriggered: if (!root.launcherOnly) root.saveSettings() }

    function saveSettings() {
        if (root.launcherOnly) return; // the launcher is a read-only consumer of Gokko's settings
        var o = {};
        for (var i = 0; i < settingKeys.length; i++) {
            var k = settingKeys[i];
            o[k] = (k === "accent") ? String(root[k]) : root[k];
        }
        if (root.hub) o._ryokuLogoMigrated = true;
        store.setText(JSON.stringify(o, null, 2));
    }
    function applySettings(o, keysToApply) {
        if (!o || typeof o !== "object") return;
        for (var i = 0; i < keysToApply.length; i++) {
            var k = keysToApply[i];
            if (o[k] === undefined) continue;
            try { root[k] = o[k]; } catch (err) { }
        }
    }
    function resetSettings() {
        barEnabled = true;
        darkMode = true; appearanceMode = "dark"; accent = "#0a84ff"; fontFamily = "Open Runde"; glassOpacity = 0.42; glassBlur = 5; barBgOpacity = 0.10; glassRealtime = false; liveWallGlass = false;
        barStyle = "liquid"; use24h = true; showDate = true; showSeconds = false; showBatteryPercent = true;
        showTray = true; showSearch = true;
        spotlightEnabled = true; ccEnabled = true; notificationsEnabled = true; clockAppEnabled = true; ccStyle = "tiles";
        barLogoMode = hub ? "auto" : "arch"; barCustomLogoPath = "";
        barWidgets = ["appleMenu", "appMenus", "workspaces", "volume", "keyboard", "notifications", "wifi", "bluetooth", "privacy", "controlCenter", "clock"];
        ccControls = ccDefault.slice(); ccPos = []; ccSizes = [];
    }

    // inherit look from macdock first, then macbar's own file wins
    FileView {
        id: dockStore
        path: root.dockConfigDir + "/settings.json"
        printErrors: false
        onLoaded: {
            try {
                var o = JSON.parse(text());
                root.applySettings(o, ["darkMode", "appearanceMode", "accent", "fontFamily", "glassOpacity", "glassRim", "glassGrain", "glassLiquid", "glassBlur", "wallpaperPath"]);
                if (o.dockStyle !== undefined) root.barStyle = (o.dockStyle === "liquid") ? "liquid" : "blur";
            } catch (err) { }
            store.path = root.configDir + "/settings.json";
        }
        onLoadFailed: store.path = root.configDir + "/settings.json"
    }
    FileView {
        id: store
        path: ""
        printErrors: false
        // The standalone launcher consumes the same settings as Gokko and reloads them after Gokko saves.
        watchChanges: root.launcherOnly
        onFileChanged: if (root.launcherOnly) reload()
        onLoaded: {
            try {
                const saved = JSON.parse(text());
                root.applySettings(saved, root.settingKeys);
                // One-time migration: legacy Ryoku builds saved the Arch-only default.
                if (root.hub && saved.barLogoMode === "arch" && saved._ryokuLogoMigrated !== true)
                    root.barLogoMode = "auto";
            } catch (err) { }
            if (!root.ccMigGame) {
                root.ccMigGame = true;
                var cg = root.ccControls.slice();
                if (cg.indexOf("gaming") < 0) { var ri = cg.indexOf("record"); cg.splice(ri >= 0 ? ri + 1 : cg.length, 0, "gaming"); root.ccControls = cg; }
            }
            if (!root.ccMigRec) {
                root.ccMigRec = true;
                var cl = root.ccControls.slice();
                if (cl.indexOf("record") < 0) { var fi = cl.indexOf("focus"); cl.splice(fi >= 0 ? fi + 1 : cl.length, 0, "record"); root.ccControls = cl; }
            }
            if (!root.ccMigPods) {
                root.ccMigPods = true;
                var ca = root.ccControls.slice();
                if (ca.indexOf("airpods") < 0) {
                    var bi = ca.indexOf("bluetooth");
                    ca.splice(bi >= 0 ? bi + 1 : ca.length, 0, "airpods");
                    var frozenPods = root.ccFreeze(root.ccLayout(root.ccControls, 0));
                    if (root.ccLayout(ca, 0, frozenPods).rows <= root.ccMaxRows) root.ccControls = ca;
                }
                saveTimer.restart();
            }
            if (!root.ccMigAirdrop) {
                root.ccMigAirdrop = true;
                var cad = root.ccControls.slice();
                if (cad.indexOf("airdrop") < 0) {
                    var ai = cad.indexOf("airpods");
                    if (ai < 0) ai = cad.indexOf("bluetooth");
                    cad.splice(ai >= 0 ? ai + 1 : cad.length, 0, "airdrop");
                    var frozenAd = root.ccFreeze(root.ccLayout(root.ccControls, 0));
                    if (root.ccLayout(cad, 0, frozenAd).rows <= root.ccMaxRows) root.ccControls = cad;
                }
                saveTimer.restart();
            }
            root.settingsReady = true;
            inputApplyT.restart();
            if (root.barStyle === "liquid") root.startGlass();
            if (!root.launcherOnly && root.airdropEnabled) root.startAirdropDaemon();
        }
        onLoadFailed: { root.ccMigRec = true; root.ccMigPods = true; root.ccMigAirdrop = true; root.settingsReady = true; if (root.barStyle === "liquid") root.startGlass(); if (!root.launcherOnly && root.airdropEnabled) root.startAirdropDaemon(); }
    }

    // ═════════════ LIQUID GLASS BACKEND (same pipeline as macdock) ═════════════
    property string glassState: "idle"       // idle → building → ready | failed
    // Gokko's Niri output-snapshot path feeds the same shader as Hyprland.
    readonly property bool liquidActive: barStyle === "liquid" && glassState === "ready" && !gaming
    readonly property string glassShaderSrc: decodeURIComponent(Qt.resolvedUrl("liquidglass.frag").toString().replace("file://", ""))
    readonly property string glassShaderOut: configDir + (root.launcherOnly ? "/gokko-spotlight-liquidglass.frag.qsb" : "/liquidglass.frag.qsb")
    readonly property url glassShaderUrl: "file://" + glassShaderOut

    onBarStyleChanged: if (barStyle === "liquid") startGlass()
    onGlassStateChanged: console.log("[macbar-glass] state:", glassState)
    function startGlass() {
        if (glassState === "ready" || glassState === "building") return;
        glassState = "building";
        qsbProc.running = true;
        // Wallpaper is reactive through the Ryoku.Session poster bridge.
    }
    Process {
        id: qsbProc
        command: ["sh", "-c",
            "mkdir -p \"$(dirname \"$2\")\"; "
            + "for q in qsb qsb6 qsb-qt6 /usr/lib/qt6/bin/qsb /usr/lib64/qt6/bin/qsb /usr/lib/qt/bin/qsb; do "
            + "  if command -v \"$q\" >/dev/null 2>&1; then \"$q\" --qt6 -o \"$2\" \"$1\" && exit 0; fi; "
            + "done; "
            + "[ -f \"$1.qsb\" ] && cp \"$1.qsb\" \"$2\" && exit 0; "
            + "[ -f \"$HOME/.config/macdock/liquidglass.frag.qsb\" ] && cp \"$HOME/.config/macdock/liquidglass.frag.qsb\" \"$2\" && exit 0; "
            + "exit 1",
            "sh", root.glassShaderSrc, root.glassShaderOut]
        stderr: StdioCollector { onStreamFinished: if (text.trim() !== "") console.log("[macbar-glass] qsb:", text.trim()) }
        onExited: (code, status) => root.glassState = (code === 0 ? "ready" : "failed")
    }

    // wallpaper the glass refracts (override → Noctalia settings.toml → awww/swww/hyprpaper)
    readonly property var wallpaperMap: hub ? hub.wallpaperMap : ({})
    Binding { target: root.hub; property: "barWantsWallpaper"; when: !!root.hub; value: root.liquidActive }
    function wallpaperFor(screenName) {
        var current = wallpaperMap["wallpaper.monitors." + screenName]
                   || wallpaperMap["wallpaper.last"] || wallpaperMap["wallpaper.default"] || "";
        // Ryogami is authoritative on Niri: don't keep showing a former MacShell override.
        // On Niri, never fall back to a stale MacShell wallpaper override.
        // The shared Ryogami poster bridge is the only wallpaper authority.
        var p = root.nativeBackdrop ? current
            : (wallpaperPath !== "" ? wallpaperPath : current);
        if (p.indexOf("~/") === 0) p = Quickshell.env("HOME") + p.substring(1);
        return p;
    }
    function fileUrl(p) {
        if (p === "") return "";
        if (p.indexOf("file://") === 0) return p;
        if (p.charAt(0) !== "/") return "";
        return "file://" + encodeURI(p).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }
    property color wallpaperAccent: "#8A9AB5"      // most common colour of the current wallpaper
    property string wallpaperAccentFor: ""         // image the accent above was sampled from
    // the menu border: same hue as the wallpaper's dominant colour, lifted (dark panels) or deepened (light panels)
    // so it stays readable on the glass whatever the wallpaper is
    readonly property color menuBorderColor: {
        var c = wallpaperAccent;
        var h = c.hslHue < 0 ? 0 : c.hslHue, sat = c.hslSaturation, l = c.hslLightness;
        var s2 = sat < 0.06 ? sat : Math.max(0.28, Math.min(0.75, sat));     // greys stay grey
        var l2 = panelDarkMode ? Math.max(0.66, Math.min(0.86, l * 0.5 + 0.50))
                               : Math.max(0.30, Math.min(0.52, l * 0.5 + 0.05));
        return Qt.hsla(h, s2, l2, 1);
    }
    property string awwwWallpaperPath: ""
    readonly property string dominantWallpaperPath: {
        // Only non-Niri legacy sessions use awww as their wallpaper source.
        if (!(root.nativeBackdrop) && root.awwwWallpaperPath !== "") return root.awwwWallpaperPath;
        var screens = Quickshell.screens;
        return root.wallpaperFor(screens && screens.length ? screens[0].name : "");
    }
    property bool wallpaperSampleForce: true
    onWallpaperPathChanged: { wallpaperSampleForce = true; wallpaperColorTimer.restart(); }
    onWallpaperMapChanged: { wallpaperSampleForce = true; wallpaperColorTimer.restart(); }
    onDominantWallpaperPathChanged: { wallpaperSampleForce = true; wallpaperColorTimer.restart(); }
    function sampleWallpaperColor() {
        if (awwwQueryProc.running || wallpaperColorProc.running) { wallpaperColorTimer.restart(); return; }
        awwwQueryProc.running = true;
    }
    Timer { id: wallpaperColorTimer; interval: 500; onTriggered: root.sampleWallpaperColor() }
    // wallpapers changed from outside the shell (another tool, a script): notice within half a minute.
    // Cheap: it only re-reads the wallpaper's path and re-samples when that path differs.
    Timer { interval: 30000; repeat: true; running: root.barEnabled && !root.gaming; onTriggered: root.sampleWallpaperColor() }
    Process {
        id: awwwQueryProc
        // always exits 0 (even without awww installed) so the sampler below runs on the fallback wallpaper path
        command: ["sh", "-c", "awww query -j 2>/dev/null || swww query -j 2>/dev/null || true"]
        stdout: StdioCollector {
            onStreamFinished: {
                var out = text.trim(), path = "";
                try {
                    var data = JSON.parse(out);
                    function findImage(v) {
                        if (!v || typeof v !== "object") return "";
                        if (typeof v.image === "string" && v.image !== "") return v.image;
                        for (var k in v) { var found = findImage(v[k]); if (found) return found; }
                        return "";
                    }
                    path = findImage(data);
                } catch (e) {
                    var match = out.match(/image:\s*(.+)/i);
                    if (match) path = match[1].trim();
                }
                if (path.indexOf("~/") === 0) path = Quickshell.env("HOME") + path.substring(1);
                if (root.awwwWallpaperPath !== path) root.awwwWallpaperPath = path;
                var fallback = root.wallpaperFor(Quickshell.screens && Quickshell.screens.length ? Quickshell.screens[0].name : "");
                var p = root.nativeBackdrop ? fallback : (path || fallback);
                if (p.indexOf("file://") === 0) p = decodeURIComponent(p.substring(7));
                if (p === "") return;
                if (p === root.wallpaperAccentFor && !root.wallpaperSampleForce) return;   // same picture, nothing to do
                root.wallpaperSampleForce = false;
                wallpaperColorProc.samplePath = p;
                // [0] = first frame only (animated gifs); ImageMagick 7 (magick) or 6 (convert)
                wallpaperColorProc.command = ["sh", "-c",
                    'f="$1"; for t in magick convert; do command -v "$t" >/dev/null 2>&1 && ' +
                    '{ "$t" "${f}[0]" -alpha off -resize 64x64! -colors 8 -depth 8 -format %c histogram:info:- 2>/dev/null && exit 0; }; done; exit 0',
                    "sh", p];
                wallpaperColorProc.running = true;
            }
        }
    }
    Process {
        id: wallpaperColorProc
        property string samplePath: ""
        stdout: StdioCollector {
            onStreamFinished: {
                var rows = text.split("\n"), bestCount = -1, bestColor = "";
                for (var i = 0; i < rows.length; i++) {
                    var m = rows[i].match(/^\s*(\d+):.*?(#[0-9a-f]{6})/i);
                    if (m && Number(m[1]) > bestCount) { bestCount = Number(m[1]); bestColor = m[2]; }
                }
                if (bestColor) { root.wallpaperAccent = bestColor; root.wallpaperAccentFor = wallpaperColorProc.samplePath; }
            }
        }
    }

    // live window geometry for the backdrop (polled only while a glass popover is open)
    readonly property var monData: hub ? hub.monData : []
    readonly property var glassClients: hub ? hub.glassClients : []
    property int popCount: 0
    onBarEnabledChanged: { if (!barEnabled) popCount = 0; clipStart(); }
    Binding { target: root.hub; property: "barWantsGeo"; when: !!root.hub;
        value: root.liquidActive && !(root.nativeBackdrop) }
    // window captures are admitted by the shared gate in shell.qml (hub.tlFor): 0.2 s after a window appears, one every 110 ms

    Component.onCompleted: {
        syncAppKeys();
        Quickshell.execDetached(["mkdir", "-p", configDir]);
        if (!root.launcherOnly)
            Quickshell.execDetached(["sh", "-c", "mkdir -p \"$(dirname \"$1\")\"; [ -e \"$1\" ] || printf '{}' > \"$1\"", "sh", root.airdropQueuePath]);
        wallpaperColorTimer.start();
        refreshWifi();
        refreshKeyboardLayout();
        refreshConnections();
    }

    // ═════════════ SETTINGS ═════════════
    // The settings window now lives in MacDock.qml (one window for the whole shell).
    function openSettings(pane) { if (hub) hub.openSettings(pane || "menubar"); }

    // ═════════════ THE BAR ═════════════
    // ═════════════ NOTIFICATIONS ═════════════
    // Receives org.freedesktop.Notifications on D-Bus (stop dunst / mako / swaync first — only one daemon can own the name).
    // IPC: qs -c MacShell ipc call notifications open | close | clear   (opens on the focused screen)
    signal notifPopRequest(bool open)
    property bool notifDnd: false            // Do Not Disturb: still stored in the centre, but no popups
    property real notifBlur: 14              // blur of the notification glass (smooth two-pass Gaussian, same method as the Blur slider)
    property int notifUnread: 0
    property int notifSeq: 0
    property var notifRefs: ({})
    ListModel { id: notifHist }              // notification centre history, newest first
    ListModel { id: notifToasts }            // popups currently on screen, newest first

    // switched off: no daemon at all, so mako / dunst / swaync can own the D-Bus name instead
    Loader {
        active: false
        sourceComponent: NotificationServer {
            keepOnReload: false
            bodySupported: true
            bodyMarkupSupported: false
            imageSupported: true
            actionsSupported: true
            persistenceSupported: true
            onNotification: n => root.notifReceive(n)
        }
    }
    property var bridgedNotificationIds: ({})
    property double bridgeStartedAt: Date.now()

    function syncRyokuNotifications() {
        const notifications = Notifs.tracked || [];
        for (const n of notifications) {
            const key = String(n.id);
            if (root.bridgedNotificationIds[key])
                continue;
            root.bridgedNotificationIds[key] = true;
            if (Number(Notifs.arrivalMs[n.id] || 0) >= root.bridgeStartedAt)
                root.notifReceive(n);
        }
    }

    Connections {
        target: Notifs
        Component.onCompleted: Qt.callLater(root.syncRyokuNotifications)
        function onTrackedChanged() { root.syncRyokuNotifications(); }
    }

    function notifIndex(model, id) {
        for (var i = 0; i < model.count; i++) if (model.get(i).nid === id) return i;
        return -1;
    }
    // System notifications get the UI sound; apps (Discord, Spotify, browsers…) play their own, so they stay silent here
    readonly property var systemNotifApps: ["", "macbar", "macshell", "settings", "system", "notify-send", "networkmanager", "network",
        "power", "upower", "battery", "udiskie", "udisks", "disks", "polkit", "systemd", "screenshot", "grim", "hyprland", "bluetooth", "blueman", "updates"]
    function isSystemNotif(n) {
        var app = (n.appName || "").toLowerCase();
        try { if (n.hints && (n.hints["sound-file"] || n.hints["sound-name"])) return false; } catch (e) {}
        return systemNotifApps.indexOf(app) >= 0;
    }
    function isScreenshotNotif(app, summary) {
        var a = String(app || "").toLowerCase();
        var s = String(summary || "").toLowerCase();
        return (a === "ryoku" || a === "macbar" || a === "ryoshot" || a === "screenshot")
            && (s.indexOf("screenshot") >= 0 || s.indexOf("captura") >= 0);
    }
    function shotDisplaySub(body) {
        var b = String(body || "").trim();
        if (b === "") return I18n.tr("Copied to clipboard");
        if (b.charAt(0) === "/") {
            var slash = b.lastIndexOf("/");
            if (slash >= 0 && slash + 1 < b.length) return b.substring(slash + 1);
        }
        return b;
    }
    function notifReceive(n) {
        n.tracked = true;
        var sum = n.summary || "";
        var appN = n.appName || "";
        // ryoshot's Copy & Save sends "Screenshot saved" followed immediately by "Screenshot copied to clipboard".
        // Merge them into one discreet toast instead of stacking two banners in the corner.
        if (root.isScreenshotNotif(appN, sum) && /copied/i.test(sum) && notifToasts.count > 0) {
            var now = Date.now();
            for (var ti = 0; ti < notifToasts.count; ti++) {
                var prev = notifToasts.get(ti);
                if (root.isScreenshotNotif(prev.app, prev.summary) && /saved/i.test(prev.summary) && (now - prev.time) < 2500) {
                    notifToasts.setProperty(ti, "summary", I18n.tr("Screenshot saved & copied"));
                    var hi = notifIndex(notifHist, prev.nid);
                    if (hi >= 0) notifHist.setProperty(hi, "summary", I18n.tr("Screenshot saved & copied"));
                    try { n.dismiss(); } catch (e) {}
                    return;
                }
            }
        }
        var id = ++root.notifSeq;
        root.notifRefs[id] = n;
        var ic = "";
        if (n.image && n.image !== "") ic = n.image;
        else if (n.appIcon && n.appIcon !== "") {
            var ai = String(n.appIcon);
            ic = (ai.charAt(0) === "/") ? ("file://" + ai) : (ai.indexOf("file:") === 0 ? ai : Quickshell.iconPath(ai, true));
        }
        var urg = 1;
        if (n.urgency === NotificationUrgency.Critical) urg = 2;
        else if (n.urgency === NotificationUrgency.Low) urg = 0;
        var rawEt = Number(n.expireTimeout);
        var timeoutMs = (isFinite(rawEt) && rawEt > 0)
            ? Math.min(30000, Math.round(rawEt < 120 ? rawEt * 1000 : rawEt))
            : 0;
        var rec = {
            nid: id, app: appN, summary: sum, body: n.body || "",
            icon: ic || "", urgency: urg, time: Date.now(),
            timeout: timeoutMs
        };
        notifHist.insert(0, rec);
        while (notifHist.count > 60) {
            var old = notifHist.get(notifHist.count - 1).nid;
            notifHist.remove(notifHist.count - 1);
            delete root.notifRefs[old];
        }
        var isShot = root.isScreenshotNotif(appN, sum);
        if ((!root.notifDnd || urg === 2 || isShot) && !root.notifOpen) {
            // the screenshot has its own shutter sound; stay silent during Do Not Disturb
            if (!root.notifDnd && root.isSystemNotif(n) && !(rec.app === "macbar" && rec.summary.indexOf("Screenshot") === 0)) root.playSound("glass", 0.7);
            notifToasts.insert(0, rec);
            while (notifToasts.count > 4) notifToasts.remove(notifToasts.count - 1);
        }
        if (!root.notifOpen) root.notifUnread++;
        try { n.closed.connect(function () { root.notifToastRemove(id); }); } catch (e) {}
        // apps that update a notification in place (progress, now playing…): push the new text into the popup and
        // the history, the popup then blur-morphs to it
        function upd(role, val) {
            var i = notifIndex(notifToasts, id); if (i >= 0) notifToasts.setProperty(i, role, val || "");
            var j = notifIndex(notifHist, id); if (j >= 0) notifHist.setProperty(j, role, val || "");
        }
        try { n.summaryChanged.connect(function () { upd("summary", n.summary); }); } catch (e) {}
        try { n.bodyChanged.connect(function () { upd("body", n.body); }); } catch (e) {}
    }
    // ── lock screen: the unread notifications, privacy-safe (app name, app icon, time — never the text) ──
    // written to ~/.cache/macshell/lock-notifs.json, which MacLock watches
    onNotifUnreadChanged: lockNotifSave.restart()
    Connections { target: notifHist; function onCountChanged() { lockNotifSave.restart(); } }
    Timer { id: lockNotifSave; interval: 300; onTriggered: root.lockNotifWrite() }
    function appIconFor(app) {
        if (!app) return "";
        var e = null;
        try { e = DesktopEntries.heuristicLookup ? DesktopEntries.heuristicLookup(app) : null; } catch (err) { e = null; }
        var nm = (e && e.icon) ? e.icon : app.toLowerCase();
        return Quickshell.iconPath(nm, true) || "";
    }
    function lockNotifWrite() {
        var out = [], n = Math.min(notifUnread, notifHist.count, 20);
        for (var i = 0; i < n; i++) {
            var r = notifHist.get(i);
            out.push({ id: r.nid, app: r.app || "Notification", icon: appIconFor(r.app), time: r.time });
        }
        Quickshell.execDetached(["sh", "-c", "mkdir -p \"$HOME/.cache/macshell\" && printf '%s\\n' \"$1\" > \"$HOME/.cache/macshell/lock-notifs.json.tmp\" && mv -f \"$HOME/.cache/macshell/lock-notifs.json.tmp\" \"$HOME/.cache/macshell/lock-notifs.json\"",
            "sh", JSON.stringify(out)]);
    }

    property bool notifOpen: false
    function notifToastRemove(id) {
        var i = notifIndex(notifToasts, id);
        if (i >= 0) notifToasts.remove(i);
    }
    function notifDelete(id) {
        notifToastRemove(id);
        var i = notifIndex(notifHist, id);
        if (i >= 0) notifHist.remove(i);
        var n = root.notifRefs[id];
        if (n) { try { n.dismiss(); } catch (e) {} delete root.notifRefs[id]; }
    }
    // Clear All: every card in Notification Center turns to dust (staggered), then the list is emptied
    signal notifDustAll()
    property bool notifClearing: false
    property var notifMergeFrom: ({})        // nid → {x, y, w} of its popup (ui coordinates) at the moment the panel opened
    property bool notifFlying: false          // cards are flying from the popups into the panel
    onNotifMergeFromChanged: { if (Object.keys(notifMergeFrom).length > 0) { notifFlying = true; flyEnd.restart(); } }
    Timer { id: flyEnd; interval: 900; onTriggered: root.notifFlying = false }
    onNotifOpenChanged: if (!notifOpen) notifMergeFrom = ({})
    function notifClearAnimated() {
        if (notifHist.count === 0) return;
        notifClearing = true;
        notifDustAll();
        notifClearLater.interval = 950 + Math.min(notifHist.count, 12) * 55;
        notifClearLater.restart();
    }
    Timer { id: notifClearLater; onTriggered: { root.notifClear(); root.notifClearing = false; } }
    function notifClear() {
        notifToasts.clear();
        for (var i = 0; i < notifHist.count; i++) {
            var n = root.notifRefs[notifHist.get(i).nid];
            if (n) { try { n.dismiss(); } catch (e) {} }
        }
        notifHist.clear();
        root.notifRefs = ({});
        root.notifUnread = 0;
    }
    function notifActivate(id) {
        var n = root.notifRefs[id];
        var invoked = false;
        if (n) {
            try {
                for (var i = 0; i < n.actions.length; i++)
                    if (n.actions[i].identifier === "default") { n.actions[i].invoke(); invoked = true; break; }
            } catch (e) {}
            if (!invoked && root.isScreenshotNotif(n.appName, n.summary)) {
                var bodyPath = String(n.body || "").trim();
                if (bodyPath.charAt(0) === "/")
                    Quickshell.execDetached(["xdg-open", bodyPath]);
            }
        }
        notifToastRemove(id);
    }

    // ═════════════ WALLPAPER PICKER (CTRL + ALT + W) ═════════════
    //   hl.bind("CTRL + ALT + W", hl.dsp.exec_cmd("qs -c macbar ipc call wallpapers toggle"))
    property string wallpaperDir: ""          // "" = ~/Pictures/Wallpapers
    property var wallpaperFavs: []            // favourite image paths, shown first
    property string wallpaperVideo: ""        // animated wallpaper (video) playing right now, "" = a still picture
    property string wpRestorePath: ""         // the picture the picker set last: put back at every start (awww does not keep it after a reboot)
    property var wpThumbs: ({})               // video path → cached thumbnail
    property var wpPreviews: ({})             // video path → small looping animated WebP (no video player in the shell)
    property string wallpaperCmd: ""          // "" = auto (awww / swww / hyprpaper); or your own command, {} = the image path
    property real wpBlur: 40                  // blur of the picker glass
    property bool wpOpen: false
    property string wpStatus: ""
    property var wpDirList: []                // images found in the folder
    property var wpFavOk: ({})                // favourites that still exist on disk
    property var wpFiles: []                  // favourites first, then the rest { path, name, fav }
    property string wpQuery: ""               // search filter
    readonly property var wpShown: {          // what the grid shows (wpFiles filtered by the search)
        var q = root.wpQuery.trim().toLowerCase(), f = root.wpFiles;
        if (q === "") return f;
        var out = [];
        for (var i = 0; i < f.length; i++) if (f[i].name.toLowerCase().indexOf(q) >= 0) out.push(f[i]);
        return out;
    }
    function wpResolveDir() {
        var d = (root.wallpaperDir || "").trim();
        if (d === "") d = "~/Pictures/Wallpapers";
        if (d.indexOf("~") === 0) d = Quickshell.env("HOME") + d.substring(1);
        while (d.length > 1 && d.charAt(d.length - 1) === "/") d = d.substring(0, d.length - 1);
        return d;
    }
    readonly property string wpDirEff: { root.wallpaperDir; return root.wpResolveDir(); }
    function wpName(path) {
        var n = path.substring(path.lastIndexOf("/") + 1);
        var k = n.lastIndexOf(".");
        return k > 0 ? n.substring(0, k) : n;
    }
    function wpRebuild() {
        var favs = root.wallpaperFavs || [], inDir = {}, seen = {}, out = [], i;
        for (i = 0; i < root.wpDirList.length; i++) inDir[root.wpDirList[i]] = true;
        for (i = 0; i < favs.length; i++) {
            if (!(inDir[favs[i]] || root.wpFavOk[favs[i]]) || seen[favs[i]]) continue;
            seen[favs[i]] = true;
            out.push({ path: favs[i], name: root.wpName(favs[i]), fav: true, video: root.wpIsVideo(favs[i]), thumb: root.wpThumbs[favs[i]] || "", preview: root.wpPreviews[favs[i]] || "" });
        }
        for (i = 0; i < root.wpDirList.length; i++) {
            var f = root.wpDirList[i];
            if (seen[f]) continue;
            out.push({ path: f, name: root.wpName(f), fav: false, video: root.wpIsVideo(f), thumb: root.wpThumbs[f] || "", preview: root.wpPreviews[f] || "" });
        }
        root.wpFiles = out;
    }
    function wpParse(text) {
        var lines = text.split("\n"), dir = [], ok = {}, th = {}, pv = {};
        for (var i = 0; i < lines.length; i++) {
            var l = lines[i];
            if (l.indexOf("A:") === 0) dir.push(l.substring(2));
            else if (l.indexOf("T:") === 0) { var k = l.indexOf("\t"); if (k > 2) th[l.substring(2, k)] = l.substring(k + 1); }
            else if (l.indexOf("P:") === 0) { var k2 = l.indexOf("\t"); if (k2 > 2) pv[l.substring(2, k2)] = l.substring(k2 + 1); }
            else if (l.indexOf("F:") === 0) ok[l.substring(2)] = true;
        }
        root.wpThumbs = th;
        root.wpPreviews = pv;
        root.wpDirList = dir;
        root.wpFavOk = ok;
        root.wpRebuild();

        // Return the file list immediately; build missing video thumbnails in a separate process.
        var videos = [];
        for (var j = 0; j < dir.length; j++) if (root.wpIsVideo(dir[j])) videos.push(dir[j]);
        if (videos.length && !wpThumbBuild.running) {
            var script = [
                'tc="$HOME/.cache/macshell/thumbs"; mkdir -p "$tc"',
                'for v do',
                '  t="$tc/$(printf "%s:%s" "$v" "$(stat -c %Y "$v" 2>/dev/null)" | md5sum | cut -c1-16).jpg"',
                '  if [ ! -s "$t" ]; then ffmpeg -loglevel error -y -ss 1 -i "$v" -frames:v 1 -vf "scale=360:-2" "$t" </dev/null >/dev/null 2>&1; fi',
                '  [ -s "$t" ] && printf "T:%s\\t%s\\n" "$v" "$t"',
                '  w="${t%.jpg}.webp"; if [ ! -s "$w" ] && [ -x "$HOME/.config/hypr-macshell/scripts/macshell-setwall.sh" ]; then setsid nice -n 15 "$HOME/.config/hypr-macshell/scripts/macshell-setwall.sh" --prepare "$v" >/dev/null 2>&1 </dev/null & fi',
                'done'
            ].join("\n");
            wpThumbBuild.command = ["sh", "-c", script, "sh"].concat(videos);
            wpThumbBuild.running = true;
        }
    }
    function wpMergeThumbs(text) {
        var th = Object.assign({}, root.wpThumbs || {}), lines = text.split("\n");
        for (var i = 0; i < lines.length; i++) {
            if (lines[i].indexOf("T:") !== 0) continue;
            var k = lines[i].indexOf("\t");
            if (k > 2) th[lines[i].substring(2, k)] = lines[i].substring(k + 1);
        }
        root.wpThumbs = th;
        root.wpRebuild();
    }
    function wpRefresh() {
        if (wpScan.running) return;
        var script = [
            'd="$1"; mk="$2"; shift 2',
            '[ "$mk" = "1" ] && [ ! -d "$d" ] && mkdir -p "$d" 2>/dev/null',
            'if [ -d "$d" ]; then find -L "$d" -maxdepth 3 -type f 2>/dev/null | grep -iE "[.](jpe?g|png|webp|bmp|gif|mp4|webm|mkv|mov|m4v)$" | sort -V | sed "s/^/A:/"; fi',
            'for f in "$@"; do [ -f "$f" ] && echo "F:$f"; done',
            'exit 0'
        ].join("\n");
        wpScan.command = ["sh", "-c", script, "sh", root.wpDirEff, (root.wallpaperDir || "").trim() === "" ? "1" : "0"].concat(root.wallpaperFavs || []);
        wpScan.running = true;
    }
    function wpSetDir(d) {
        root.wallpaperDir = (d || "").trim();
        root.wpStatus = "";
        root.wpRefresh();
    }
    function wpToggleFav(path) {
        var f = (root.wallpaperFavs || []).slice(), i = f.indexOf(path);
        if (i >= 0) f.splice(i, 1); else f.push(path);
        root.wallpaperFavs = f;
        root.wpRebuild();
    }
    function wpIsVideo(p) { return /[.](mp4|webm|mkv|mov|m4v)$/i.test(p || ""); }
    readonly property string setwallScript: Quickshell.env("HOME") + "/.config/hypr-macshell/scripts/macshell-setwall.sh"
    // ── light / dark wallpaper pairs (macOS "Automatic / Light / Dark / Dynamic") ──
    property string wallpaperAppearance: "auto"     // auto (follows Dark Mode) | light | dark | dynamic (time of day)
    property string wpPairLight: ""
    property string wpPairDark: ""
    readonly property bool wpHasPair: wpPairLight !== "" && wpPairDark !== ""
    readonly property string dynwallScript: Quickshell.env("HOME") + "/.config/hypr-macshell/scripts/macshell-dynwall.sh"
    // "<name>-Light.ext" ↔ "<name>-Dark.ext" in the same folder (from the folder scan)
    function wpPairOf(path) {
        var m = /^(.*[-_ ])(light|dark)(\.[a-z0-9]+)$/i.exec(path || "");
        if (!m) return null;
        var other = m[2].toLowerCase() === "light" ? "Dark" : "Light", list = root.wpDirList, cand = null;
        for (var i = 0; i < list.length; i++) {
            var mm = /^(.*[-_ ])(light|dark)(\.[a-z0-9]+)$/i.exec(list[i]);
            if (mm && mm[1] === m[1] && mm[2].toLowerCase() === other.toLowerCase()) { cand = list[i]; break; }
        }
        if (!cand) return null;
        return m[2].toLowerCase() === "light" ? { light: path, dark: cand } : { light: cand, dark: path };
    }
    function hhmmToMin(t) { var m = /T(\d+):(\d+)/.exec(t || ""); return m ? parseInt(m[1]) * 60 + parseInt(m[2]) : -1; }
    // Sets a picture as the real desktop wallpaper: awww first (its daemon is started if needed), then the other daemons.
    // $1 = image path. Also stops a running animated wallpaper (mpvpaper) so it does not stay on top of the picture.
    // Clear the watched state before stopping mpvpaper; otherwise the live-wallpaper supervisor respawns it.
    readonly property string stopVideoScript: [
        'state="$HOME/.config/macshell/wallpaper-video"',
        'rm -f "$state" "$HOME/.config/macshell/wallpaper-video-play" "$HOME/.config/macshell/wallpaper-video-glass"',
        'supfile="$HOME/.cache/macshell/wallsup.pid"',
        'if [ -f "$supfile" ]; then g=$(cat "$supfile" 2>/dev/null); case "$g" in ""|*[!0-9]*) ;; *) kill -TERM -- "-$g" 2>/dev/null ;; esac; rm -f "$supfile"; fi',
        'pkill -CONT -x mpvpaper >/dev/null 2>&1',
        'pkill -TERM -x mpvpaper >/dev/null 2>&1',
        'for i in 1 2 3 4 5; do pgrep -x mpvpaper >/dev/null || break; sleep 0.1; done',
        'pkill -KILL -x mpvpaper >/dev/null 2>&1'
    ].join("\n")
    readonly property string awwwScript: [
        'p="$1"',
        root.stopVideoScript,
        'if command -v awww >/dev/null 2>&1; then',
        '  if ! awww query >/dev/null 2>&1; then',
        '    if command -v awww-daemon >/dev/null 2>&1; then setsid awww-daemon >/dev/null 2>&1 & fi',
        '    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do awww query >/dev/null 2>&1 && break; sleep 0.3; done',
        '  fi',
        '  if awww img "$p" --transition-type fade --transition-duration 0.7; then echo "applied with: awww"; exit 0; fi',
        'fi',
        'if command -v swww >/dev/null 2>&1 && swww query >/dev/null 2>&1 && swww img "$p" --transition-type fade --transition-duration 0.7; then echo "applied with: swww"; exit 0; fi',
        'if command -v noctalia >/dev/null 2>&1 && noctalia msg wallpaper-set "$p" >/dev/null 2>&1; then echo "applied with: noctalia"; exit 0; fi',
        'if pgrep -x hyprpaper >/dev/null 2>&1; then',
        '  if hyprctl hyprpaper wallpaper ",$p" >/dev/null 2>&1 || { hyprctl hyprpaper preload "$p" >/dev/null 2>&1; hyprctl hyprpaper wallpaper ",$p" >/dev/null 2>&1; }; then echo "applied with: hyprpaper"; exit 0; fi',
        'fi',
        'if pgrep -f noctalia-shell >/dev/null 2>&1 && qs -c noctalia-shell ipc call wallpaper set "$p" "" >/dev/null 2>&1; then echo "applied with: noctalia-shell (qs ipc)"; exit 0; fi',
        'if pgrep -x swaybg >/dev/null 2>&1; then pkill -x swaybg; setsid swaybg -i "$p" -m fill >/dev/null 2>&1 & echo "applied with: swaybg"; exit 0; fi',
        'echo "no wallpaper daemon accepted the image (tried awww, swww, noctalia, hyprpaper, noctalia-shell, swaybg)" >&2',
        'notify-send "Wallpaper" "Could not set it: install awww (and start awww-daemon), or set wallpaperCmd in settings.json." 2>/dev/null',
        'exit 1'
    ].join("\n")
    property string wpAppliedPair: ""
    function wpApplyAppearance() {
        // Ryogami owns automatic wallpaper transitions on hosted Ryoku.
        if (hub) return;
        if (!wpHasPair) return;
        var mode = wallpaperAppearance === "auto" ? (darkMode ? "dark" : "light") : wallpaperAppearance;
        var rise = 390, set_ = 1110;
        try {
            var wx = root.hub && root.hub.widgets ? root.hub.widgets.weather : null;
            if (wx && wx.daily && wx.daily.sunrise) { var a = hhmmToMin(wx.daily.sunrise[0]), b2 = hhmmToMin(wx.daily.sunset[0]); if (a > 0) rise = a; if (b2 > 0) set_ = b2; }
        } catch (e) {}
        if (mode === "dynamic") { var d = new Date(), n = d.getHours() * 60 + d.getMinutes(); mode = (n >= rise && n < set_) ? "light" : "dark"; }
        var p = mode === "dark" ? wpPairDark : wpPairLight;
        if (p === "") return;
        root.wallpaperVideo = "";
        root.wallpaperPath = p;
        try { if (root.hub && root.hub.dock) root.hub.dock.wallpaperPath = p; } catch (e) {}
        if (p === root.wpAppliedPair) return;                         // already on screen
        root.wpAppliedPair = p;
        wpApplyProc.command = ["sh", "-c", root.awwwScript, "sh", p];  // the real desktop wallpaper, through awww
        wpApplyProc.running = true;
    }
    onWallpaperAppearanceChanged: wpApplyAppearance()
    onDarkModeChanged: if (wallpaperAppearance === "auto") wpApplyAppearance()
    Timer { interval: 60000; repeat: true; running: root.wpHasPair && root.wallpaperAppearance === "dynamic" && !root.gaming; onTriggered: root.wpApplyAppearance() }
    // at start: scan the folder, then pick up a pair for the wallpaper already in use
    Timer { interval: 1500; running: true; onTriggered: root.wpRefresh() }
    onWpDirListChanged: {
        if (wpHasPair) return;
        var p = wpPairOf(wallpaperPath);
        if (p) { wpPairLight = p.light; wpPairDark = p.dark; wpApplyAppearance(); }
    }
    Timer { interval: 2500; running: true; onTriggered: root.wpApplyAppearance() }

    function wpApply(path) {
        if (hub) {
            // Ryoku is the wallpaper owner; its daemon also updates Session.wallpaper.
            // Do not mutate the obsolete MacShell override or launch awww/mpvpaper.
            if (wpApplyProc.running) return;
            wpPairLight = ""; wpPairDark = ""; wpAppliedPair = "";
            wpApplyProc.command = ["ryogami", "wallpaper", "set", path];
            wpApplyProc.running = true;
            return;
        }
        var pair = wpPairOf(path);
        if (pair) { wpPairLight = pair.light; wpPairDark = pair.dark; root.wpAppliedPair = ""; wpApplyAppearance(); return; }
        wpPairLight = ""; wpPairDark = ""; root.wpAppliedPair = "";
        // animated wallpapers go through macshell-setwall.sh (mpvpaper for videos); pictures are always set with awww below
        if (root.wpIsVideo(path)) {
            root.wallpaperVideo = path;
            setwallProc.command = [root.setwallScript, path];
            setwallProc.running = true;
            return;
        }
        root.wallpaperVideo = "";
        root.wpRestorePath = path;
        root.wallpaperPath = path;                                            // the glass refracts the new image straight away
        try { if (root.hub && root.hub.dock) root.hub.dock.wallpaperPath = path; } catch (e) {}
        var cmd = (root.wallpaperCmd || "").trim();
        var script = cmd !== "" ? root.stopVideoScript + "\n" + cmd.split("{}").join('"$1"') : root.awwwScript;
        wpApplyProc.command = ["sh", "-c", script, "sh", path];
        wpApplyProc.running = true;
    }
    // Wallpaper that survives a reboot: awww / mpvpaper start empty at login, so the shell puts the last choice back.
    // A picture is skipped when awww already shows it; light/dark pairs are handled by wpApplyAppearance.
    function wpRestore() {
        // Ryogami restores the desktop at login. Never replay an old MacShell path.
        if (hub) return;
        if (wpHasPair) return;
        if (wallpaperVideo !== "") {
            setwallProc.command = ["sh", "-c", '[ -x "$1" ] && exec "$1" "$2"', "sh", setwallScript, wallpaperVideo];
            setwallProc.running = true;
            return;
        }
        var p = wpRestorePath;
        if (p === "") return;
        var cmd = (wallpaperCmd || "").trim();
        var script = cmd !== "" ? '[ -f "$1" ] || exit 0\n' + root.stopVideoScript + "\n" + cmd.split("{}").join('"$1"')
                                : '[ -f "$1" ] || exit 0\nif command -v awww >/dev/null 2>&1 && awww query 2>/dev/null | grep -qF -- "$1"; then exit 0; fi\n' + root.awwwScript;
        wpApplyProc.command = ["sh", "-c", script, "sh", p];
        wpApplyProc.running = true;
    }
    Timer { interval: 3500; running: true; onTriggered: root.wpRestore() }
    Process {
        id: setwallProc
        stdout: StdioCollector {
            onStreamFinished: {
                var l = text.trim().split("\n"), still = (l[l.length - 1] || "").trim();
                if (still === "") return;
                root.wallpaperPath = still;
                try { if (root.hub && root.hub.dock) root.hub.dock.wallpaperPath = still; } catch (e) {}
            }
        }
        stderr: StdioCollector { onStreamFinished: if (text.trim() !== "") console.log("[wallpaper] error:", text.trim()) }
    }
    Process {
        id: wpApplyProc
        onExited: { root.wallpaperSampleForce = true; wallpaperColorTimer.restart(); }
        stdout: StdioCollector { onStreamFinished: if (text.trim() !== "") console.log("[wallpaper]", text.trim()) }
        stderr: StdioCollector { onStreamFinished: if (text.trim() !== "") console.log("[wallpaper] error:", text.trim()) }
    }
    function wpToggle() {
        if (hub) {
            // Ryogami owns the picker as well as wallpaper application.
            // Keep the legacy UI out of hosted Gokko entirely.
            root.wpOpen = false;
            Quickshell.execDetached(["ryogami", "wallpaper", "ui"]);
            return;
        }
        root.wpOpen = !root.wpOpen;
        if (root.wpOpen) root.wpRefresh();
    }
    function wpPickFolder() {
        var script = [
            'd="$1"; [ -d "$d" ] || d="$HOME"',
            'if command -v zenity >/dev/null 2>&1; then zenity --file-selection --directory --filename="$d/" --title="Wallpaper folder" 2>/dev/null',
            'elif command -v kdialog >/dev/null 2>&1; then kdialog --getexistingdirectory "$d" 2>/dev/null',
            'elif command -v yad >/dev/null 2>&1; then yad --file --directory --filename="$d/" 2>/dev/null',
            'else echo "!nopicker"; fi',
            'exit 0'
        ].join("\n");
        wpPick.command = ["sh", "-c", script, "sh", root.wpDirEff];
        root.wpOpen = false;                       // the overlay would sit on top of the dialog, so hide it meanwhile
        wpPick.running = true;
    }
    Process { id: wpScan; stdout: StdioCollector { onStreamFinished: root.wpParse(text) } }
    Process { id: wpThumbBuild; stdout: StdioCollector { onStreamFinished: root.wpMergeThumbs(text) } }
    Process {
        id: wpPick
        stdout: StdioCollector {
            onStreamFinished: {
                var r = text.trim();
                if (r === "!nopicker") root.wpStatus = "No folder dialog found (install zenity or kdialog) - type the path instead.";
                else if (r !== "") root.wpSetDir(r);
                root.wpOpen = true;
                root.wpRefresh();
            }
        }
    }
    onWallpaperFavsChanged: if (wpOpen) wpRebuild()
    IpcHandler {
        target: root.launcherOnly ? "gokko-spotlight-wallpapers-internal" : "macshell-wallpapers"
        function toggle(): void { root.wpToggle(); }
        // qs -c MacShell ipc call wallpapers appearance auto|light|dark|dynamic
        function set(path: string): void { root.wpApply(path); }
        function appearance(mode: string): void { if (["auto", "light", "dark", "dynamic"].indexOf(mode) >= 0) root.wallpaperAppearance = mode; }
        function open(): void { if (!root.wpOpen) root.wpToggle(); }
        function close(): void { root.wpOpen = false; }
    }

    // ═════════════ WORKSPACES (centre of the bar) ═════════════
    function hlWorkspace(sel) {
        macWm.dispatch('hl.dsp.focus({ workspace = "' + sel + '" })')
    }
    // The counter shows the workspaces Hyprland really has (0.55+ creates and destroys them on demand), nothing more.
    // Set wsMin above 0 only if you want workspaces 1..wsMin to be shown even when they do not exist.
    property int wsMin: 0
    Connections {
        target: macWm
        function onRawEvent(event) {
            var n = event.name;
            if (n === "createworkspacev2" || n === "destroyworkspacev2" || n === "workspacev2" || n === "moveworkspacev2" || n === "renameworkspace")
                macWm.refreshWorkspaces();
        }
    }
    readonly property var wsIds: {
        var ids = [], vals = macWm.workspaces.values;
        for (var i = 1; i <= root.wsMin; i++) ids.push(i);
        for (var j = 0; j < vals.length; j++) {
            var id = vals[j].id;
            if (id > 0 && ids.indexOf(id) < 0) ids.push(id);
        }
        var fw = macWm.focusedWorkspace;
        if (fw && fw.id > 0 && ids.indexOf(fw.id) < 0) ids.push(fw.id);
        if (ids.length === 0) ids.push(1);                    // never an empty counter
        ids.sort(function (a, b) { return a - b; });
        return ids;
    }
    function wsOccupied(id) {
        var vals = macWm.workspaces.values;
        for (var i = 0; i < vals.length; i++) if (vals[i].id === id) return (vals[i].toplevels ? vals[i].toplevels.values.length : 0) > 0;
        return false;
    }

    // ═════════════ WINDOW SWITCHER (ALT + TAB) ═════════════
    // Hyprland binds (put these in hyprland.conf, and remove any existing ALT+TAB bind):
    //   bind   = ALT, TAB, exec, qs -c macshell ipc call switcher next
    //   bind   = ALT SHIFT, TAB, exec, qs -c macshell ipc call switcher prev
    //   bindrt = ALT, Alt_L, exec, qs -c macshell ipc call switcher commit     # optional safety net: switch on ALT release
    // (use the same `qs ...` prefix you use for the Spotlight bind). Hold ALT, tap TAB to cycle, release ALT to switch.
    // Layer namespace: "macswitch" (only needed for a blur layerrule if you are NOT using the Liquid Glass style).
    property real switcherBlur: 15           // blur of the switcher glass (smooth Gaussian; less than Spotlight / notifications)
    property string switcherStyle: "glass"   // glass (Liquid Glass) | frosted | opaque — Settings → Desktop & Dock
    property bool swOpen: false
    property var swApps: []                  // open apps, most recently used first: { appId, name, icon, win, count }
    property int swIndex: 0
    property var swMru: []                   // recently focused toplevels, newest first
    function swTrack() {
        var t = root.activeTl;
        if (!t) return;
        var a = [t];
        for (var i = 0; i < root.swMru.length && a.length < 60; i++) if (root.swMru[i] !== t) a.push(root.swMru[i]);
        root.swMru = a;
    }
    function swIcon(a) {
        if (a.icon) return root.iconSrc(a.icon);
        var p = Quickshell.iconPath(a.appId, true);
        if (p === "") p = Quickshell.iconPath(a.appId.toLowerCase(), true);
        return p !== "" ? p : root.iconSrc("");
    }
    function swBuild() {
        var vals = ToplevelManager.toplevels.values, all = [];
        for (var i = 0; i < vals.length; i++) all.push(vals[i]);
        var order = [];
        if (root.activeTl && all.indexOf(root.activeTl) >= 0) order.push(root.activeTl);       // the app you are in comes first
        for (var m = 0; m < root.swMru.length; m++) if (all.indexOf(root.swMru[m]) >= 0 && order.indexOf(root.swMru[m]) < 0) order.push(root.swMru[m]);
        for (var j = 0; j < all.length; j++) if (order.indexOf(all[j]) < 0) order.push(all[j]);
        var seen = {}, apps = [];
        for (var k = 0; k < order.length; k++) {
            var t = order[k], id = t.appId || "";
            if (id === "") continue;
            // MacShell's own windows (all "org.quickshell") are separate apps: Clock, System Settings
            if (id === "org.quickshell") id = t.title === "Clock" ? "macshell-clock"
                                             : (t.title === "App Store" ? "macshell-appstore"
                                             : (t.title === "macshell Settings" ? "systemsettings" : id));
            if (seen[id] !== undefined) { apps[seen[id]].count++; continue; }
            var e = root.lookup(id);
            seen[id] = apps.length;
            apps.push({ appId: id, cls: t.appId, name: id === "systemsettings" ? "System Settings" : (id === "org.quickshell" ? "MacShell" : (e ? e.name : id)),
                        icon: id === "systemsettings" ? "preferences-system" : (id === "org.quickshell" ? root.logoPath : (e ? e.icon : "")), win: t, count: 1 });
        }
        return apps;
    }
    function swNext(dir) {
        if (!root.swOpen) {
            var apps = root.swBuild();
            if (apps.length === 0) return;
            root.swApps = apps;
            root.swIndex = 0;                // 0 = the app you are in, so the first TAB lands on the previous one
            root.swOpen = true;
        }
        var n = root.swApps.length;
        root.swIndex = (root.swIndex + (dir >= 0 ? 1 : n - 1)) % n;
    }
    // The switcher layer holds EXCLUSIVE keyboard focus while open, and Hyprland can refuse to focus / switch
    // workspace while an exclusive layer is up. So: close the layer first, then dispatch a moment later.
    property var swPending: null
    Timer {
        id: swFocusTimer
        interval: 60
        onTriggered: {
            var t = root.swPending;
            root.swPending = null;
            if (!t) return;
            // Hyprland 0.55+ is Lua: `hyprctl dispatch` takes a Lua expression, the old "focuswindow ..." strings fail.
            var lua = "";
            if (t.ws > 0) lua += "hl.dispatch(hl.dsp.focus({ workspace = \"" + t.ws + "\" })); ";
            lua += "hl.dispatch(hl.dsp.focus({ window = \"" + (t.addr !== "" ? "address:" + t.addr : "class:^(" + t.cls + ")$") + "\" })); ";
            lua += "hl.dispatch(hl.dsp.window.bring_to_top())";
            console.log("[switcher] hyprctl eval '" + lua + "'");
            Quickshell.execDetached(["hyprctl", "eval", lua]);
        }
    }
    function swCommit() {
        if (!root.swOpen) return;
        var a = root.swApps[root.swIndex];
        root.swOpen = false;
        if (!a || !a.win) return;
        try { macWm.refreshToplevels(); } catch (e) {}
        var ts = macWm.toplevels.values, hit = null, i;
        for (i = 0; i < ts.length; i++) if (ts[i].wayland === a.win) { hit = ts[i]; break; }
        if (!hit) {                                   // handle did not match: fall back to class (+ title)
            var cls = (a.cls || a.appId || "").toLowerCase(), ttl = a.win.title || "", loose = null;
            for (i = 0; i < ts.length; i++) {
                var o = ts[i].lastIpcObject || {};
                if (("" + (o["class"] || "")).toLowerCase() !== cls) continue;
                if (("" + (o.title || "")) === ttl) { hit = ts[i]; break; }
                if (!loose) loose = ts[i];
            }
            if (!hit) hit = loose;
        }
        var addr = "", ws = 0;
        if (hit) {
            addr = "" + hit.address;
            if (addr.indexOf("0x") !== 0) addr = "0x" + addr;
            var w = hit.workspace;
            if (w && w.id > 0) ws = w.id;
            else if (hit.lastIpcObject && hit.lastIpcObject.workspace && hit.lastIpcObject.workspace.id > 0) ws = hit.lastIpcObject.workspace.id;
        }
        console.log("[switcher] app=" + a.appId + " matched=" + (hit ? "yes" : "no") + " addr=" + addr + " ws=" + ws);
        if (!hit && !a.appId) { try { a.win.activate(); } catch (e2) {} return; }
        root.swPending = { addr: addr, ws: ws, cls: (a.cls || a.appId || "").replace(/[\\"']/g, "") };
        swFocusTimer.restart();
    }
    function swCancel() { root.swOpen = false; }
    IpcHandler {
        target: root.launcherOnly ? "gokko-spotlight-switcher-internal" : "macshell-switcher"
        function next(): void { root.swNext(1); }
        function prev(): void { root.swNext(-1); }
        function commit(): void { root.swCommit(); }
        function cancel(): void { root.swCancel(); }
    }

    Variants {
        model: (root.settingsReady && root.barLayerNeeded) ? Quickshell.screens : []

        Scope {
            id: perScreen
            required property var modelData

        // ═════════ the bar's background lives in its OWN layer (namespace "macbarbg") ═════════
        // Hyprland blurs a whole layer or none of it, and the bar window also carries the popovers, so the bar strip is a separate
        // layer just under the bar: it paints a translucent fill (Settings → Menu Bar → Bar background) and takes no input.
        // Blur it with:  layerrule = blur, macbarbg   +   layerrule = ignorealpha 0.05, macbarbg
        PanelWindow {
            id: barBgWin
            screen: perScreen.modelData
            visible: !root.launcherOnly && !root.barSolidBlack && !(root.nativeBackdrop) && root.barBgOpacity > 0.001
            anchors { left: true; right: true; top: true }
            implicitHeight: root.barHeight
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            mask: Region { }

            WlrLayershell.namespace: "macbarbg"
            // Native Niri blur stays clipped to the menu-bar strip.
            BackgroundEffect.blurRegion: Region {
                width: root.nativeBackdrop ? barBgWin.width : 0
                height: root.barHeight
            }
            // Top, not Bottom: on Bottom it sat under the windows, so it only ever blurred the wallpaper — over a
            // window there was nothing behind it to blur. It is declared before the bar itself, so it stacks under it.
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            Rectangle {
                anchors.fill: parent
                readonly property real barTint: root.darkMode
                    ? (root.barGlass && root.liquidActive && !root.nativeBackdrop
                        ? root.barBgOpacity
                        : Math.max(0.62, root.barBgOpacity))
                    : (root.nativeBackdrop ? Math.max(0.16, root.barBgOpacity) : root.barBgOpacity)
                color: root.darkMode ? Qt.rgba(0.07, 0.07, 0.09, barTint) : Qt.rgba(1, 1, 1, barTint)
            }
        }

        PanelWindow {
            id: win
            property var modelData: perScreen.modelData
            // hotplug-safe geometry: never re-binds sizes to a dying ShellScreen (see ScreenGeom.qml)
            MacParts.ScreenGeom { id: barGeo; screen: win.modelData }
            screen: perScreen.modelData
            // Keep this transparent host mapped so the screen snapshot/Liquid Glass backdrop stays live.
            // In launcher-only mode its input mask and visible bar elements are disabled below.

            anchors { left: true; right: true; top: true }
            implicitHeight: root.barHeight + root.popRoom
            color: "transparent"

            exclusionMode: ExclusionMode.Normal
            exclusiveZone: root.launcherOnly ? 0 : (root.barEnabled ? root.barHeight : 0)

            WlrLayershell.namespace: "macbar"
            // Blur only painted chrome, not the transparent 900px popup host.
            BackgroundEffect.blurRegion: Region {
                width: 0 // transparent menu-bar strip, popup regions below still blur independently
                height: root.barHeight
                Region {
                    x: menuPop.x; y: menuPop.y
                    width: root.nativeBackdrop && menuPop.visible ? menuPop.width : 0
                    height: menuPop.height; radius: 14
                }
                Region {
                    x: cal.x; y: cal.y
                    width: root.nativeBackdrop && cal.visible ? cal.width : 0
                    height: cal.height; radius: 18
                }
            }
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: (((ui.pop === "wifi" || (ui.pop === "cc" && ui.ccPage === "wifi")) && ui.wifiPrompt !== "") || (ui.pop === "cc" && ui.ccPage === "airpods" && ui.podsRenaming)) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            mask: Region {
                Region { item: maskItem }
                Region { item: toastMask }
                Region { item: airdropModalMask }
            }

            Item {
                id: ui
                anchors.fill: parent

                // Keep the native-blurred bar tint behind its own text, not on a separate layer.
                Rectangle {
                    width: parent.width
                    height: root.barHeight
                    // The Niri top strip is genuinely transparent, with no fallback tint.
                    visible: false
                    color: root.darkMode
                        ? Qt.rgba(0.10, 0.10, 0.11, root.barBgOpacity)
                        : Qt.rgba(1, 1, 1, root.barBgOpacity)
                }

                property string pop: ""          // "", apple, app, file, edit, view, window, help, cc, cal, bat
                property real menuX: 0
                property var menuModel: []
                property var subMenuModel: []
                property string subMenuLabel: ""
                property real subMenuRowY: 0
                Timer {
                    id: subCloseT
                    interval: 130
                    onTriggered: {
                        if (!subPopHover.containsMouse) {
                            ui.subMenuModel = [];
                            ui.subMenuLabel = "";
                        }
                    }
                }
                property string armed: ""
                property int calYear: 2026
                property int calMonth: 0
                property string wifiPrompt: ""      // ssid whose password field is open in the Wi-Fi popover
                property bool podsRenaming: false   // AirPods name inline editor is open
                property bool ccEdit: false         // Control Center is in "Edit Controls" mode
                property bool ccMenuOpen: false
                property string ccMenuTileId: ""
                property real ccMenuX: 0
                property real ccMenuY: 0
                function openCcMenu(id, cx, cy) { ccMenuTileId = id || ""; ccMenuX = cx; ccMenuY = cy; ccMenuOpen = true; }
                function closeCcMenu() { ccMenuOpen = false; }
                onCcEditChanged: { root.ccEditing = ccEdit; ccMenuOpen = false; }
                property string ccPage: ""          // "" = the control grid, "wifi" = the Wi-Fi list shown inside the Control Center
                onCcPageChanged: { wifiPrompt = ""; podsRenaming = false; ccMenuOpen = false; }
                Timer { interval: 400; repeat: true; running: ui.pop === "vol"; onTriggered: root.audioTick++ }
                Timer { interval: 1800; repeat: true; running: ui.pop === "bat"; onTriggered: root.refreshBatteryTelemetry() }
                readonly property bool toastScreen: root.launcherOnly && root.launcherMonitor !== ""
                    ? barGeo.sname === root.launcherMonitor
                    : (Quickshell.screens.length === 1 || (macWm.focusedMonitor !== null && macWm.focusedMonitor.name === barGeo.sname))
                // the Control Center IPC: the focused screen opens it
                Connections {
                    target: root
                    function onCcRequest(open) {
                        if (!ui.toastScreen || !root.ccEnabled) return;
                        ui.pop = (open && ui.pop !== "cc") ? "cc" : "";
                    }
                    function onAirdropUiRequest(screenName) {
                        var match = screenName ? (barGeo.sname === screenName) : ui.toastScreen;
                        if (!match || !root.ccEnabled) return;
                        ui.ccPage = "airdrop";
                        ui.pop = "cc";
                    }
                }
                readonly property bool toastsShown: toastScreen && notifToasts.count > 0
                // notifications arriving with no panel open: measure what's behind the banners
                onToastsShownChanged: if (toastsShown && pop === "") root.measureTone(barGeo.sx + ui.width - 374, barGeo.sy + root.barHeight + 8, 364, 90)

                function wifiPick(n) {
                    if (n.inUse) { root.disconnectWifi(); return; }
                    if (root.wifiBusy !== "") return;
                    if (n.secure && !n.saved) { wifiPrompt = (wifiPrompt === n.ssid) ? "" : n.ssid; return; }
                    wifiPrompt = "";
                    root.connectWifi(n.ssid, "");
                }
                function wifiSubmit(ssid, pw) {
                    if (pw === "") return;
                    wifiPrompt = "";
                    root.connectWifi(ssid, pw);
                }
                Timer {
                    interval: 4000; repeat: true
                    running: (ui.pop === "wifi" || (ui.pop === "cc" && ui.ccPage === "wifi")) && ui.wifiPrompt === ""     // paused while typing so the list doesn't rebuild under the cursor
                    onTriggered: root.scanWifi()
                }
                Timer {
                    interval: 4000; repeat: true
                    running: ui.pop === "bt" || (ui.pop === "cc" && ui.ccPage === "bt")
                    onTriggered: root.scanBt()
                }
                Timer {
                    interval: 5000; repeat: true
                    running: ui.pop === "cc" && ui.ccPage === "airdrop" && root.airdropOn
                    onTriggered: if (airdropDaemonProc.running) airdropDaemonProc.write("devices\n")
                }

                // Spotlight state
                property string spMode: "home"          // home | actions | files | apps | clip | emoji
                property string spQuery: ""
                // TextInput changes instantly; only the result model is coalesced.
                property string spPaintQuery: ""
                Timer {
                    id: spResultDebounce
                    interval: 55
                    repeat: false
                    onTriggered: ui.spPaintQuery = ui.spQuery
                }
                function spHomeItemsMeasured(q) {
                    var start = Date.now();
                    var result = root.homeItems(q);
                    var elapsed = Date.now() - start;
                    if (elapsed >= 40)
                        console.warn("[gokko-spotlight] slow query: " + elapsed + "ms");
                    return result;
                }
                property string spHoverLabel: ""
                property int spSel: 0
                property var spExpanded: ({})
                property bool clipMenu: false           // the round "..." menu of the Clipboard panel
                property bool spCalm: false             // Spotlight was opened by the clipboard / emoji shortcut: plain fade, no springy pop
                property bool launcherSpotWasOpen: false
                property bool spReqCalm: false
                property int emCat: 0                   // emoji category tab (0 = recents)
                property bool spHover: false            // spSel was just changed by the pointer, so lists must not scroll to it
                readonly property int emCols: 12
                readonly property bool spFull: spMode === "apps" || spMode === "clip" || spMode === "emoji"
                property var spResults: spMode === "actions" ? root.actionItems(spPaintQuery)
                                        : (spMode === "files" ? root.filesModeItems(spPaintQuery)
                                        : (spMode === "clip" ? root.clipFiltered(spQuery)
                                        : (spMode === "emoji" ? root.emojiItems(spQuery, emCat)
                                        : spHomeItemsMeasured(spPaintQuery))))

                function spSetMode(m) {
                    spMode = m; spQuery = ""; spPaintQuery = ""; spResultDebounce.stop(); spHoverLabel = ""; spSel = 0; armed = ""; clipMenu = false;
                    spInput.text = ""; appsInput.text = ""; clipInput.text = ""; emojiInput.text = "";
                    if (m === "clip") root.clipRefresh();
                    if (m === "emoji") emCat = root.emojiRecent.length > 0 ? 0 : 1;
                    spFocusTimer.restart();
                }
                function spEscape() {
                    if (clipMenu) clipMenu = false;
                    else if (spQuery !== "") { spInput.text = ""; appsInput.text = ""; clipInput.text = ""; emojiInput.text = ""; spQuery = ""; }
                    else if (spMode !== "home") spSetMode("home");
                    else pop = "";
                }
                function spMove(d) {
                    var n = spResults.length;
                    if (n > 0) spSel = (Math.min(spSel, n - 1) + d + n) % n;
                }
                function spActivate(i) {
                    var it = spResults[i];
                    if (!it) return;
                    if (it.confirm === true && armed !== it.title) { armed = it.title; return; }
                    pop = "";
                    if (it.run) it.run();
                }
                function spEnter() {
                    if (spMode === "apps") {
                        var r = root.searchApps(spQuery);
                        if (r.length > 0) { pop = ""; root.launchApp(r[0]); }
                    } else if (spMode === "emoji") {
                        var em = spResults[Math.min(spSel, spResults.length - 1)];
                        if (em) { pop = ""; root.emojiPick(em); }
                    } else spActivate(Math.min(spSel, spResults.length - 1));
                }
                function spKey(ev) {
                    var k = ev.key, n = spResults.length;
                    if (k === Qt.Key_Escape) { spEscape(); ev.accepted = true; }
                    else if (spMode === "emoji" && (k === Qt.Key_Left || k === Qt.Key_Right || k === Qt.Key_Up || k === Qt.Key_Down)) {
                        var d = k === Qt.Key_Left ? -1 : (k === Qt.Key_Right ? 1 : (k === Qt.Key_Up ? -emCols : emCols));
                        if (n > 0) spSel = Math.max(0, Math.min(n - 1, Math.min(spSel, n - 1) + d));
                        ev.accepted = true;
                    }
                    else if (spMode === "emoji" && (k === Qt.Key_Tab || k === Qt.Key_Backtab)) {
                        if (spQuery.trim() === "") { emCat = (emCat + (k === Qt.Key_Tab ? 1 : 9)) % 10; spSel = 0; }
                        ev.accepted = true;
                    }
                    else if (!spFull && (k === Qt.Key_Tab || k === Qt.Key_Backtab)) {
                        var modes = ["home", "files", "actions"];
                        var idx = Math.max(0, modes.indexOf(spMode));
                        spSetMode(modes[(idx + (k === Qt.Key_Tab ? 1 : modes.length - 1)) % modes.length]);
                        ev.accepted = true;
                    }
                    else if (k === Qt.Key_Down) { spHover = false; spMove(1); ev.accepted = true; }
                    else if (k === Qt.Key_Up) { spHover = false; spMove(-1); ev.accepted = true; }
                    else if (spMode === "clip" && k === Qt.Key_Delete) {
                        if (n > 0) root.clipDelete(spResults[Math.min(spSel, n - 1)]);
                        ev.accepted = true;
                    }
                    else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                        if (spMode === "clip" && (ev.modifiers & Qt.ShiftModifier) && n > 0) {
                            var it = spResults[Math.min(spSel, n - 1)];
                            pop = "";
                            root.clipPick(it, false);       // Shift+Return: copy only, don't paste
                        } else if (!spFull && (ev.modifiers & Qt.ShiftModifier) && n > 0) {
                            var curIt = spResults[Math.min(spSel, n - 1)];
                            if (curIt && curIt.altRun) { pop = ""; curIt.altRun(); }
                            else spEnter();
                        } else spEnter();
                        ev.accepted = true;
                    }
                }
                function spToggleSection(name) {
                    var o = {};
                    for (var k in spExpanded) o[k] = spExpanded[k];
                    o[name] = !o[name];
                    spExpanded = o;
                }
                // gutter for check marks when any entry of the open menu has one
                readonly property bool menuLead: {
                    for (var i = 0; i < menuModel.length; i++) if (menuModel[i].checked !== undefined || menuModel[i].glyph !== undefined) return true;
                    return false;
                }
                readonly property bool subMenuLead: {
                    for (var i = 0; i < subMenuModel.length; i++) if (subMenuModel[i].checked !== undefined || subMenuModel[i].glyph !== undefined) return true;
                    return false;
                }
                Connections {
                    target: root
                    function onActiveWinChanged() {
                        if (ui.isMenu && ui.pop.indexOf("dbus:") !== 0) {
                            ui.menuModel = root.menuModelFor(ui.pop);
                            ui.subMenuModel = [];
                            ui.subMenuLabel = "";
                        }
                    }
                    function onDbusSubmenuReady(menuKey) {
                        if (ui.pop === menuKey) {
                            ui.menuModel = root.menuModelFor(menuKey);
                            ui.subMenuModel = [];
                            ui.subMenuLabel = "";
                        }
                    }
                }
                // bounding box of all glass that is on screen right now (popovers, notification popups) + a refraction margin
                readonly property rect glassRect: {
                    var items = [menuPop, subMenuPop, cc, cal, wifiPop, btPop, batPop, notifPop, toastArea, volPop, kbPop, levelOsd], x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9, any = false;
                    for (var i = 0; i < items.length; i++) {
                        var it = items[i];
                        if (!it.visible) continue;
                        any = true;
                        x0 = Math.min(x0, it.x); y0 = Math.min(y0, it.y); x1 = Math.max(x1, it.x + it.width); y1 = Math.max(y1, it.y + it.height);
                    }
                    return any ? Qt.rect(x0 - 64, y0 - 64, x1 - x0 + 128, y1 - y0 + 128) : Qt.rect(0, 0, 0, 0);
                }
                readonly property bool isMenu: pop.indexOf("dbus:") === 0 || ["apple", "app", "file", "edit", "view", "tabs", "history", "bookmarks", "profiles", "selection", "go", "run", "terminal", "window", "help", "user"].indexOf(pop) >= 0
                readonly property bool anyVisible: menuPop.visible || subMenuPop.visible || cc.visible || cal.visible || wifiPop.visible || btPop.visible || batPop.visible || notifPop.visible || toastArea.visible || volPop.visible || kbPop.visible
                onAnyVisibleChanged: root.popCount += (anyVisible ? 1 : -1)
                onPopChanged: {
                    if (root.launcherOnly && launcherSpotWasOpen && pop !== "spot") {
                        if (root.launcherOpenRequested && ui.toastScreen) root.launcherDismissed();
                        root.launcherQuery = "";
                    }
                    launcherSpotWasOpen = (pop === "spot");
                    if (pop !== "" && pop !== "spot") toneT.restart();
                    if (pop === "spot" && ui.toastScreen) root.measureTone(barGeo.sx + ui.width / 2 - 320, barGeo.sy + ui.height * 0.4 - 30, 640, 60);
                    armed = "";
                    subCloseT.stop();
                    if (!isMenu) { subMenuModel = []; subMenuLabel = ""; }
                    wifiPrompt = "";
                    spHoverLabel = "";
                    if (pop !== "cc") { ccEdit = false; ccMenuOpen = false; }
                    if (pop !== "cc") ccPage = "";
                    root.notifOpen = (pop === "notif");
                    if (root.notifOpen) root.notifUnread = 0;
                    if (pop === "wifi") { root.wifiError = ""; root.scanWifi(); root.refreshConnections(); }
                    if (pop === "bt") { root.btError = ""; root.scanBt(); root.refreshBt(); }
                    if (pop === "bat") { root.refreshPowerProfile(); root.refreshBatteryTelemetry(); }
                    if (pop === "spot") {
                        spMode = "home"; spQuery = ""; spPaintQuery = ""; spResultDebounce.stop(); spSel = 0; spExpanded = ({}); clipMenu = false;
                        spInput.text = ""; appsInput.text = ""; clipInput.text = ""; emojiInput.text = "";
                        root.refreshDevProjects();
                        root.updateFileSearch("");
                        spFocusTimer.restart();
                    }
                }
                function syncLauncherVisibility() {
                    if (!root.launcherOnly) return;
                    if (!ui.toastScreen) {
                        if (ui.pop === "spot") ui.pop = "";
                        return;
                    }
                    if (root.spotPendingModeOpen) return;
                    if (root.launcherOpenRequested) {
                        if (ui.pop !== "spot") {
                            root.spotWant = "home";
                            ui.spReqCalm = false;
                            ui.openPop("spot", 0);
                        }
                    } else if (ui.pop === "spot") {
                        ui.pop = "";
                    }
                }
                Component.onCompleted: Qt.callLater(ui.syncLauncherVisibility)
                Connections {
                    target: root
                    function onLauncherOpenRequestedChanged() { ui.syncLauncherVisibility(); }
                    function onLauncherMonitorChanged() { Qt.callLater(ui.syncLauncherVisibility); }
                    function onSpotRequestChanged() {
                        if (!root.launcherOnly || !ui.toastScreen) return;
                        var want = root.spotWant;
                        if (ui.pop === "spot") {
                            if (want === "home" || want === ui.spMode) ui.pop = "";    // same key again closes it
                            else ui.spSetMode(want);
                        } else {
                            ui.spReqCalm = (want === "clip" || want === "emoji");
                            ui.openPop("spot", 0);
                            if (want !== "home") ui.spSetMode(want);
                        }
                    }
                }
                Connections {
                    target: ui
                    function onSpQueryChanged() { if (ui.toastScreen) root.launcherQuery = ui.spQuery; }
                }

                Connections {
                    target: root
                    function onNotifPopRequest(open) {
                        if (!ui.toastScreen) return;
                        if (open) ui.openPop("notif", bellBtn.visible ? bellBtn.mapToItem(ui, 0, 0).x : ui.width - 60); else if (ui.pop === "notif") ui.pop = "";
                    }
                }
                function openPop(name, x) {
                    if (pop === name) { pop = ""; return; }
                    if (name === "spot") { spCalm = spReqCalm; spReqCalm = false; }
                    menuX = x;
                    var menuOpen = name.indexOf("dbus:") === 0 || ["apple", "app", "file", "edit", "view", "tabs", "history", "bookmarks", "profiles", "selection", "go", "run", "terminal", "window", "help", "user"].indexOf(name) >= 0;
                    if (menuOpen) {
                        root.refreshActive();
                        if (name.indexOf("dbus:") === 0) root.requestDbusSubmenu(name);
                        menuModel = root.menuModelFor(name);
                        subMenuModel = [];
                        subMenuLabel = "";
                        subCloseT.stop();
                    }
                    if (name === "cal") { var d = new Date(); calYear = d.getFullYear(); calMonth = d.getMonth(); }
                    pop = name;
                }
                function hoverPop(name, x) {
                    if (!isMenu || name === pop) return;
                    menuX = x;
                    if (name.indexOf("dbus:") === 0) root.requestDbusSubmenu(name);
                    menuModel = root.menuModelFor(name);
                    subMenuModel = [];
                    subMenuLabel = "";
                    subCloseT.stop();
                    pop = name;
                }
                function calCells() {
                    var first = new Date(calYear, calMonth, 1);
                    var off = (first.getDay() - (root.weekStartsMonday ? 1 : 0) + 7) % 7;
                    var today = new Date(), out = [];
                    for (var i = 0; i < 42; i++) {
                        var d = new Date(calYear, calMonth, 1 - off + i);
                        out.push({ n: d.getDate(), cur: d.getMonth() === calMonth,
                                   today: d.getFullYear() === today.getFullYear() && d.getMonth() === today.getMonth() && d.getDate() === today.getDate() });
                    }
                    return out;
                }
                function shiftMonth(delta) {
                    var d = new Date(calYear, calMonth + delta, 1);
                    calYear = d.getFullYear(); calMonth = d.getMonth();
                }
                readonly property var calData: { clock.date; return calCells(); }

                // ── Liquid Glass backdrop: wallpaper + live windows behind the popovers, in screen coordinates ──
                // The backdrop (wallpaper + one capture per window) used to be built from scratch every time a popover opened,
                // which is the "wallpaper first, windows a moment later" delay. It now stays alive, so a popover opens on
                // ready-made, current window pixels.
                Loader {
                    id: glassBackdrop
                    // Both backends use this full-screen offscreen backdrop. On Niri
                    // it contains a whole-output capture rather than Hyprland toplevels.
                    active: root.liquidActive
                    sourceComponent: backdropComp
                    onLoaded: item.region = Qt.binding(function () { return ui.glassRect; })
                }
                // ── Layered glass, cheaply: one snapshot of the WHOLE screen (wallpaper, widgets, every window and layer) ──
                // taken while the pointer is on the bar (before a menu opens, so the menu isn't in it). Menus and popovers
                // refract that real picture of what's behind them. Falls back to the live backdrop when there's no fresh one
                // (e.g. a popover opened from the keyboard).
                ScreencopyView {
                    id: screenSnap
                    x: 0; y: 0
                    width: barGeo.sw; height: barGeo.sh
                    opacity: 0                      // only ever captured by the glass, never drawn itself
                    captureSource: root.liquidActive && !root.captureQuiet
                        && ((root.nativeBackdrop) || !glassBackdrop.item)
                        ? win.modelData : null
                    live: false
                    paintCursor: false
                    property real takenAt: 0
                    function grab() { if (captureSource && typeof captureFrame === "function") { captureFrame(); takenAt = Date.now(); } }
                    onHasContentChanged: {
                        if (hasContent) ui.snapFresh = true;
                        console.log("[gokko-niri] output snapshot content:", hasContent);
                    }
                }

                // Capture periodically while no popover is open, then freeze its backdrop.
                Timer {
                    // A transparent bar needs fewer idle full-screen grabs.
                    interval: root.barGlass ? 180 : 280
                    repeat: true
                    triggeredOnStart: true
                    running: !!(root.nativeBackdrop)
                        && root.liquidActive && !root.captureQuiet && ui.pop === ""
                    onTriggered: screenSnap.grab()
                }

                // One-shot probe of the actual pixel pipeline, not only qsb build.
                Timer {
                    interval: 2600
                    repeat: false
                    running: !!(root.nativeBackdrop)
                        && root.liquidActive && root.barEnabled
                    onTriggered: console.log("[gokko-niri] bar backend:",
                        "glassReady=" + root.liquidActive,
                        "captureSource=" + !!screenSnap.captureSource,
                        "hasContent=" + screenSnap.hasContent,
                        "shaderInput=" + !!ui.glassSrc)
                }
                property bool snapFresh: false
                // a moment after a popover starts opening (its rect is known), measure what's behind it
                Timer {
                    id: toneT; interval: 20
                    onTriggered: {
                        var r = ui.glassRect;
                        if (r.width <= 0) return;
                        root.measureTone(barGeo.sx + r.x + 64, barGeo.sy + r.y + 64, r.width - 128, r.height - 128);
                    }
                }
                // the bar changed size: the old whole-screen snapshot shows the windows where they WERE, so drop it, take a new one if
                // the pointer is on the bar, and re-measure what is behind the open panel
                Connections {
                    target: root
                    function onBarRelayout() {
                        screenSnap.takenAt = 0;
                        ui.snapFresh = false;
                        if (ui.pop !== "" && ui.pop !== "spot") toneT.restart();
                        else if (barHover.hovered && ui.pop === "") screenSnap.grab();
                    }
                }
                // The live backdrop (wallpaper + desktop widgets + live window captures) is always the source, so a window dragged
                // under an open menu keeps moving. The one-shot screen snapshot is only a fallback while the backdrop is not up.
                // A zero-opacity standalone Niri Item was not reliably providing a
                // composited shader source. Capture the same backdropComp that
                // the established Liquid Glass controls use on Hyprland.
                readonly property Item glassSrc: glassBackdrop.item
                    ? glassBackdrop.item
                    : ((snapFresh && screenSnap.hasContent) ? screenSnap : null)
                HoverHandler {
                    id: barHover
                    onHoveredChanged: if (hovered && ui.pop === "") screenSnap.grab()
                }
                // refresh while the pointer rests on the bar with nothing open; a snapshot is "fresh" for 3 s
                Timer { interval: 600; repeat: true; running: barHover.hovered && ui.pop === ""; onTriggered: screenSnap.grab() }
                Timer { interval: 250; repeat: true; running: ui.snapFresh || barHover.hovered; onTriggered: ui.snapFresh = (Date.now() - screenSnap.takenAt) < 3000 || (ui.pop !== "" && ui.snapFresh) }

                // keeps the (otherwise unseen) backdrop rendering only while glass is active; stays idle at 0 FPS otherwise
                ShaderEffectSource {
                    readonly property bool needRender: root.glassRealtime || (root.barGlass && !root.barSolidBlack && root.barEnabled) || ui.anyVisible || levelOsd.visible
                    sourceItem: needRender ? glassBackdrop.item : null
                    hideSource: true
                    live: needRender
                    width: 1; height: 1
                    opacity: needRender ? 0.01 : 0
                    sourceRect: Qt.rect(0, 0, 1, 1)
                }
                Component {
                    id: backdropComp
                    Item {
                        id: bd
                        // never drawn on screen: only captured by the glass (a ShaderEffectSource ignores its source's own
                        // opacity). Without this, window captures (e.g. Spotify's player) showed through the panel mid-animation.
                        opacity: 0
                        property bool hostShown: true      // false while the window hosting this backdrop is hidden (set by its Loader)
                        property rect region: Qt.rect(0, 0, 0, 0)      // the glass that is on screen right now (set by its Loader); windows behind it stay live while recording
                        // the whole-screen snapshot may only feed this backdrop when both live in the same window (see below)
                        readonly property bool snapUsable: !!(root.nativeBackdrop) && screenSnap.hasContent
                            && bd.Window.window !== null && bd.Window.window === screenSnap.Window.window
                        x: 0; y: 0
                        width: barGeo.sw
                        height: barGeo.sh

                        Rectangle {
                            z: -3
                            anchors.fill: parent
                            color: "#20232C" // neutral fallback while the wallpaper poster is unresolved
                        }
                        // Niri exposes whole-output screencopy, not the
                        // per-window export used on Hyprland. Keep the output
                        // aligned to the full monitor instead of constructing
                        // it inside a zero-opacity miniature wrapper.
                        ShaderEffectSource {
                            z: -2
                            anchors.fill: parent
                            // backdropComp is also instantiated inside swWin / wpWin / spotWin. screenSnap lives in `win`, so
                            // there this would be a cross-window ShaderEffectSource: on output removal the source's window
                            // goes first and ~QQuickShaderEffectSource → derefFromEffectItem → dirty crashed. Only attach
                            // when it is ours (same window) and actually drawn (Niri output snapshot).
                            sourceItem: bd.snapUsable ? screenSnap : null
                            sourceRect: Qt.rect(0, 0, bd.width, bd.height)
                            live: true
                            visible: bd.snapUsable
                        }
                        Image {
                            z: -2
                            anchors.fill: parent
                            visible: status === Image.Ready && !bd.snapUsable
                            source: root.fileUrl(root.wallpaperFor(barGeo.sname))
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: bd.width
                            smooth: true
                        }
                        // Never refract a prior image of our own menu bar.
                        Item {
                            z: -1
                            visible: bd.snapUsable
                            x: 0; y: 0; width: bd.width; height: root.barHeight
                            clip: true
                            Image {
                                anchors.top: parent.top
                                width: bd.width; height: bd.height
                                source: root.fileUrl(root.wallpaperFor(barGeo.sname))
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.width: bd.width
                                smooth: true
                                visible: status === Image.Ready
                            }
                        }
                        // animated wallpaper: plays behind the glass (menus, bar, Spotlight, switcher) only while "Animated wallpaper in glass" is on
                        // (root.glassVideo is "" otherwise, and then no decoder exists at all)
                        MacParts.LiveWall {
                            z: -2
                            anchors.fill: parent
                            video: root.glassVideo
                            live: true
                            paused: root.gaming || root.screenCovered[barGeo.sname] === true
                        }

                        // the desktop widgets (they sit on the desktop layer, below every window), drawn from the same
                        // content as the real ones, so the glass shows them under the live windows
                        Repeater {
                            model: (root.hub && root.hub.widgets && Quickshell.screens.length > 0 && barGeo.sname === Quickshell.screens[0].name)
                                   ? root.hub.widgets.model : null
                            delegate: Item {
                                id: mw
                                required property string wid
                                required property string wtype
                                required property string wsrc
                                required property string wstyle
                                required property string wsize
                                required property string wmode
                                required property real wx
                                required property real wy
                                z: -1
                                x: wx; y: wy
                                width: root.hub.widgets.dims(wsize)[0]
                                height: root.hub.widgets.dims(wsize)[1]
                                MacParts.WidgetVisual {
                                    anchors.fill: parent
                                    host: root.hub.widgets
                                    wtype: mw.wtype; wstyle: mw.wstyle; wsize: mw.wsize; wmode: mw.wmode; wsrc: mw.wsrc
                                    sx: mw.x; sy: mw.y
                                    sname: barGeo.sname; sw: barGeo.sw; sh: barGeo.sh
                                }
                            }
                        }

                        ListModel { id: wm }
                        Repeater {
                            id: wrep
                            model: wm
                            delegate: Item {
                                id: gw
                                required property string addr
                                required property real wx
                                required property real wy
                                required property real ww
                                required property real wh
                                required property real wz
                                required property bool gone      // window closed: capture is released first, the item is swept shortly after
                                property alias cap: sv
                                x: wx; y: wy; width: ww; height: wh; z: wz
                                readonly property var tl: { if (!root.hub || gone) return null; var t = root.hub.tlTick; return root.hub.tlFor(addr); }
                                // behind the glass that is on screen right now (popover / panel + refraction margin)?
                                readonly property bool onGlass: bd.region.width > 0 && x < bd.region.x + bd.region.width && x + width > bd.region.x
                                                                && y < bd.region.y + bd.region.height && y + height > bd.region.y
                                ScreencopyView {
                                    id: sv
                                    anchors.fill: parent
                                    // Only hold compositor screencopy handles while glass is actually visible (or Real-time glass is explicitly enabled).
                                    // Prevents constant wlr-screencopy polling from blocking Hyprland idle/direct-scanout and burning 20–35% CPU.
                                    readonly property bool glassNeeded: root.glassRealtime || (bd.hostShown && (
                                        (root.barGlass && !root.barSolidBlack && root.barEnabled)
                                        || ui.anyVisible || levelOsd.visible || spotWin.openish || swWin.visible || wpWin.visible))
                                    captureSource: (!gw.gone && glassNeeded) ? gw.tl : null
                                    // While a screen recording / screen share runs the window captures sit out (root.captureQuiet). `hush` follows it
                                    // with a random 0.6 s spread, so dozens of captures never start or stop in the same instant (that burst, with a
                                    // recorder pulling frames at the same time, is what the compositor choked on).
                                    property bool hush: root.captureQuiet
                                    property int misses: 0
                                    Connections {
                                        target: root
                                        function onCaptureQuietChanged() { hushT.interval = 20 + Math.random() * 600; hushT.restart(); }
                                    }
                                    Timer { id: hushT; onTriggered: sv.hush = root.captureQuiet }
                                    live: !gw.gone && !root.captureHeld && sv.glassNeeded && (!sv.hush || gw.onGlass)
                                    onCaptureSourceChanged: {
                                        sv.misses = 0;
                                        if (captureSource !== null && !live && !sv.hush && !root.captureHeld) firstShot.restart();
                                    }
                                    Timer {
                                        id: firstShot
                                        interval: 40
                                        onTriggered: { if (sv.captureSource !== null && !sv.live && typeof sv.captureFrame === "function") sv.captureFrame(); }
                                    }
                                    // Fallback single captures only while glass is actively visible and not live-streaming.
                                    Timer {
                                        interval: sv.misses >= 4 ? 8000 : (sv.hush ? 1500 : 400)
                                        repeat: true
                                        running: sv.glassNeeded && !root.captureHeld && !sv.live && sv.captureSource !== null
                                                 && (!sv.hush || (bd.hostShown && (ui.anyVisible || spotWin.openish || swWin.visible || wpWin.visible)))
                                        onTriggered: {
                                            sv.misses = sv.hasContent ? 0 : sv.misses + 1;
                                            if (typeof sv.captureFrame === "function") sv.captureFrame();
                                        }
                                    }
                                }
                            }
                        }

                        // take a brand-new frame of every window (after the bar changed size and the windows moved / resized)
                        function recapture() {
                            for (var q = 0; q < wrep.count; q++) {
                                var it = wrep.itemAt(q);
                                if (it && it.cap && it.cap.captureSource !== null && typeof it.cap.captureFrame === "function") it.cap.captureFrame();
                            }
                        }
                        Connections {
                            target: root
                            function onBarRelayout() { bd.sync(); bd.recapture(); }
                        }
                        function sync() {
                            var mon = null, i;
                            for (i = 0; i < root.monData.length; i++)
                                if (root.monData[i].name === barGeo.sname) mon = root.monData[i];
                            if (!mon) return;
                            var ws = [mon.activeWorkspace ? mon.activeWorkspace.id : -999];
                            if (mon.specialWorkspace && mon.specialWorkspace.id !== 0) ws.push(mon.specialWorkspace.id);
                            var zoneBottom = bd.height;
                            var want = {};
                            var cs = root.glassClients;
                            for (var c = 0; c < cs.length; c++) {
                                var cl = cs[c];
                                if (!cl.mapped || cl.hidden || cl.monitor !== mon.id || ws.indexOf(cl.workspace.id) < 0) continue;
                                var x = cl.at[0] - mon.x, y = cl.at[1] - mon.y, w = cl.size[0], h = cl.size[1];
                                if (x + w <= 0 || x >= bd.width || y + h <= 0 || y >= zoneBottom) continue;
                                var z = cl.floating ? 100 - Math.min(cl.focusHistoryID, 90) : 0;
                                want[cl.address] = { addr: cl.address, wx: x, wy: y, ww: w, wh: h, wz: z, gone: false };
                            }
                            for (var j = wm.count - 1; j >= 0; j--) {
                                var a = wm.get(j).addr;
                                if (want[a] === undefined) { if (!wm.get(j).gone) { wm.setProperty(j, "gone", true); sweep.restart(); } }
                                else { wm.set(j, want[a]); delete want[a]; }
                            }
                            for (var k in want) wm.append(want[k]);
                        }
                        // a closed window first lets go of its capture (gone → captureSource null), the item itself is removed a moment later
                        Timer {
                            id: sweep
                            interval: 600
                            onTriggered: { for (var q = wm.count - 1; q >= 0; q--) if (wm.get(q).gone) wm.remove(q); }
                        }
                        Connections {
                            target: root
                            function onGlassClientsChanged() { bd.sync(); }
                            function onMonDataChanged() { bd.sync(); }
                        }
                        Component.onCompleted: sync()
                    }
                }

                Item {
                    id: maskItem
                    x: 0; y: 0
                    width: ui.width
                    height: root.launcherOnly ? 0 : ((ui.pop !== "" && ui.pop !== "spot") ? ui.height : root.barHeight)
                }

                // Liquid Glass menu bar strip: the bar itself refracts the live backdrop (wallpaper + windows), like the popovers.
                // Settings → Menu Bar → "Liquid Glass bar". Sits under every bar item.
                LGlass {
                    id: barGlassStrip
                    visible: !root.launcherOnly && !root.barSolidBlack && root.barGlass && root.liquidActive && !(root.nativeBackdrop)
                    x: 0; y: 0
                    width: ui.width
                    height: root.barHeight
                    backdrop: ui.glassSrc
                    shaderUrl: root.glassShaderUrl
                    liquid: root.liquidActive
                    dark: root.effDark
                    bx: 0; by: 0
                    cornerR: 0
                    tint: root.effDark ? Math.max(0.85, root.glassOpacity) : root.glassOpacity * 0.6
                    thickness: root.effDark ? 10 : 16
                    strength: (root.effDark ? 0.45 : 0.9) * root.glassLiquid
                    rim: root.effDark ? 0.12 : root.glassRim
                    grain: root.glassGrain
                    blur: root.effDark ? Math.max(14, root.glassBlur) : root.glassBlur
                    debug: root.glassDebug
                    onShaderError: root.glassState = "failed"
                }

                // Pure solid black macOS notched-bar strip or smoked dark-glass scrim over barGlassStrip.
                Rectangle {
                    id: barDarkOverlay
                    visible: !root.launcherOnly && (root.barSolidBlack || (root.effDark && (barGlassStrip.visible || (!(root.barGlass && root.liquidActive) && root.barBgOpacity > 0.001))))
                    x: 0; y: 0
                    width: ui.width
                    height: root.barHeight
                    color: root.barSolidBlack
                        ? "#000000"
                        : Qt.rgba(0.06, 0.06, 0.08, barGlassStrip.visible ? Math.max(0.58, Math.min(0.76, 0.48 + root.barBgOpacity)) : 0)
                    Rectangle {
                        visible: !root.barSolidBlack
                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                        height: 1
                        color: Qt.rgba(1, 1, 1, 0.10)
                    }
                }
                // Subtle macOS concave top-left & top-right black corner curves beneath the solid black bar
                Canvas {
                    id: barCornerLeft
                    visible: !root.launcherOnly && root.barEnabled && root.barSolidBlack
                    z: 19
                    x: 0; y: root.barHeight
                    width: 10; height: 10
                    antialiasing: true
                    onVisibleChanged: if (visible) requestPaint()
                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.reset();
                        ctx.fillStyle = "#000000";
                        ctx.beginPath();
                        ctx.moveTo(0, 0);
                        ctx.lineTo(width, 0);
                        ctx.arcTo(0, 0, 0, height, width);
                        ctx.closePath();
                        ctx.fill();
                    }
                }
                Canvas {
                    id: barCornerRight
                    visible: !root.launcherOnly && root.barEnabled && root.barSolidBlack
                    z: 19
                    x: ui.width - width; y: root.barHeight
                    width: 10; height: 10
                    antialiasing: true
                    onVisibleChanged: if (visible) requestPaint()
                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.reset();
                        ctx.fillStyle = "#000000";
                        ctx.beginPath();
                        ctx.moveTo(0, 0);
                        ctx.lineTo(width, 0);
                        ctx.lineTo(width, height);
                        ctx.arcTo(width, 0, 0, 0, width);
                        ctx.closePath();
                        ctx.fill();
                    }
                }

                // click-away layer (under the popovers and the bar)
                MouseArea {
                    anchors.fill: parent
                    z: 5
                    visible: ui.pop !== "" && ui.pop !== "spot"
                    acceptedButtons: Qt.AllButtons
                    onPressed: ui.pop = ""
                }

                // Hardware-key feedback (volume / brightness): a Liquid Glass capsule at the top right, a little below the
                // menu bar like macOS Tahoe. It refracts the live backdrop through the same shader as the popovers.
                Item {
                    id: levelOsd
                    z: 1000
                    width: 256; height: 67
                    x: ui.width - width - 22
                    y: root.barHeight + 14
                    visible: !root.launcherOnly && ui.toastScreen && opacity > 0
                    opacity: root.osdVisible ? 1 : 0
                    scale: root.osdVisible ? 1 : 0.94
                    transformOrigin: Item.TopRight
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                    Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    LGlass {
                        anchors.fill: parent
                        backdrop: ui.glassSrc
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.effDark
                        bx: levelOsd.x; by: levelOsd.y
                        cornerR: height / 2
                        tint: root.glassOpacity
                        thickness: 22
                        strength: 0.8 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: root.glassBlur
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                        rimTint: 1
                        ringW: 1.4
                    }
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        cornerR: height / 2
                        dark: root.effDark
                        tint: root.menuBorderColor
                    }
                    Glyph {
                        x: 20; anchors.verticalCenter: parent.verticalCenter
                        width: 24; height: 24
                        kind: root.osdKind === "brightness" ? "sun" : "speaker"
                        level: root.osdKind === "brightness" ? 3 : (root.osdValue < 0.34 ? 1 : (root.osdValue < 0.67 ? 2 : 3))
                        color: "white"
                    }
                    // segmented level bar: bright segments are filled, the rest are dim
                    Row {
                        id: osdBar
                        x: 62; anchors.verticalCenter: parent.verticalCenter
                        readonly property int n: 22
                        readonly property real segW: (levelOsd.width - 62 - 24 - (n - 1) * 3) / n
                        spacing: 3
                        Repeater {
                            model: osdBar.n
                            Rectangle {
                                required property int index
                                width: osdBar.segW; height: 4; radius: 2
                                color: "white"
                                // partial last segment fades proportionally
                                opacity: Math.max(0.28, Math.min(1, root.osdValue * osdBar.n - index) * 0.95)
                                Behavior on opacity { NumberAnimation { duration: 90 } }
                            }
                        }
                    }
                }
                // ═════════ the bar itself ═════════
                Rectangle {
                    id: barBg
                    visible: !root.launcherOnly && root.barEnabled
                    z: 20
                    x: 0; y: 0
                    width: ui.width
                    height: root.barHeight
                    color: "transparent"      // Tahoe: the bar is fully clear, no fill and no border on any side
                    MouseArea { anchors.fill: parent; onClicked: ui.pop = "" }

                    Row {
                        id: leftRow
                        x: 12
                        height: 28
                        anchors.verticalCenter: parent.verticalCenter
                        transformOrigin: Item.Left
                        scale: root.barWidgetScale
                        readonly property real maxLogicalWidth: wsRow.visible
                            ? Math.max(120, (wsRow.x - x - 14) / Math.max(0.5, root.barWidgetScale))
                            : Math.max(200, (ui.width * 0.62) / Math.max(0.5, root.barWidgetScale))
                        Repeater {
                            model: root.menuTitles.filter(function (item) {
                                return item.id === "apple" ? root.barWidgetEnabled("appleMenu") : root.barWidgetEnabled("appMenus");
                            })
                            delegate: Item {
                                id: mt
                                required property var modelData
                                readonly property bool open: ui.pop === modelData.id
                                readonly property bool activeApp: modelData.id === "app"
                                width: modelData.id === "apple" ? 28 : tl.implicitWidth + 18
                                height: 28
                                visible: modelData.id === "apple" || modelData.id === "app" || (x + width <= leftRow.maxLogicalWidth)
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width - 2
                                    height: parent.height - 6
                                    radius: 6
                                    color: mt.open ? bpal.hover : "transparent"
                                }
                                Glyph {
                                    visible: mt.modelData.id === "apple" && root.effectiveLogoMode === "arch"
                                    anchors.centerIn: parent
                                    width: 15; height: 15
                                    kind: "arch"
                                    color: bpal.fg
                                }
                                Item {
                                    visible: mt.modelData.id === "apple" && root.effectiveLogoMode === "distro" && !root.useNixosLogo
                                    anchors.centerIn: parent
                                    width: 20; height: 20
                                    // Keep the icon's alpha mask, not its coloured pixels.
                                    Image {
                                        id: distroLogoImage
                                        anchors.fill: parent
                                        visible: false
                                        source: Quickshell.iconPath(root.distroIcon, true)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        sourceSize: Qt.size(64, 64)
                                    }
                                    MultiEffect {
                                        anchors.fill: parent
                                        source: distroLogoImage
                                        visible: distroLogoImage.status === Image.Ready
                                        colorization: 1.0
                                        colorizationColor: bpal.fg
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        visible: distroLogoImage.status !== Image.Ready
                                        text: root.distroFallback
                                        color: bpal.fg
                                        font.pixelSize: 18
                                        font.bold: true
                                    }
                                }
                                Image {
                                    visible: mt.modelData.id === "apple" && root.useNixosLogo
                                    anchors.centerIn: parent
                                    width: 18; height: 18
                                    source: !root.barTextDark ? Qt.resolvedUrl("nixos-logo-white.svg") : Qt.resolvedUrl("nixos-logo-black.svg")
                                    sourceSize: Qt.size(128, 128)
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    mipmap: true
                                }
                                Image {
                                    visible: mt.modelData.id === "apple" && root.effectiveLogoMode === "apple"
                                    anchors.centerIn: parent
                                    width: 15; height: 15
                                    source: !root.barTextDark ? Qt.resolvedUrl("apple-logo-white.svg") : Qt.resolvedUrl("apple-logo-black.svg")
                                    sourceSize: Qt.size(128, 160)
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    mipmap: true
                                }
                                Image {
                                    id: customBarLogo
                                    visible: mt.modelData.id === "apple" && root.barLogoMode === "custom" && root.barCustomLogoUrl !== ""
                                    anchors.centerIn: parent
                                    width: 17; height: 17
                                    source: root.barCustomLogoUrl
                                    sourceSize: Qt.size(64, 64)
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    mipmap: true
                                }
                                Glyph {
                                    visible: mt.modelData.id === "apple" && root.barLogoMode === "custom"
                                             && (root.barCustomLogoUrl === "" || customBarLogo.status === Image.Error)
                                    anchors.centerIn: parent
                                    width: 15; height: 15
                                    kind: "arch"
                                    color: bpal.fg
                                }
                                Text {
                                    id: tl
                                    readonly property int labelWeight: mt.activeApp ? Font.Bold : Font.Medium
                                    visible: mt.modelData.id !== "apple"
                                    anchors.centerIn: parent
                                    text: I18n.tr(mt.modelData.label)
                                    color: bpal.fg
                                    font.family: root.fontForWeight(tl.labelWeight, root.fontFamily)
                                    font.pixelSize: 13
                                    font.weight: tl.labelWeight
                                    font.letterSpacing: mt.activeApp ? -0.1 : -0.05
                                    font.hintingPreference: Font.PreferNoHinting
                                    font.kerning: true
                                    renderType: Text.QtRendering
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: ui.openPop(mt.modelData.id, mt.mapToItem(ui, 0, 0).x)
                                    onEntered: ui.hoverPop(mt.modelData.id, mt.mapToItem(ui, 0, 0).x)
                                }
                            }
                        }
                    }

                    // ── centre: workspaces (minimal, text only) ──
                    Row {
                        id: wsRow
                        visible: root.barWidgetEnabled("workspaces")
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        height: 28
                        transformOrigin: Item.Center
                        scale: root.barWidgetScale
                        spacing: 0
                        readonly property var mon: macWm.monitorFor(perScreen.modelData)
                        readonly property int activeId: mon && mon.activeWorkspace ? mon.activeWorkspace.id : (macWm.focusedWorkspace ? macWm.focusedWorkspace.id : -1)
                        Repeater {
                            model: root.wsIds
                            delegate: Item {
                                id: wsi
                                required property var modelData
                                readonly property bool cur: wsRow.activeId === modelData
                                readonly property bool busy: root.wsOccupied(modelData)
                                width: 22; height: 28
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width - 2
                                    height: parent.height - 6
                                    radius: 6
                                    color: wsi.cur ? bpal.hover : "transparent"
                                    opacity: wsi.cur || wsMa.containsMouse ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 140 } }
                                }
                                Text {
                                    anchors.centerIn: parent
                                    text: "" + wsi.modelData
                                    color: wsi.cur ? bpal.fg : (wsi.busy ? bpal.fg2 : bpal.fg3)
                                    font.family: root.fontForWeight(wsi.cur ? Font.DemiBold : Font.Normal, bpal.fam)
                                    font.pixelSize: 13
                                    font.weight: wsi.cur ? Font.DemiBold : Font.Normal
                                    Behavior on color { ColorAnimation { duration: 140 } }
                                }
                                MouseArea {
                                    id: wsMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: { ui.pop = ""; root.hlWorkspace("" + wsi.modelData); }
                                }
                            }
                        }
                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => root.hlWorkspace(event.angleDelta.y > 0 ? "e-1" : "e+1")
                        }
                    }

                    // ── right: media, keep awake, screen share pill, tray, status items, control center, clock, privacy dot ──
                    Row {
                        id: rightRow
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        height: 28
                        transformOrigin: Item.Right
                        scale: root.barWidgetScale
                        spacing: 1

                        // Now Playing quick icon (opens Control Center directly to the Now Playing page)
                        Item {
                            id: npBtn
                            visible: root.barWidgetEnabled("nowplaying")
                            width: visible ? 26 : 0; height: 28
                            readonly property bool playing: !!root.player && root.player.isPlaying
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: (ui.pop === "cc" && ui.ccPage === "media") || npMa.containsMouse ? bpal.hover : "transparent"
                            }
                            Glyph {
                                anchors.centerIn: parent
                                width: 15; height: 15
                                kind: "playcircle"
                                color: npBtn.playing ? bpal.fg : (root.player ? bpal.fg : bpal.fg2)
                            }
                            MouseArea {
                                id: npMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: {
                                    if (ui.pop === "cc" && ui.ccPage === "media") {
                                        ui.pop = "";
                                    } else if (ui.pop === "cc") {
                                        ui.ccPage = "media";
                                    } else {
                                        ui.openPop("cc", 0);
                                        ui.ccPage = "media";
                                    }
                                }
                            }
                        }

                        // Keep Awake (Amphetamine-style coffee cup toggle)
                        Item {
                            id: awakeBtn
                            visible: root.barWidgetEnabled("keepAwake")
                            width: visible ? 26 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: awakeMa.containsMouse ? bpal.hover : "transparent"
                            }
                            Glyph {
                                anchors.centerIn: parent
                                width: 16; height: 16
                                kind: "coffee_solid"
                                color: root.keepAwake ? bpal.fg : bpal.fg2
                                opacity: root.keepAwake ? 1.0 : 0.85
                            }
                            MouseArea {
                                id: awakeMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: {
                                    root.keepAwake = !root.keepAwake;
                                    root.saveTimer.restart();
                                }
                            }
                        }

                        // Active Screen Sharing / Screen Recording pill (macOS indigo/purple badge)
                        Item {
                            id: sharePillBtn
                            readonly property bool active: root.barWidgetEnabled("privacy") && (root.recording || root.privacy.share.length > 0)
                            visible: active
                            width: active ? 42 : 0; height: 28
                            Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                            Rectangle {
                                anchors.centerIn: parent
                                width: 34; height: 20; radius: 10
                                color: sharePillMa.containsMouse ? "#7E8BF8" : "#6E7BF2"
                                Glyph {
                                    anchors.centerIn: parent
                                    width: 14; height: 14
                                    kind: "screenshare"
                                    color: "#FFFFFF"
                                }
                            }
                            MouseArea {
                                id: sharePillMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: {
                                    if (root.recording) root.toggleRecording();
                                    else ui.openPop("cc", 0);
                                }
                            }
                        }

                        // Optional tray collapser (Ice / Bartender style)
                        Item {
                            id: trayToggleBtn
                            visible: root.barWidgetEnabled("trayToggle") && root.showTray
                            width: visible ? 22 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: trayToggleMa.containsMouse ? bpal.hover : "transparent"
                            }
                            Glyph {
                                anchors.centerIn: parent
                                width: 11; height: 11
                                kind: root.trayCollapsed ? "chevL" : "chevR"
                                color: bpal.fg2
                            }
                            MouseArea {
                                id: trayToggleMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: { root.trayCollapsed = !root.trayCollapsed; root.saveTimer.restart(); }
                            }
                        }

                        // tray: rendered from the daemon-owned frame (shell.services Tray) instead
                        // of Quickshell's own SystemTray. Closed apps disappear from the frame, so
                        // icons no longer pile up in the bar, and a restarted app can reappear.
                        Repeater {
                            model: (root.showTray && !root.trayCollapsed) ? Shell.Tray.items : null
                            delegate: Item {
                                id: tray
                                required property var modelData
                                readonly property bool shown: root.trayItemVisible(modelData)
                                readonly property bool isSym: root.isSymbolicTray(modelData)
                                visible: shown
                                width: shown ? 25 : 0; height: 28

                                function iconSource(item) {
                                    if (item.iconPath)
                                        return item.iconPath.indexOf("/") === 0 ? "file://" + item.iconPath : item.iconPath;
                                    return Quickshell.iconPath(item.iconName || "application-x-executable-symbolic", true);
                                }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width - 2
                                    height: parent.height - 6
                                    radius: 6
                                    color: trayArea.containsMouse ? bpal.hover : "transparent"
                                }
                                Image {
                                    id: trayImg
                                    anchors.centerIn: parent
                                    width: 15; height: 15
                                    visible: !root.trayMonochrome
                                    source: tray.iconSource(tray.modelData)
                                    sourceSize: Qt.size(32, 32)
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    asynchronous: true
                                }
                                MultiEffect {
                                    anchors.fill: trayImg
                                    source: trayImg
                                    visible: root.trayMonochrome && trayImg.status === Image.Ready
                                    saturation: -1.0
                                    brightness: tray.isSym ? (bpal.dark ? 1.0 : -1.0) : (bpal.dark ? 0.22 : -0.22)
                                    contrast: tray.isSym ? 0.0 : 0.16
                                    colorization: tray.isSym ? 1.0 : (bpal.dark ? 0.40 : 0.0)
                                    colorizationColor: bpal.fg
                                }
                                MouseArea {
                                    id: trayArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: mouse => {
                                        var item = tray.modelData;
                                        var pt = tray.mapToGlobal(0, tray.height);
                                        if (mouse.button === Qt.RightButton || item.itemIsMenu) {
                                            if (item.menu)
                                                trayMenu.openFor(item, tray);
                                            else
                                                Shell.Tray.contextMenu(item.service, Math.round(pt.x), Math.round(pt.y));
                                        } else {
                                            Shell.Tray.activate(item.service, Math.round(pt.x), Math.round(pt.y));
                                        }
                                    }
                                    onWheel: wheel => Shell.Tray.scroll(tray.modelData.service, wheel.angleDelta.y, "vertical")
                                }
                            }
                        }

                        // Fast User Switching / Profile silhouette
                        Item {
                            id: userBtn
                            visible: root.barWidgetEnabled("user")
                            width: visible ? 25 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "user" || userMa.containsMouse ? bpal.hover : "transparent"
                            }
                            Glyph { anchors.centerIn: parent; width: 15; height: 15; kind: "user"; color: bpal.fg }
                            MouseArea {
                                id: userMa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: ui.openPop("user", userBtn.mapToItem(ui, 0, 0).x)
                            }
                        }

                        // Bluetooth has its own optional widget; it remains visible when the radio is off.
                        Item {
                            id: btBtn
                            visible: root.barWidgetEnabled("bluetooth")
                            width: root.barWidgetEnabled("bluetooth") ? 26 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "bt" ? bpal.hover : "transparent"
                            }
                            Glyph { anchors.centerIn: parent; width: 15; height: 15; kind: "bluetooth"; color: root.btOn && root.btConnected > 0 ? bpal.fg : bpal.fg2 }
                            MouseArea { anchors.fill: parent; onClicked: ui.openPop("bt", btBtn.mapToItem(ui, 0, 0).x) }
                        }
                        // volume (opens a popover with just the volume slider)
                        Item {
                            id: volBtn
                            visible: root.barWidgetEnabled("volume")
                            width: root.barWidgetEnabled("volume") ? 28 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "vol" ? bpal.hover : "transparent"
                            }
                            Glyph { anchors.centerIn: parent; width: 16; height: 16; kind: "speaker"; level: root.volLevel; color: bpal.fg }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: ui.openPop("vol", volBtn.mapToItem(ui, 0, 0).x + volBtn.width / 2)
                                onWheel: wheel => root.setVolume(root.volume + (wheel.angleDelta.y > 0 ? 0.03 : -0.03))
                            }
                        }
                        // keyboard layout: click = next layout, right-click = pick from a list, scroll = cycle
                        Item {
                            id: kbBtn
                            visible: root.barWidgetEnabled("keyboard") && root.kbLayouts.length !== 1
                            width: root.barWidgetEnabled("keyboard") && root.kbLayouts.length !== 1 ? 34 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: (ui.pop === "kb" || kbMouse.containsMouse) ? bpal.hover : "transparent"
                            }
                            Text {
                                anchors.centerIn: parent
                                text: root.keyboardLayout
                                color: bpal.fg
                                font.family: root.fontForWeight(Font.DemiBold, bpal.fam); font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                            MouseArea {
                                id: kbMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: mouse => {
                                    if (mouse.button === Qt.RightButton) ui.openPop("kb", kbBtn.mapToItem(ui, 0, 0).x + kbBtn.width / 2);
                                    else root.cycleKeyboardLayout(1);
                                }
                                onWheel: wheel => root.cycleKeyboardLayout(wheel.angleDelta.y > 0 ? -1 : 1)
                            }
                        }
                        // battery
                        Item {
                            id: batBtn
                            visible: root.hasBattery
                            width: root.hasBattery ? batRow.width + 14 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "bat" ? bpal.hover : "transparent"
                            }
                            Row {
                                id: batRow
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    visible: root.showBatteryPercent
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.batPct + "%"
                                    color: bpal.fg
                                    font.family: root.fontForWeight(Font.Normal, bpal.fam); font.pixelSize: 12
                                }
                                Item {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 24; height: 12
                                    Rectangle {
                                        id: bbody
                                        width: 21; height: 12; radius: 3.5
                                        color: "transparent"
                                        border.width: 1.15
                                        border.color: root.charging ? bpal.fg : bpal.fg2
                                        Rectangle {
                                            x: 1.5; y: 1.5
                                            width: Math.max(2, (parent.width - 3) * Math.min(1, root.batPct / 100))
                                            height: parent.height - 3
                                            radius: 2
                                            color: root.batPct <= 15 && !root.charging ? "#FF453A" : bpal.fg
                                        }
                                    }
                                    Rectangle { x: 22; y: 4; width: 2; height: 4; radius: 1; color: root.charging ? bpal.fg : bpal.fg2 }
                                    Glyph {
                                        visible: root.charging
                                        anchors.centerIn: bbody
                                        width: 10; height: 10
                                        kind: "bolt"
                                        color: root.barSolidBlack ? "#000000" : (bpal.dark ? "#111111" : "#ffffff")
                                    }
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: ui.openPop("bat", batBtn.mapToItem(ui, 0, 0).x + batBtn.width / 2)
                            }
                        }
                        // notification system (bell)
                        Item {
                            id: bellBtn
                            visible: root.barWidgetEnabled("notifications")
                            width: root.barWidgetEnabled("notifications") ? 28 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "notif" ? bpal.hover : "transparent"
                            }
                            Glyph { anchors.centerIn: parent; width: 16; height: 16; kind: "bell"; color: root.notifDnd ? bpal.fg2 : bpal.fg }
                            Rectangle {
                                visible: root.notifUnread > 0 && !root.notifDnd
                                x: parent.width / 2 + 2; y: parent.height / 2 - 8
                                width: 7; height: 7; radius: 3.5
                                color: "#FF453A"
                            }
                            MouseArea { anchors.fill: parent; onClicked: ui.openPop("notif", bellBtn.mapToItem(ui, 0, 0).x) }
                        }
                        // wifi
                        Item {
                            id: wifiBtn
                            visible: root.barWidgetEnabled("wifi")
                            width: root.barWidgetEnabled("wifi") ? 28 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "wifi" ? bpal.hover : "transparent"
                            }
                            Glyph { anchors.centerIn: parent; width: 16; height: 16; kind: root.showEthernet ? "ethernet" : "wifi"; level: root.wifiOn ? (root.wifiLevel || 1) : 3; flag: !root.wifiOn && !root.showEthernet; color: (root.wifiOn || root.showEthernet) ? bpal.fg : bpal.fg2 }
                            MouseArea { anchors.fill: parent; onClicked: ui.openPop("wifi", wifiBtn.mapToItem(ui, 0, 0).x) }
                        }
                        // search
                        Item {
                            visible: root.showSearch
                            width: root.showSearch ? 28 : 0; height: 28
                            Glyph { anchors.centerIn: parent; width: 15; height: 15; kind: "search"; color: bpal.fg }
                            MouseArea { anchors.fill: parent; onClicked: { ui.pop = ""; root.search(); } }
                        }
                        // control center
                        Item {
                            id: ccBtn
                            visible: root.ccEnabled && root.barWidgetEnabled("controlCenter")
                            width: visible ? 28 : 0; height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "cc" ? bpal.hover : "transparent"
                            }
                            Glyph { anchors.centerIn: parent; width: 15; height: 15; kind: "cc"; color: bpal.fg }
                            MouseArea { anchors.fill: parent; onClicked: ui.openPop("cc", 0) }
                        }
                        // clock
                        Item {
                            id: clockBtn
                            visible: root.barWidgetEnabled("clock")
                            width: root.barWidgetEnabled("clock") ? clockText.implicitWidth + 14 : 0
                            height: 28
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width - 2; height: parent.height - 6; radius: 6
                                color: ui.pop === "cal" ? bpal.hover : "transparent"
                            }
                            Text {
                                id: clockText
                                anchors.centerIn: parent
                                text: root.clockText
                                color: bpal.fg
                                font.family: root.fontForWeight(Font.Medium, root.fontFamily)
                                font.pixelSize: 13
                                font.weight: Font.Medium
                                font.letterSpacing: -0.05
                                font.hintingPreference: Font.PreferNoHinting
                                font.kerning: true
                                renderType: Text.QtRendering
                                verticalAlignment: Text.AlignVCenter
                                anchors.verticalCenterOffset: 0.5
                            }
                            MouseArea { anchors.fill: parent; onClicked: ui.openPop("cal", 0) }
                        }
                        // macOS privacy indicator dot(s) to the right of the clock (green = camera, orange = microphone)
                        Item {
                            id: privacyTrail
                            readonly property var trailDots: {
                                var a = [];
                                if (root.privacy.mic.length > 0) a.push("#FF9F0A");
                                if (root.privacy.cam.length > 0) a.push("#30D158");
                                return a;
                            }
                            readonly property bool shown: root.barWidgetEnabled("privacy") && trailDots.length > 0
                            visible: shown
                            width: shown ? privacyDotsRow.implicitWidth + 6 : 0
                            height: 28
                            Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                            Row {
                                id: privacyDotsRow
                                anchors.centerIn: parent
                                spacing: 3
                                Repeater {
                                    model: privacyTrail.trailDots
                                    delegate: Rectangle {
                                        required property string modelData
                                        width: 6; height: 6; radius: 3
                                        color: modelData
                                    }
                                }
                            }
                            MouseArea { anchors.fill: parent; onClicked: ui.openPop("cc", 0) }
                        }
                    }
                }

                Item {
                    id: volPop
                    z: 10
                    // same morph as the Wi-Fi popover, growing out of the speaker icon (menuX is the icon's centre here)
    readonly property real ps: root.barPopupScale
                    readonly property real fullW: 330
                    readonly property real fullH: Math.min(volCol.height + 28, ui.height - root.barHeight - 40)
                    // the rectangle it grows from (the bar icon, in screen px) and the one it grows into
                    readonly property real srcW: 26
                    readonly property real srcH: 22
                    readonly property real srcX: ui.menuX - 13
                    readonly property real srcY: Math.max(0, (root.barHeight - srcH) / 2)
                    readonly property real dstX: Math.max(6, Math.min(ui.width - fullW * ps - 8, ui.menuX - fullW * ps / 2))
                    readonly property real dstY: root.barHeight + 6

                    readonly property bool opening: ui.pop === "vol"
                    property real openT: opening ? 1 : 0
                    Behavior on openT {
                        NumberAnimation {
                            duration: volPop.opening ? 520 : 220
                            easing.type: volPop.opening ? Easing.OutBack : Easing.InOutCubic
                            easing.overshoot: 0.7
                        }
                    }
                    readonly property real t: Math.max(0, Math.min(1, openT))
                    readonly property real contentT: Math.max(0, Math.min(1, (openT - 0.28) / 0.55))

                    width: (srcW + (fullW * ps - srcW) * openT) / ps
                    height: (srcH + (fullH * ps - srcH) * openT) / ps
                    x: srcX + (dstX - srcX) * openT
                    y: srcY + (dstY - srcY) * openT
                    opacity: Math.min(1, t * 4)
                    visible: openT > 0.002
                    scale: ps
                    transformOrigin: Item.TopLeft

                    // morph blur: only exists while the animation runs, so the open panel is drawn directly (crisp text)
                    readonly property real blurAmt: Math.pow(1 - t, 1.3)
                    readonly property bool morphing: openT > 0.002 && Math.abs(openT - 1) > 0.002
                    layer.enabled: morphing
                    layer.smooth: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blurMax: 48
                        blur: volPop.blurAmt * 0.9
                        autoPaddingEnabled: true
                    }

                    PopGlassCtx { id: volPopGlass; pop: volPop; frame: ui; source: ui.glassSrc; fullW: volPop.fullW; fullH: volPop.fullH }
                    GGlass { anchors.fill: parent; gx: volPopGlass.ctx; cornerR: Math.min(26, 8 + 18 * volPop.t); thickness: 22; shadowAmt: 0; flatInner: 1 }
                    MacParts.MenuBorder { z: 2; anchors.fill: parent; cornerR: Math.min(26, 8 + 18 * volPop.t); dark: volPopGlass.ctx.dark; tint: volPopGlass.ctx.borderTint; amount: 1 }   // same border as the top-bar menus
                    MouseArea { anchors.fill: parent }      // clicks inside don't close the popover

                    Item {
                        anchors.fill: parent
                        anchors.margins: 1
                        clip: true
                    Item {
                        id: volBody
                        x: -1; y: -1 + 10 * (1 - volPop.contentT)
                        width: volPop.fullW; height: volPop.fullH
                        opacity: volPop.contentT
                    Flickable {
                        id: volFlick
                        x: 0; y: 14
                        width: parent.width
                        height: parent.height - 28
                        contentWidth: width
                        contentHeight: volCol.height
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        Column {
                            id: volCol
                            x: 14
                            width: volFlick.width - 28
                            spacing: 3

                            Text { x: 4; text: I18n.tr("Output"); color: pal.fg2; font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 12; font.weight: Font.DemiBold; bottomPadding: 3 }
                            Item {
                                width: parent.width; height: 32
                                CCSlider {
                                    t: pal; gx: volPopGlass.ctx
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width
                                    value: root.muted ? 0 : root.volume
                                    leftKind: "speaker"; leftLevel: root.volLevel
                                    rightKind: "speaker"; rightLevel: 3
                                    onMoved: v => root.setVolume(v)
                                }
                                MouseArea { width: 28; height: parent.height; onClicked: root.toggleMute() }     // the left speaker icon mutes
                            }
                            Repeater {
                                model: root.audioOutputs
                                delegate: AudioRow {
                                    required property var modelData
                                    t: pal
                                    readonly property var parts: root.audioSplit(modelData.description || modelData.name)
                                    title: parts[0]
                                    sub: parts[1]
                                    kind: root.audioKind(modelData, true)
                                    selected: root.sink !== null && root.sink !== undefined && root.sink.id === modelData.id
                                    onClicked: root.chooseAudio(modelData)
                                }
                            }
                            Text { visible: root.audioOutputs.length === 0; x: 4; text: I18n.tr("No output devices"); color: pal.fg2; font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 12; topPadding: 4; bottomPadding: 4 }
                            Item { width: 1; height: 5 }
                            Text { x: 4; text: I18n.tr("Apps"); color: pal.fg2; font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 12; font.weight: Font.DemiBold; bottomPadding: 2 }
                            Repeater {
                                model: root.appAudioKeys
                                delegate: Item {
                                    id: appRow
                                    required property string modelData
                                    readonly property var app: root.appByKey(modelData)
                                    // while dragging, the knob follows the pointer instead of waiting for the next volume update
                                    property bool dragging: false
                                    property real dragV: 0
                                    readonly property real vol: dragging ? dragV : (app ? app.volume : 0)
                                    Timer { id: dragEnd; interval: 500; onTriggered: appRow.dragging = false }
                                    visible: app !== null
                                    width: volCol.width - 28; height: app ? 54 : 0
                                    Text {
                                        x: 4; y: 0; width: parent.width - 8
                                        text: (appRow.app ? appRow.app.name : "") + "  ·  " + Math.round(appRow.vol * 100) + "%"
                                        color: pal.fg; elide: Text.ElideRight
                                        font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 12
                                    }
                                    CCSlider {
                                        t: pal; gx: volPopGlass.ctx; x: 0; y: 20; width: parent.width
                                        value: appRow.vol
                                        leftKind: "speaker"; leftLevel: appRow.vol < 0.34 ? 1 : (appRow.vol < 0.67 ? 2 : 3)
                                        rightKind: "speaker"; rightLevel: 3
                                        onMoved: v => {
                                            appRow.dragV = v; appRow.dragging = true; dragEnd.restart();
                                            root.setAppVolume(appRow.app, v);
                                        }
                                    }
                                }
                            }
                            Text { visible: root.appAudioKeys.length === 0; x: 4; text: I18n.tr("No apps are playing audio"); color: pal.fg2; font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 11; topPadding: 2; bottomPadding: 4 }
                            Item { width: 1; height: 5 }
                            Rectangle { width: parent.width; height: 1; color: pal.sep }
                            Item { width: 1; height: 5 }
                            Item {
                                width: parent.width; height: 32
                                Text { x: 4; anchors.verticalCenter: parent.verticalCenter; text: I18n.tr("Input"); color: pal.fg2; font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 12; font.weight: Font.DemiBold }
                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 30; height: 30; radius: 15
                                    color: root.micMuted ? pal.btnOff : pal.accent
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                    Glyph { anchors.centerIn: parent; width: 16; height: 16; kind: "mic"; flag: root.micMuted; color: root.micMuted ? pal.fg : "white" }
                                    MouseArea { anchors.fill: parent; onClicked: root.toggleMicMute() }
                                }
                            }
                            Item {
                                width: parent.width; height: 32
                                CCSlider {
                                    t: pal; gx: volPopGlass.ctx
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width
                                    value: root.micMuted ? 0 : root.micVolume
                                    leftKind: "mic"; rightKind: "mic"
                                    onMoved: v => root.setMicVolume(v)
                                }
                            }
                            Repeater {
                                model: root.audioInputs
                                delegate: AudioRow {
                                    required property var modelData
                                    t: pal
                                    readonly property var parts: root.audioSplit(modelData.description || modelData.name)
                                    title: parts[0]
                                    sub: parts[1]
                                    kind: "mic"
                                    selected: root.micSource !== null && root.micSource !== undefined && root.micSource.id === modelData.id
                                    onClicked: root.chooseAudio(modelData)
                                }
                            }
                            Text { visible: root.audioInputs.length === 0; x: 4; text: I18n.tr("No input devices"); color: pal.fg2; font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 12; topPadding: 4; bottomPadding: 4 }
                        }
                    }
                    }
                    }
                }

                // ═════════ keyboard layout popover (right-click the layout label) ═════════
                Item {
                    id: kbPop
                    z: 10
                    width: 250
                    height: kbCol.height + 16
                    x: Math.max(6, Math.min(ui.width - width * root.barPopupScale - 8, ui.menuX - width / 2))
                    y: root.barHeight + 6
                    opacity: ui.pop === "kb" ? 1 : 0
                    visible: opacity > 0
                    scale: root.barPopupScale * (ui.pop === "kb" ? 1 : 0.96)
                    transformOrigin: Item.Top
                    Behavior on opacity { NumberAnimation { duration: 110 } }
                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    LGlass {
                        anchors.fill: parent
                        backdrop: ui.glassSrc
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.effDark
                        bx: kbPop.x; by: kbPop.y
                        cornerR: 22
                        tint: root.glassOpacity
                        thickness: 22
                        strength: 0.55 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: 42
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                        rimTint: 1
                        ringW: 1.4
                    }
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        cornerR: 22
                        dark: root.effDark
                        tint: root.menuBorderColor
                    }
                    MouseArea { anchors.fill: parent }
                    Column {
                        id: kbCol
                        x: 8; y: 8
                        width: parent.width - 16
                        Repeater {
                            model: root.kbLayouts
                            delegate: Item {
                                id: kr
                                required property var modelData
                                required property int index
                                width: parent.width; height: 40
                                Rectangle { anchors.fill: parent; radius: 12; color: pal.hover; opacity: krMa.containsMouse ? 1 : 0 }
                                Text {
                                    x: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 84
                                    elide: Text.ElideRight
                                    text: kr.modelData.name
                                    color: pal.fg
                                    font.family: root.fontForWeight(kr.index === root.kbIndex ? Font.DemiBold : Font.Normal, pal.fam); font.pixelSize: 13
                                    font.weight: kr.index === root.kbIndex ? Font.DemiBold : Font.Normal
                                }
                                Text {
                                    anchors.right: parent.right; anchors.rightMargin: 40
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: kr.modelData.code.toUpperCase()
                                    color: pal.fg2
                                    font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 11
                                }
                                Glyph {
                                    visible: kr.index === root.kbIndex
                                    anchors.right: parent.right; anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 16; height: 16
                                    kind: "check"; color: pal.fg
                                }
                                MouseArea { id: krMa; anchors.fill: parent; hoverEnabled: true; onClicked: { root.switchKeyboardLayout(kr.index); ui.pop = ""; } }
                            }
                        }
                    }
                }

                // ═════════ AirDrop discrete Liquid Glass incoming modal ═════════
                Item {
                    id: airdropModalMask
                    x: airdropModal.x; y: airdropModal.y
                    width: (!root.launcherOnly && ui.toastScreen && root.airdropIncoming !== null) ? airdropModal.width : 0
                    height: (!root.launcherOnly && ui.toastScreen && root.airdropIncoming !== null) ? airdropModal.height : 0
                }
                Item {
                    id: airdropModal
                    z: 20
                    width: 344
                    x: ui.width - width - 12
                    y: root.barHeight + 10
                    readonly property bool shown: !root.launcherOnly && ui.toastScreen && root.airdropIncoming !== null
                    height: shown ? adModalCol.height + 28 : 0
                    visible: opacity > 0.01
                    opacity: shown ? 1 : 0
                    scale: shown ? 1 : 0.94
                    transformOrigin: Item.TopRight
                    Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutBack; easing.overshoot: 1.4 } }

                    LGlass {
                        anchors.fill: parent
                        backdrop: ui.glassSrc
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.effDark
                        bx: airdropModal.x; by: airdropModal.y
                        cornerR: 22
                        tint: root.glassOpacity
                        thickness: 22
                        strength: 0.85 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: 38
                        debug: root.glassDebug
                        rimTint: 1
                        ringW: 0
                        shadowAmt: 0.42
                    }
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        cornerR: 22
                        dark: root.effDark
                        tint: root.menuBorderColor
                        amount: 1
                    }

                    Column {
                        id: adModalCol
                        z: 3
                        x: 14; y: 14
                        width: parent.width - 28
                        spacing: 10
                        readonly property string mode: (root.airdropIncoming && root.airdropIncoming.kind) || "files"
                        readonly property bool textIsUrl: mode === "text" && /^https?:\/\/\S+$/i.test(String((root.airdropIncoming && root.airdropIncoming.text) || "").trim())
                        readonly property bool showThirdBtn: mode === "files" || textIsUrl || (mode === "text" && !root.isAirdropTrusted(root.airdropIncoming && root.airdropIncoming.sender))

                        HoverHandler {
                            onHoveredChanged: {
                                if (adModalCol.mode !== "saved") return;
                                if (hovered) airdropSavedHideT.stop();
                                else airdropSavedHideT.restart();
                            }
                        }

                        Item {
                            width: parent.width
                            height: adHeadRow.implicitHeight
                            Row {
                                id: adHeadRow
                                width: parent.width
                                spacing: 10
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 36; height: 36; radius: 18
                                    color: adModalCol.mode === "saved" ? "#30D158" : "#007AFF"
                                    Glyph {
                                        anchors.centerIn: parent; width: 18; height: 18
                                        kind: adModalCol.mode === "saved" ? "check" : "airdrop"
                                        color: "white"
                                    }
                                }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 46
                                    spacing: 1
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: adModalCol.mode === "saved"
                                            ? (I18n.tr("Saved to Downloads") + " \u00B7 " + ((root.airdropIncoming && root.airdropIncoming.sender) || ""))
                                            : (I18n.tr("AirDrop") + " \u00B7 " + ((root.airdropIncoming && root.airdropIncoming.sender) || ""))
                                        color: root.effDark ? "#FFFFFF" : "#111111"
                                        font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 13; font.weight: Font.DemiBold
                                    }
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: {
                                            var inc = root.airdropIncoming;
                                            if (!inc) return "";
                                            if (inc.kind === "saved") {
                                                var n = inc.fileCount || 1;
                                                var s = inc.sizeDisplay ? (" \u00B7 " + inc.sizeDisplay) : "";
                                                return n + (n === 1 ? I18n.tr(" file received") : I18n.tr(" files received")) + s + I18n.tr(" \u00B7 Click to reveal");
                                            }
                                            if (inc.kind === "text") return I18n.tr("Sent plain text");
                                            var fc = inc.fileCount || 1;
                                            var sz = inc.totalSizeDisplay ? (" \u00B7 " + inc.totalSizeDisplay) : "";
                                            return I18n.tr("Wants to send ") + fc + (fc === 1 ? I18n.tr(" file") : I18n.tr(" files")) + sz;
                                        }
                                        color: root.effDark ? Qt.rgba(1, 1, 1, 0.72) : Qt.rgba(0, 0, 0, 0.65)
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 11
                                    }
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                enabled: adModalCol.mode === "saved"
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.revealAirdropSaved()
                            }
                        }

                        // Preview of incoming files, plain text, or saved file name(s)
                        Rectangle {
                            width: parent.width
                            height: adPrevTxt.implicitHeight + 12
                            radius: 10
                            color: root.effDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.06)
                            Text {
                                id: adPrevTxt
                                x: 10; y: 6
                                width: parent.width - 20
                                maximumLineCount: adModalCol.mode === "text" ? 6 : 3
                                elide: Text.ElideRight
                                wrapMode: Text.Wrap
                                text: {
                                    var inc = root.airdropIncoming;
                                    if (!inc) return "";
                                    if (inc.kind === "text") return inc.text || "";
                                    if (inc.kind === "saved") {
                                        var ns = inc.names || [];
                                        if (ns.length > 0) return ns.slice(0, 3).join("\n") + (ns.length > 3 ? ("\n+" + (ns.length - 3) + " more") : "");
                                        return inc.outputDir || "~/Downloads";
                                    }
                                    var fs = inc.files || [];
                                    var names = [];
                                    for (var i = 0; i < fs.length && i < 3; i++) names.push(fs[i].name + (fs[i].sizeDisplay ? (" (" + fs[i].sizeDisplay + ")") : ""));
                                    if ((inc.fileCount || 0) > names.length) names.push("+" + ((inc.fileCount || 0) - names.length) + " more");
                                    return names.join("\n");
                                }
                                color: root.effDark ? Qt.rgba(1, 1, 1, 0.88) : Qt.rgba(0, 0, 0, 0.82)
                                font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 11
                            }
                            MouseArea {
                                anchors.fill: parent
                                enabled: adModalCol.mode === "saved"
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.revealAirdropSaved()
                            }
                        }

                        // macOS action buttons (adapts cleanly for files, plain text, and saved toast)
                        Row {
                            id: adActionRow
                            width: parent.width
                            spacing: 6
                            readonly property bool savedHasPaths: adModalCol.mode === "saved" && Boolean(root.airdropIncoming && root.airdropIncoming.paths && root.airdropIncoming.paths.length > 0)
                            Rectangle {
                                width: adModalCol.mode === "saved" ? 84 : (adModalCol.showThirdBtn ? 82 : (parent.width - 6) / 2)
                                height: 28; radius: 14
                                color: adDecMa.containsMouse
                                    ? (root.effDark ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.14))
                                    : (root.effDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08))
                                Text {
                                    anchors.centerIn: parent
                                    text: adModalCol.mode === "saved" ? I18n.tr("Dismiss") : (adModalCol.mode === "text" ? I18n.tr("Ignore") : I18n.tr("Decline"))
                                    color: root.effDark ? "#FFFFFF" : "#111111"
                                    font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 12; font.weight: Font.Medium
                                }
                                MouseArea { id: adDecMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.declineAirdrop() }
                            }
                            Rectangle {
                                visible: adActionRow.savedHasPaths
                                width: 32; height: 28; radius: 14
                                color: adQlMa.containsMouse
                                    ? (root.effDark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.14))
                                    : (root.effDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08))
                                MacParts.MacGlyph { anchors.centerIn: parent; width: 14; height: 14; kind: "eye"; color: root.effDark ? "#FFFFFF" : "#111111" }
                                MouseArea { id: adQlMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.quickLookAirdropSaved() }
                            }
                            Rectangle {
                                width: adModalCol.mode === "saved" ? (parent.width - 84 - (adActionRow.savedHasPaths ? 32 + 12 : 6)) : (adModalCol.showThirdBtn ? 86 : (parent.width - 6) / 2)
                                height: 28; radius: 14
                                color: adAccMa.containsMouse ? Qt.lighter("#007AFF", 1.1) : "#007AFF"
                                Text {
                                    anchors.centerIn: parent
                                    text: adModalCol.mode === "saved"
                                        ? I18n.tr("Show in Files")
                                        : (adModalCol.mode === "text" ? I18n.tr("Copy") : I18n.tr("Accept"))
                                    color: "white"
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 12; font.weight: Font.DemiBold
                                }
                                MouseArea {
                                    id: adAccMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: adModalCol.mode === "saved" ? root.revealAirdropSaved() : root.acceptAirdrop(false)
                                }
                            }
                            Rectangle {
                                visible: adModalCol.showThirdBtn
                                width: parent.width - 82 - 86 - 12; height: 28; radius: 14
                                color: adTrMa.containsMouse ? Qt.lighter("#30D158", 1.08) : Qt.rgba(0.19, 0.82, 0.35, 0.88)
                                Text {
                                    anchors.centerIn: parent
                                    text: adModalCol.textIsUrl ? I18n.tr("Open Link") : I18n.tr("Always Trust")
                                    color: "white"
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                }
                                MouseArea {
                                    id: adTrMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: adModalCol.textIsUrl ? root.openAirdropTextLink() : root.acceptAirdrop(true)
                                }
                            }
                        }
                    }
                }

                // ═════════ notification popups (top right, under the bar) ═════════
                Item {
                    id: toastMask
                    x: toastArea.x; y: toastArea.y
                    width: (!root.launcherOnly && ui.toastsShown) ? toastArea.width : 0
                    height: (!root.launcherOnly && ui.toastsShown) ? toastArea.height : 0
                }
                Item {
                    id: toastArea
                    z: 12
                    readonly property bool onlyShotToasts: {
                        if (notifToasts.count === 0) return false;
                        for (var i = 0; i < notifToasts.count; i++) {
                            var r = notifToasts.get(i);
                            if (!root.isScreenshotNotif(r.app, r.summary)) return false;
                        }
                        return true;
                    }
                    width: onlyShotToasts ? 276 : 364
                    x: ui.width - width - 10
                    // a menu / popover open where the notifications are: they slide down below it, and back up after
                    readonly property real popBottom: {
                        var items = [menuPop, cc, cal, wifiPop, volPop, kbPop, airdropModal], b = 0;
                        if (ui.pop === "" || ui.pop === "spot") items = [airdropModal];
                        for (var i = 0; i < items.length; i++) {
                            var it = items[i];
                            if (!it || !it.visible) continue;
                            if (it.x < x + width && it.x + it.width > x) b = Math.max(b, it.y + it.height);
                        }
                        return b;
                    }
                    y: popBottom > 0 ? popBottom + 12 : root.barHeight + 8
                    Behavior on y { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
                    height: toastCol.height
                    visible: !root.launcherOnly && ui.toastsShown && root.notificationsEnabled
                    Column {
                        id: toastCol
                        width: parent.width
                        spacing: 10
                        // the rest of the stack glides to its new place instead of jumping
                        move: Transition { NumberAnimation { properties: "y"; duration: 420; easing.type: Easing.OutQuint } }
                        Repeater {
                            model: notifToasts
                            delegate: Item {
                                id: toast
                                required property int nid
                                required property string app
                                required property string summary
                                required property string body
                                required property string icon
                                required property int urgency
                                required property real time
                                required property int timeout
                                property bool shown: false
                                property bool leaving: false
                                readonly property bool isShot: root.isScreenshotNotif(toast.app, toast.summary)
                                readonly property int life: isShot ? 2600 : (timeout > 0 ? timeout : (urgency === 2 ? 9000 : 4500))
                                // t: 0 = a small pill at the right edge (off to the side), 1 = the full card in place
                                property real t: (shown && !leaving) ? 1 : 0
                                Behavior on t { NumberAnimation { duration: toast.leaving ? 240 : (toast.isShot ? 340 : 560); easing.type: toast.leaving ? Easing.OutCubic : Easing.OutQuint } }
                                readonly property real tc: Math.max(0, Math.min(1, t))
                                width: toastCol.width
                                // the slot grows with the card, so the stack below makes room smoothly
                                height: tbody.height * (0.35 + 0.65 * tc) + (toastCol.spacing * (tc - 1))
                                opacity: Math.min(1, tc * 2.2)
                                Component.onCompleted: shown = true
                                function dismiss() { if (leaving) return; leaving = true; goneTimer.restart(); }
                                // Notification Center opened: record this popup's spot and hand over instantly — the card in the
                                // panel starts exactly here and flies into its slot (one object, no duplicate)
                                property real mergeDy: 0
                                Timer { id: handOff; interval: 30; onTriggered: root.notifToastRemove(toast.nid) }
                                Connections {
                                    target: root
                                    function onNotifOpenChanged() {
                                        if (!root.notifOpen || toast.leaving || toast.tc < 0.5) return;
                                        var g = tslab.mapToItem(ui, 0, 0);
                                        // a NEW object, or nothing is notified and the cards never start their flight
                                        var m = {}, old = root.notifMergeFrom;
                                        for (var k in old) m[k] = old[k];
                                        m[toast.nid] = { x: g.x, y: g.y, w: tslab.width };
                                        root.notifMergeFrom = m;
                                        toast.leaving = true;
                                        toast.visible = false;
                                        handOff.restart();
                                    }
                                }
                                Timer { interval: 260; id: goneTimer; onTriggered: root.notifToastRemove(toast.nid) }
                                Timer {
                                    interval: toast.life
                                    running: toast.shown && !toast.leaving && (!thov.hovered || toast.isShot)
                                    onTriggered: toast.dismiss()
                                }
                                HoverHandler { id: thov }

                                LGlass {
                                    id: tslab
                                    // pill → card: narrow and short at first, anchored to the right, sliding in from the right
                                    readonly property real slide: (1 - toast.tc) * 46
                                    width: toast.width * (0.42 + 0.58 * toast.tc)
                                    height: Math.max(36, toast.height)
                                    x: toast.width - width + slide
                                    backdrop: ui.glassSrc
                                    shaderUrl: root.glassShaderUrl
                                    liquid: root.liquidActive
                                    dark: root.effDark
                                    bx: toastArea.x + toast.x + tslab.x; by: toastArea.y + toast.y
                                    cornerR: Math.min((toast.isShot ? 18 : 24) + (1 - toast.tc) * 36, height / 2)
                                    tint: root.glassOpacity
                                    thickness: 22
                                    strength: 0.7 * root.glassLiquid
                                    rim: root.glassRim
                                    grain: root.glassGrain
                                    blur: root.notifBlur
                                    debug: root.glassDebug
                                    onShaderError: root.glassState = "failed"
                                    rimTint: 1
                                    ringW: 0.9
                                    shadowAmt: 0.35
                                }
                                MacParts.MenuBorder {
                                    z: 2
                                    anchors.fill: tslab
                                    cornerR: Math.min((toast.isShot ? 18 : 24) + (1 - toast.tc) * 36, height / 2)
                                    dark: root.effDark
                                    tint: root.menuBorderColor
                                    amount: 0.5
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: mouse => {
                                        if (mouse.button === Qt.RightButton || mouse.button === Qt.MiddleButton) {
                                            toast.dismiss();
                                        } else {
                                            root.notifActivate(toast.nid);
                                            toast.dismiss();
                                        }
                                    }
                                }
                                // the slab reveals the content (clip), and inside it the content comes into focus. The blur sits on an
                                // inner layer with room to spread (auto padding), so it is soft all round instead of a cut-off smear,
                                // and it eases out gradually as the card settles.
                                Item {
                                    id: tcontent
                                    x: tslab.x; width: tslab.width; height: toast.height
                                    clip: toast.tc < 0.999
                                    opacity: Math.pow(toast.tc, 1.3)
                                Item {
                                    width: toast.width; height: toast.height
                                    x: tslab.width - width
                                    layer.enabled: toast.tc < 0.999
                                    layer.smooth: true
                                    layer.effect: MultiEffect { blurEnabled: true; blurMax: 56; blur: Math.pow(1 - toast.tc, 0.8); autoPaddingEnabled: true }
                                NotifBody {
                                    id: tbody
                                    t: pal
                                    width: toast.width
                                    app: toast.app; summary: toast.summary; body: toast.body; icon: toast.icon
                                    urgency: toast.urgency; stamp: toast.time; nowMs: clock.date.getTime()
                                    compactShot: toast.isShot
                                    showClose: thov.hovered || toast.isShot
                                    onCloseClicked: toast.dismiss()
                                }
                                }
                                }
                            }
                        }
                    }
                }

                // ═════════ notification centre (bell) r ═════════
                Item {
                    id: notifPop
                    z: 10
                    // same morph as the Wi-Fi popover: one glass shape grows out of the bell. When popups merge in it appears
                    // at once instead (its cards are the popups) and only the chrome builds in around them.
                    // while clearing the height tracks the collapsing list frame by frame (never shorter than the empty state),
                    // so the dust and the shrink are one motion; otherwise it eases to its new size
                    property real fullH: 92 + (notifHist.count === 0 ? 70 : (root.notifClearing ? Math.max(70, nfl.height) : nfl.height)) + 14
                    Behavior on fullH { enabled: !root.notifClearing; NumberAnimation { duration: 560; easing.type: Easing.OutQuint } }
                    readonly property real ps: root.barPopupScale
                    readonly property real fullW: 380
                    readonly property real srcW: 26
                    readonly property real srcH: 22
                    readonly property real srcX: Math.max(0, Math.min(ui.width - srcW, ui.menuX + 1))
                    readonly property real srcY: Math.max(0, (root.barHeight - srcH) / 2)
                    readonly property real dstX: Math.max(6, ui.width - fullW * ps - 8)
                    readonly property real dstY: root.barHeight + 6

                    readonly property bool merging: ui.toastsShown
                    readonly property bool opening: ui.pop === "notif"
                    property real openT: opening ? 1 : 0
                    Behavior on openT {
                        enabled: !notifPop.merging
                        NumberAnimation {
                            duration: notifPop.opening ? 520 : 220
                            easing.type: notifPop.opening ? Easing.OutBack : Easing.InOutCubic
                            easing.overshoot: 0.7
                        }
                    }
                    readonly property real t: Math.max(0, Math.min(1, openT))
                    readonly property real contentT: Math.max(0, Math.min(1, (openT - 0.28) / 0.55))
                    // chrome (glass fill, header, Do Not Disturb): follows the morph, or builds in on its own while popups merge
                    property real chromeM: ui.pop === "notif" ? 1 : 0
                    Behavior on chromeM { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                    readonly property real chrome: merging ? chromeM : contentT

                    width: (srcW + (fullW * ps - srcW) * openT) / ps
                    height: (srcH + (fullH * ps - srcH) * openT) / ps
                    x: srcX + (dstX - srcX) * openT
                    y: srcY + (dstY - srcY) * openT
                    opacity: Math.min(1, t * 4)
                    visible: openT > 0.002
                    scale: ps
                    transformOrigin: Item.TopLeft

                    readonly property real blurAmt: Math.pow(1 - t, 1.3)
                    readonly property bool morphing: openT > 0.002 && Math.abs(openT - 1) > 0.002
                    layer.enabled: morphing
                    layer.smooth: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blurMax: 48
                        blur: notifPop.blurAmt * 0.9
                        autoPaddingEnabled: true
                    }

                    LGlass {
                        anchors.fill: parent
                        opacity: notifPop.merging ? notifPop.chromeM : 1
                        backdrop: ui.glassSrc
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.effDark
                        bx: notifPop.x; by: notifPop.y
                        cornerR: Math.min(26, 8 + 18 * notifPop.t)
                        tint: root.glassOpacity
                        thickness: 26
                        strength: 0.8 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: 42                                // same blur as the Wi-Fi / Bluetooth / audio popovers
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                        rimTint: 1
                        ringW: 0
                        shadowAmt: 0.35
                    }
                    // same border as the top-bar menus (File, Edit, ...)
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        cornerR: Math.min(26, 8 + 18 * notifPop.t)
                        dark: root.effDark
                        tint: root.menuBorderColor
                        amount: 1
                    }
                    MouseArea { anchors.fill: parent }      // clicks inside the panel don't close it

                    // the content keeps its full size and is revealed by the growing glass (clipped), so nothing reflows mid-morph
                    Item {
                        anchors.fill: parent
                        clip: true
                    Item {
                        id: notifBody
                        x: 0; y: notifPop.merging ? 0 : 10 * (1 - notifPop.contentT)
                        width: notifPop.fullW; height: notifPop.fullH

                    Item {
                        x: 18; y: 14; width: parent.width - 36; height: 26
                        opacity: notifPop.chrome
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Notification system")
                            color: pal.fg
                            font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 17; font.weight: Font.DemiBold
                        }
                        Rectangle {
                            visible: notifHist.count > 0
                            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                            width: clrText.implicitWidth + 20; height: 24; radius: 12
                            color: clrMa.containsMouse ? pal.btnHover : pal.btnOff
                            Text {
                                id: clrText
                                anchors.centerIn: parent
                                text: I18n.tr("Clear All")
                                color: pal.fg
                                font.family: root.fontForWeight(Font.Medium, pal.fam); font.pixelSize: 12; font.weight: Font.Medium
                            }
                            MouseArea { id: clrMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.notifClearAnimated() }
                        }
                    }
                    Item {
                        x: 12; y: 46; width: parent.width - 24; height: 36
                        opacity: notifPop.chrome
                        Rectangle { anchors.fill: parent; radius: 12; color: pal.tile; border.width: 1; border.color: Qt.rgba(pal.tileBorder.r, pal.tileBorder.g, pal.tileBorder.b, pal.tileBorder.a * 0.4) }
                        Glyph { x: 12; anchors.verticalCenter: parent.verticalCenter; width: 15; height: 15; kind: "moon"; color: pal.fg }
                        Text {
                            x: 36; anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Do Not Disturb")
                            color: pal.fg
                            font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 13
                        }
                        // the same Liquid Glass switch as everywhere else (see GlassSwitch.qml)
                        PSwitch {
                            t: pal
                            anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                            checked: root.notifDnd
                            onToggled: v => root.notifDnd = v
                        }
                    }
                    Text {
                        // fades in as the list finishes collapsing (no pop at the end of Clear All)
                        opacity: notifHist.count === 0 ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
                        x: 0; y: 96; width: parent.width; height: 60
                        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                        text: I18n.tr("No Notifications")
                        color: pal.fg2
                        font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 14
                    }
                    Flickable {
                        id: nfl
                        opacity: notifPop.merging ? 1 : notifPop.contentT
                        x: 12; y: 92
                        width: parent.width - 24
                        height: Math.min(ncol.height, 440)
                        contentHeight: ncol.height
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        Column {
                            id: ncol
                            width: nfl.width
                            spacing: 8
                            Repeater {
                                model: notifHist
                                delegate: MacParts.Dissolve {
                                    id: hcd
                                    required property int nid
                                    required property int index
                                    required property string app
                                    required property string summary
                                    required property string body
                                    required property string icon
                                    required property int urgency
                                    required property real time
                                    width: ncol.width
                                    // entrance: grows into the list (cards below glide down), slides in from above, comes into focus
                                    property real inT: 0
                                    property bool snapIn: false
                                    Component.onCompleted: inT = 1
                                    Behavior on inT { enabled: !hcd.snapIn && !root.notifClearing; NumberAnimation { duration: 560; easing.type: Easing.OutQuint } }
                                    // morph from the popup: the card starts at the popup's spot / width and flies into its slot
                                    property real flipX: 0
                                    property real flipY: 0
                                    property real flipS: 1
                                    function flyFromPopup() {
                                        var f = root.notifMergeFrom[hcd.nid];
                                        if (!f || flipAnim.running) return;
                                        // the card's final width is the panel's list width (the list may not be laid out yet)
                                        var cw = notifPop.fullW - 24;
                                        if (!(cw > 0)) return;
                                        var here = hcd.mapToItem(ui, 0, 0);
                                        hcd.flipX = f.x + f.w - (here.x + cw);      // right edges line up (scale origin is the right edge)
                                        // starts where its popup was, but never above the list's top edge (it would be clipped there)
                                        var listTop = nfl.mapToItem(ui, 0, 0).y;
                                        hcd.flipY = Math.max(f.y, listTop) - here.y;
                                        hcd.flipS = Math.max(0.5, Math.min(1.5, f.w / cw));
                                        flyDelay.interval = 1 + Math.max(0, hcd.index) * 40;
                                        flyDelay.restart();
                                    }
                                    Timer { id: flyDelay; onTriggered: flipAnim.restart() }
                                    ParallelAnimation {
                                        id: flipAnim
                                        NumberAnimation { target: hcd; property: "flipX"; to: 0; duration: 620; easing.type: Easing.OutQuint }
                                        NumberAnimation { target: hcd; property: "flipY"; to: 0; duration: 620; easing.type: Easing.OutQuint }
                                        NumberAnimation { target: hcd; property: "flipS"; to: 1; duration: 620; easing.type: Easing.OutQuint }
                                    }
                                    Connections {
                                        target: root
                                        function onNotifMergeFromChanged() { Qt.callLater(hcd.flyFromPopup); }
                                    }
                                    height: hc.height * inT
                                    cardH: hc.height
                                    opacity: inT
                                    transform: [
                                        Scale { origin.x: hcd.width; origin.y: 0; xScale: hcd.flipS; yScale: hcd.flipS },
                                        Translate { x: hcd.flipX; y: (hcd.inT - 1) * 18 + hcd.flipY }
                                    ]
                                    z: (flipAnim.running || flyDelay.running) ? 10 : 0
                                    // after the dust: the gap closes smoothly, then the entry is removed
                                    onDone: { if (root.notifClearing) return; hcd.inT = 0; delT.restart(); }
                                    Timer { id: delT; interval: 560; onTriggered: root.notifDelete(hcd.nid) }
                                    // during Clear All the slot shrinks while the card turns to dust (one fluid motion)
                                    Timer { id: collapseT; onTriggered: collapseAnim.restart() }
                                    NumberAnimation { id: collapseAnim; target: hcd; property: "inT"; to: 0; duration: 820; easing.type: Easing.InOutCubic }
                                    Connections {
                                        target: root
                                        function onNotifDustAll() {
                                            hcd.dissolve(hcd.index * 55);
                                            collapseT.interval = 120 + hcd.index * 55; collapseT.restart();
                                        }
                                    }
                                Rectangle {
                                    id: hc
                                    readonly property int nid: hcd.nid
                                    readonly property string app: hcd.app
                                    readonly property string summary: hcd.summary
                                    readonly property string body: hcd.body
                                    readonly property string icon: hcd.icon
                                    readonly property int urgency: hcd.urgency
                                    readonly property real time: hcd.time
                                    width: hcd.width
                                    height: hbody.height
                                    radius: 18
                                    color: pal.tile
                                    border.width: 1; border.color: Qt.rgba(pal.tileBorder.r, pal.tileBorder.g, pal.tileBorder.b, pal.tileBorder.a * 0.4)
                                    HoverHandler { id: hhov }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: { root.notifActivate(hc.nid); ui.pop = ""; }
                                    }
                                    NotifBody {
                                        id: hbody
                                        t: pal
                                        width: parent.width
                                        app: hc.app; summary: hc.summary; body: hc.body; icon: hc.icon
                                        urgency: hc.urgency; stamp: hc.time; nowMs: clock.date.getTime()
                                        showTime: true
                                        showClose: hhov.hovered
                                        onCloseClicked: hcd.dissolve(1)          // dust away, then removed
                                    }
                                }
                                }
                            }
                        }
                    }
                    }
                    }
                }

                // ═════════ dropdown menu (Apple / app / File / Edit / …) ═════════
                component MenuRowItem: Item {
                    id: it
                    required property var modelData
                    property bool lead: false
                    property bool allowSub: true
                    readonly property bool isSep: modelData.kind === "sep"
                    readonly property bool isSub: allowSub && modelData.kind === "sub"
                    readonly property bool subOpen: isSub && ui.subMenuLabel === modelData.label && ui.subMenuModel.length > 0
                    readonly property bool armedNow: !isSep && !isSub && modelData.confirm === true && ui.armed === modelData.label
                    readonly property bool off: !isSep && modelData.disabled === true
                    readonly property bool hot: !isSep && !off && (ima.containsMouse || subOpen)
                    width: parent ? parent.width : 240
                    height: isSep ? 11 : 26

                    Rectangle {
                        visible: it.isSep
                        anchors.verticalCenter: parent.verticalCenter
                        x: 8; width: parent.width - 16; height: 1
                        color: panelPal.sep
                    }
                    Rectangle {
                        visible: it.hot
                        anchors.fill: parent
                        radius: 6
                        color: it.armedNow ? "#FF453A" : (it.subOpen && !ima.containsMouse ? panelPal.hover : root.accent)
                    }
                    Glyph {
                        visible: !it.isSep && it.modelData.glyph !== undefined
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 15; height: 15
                        kind: it.modelData.glyph !== undefined ? it.modelData.glyph : ""
                        color: (it.hot && !(it.subOpen && !ima.containsMouse)) ? "white" : (it.off ? panelPal.fg2 : panelPal.fg)
                    }
                    Text {
                        visible: !it.isSep && it.modelData.checked === true
                        x: 11
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u2713"
                        color: (it.hot && !(it.subOpen && !ima.containsMouse)) ? "white" : panelPal.fg
                        font.family: Fonts.forWeight(Font.Normal, "Open Runde")
                        font.pixelSize: 13
                        font.weight: Font.Normal
                    }
                    Text {
                        visible: !it.isSep
                        x: it.lead ? 28 : 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - x - 12 - (it.isSub ? 20 : (sc.visible ? sc.implicitWidth + 12 : 0))
                        elide: Text.ElideRight
                        text: it.isSep ? "" : (it.armedNow ? I18n.tr("Click again to confirm") : I18n.tr(it.modelData.label))
                        color: (it.hot && !(it.subOpen && !ima.containsMouse)) ? "white" : (it.off ? panelPal.fg2 : panelPal.fg)
                        font.family: Fonts.forWeight(Font.Normal, "Open Runde")
                        font.pixelSize: 13
                        font.weight: Font.Normal
                    }
                    Text {
                        id: sc
                        visible: !it.isSep && !it.isSub && it.modelData.shortcut !== undefined && it.modelData.shortcut !== ""
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: it.isSep ? "" : (it.modelData.shortcut || "")
                        color: it.hot ? Qt.rgba(1, 1, 1, 0.8) : panelPal.fg2
                        font.family: Fonts.forWeight(Font.Normal, "Open Runde")
                        font.pixelSize: 12
                        font.weight: Font.Normal
                    }
                    Glyph {
                        visible: it.isSub
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 11; height: 11
                        kind: "chevR"
                        color: (it.hot && !(it.subOpen && !ima.containsMouse)) ? "white" : panelPal.fg2
                    }
                    MouseArea {
                        id: ima
                        anchors.fill: parent
                        enabled: !it.isSep && !it.off
                        hoverEnabled: true
                        onEntered: {
                            if (!it.allowSub) { subCloseT.stop(); return; }
                            if (it.isSub) {
                                subCloseT.stop();
                                ui.subMenuModel = it.modelData.items || [];
                                ui.subMenuLabel = it.modelData.label;
                                ui.subMenuRowY = it.y;
                            } else if (ui.subMenuModel.length > 0) {
                                subCloseT.restart();
                            }
                        }
                        onClicked: {
                            if (it.isSub) {
                                subCloseT.stop();
                                ui.subMenuModel = it.modelData.items || [];
                                ui.subMenuLabel = it.modelData.label;
                                ui.subMenuRowY = it.y;
                                return;
                            }
                            if (it.modelData.confirm === true && ui.armed !== it.modelData.label) {
                                ui.armed = it.modelData.label;
                                return;
                            }
                            var run = it.modelData.run;
                            ui.pop = "";
                            if (run) run();
                        }
                    }
                }

                Item {
                    id: menuPop
                    z: 10
                    width: 268
                    height: menuCol.height + 14
                    x: Math.max(6, Math.min(ui.width - width * root.barPopupScale - 6, ui.menuX - 4))
                    y: root.barHeight + 3
                    opacity: ui.isMenu ? 1 : 0
                    visible: opacity > 0
                    scale: root.barPopupScale * (ui.isMenu ? 1 : 0.97)
                    transformOrigin: Item.TopLeft
                    Behavior on opacity { NumberAnimation { duration: 90 } }
                    Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                    LGlass {
                        anchors.fill: parent
                        backdrop: ui.glassSrc
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.panelDarkMode
                        bx: menuPop.x; by: menuPop.y
                        shadowAmt: 0
                        flatInner: 1
                        rimTint: 1
                        ringW: 1.4
                        cornerR: 14
                        tint: root.glassOpacity
                        thickness: 22
                        strength: 0.55 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: 42
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                    }
                    MacParts.MenuBorder {
                        id: menuBorder
                        z: 2
                        anchors.fill: parent
                        cornerR: 14
                        dark: root.panelDarkMode
                        tint: root.menuBorderColor
                    }
                    Column {
                        id: menuCol
                        x: 6; y: 7
                        width: parent.width - 12
                        Repeater {
                            model: ui.menuModel
                            delegate: MenuRowItem { lead: ui.menuLead; allowSub: true }
                        }
                    }
                }

                Item {
                    id: subMenuPop
                    z: 11
                    readonly property bool opening: ui.isMenu && ui.subMenuModel.length > 0
                    width: 244
                    height: subMenuCol.height + 14
                    readonly property real rightX: menuPop.x + menuPop.width * root.barPopupScale + 4
                    readonly property real leftX: menuPop.x - width * root.barPopupScale - 4
                    x: (rightX + width * root.barPopupScale <= ui.width - 6 || leftX < 6)
                        ? Math.min(ui.width - width * root.barPopupScale - 6, rightX)
                        : leftX
                    y: Math.max(root.barHeight + 3, Math.min(ui.height - height * root.barPopupScale - 8, menuPop.y + ui.subMenuRowY * root.barPopupScale))
                    opacity: opening ? 1 : 0
                    visible: opacity > 0
                    scale: root.barPopupScale * (opening ? 1 : 0.96)
                    transformOrigin: Item.TopLeft
                    Behavior on opacity { NumberAnimation { duration: 80 } }
                    Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                    LGlass {
                        anchors.fill: parent
                        backdrop: ui.glassSrc
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.panelDarkMode
                        bx: subMenuPop.x; by: subMenuPop.y
                        shadowAmt: 0
                        flatInner: 1
                        rimTint: 1
                        ringW: 1.4
                        cornerR: 14
                        tint: root.glassOpacity
                        thickness: 22
                        strength: 0.55 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: 42
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                    }
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        cornerR: 14
                        dark: root.panelDarkMode
                        tint: root.menuBorderColor
                    }
                    MouseArea {
                        id: subPopHover
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: subCloseT.stop()
                    }
                    Column {
                        id: subMenuCol
                        x: 6; y: 7
                        width: parent.width - 12
                        Repeater {
                            model: ui.subMenuModel
                            delegate: MenuRowItem { lead: ui.subMenuLead; allowSub: false }
                        }
                    }
                }

                // ═════════ battery popover ═════════
                Item {
                    id: batPop
                    z: 10
                    readonly property real ps: root.barPopupScale
                    readonly property real fullW: 300
                    readonly property real fullH: batCol.height + 28
                    readonly property real srcW: 44
                    readonly property real srcH: 22
                    readonly property real srcX: ui.menuX - 22
                    readonly property real srcY: Math.max(0, (root.barHeight - srcH) / 2)
                    readonly property real dstX: Math.max(6, Math.min(ui.width - fullW * ps - 8, ui.menuX - fullW * ps / 2))
                    readonly property real dstY: root.barHeight + 6

                    readonly property bool opening: ui.pop === "bat"
                    property real openT: opening ? 1 : 0
                    Behavior on openT {
                        NumberAnimation {
                            duration: batPop.opening ? 520 : 220
                            easing.type: batPop.opening ? Easing.OutBack : Easing.InOutCubic
                            easing.overshoot: 0.7
                        }
                    }
                    readonly property real t: Math.max(0, Math.min(1, openT))
                    readonly property real contentT: Math.max(0, Math.min(1, (openT - 0.28) / 0.55))

                    width: (srcW + (fullW * ps - srcW) * openT) / ps
                    height: (srcH + (fullH * ps - srcH) * openT) / ps
                    x: srcX + (dstX - srcX) * openT
                    y: srcY + (dstY - srcY) * openT
                    opacity: Math.min(1, t * 4)
                    visible: openT > 0.002
                    scale: ps
                    transformOrigin: Item.TopLeft

                    readonly property real blurAmt: Math.pow(1 - t, 1.3)
                    readonly property bool morphing: openT > 0.002 && Math.abs(openT - 1) > 0.002
                    layer.enabled: morphing
                    layer.smooth: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blurMax: 48
                        blur: batPop.blurAmt * 0.9
                        autoPaddingEnabled: true
                    }

                    PopGlassCtx { id: batPopGlass; pop: batPop; frame: ui; source: ui.glassSrc; fullW: batPop.fullW; fullH: batPop.fullH }
                    GGlass { anchors.fill: parent; gx: batPopGlass.ctx; cornerR: Math.min(26, 8 + 18 * batPop.t); thickness: 22; shadowAmt: 0; flatInner: 1 }
                    MacParts.MenuBorder { z: 2; anchors.fill: parent; cornerR: Math.min(26, 8 + 18 * batPop.t); dark: batPopGlass.ctx.dark; tint: batPopGlass.ctx.borderTint; amount: 1 }
                    MouseArea { anchors.fill: parent }

                    Item {
                        anchors.fill: parent
                        anchors.margins: 1
                        clip: true
                        Item {
                            x: -1; y: -1 + 10 * (1 - batPop.contentT)
                            width: batPop.fullW; height: batPop.fullH
                            opacity: batPop.contentT

                            Column {
                                id: batCol
                                x: 14; y: 14
                                width: parent.width - 28
                                spacing: 10

                                // Header: title + passthrough pill + live charge percentage
                                Row {
                                    width: parent.width
                                    spacing: 8
                                    Text {
                                        width: parent.width - pctTxt.width - (passBadge.visible ? passBadge.width + 16 : 8)
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: I18n.tr("Battery")
                                        color: pal.fg
                                        font.family: root.fontForWeight(Font.DemiBold, pal.fam)
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }
                                    Rectangle {
                                        id: passBadge
                                        visible: root.energyPassthrough
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: passLbl.implicitWidth + 12
                                        height: 18
                                        radius: 9
                                        color: Qt.rgba(0.19, 0.82, 0.35, pal.dark ? 0.22 : 0.16)
                                        border.width: 1
                                        border.color: Qt.rgba(0.19, 0.82, 0.35, 0.45)
                                        Text {
                                            id: passLbl
                                            anchors.centerIn: parent
                                            text: I18n.tr("Passthrough")
                                            color: "#30D158"
                                            font.family: root.fontForWeight(Font.DemiBold, pal.fam)
                                            font.pixelSize: 10
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                    Text {
                                        id: pctTxt
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.batPct + "%"
                                        color: (root.charging || root.energyPassthrough) ? "#30D158" : (root.batPct <= 20 ? "#FF453A" : pal.fg)
                                        font.family: root.fontForWeight(Font.DemiBold, pal.fam)
                                        font.pixelSize: 14
                                        font.weight: Font.DemiBold
                                    }
                                }

                                // Charge bar + remaining time / power source
                                Column {
                                    width: parent.width
                                    spacing: 6
                                    Rectangle {
                                        width: parent.width; height: 7; radius: 3.5
                                        color: pal.track
                                        Rectangle {
                                            width: Math.max(7, parent.width * Math.max(0, Math.min(1, root.batPct / 100)))
                                            height: parent.height; radius: 3.5
                                            color: (root.charging || root.energyPassthrough) ? "#30D158" : (root.batPct <= 20 ? "#FF453A" : root.accent)
                                        }
                                    }
                                    Row {
                                        width: parent.width
                                        Text {
                                            width: parent.width - srcTxt.width
                                            elide: Text.ElideRight
                                            text: root.batStatusText
                                            color: pal.fg2
                                            font.family: root.fontForWeight(Font.Normal, pal.fam)
                                            font.pixelSize: 11
                                        }
                                        Text {
                                            id: srcTxt
                                            text: root.acOnline ? I18n.tr("Power Adapter") : I18n.tr("Battery")
                                            color: pal.fg2
                                            font.family: root.fontForWeight(Font.Normal, pal.fam)
                                            font.pixelSize: 11
                                        }
                                    }
                                }

                                // Live power telemetry (consumption / charge rate / passthrough / AC input)
                                Rectangle {
                                    width: parent.width
                                    height: telCol.height + 14
                                    radius: 10
                                    color: pal.tile
                                    border.width: 1
                                    border.color: pal.tileBorder
                                    Column {
                                        id: telCol
                                        x: 10; y: 7
                                        width: parent.width - 20
                                        spacing: 4
                                        Row {
                                            width: parent.width
                                            Text {
                                                width: parent.width - flowValTxt.width
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.batFlowLabel
                                                color: pal.fg2
                                                font.family: root.fontForWeight(Font.Normal, pal.fam)
                                                font.pixelSize: 11
                                            }
                                            Text {
                                                id: flowValTxt
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.batFlowValue
                                                color: (root.charging || root.energyPassthrough) ? "#30D158" : pal.fg
                                                font.family: root.fontForWeight(Font.DemiBold, pal.fam)
                                                font.pixelSize: 12
                                                font.weight: Font.DemiBold
                                            }
                                        }
                                        Row {
                                            width: parent.width
                                            visible: root.acOnline
                                            Text {
                                                width: parent.width - acValTxt.width
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.acInputW >= 0 ? I18n.tr("Adapter Input") : I18n.tr("Power Delivery")
                                                color: pal.fg2
                                                font.family: root.fontForWeight(Font.Normal, pal.fam)
                                                font.pixelSize: 11
                                            }
                                            Text {
                                                id: acValTxt
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: root.acInputW >= 0
                                                    ? (root.acInputW.toFixed(1) + " W")
                                                    : (root.energyPassthrough ? I18n.tr("AC Direct (no meter)") : I18n.tr("AC (no meter)"))
                                                color: pal.fg
                                                font.family: root.fontForWeight(Font.Normal, pal.fam)
                                                font.pixelSize: 11
                                            }
                                        }
                                        Row {
                                            width: parent.width
                                            visible: root.batFullWh > 0 || root.batVoltageV > 0
                                            Text {
                                                width: parent.width - healthTxt.width
                                                anchors.verticalCenter: parent.verticalCenter
                                                elide: Text.ElideRight
                                                text: (root.batFullWh > 0 ? (root.batEnergyWh.toFixed(1) + " / " + root.batFullWh.toFixed(1) + " Wh") : "")
                                                    + (root.batVoltageV > 0 ? ((root.batFullWh > 0 ? " · " : "") + root.batVoltageV.toFixed(2) + " V") : "")
                                                color: pal.fg3
                                                font.family: root.fontForWeight(Font.Normal, pal.fam)
                                                font.pixelSize: 10
                                            }
                                            Text {
                                                id: healthTxt
                                                visible: root.batHealthPct > 0
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: I18n.tr("Health ") + root.batHealthPct + "%"
                                                color: pal.fg3
                                                font.family: root.fontForWeight(Font.Normal, pal.fam)
                                                font.pixelSize: 10
                                            }
                                        }
                                    }
                                }

                                Rectangle { width: parent.width; height: 1; color: pal.sep }

                                // Energy Mode (powerprofilesctl)
                                Column {
                                    width: parent.width
                                    spacing: 6
                                    Text {
                                        text: I18n.tr("Energy Mode")
                                        color: pal.fg2
                                        font.family: root.fontForWeight(Font.DemiBold, pal.fam)
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                    }
                                    Rectangle {
                                        width: parent.width; height: 30; radius: 9
                                        color: pal.track
                                        Row {
                                            anchors.fill: parent
                                            anchors.margins: 2
                                            spacing: 2
                                            Repeater {
                                                model: [
                                                    { id: "power-saver", label: I18n.tr("Low Power") },
                                                    { id: "balanced", label: I18n.tr("Automatic") },
                                                    { id: "performance", label: I18n.tr("High Power") }
                                                ]
                                                delegate: Item {
                                                    id: segItem
                                                    required property var modelData
                                                    readonly property bool sel: root.powerProfile === modelData.id
                                                    width: (parent.width - 4) / 3
                                                    height: parent.height
                                                    Rectangle {
                                                        anchors.fill: parent; radius: 7
                                                        color: segItem.sel ? root.accent : (segMa.containsMouse ? pal.hover : "transparent")
                                                    }
                                                    Text {
                                                        anchors.centerIn: parent
                                                        width: parent.width - 8
                                                        horizontalAlignment: Text.AlignHCenter
                                                        elide: Text.ElideRight
                                                        text: segItem.modelData.label
                                                        color: segItem.sel ? "white" : pal.fg
                                                        font.family: root.fontForWeight(segItem.sel ? Font.DemiBold : Font.Normal, pal.fam)
                                                        font.pixelSize: 11
                                                        font.weight: segItem.sel ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea {
                                                        id: segMa
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        onClicked: root.setPowerProfile(segItem.modelData.id)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                Rectangle { width: parent.width; height: 1; color: pal.sep }

                                // Show Percentage toggle + Battery Settings shortcut
                                Column {
                                    width: parent.width
                                    spacing: 2
                                    Item {
                                        width: parent.width; height: 30
                                        Row {
                                            anchors.fill: parent
                                            anchors.leftMargin: 6; anchors.rightMargin: 6
                                            Text {
                                                width: parent.width - pctSwitch.width
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: I18n.tr("Show Percentage")
                                                color: pal.fg
                                                font.family: root.fontForWeight(Font.Normal, pal.fam)
                                                font.pixelSize: 13
                                            }
                                            Rectangle {
                                                id: pctSwitch
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 34; height: 20; radius: 10
                                                color: root.showBatteryPercent ? root.accent : pal.switchOff
                                                Behavior on color { ColorAnimation { duration: 150 } }
                                                Rectangle {
                                                    width: 16; height: 16; radius: 8; y: 2
                                                    x: root.showBatteryPercent ? 16 : 2
                                                    color: "white"
                                                    Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                                }
                                            }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            onClicked: { root.showBatteryPercent = !root.showBatteryPercent; root.saveTimer.restart(); }
                                        }
                                    }
                                    Item {
                                        width: parent.width; height: 30
                                        Rectangle {
                                            anchors.fill: parent; radius: 8
                                            color: root.accent
                                            visible: batSetMa.containsMouse
                                        }
                                        Text {
                                            x: 6; anchors.verticalCenter: parent.verticalCenter
                                            text: I18n.tr("Battery Settings\u2026")
                                            color: batSetMa.containsMouse ? "white" : pal.fg
                                            font.family: root.fontForWeight(Font.Normal, pal.fam)
                                            font.pixelSize: 13
                                        }
                                        MouseArea {
                                            id: batSetMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: { ui.pop = ""; root.openSettings("battery"); }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ═════════ system tray menu (right-click a tray icon) ═════════
                // Native BarKit menu, same as Ricelin/Obi/Nacre: the daemon owns the SNI
                // items and their dbusmenu, so the menu always matches the live tray frame.
                BarKit.TrayMenu {
                    id: trayMenu
                    edge: "top"
                }

                // ═════════ Wi-Fi list (shared by the top-bar popover and the Control Center page) ═════════
                Component {
                    id: wifiContent
                    Column {
                        id: wifiCol
                        property var pp: pal                // palette: the panel palette in the popover, ccPal in the Control Center
                        property bool showBack: false       // Control Center page: show the back arrow
                        signal back()
                        width: parent ? parent.width : 296
                        spacing: 6

                        // header: title + on/off switch
                        Item {
                            width: parent.width; height: 32
                            Item {
                                visible: wifiCol.showBack
                                x: 0; width: 30; height: parent.height
                                Glyph { anchors.centerIn: parent; width: 12; height: 12; kind: "chevL"; color: pp.fg }
                                MouseArea { anchors.fill: parent; onClicked: wifiCol.back() }
                            }
                            Text {
                                x: wifiCol.showBack ? 30 : 6; anchors.verticalCenter: parent.verticalCenter
                                text: I18n.tr("Wi-Fi")
                                color: pp.fg
                                font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize: 15; font.weight: Font.DemiBold
                            }
                            PSwitch {
                                t: pp
                                anchors.right: parent.right; anchors.rightMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                checked: root.wifiOn
                                onToggled: { root.toggleWifi(); wifiAfter.restart(); }
                            }
                        }
                        Rectangle { width: parent.width; height: 1; color: pp.sep }
                        Text { visible: root.otherConnections.length>0; width:parent.width; leftPadding:6; text:I18n.tr("Ethernet & VPN"); color:pp.fg2; font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize:11; font.weight:Font.DemiBold }
                        Column {
                            width: parent.width
                            Repeater {
                                model: root.otherConnections.slice(0,5)
                                delegate: Item {
                                    required property var modelData
                                    width: parent.width; height: 30
                                    Rectangle { anchors.fill:parent; radius:8; color:connMa.containsMouse?pp.hover:"transparent" }
                                    Glyph { x:8; anchors.verticalCenter:parent.verticalCenter; width:14; height:14; kind:modelData.type==="vpn"?"lock":"wifi"; color:pp.fg }
                                    Text { x:30; anchors.verticalCenter:parent.verticalCenter; width:parent.width-42; elide:Text.ElideRight; text:modelData.name+(modelData.active?I18n.tr(" · Connected"):""); color:pp.fg; font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize:12 }
                                    MouseArea { id:connMa; anchors.fill:parent; hoverEnabled:true; onClicked:root.toggleConnection(modelData) }
                                }
                            }
                        }

                        Text {
                            visible: !root.wifiOn
                            width: parent.width; height: 56
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            text: I18n.tr("Wi-Fi is turned off")
                            color: pp.fg2
                            font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                        }
                        Text {
                            visible: root.wifiOn && root.wifiNets.length === 0
                            width: parent.width; height: 56
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            text: root.wifiScanning ? I18n.tr("Searching\u2026") : I18n.tr("No networks found")
                            color: pp.fg2
                            font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                        }
                        Text {
                            visible: root.wifiOn && root.wifiNets.length > 0
                            leftPadding: 6
                            text: I18n.tr("Networks")
                            color: pp.fg2
                            font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                        }

                        // the list
                        Flickable {
                            id: wifiFlick
                            visible: root.wifiOn && root.wifiNets.length > 0
                            width: parent.width
                            height: Math.min(wifiList.height, 300)
                            contentWidth: width
                            contentHeight: wifiList.height
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Column {
                                id: wifiList
                                width: wifiFlick.width
                                Repeater {
                                    model: root.wifiNets
                                    delegate: Column {
                                        id: nr
                                        required property var modelData
                                        readonly property bool busy: root.wifiBusy === modelData.ssid
                                        readonly property bool prompting: ui.wifiPrompt === modelData.ssid
                                        width: wifiList.width

                                        Item {
                                            width: parent.width; height: 38
                                            Rectangle {
                                                anchors.fill: parent
                                                radius: 8
                                                color: root.accent
                                                visible: wma.containsMouse
                                            }
                                            Glyph {
                                                visible: nr.modelData.inUse
                                                x: 9; anchors.verticalCenter: parent.verticalCenter
                                                width: 14; height: 14
                                                kind: "check"
                                                color: wma.containsMouse ? "white" : pp.fg
                                            }
                                            Text {
                                                x: 30
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: parent.width - 30 - 96
                                                elide: Text.ElideRight
                                                text: nr.modelData.ssid
                                                color: wma.containsMouse ? "white" : pp.fg
                                                font.family: root.fontForWeight(nr.modelData.inUse ? Font.DemiBold : Font.Normal, pp.fam); font.pixelSize: 13
                                                font.weight: nr.modelData.inUse ? Font.DemiBold : Font.Normal
                                            }
                                            Text {
                                                visible: nr.busy
                                                anchors.right: parent.right; anchors.rightMargin: 12
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: I18n.tr("Connecting\u2026")
                                                color: pp.fg2
                                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 12
                                            }
                                            Text {
                                                visible: !nr.busy && nr.modelData.inUse && wma.containsMouse
                                                anchors.right: parent.right; anchors.rightMargin: 12
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: I18n.tr("Disconnect")
                                                color: "white"
                                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 12
                                            }
                                            Row {
                                                visible: !nr.busy && !(nr.modelData.inUse && wma.containsMouse)
                                                anchors.right: parent.right; anchors.rightMargin: 10
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 7
                                                Glyph {
                                                    visible: nr.modelData.secure
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 13; height: 13
                                                    kind: "lock"
                                                    color: wma.containsMouse ? "white" : pp.fg2
                                                }
                                                Glyph {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: 16; height: 16
                                                    kind: "wifi"; level: root.sigLevel(nr.modelData.signal)
                                                    color: wma.containsMouse ? "white" : pp.fg
                                                }
                                            }
                                            MouseArea {
                                                id: wma
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                enabled: !nr.busy
                                                onClicked: ui.wifiPick(nr.modelData)
                                            }
                                        }

                                        // password field (secured network that has no saved profile)
                                        Item {
                                            visible: nr.prompting
                                            width: parent.width; height: 42
                                            Rectangle {
                                                x: 30; y: 3
                                                width: parent.width - 30 - 4; height: 32; radius: 10
                                                color: pp.btnOff
                                            }
                                            Text {
                                                x: 42; y: 3; height: 32
                                                verticalAlignment: Text.AlignVCenter
                                                visible: pw.text === ""
                                                text: I18n.tr("Password")
                                                color: pp.fg3
                                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                                            }
                                            TextInput {
                                                id: pw
                                                x: 42; y: 3
                                                width: parent.width - 42 - 62; height: 32
                                                verticalAlignment: TextInput.AlignVCenter
                                                clip: true
                                                echoMode: TextInput.Password
                                                color: pp.fg
                                                selectionColor: root.accent
                                                selectedTextColor: "white"
                                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                                                onVisibleChanged: if (visible) { text = ""; forceActiveFocus(); }
                                                Keys.onPressed: event => {
                                                    if (event.key === Qt.Key_Escape) { ui.wifiPrompt = ""; event.accepted = true; }
                                                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                        ui.wifiSubmit(nr.modelData.ssid, text); event.accepted = true;
                                                    }
                                                }
                                            }
                                            Text {
                                                anchors.right: parent.right; anchors.rightMargin: 16
                                                y: 3; height: 32
                                                verticalAlignment: Text.AlignVCenter
                                                text: I18n.tr("Join")
                                                color: pw.text.length > 0 ? root.accent : pp.fg3
                                                font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize: 13; font.weight: Font.DemiBold
                                                MouseArea {
                                                    anchors.fill: parent; anchors.margins: -6
                                                    onClicked: ui.wifiSubmit(nr.modelData.ssid, pw.text)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: root.wifiError !== ""
                            width: parent.width
                            leftPadding: 6; rightPadding: 6
                            wrapMode: Text.WordWrap
                            text: root.wifiError
                            color: "#FF6961"
                            font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 12
                        }

                        Rectangle { width: parent.width; height: 1; color: pp.sep }
                        Item {
                            width: parent.width; height: 30
                            Rectangle {
                                anchors.fill: parent; radius: 8
                                color: root.accent
                                visible: wsa.containsMouse
                            }
                            Text {
                                x: 10; anchors.verticalCenter: parent.verticalCenter
                                text: I18n.tr("Wi-Fi Settings\u2026")
                                color: wsa.containsMouse ? "white" : pp.fg
                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                            }
                            MouseArea {
                                id: wsa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: { ui.pop = ""; root.openSettings("wifi"); }
                            }
                        }
                    }
                }

                // ═════════ Wi-Fi networks ═════════
                Item {
                    id: wifiPop
                    z: 10
                    // ── morph: the popover is ONE glass shape that grows out of the Wi-Fi icon (or the Control Center tile)
                    // into the full menu, while the whole thing starts out of focus and sharpens as it opens. Closing folds it
                    // back into the icon and blurs it out again.
                    readonly property real ps: root.barPopupScale
                    readonly property real fullW: 320
                    readonly property real fullH: (wifiLoad.item ? wifiLoad.item.height : 120) + 24
                    readonly property bool fromCC: ui.menuX >= ui.width - 1
                    // the rectangle it grows from (in screen px)
                    readonly property real srcW: fromCC ? 44 : 26
                    readonly property real srcH: fromCC ? 30 : 22
                    readonly property real srcX: fromCC ? ui.width - 64 : ui.menuX + 1
                    readonly property real srcY: fromCC ? root.barHeight + 36 : Math.max(0, (root.barHeight - 22) / 2)
                    // the rectangle it grows into
                    readonly property real dstX: Math.max(6, Math.min(ui.width - fullW * ps - 8, ui.menuX + 14 - fullW * ps / 2))
                    readonly property real dstY: root.barHeight + 6

                    readonly property bool opening: ui.pop === "wifi"
                    property real openT: opening ? 1 : 0
                    Behavior on openT {
                        NumberAnimation {
                            duration: wifiPop.opening ? 520 : 220
                            easing.type: wifiPop.opening ? Easing.OutBack : Easing.InOutCubic
                            easing.overshoot: 0.7
                        }
                    }
                    // clamped copy for things that must not overshoot
                    readonly property real t: Math.max(0, Math.min(1, openT))
                    // the size follows openT (so the spring overshoots a touch), the content fades in a little later
                    readonly property real contentT: Math.max(0, Math.min(1, (openT - 0.28) / 0.55))

                    width: (srcW + (fullW * ps - srcW) * openT) / ps
                    height: (srcH + (fullH * ps - srcH) * openT) / ps
                    x: srcX + (dstX - srcX) * openT
                    y: srcY + (dstY - srcY) * openT
                    opacity: Math.min(1, t * 4)
                    visible: openT > 0.002
                    scale: ps
                    transformOrigin: Item.TopLeft

                    // morph blur: only exists while the animation runs, so the open popover is drawn directly (crisp text)
                    readonly property real blurAmt: Math.pow(1 - t, 1.3)
                    readonly property bool morphing: openT > 0.002 && Math.abs(openT - 1) > 0.002
                    layer.enabled: morphing
                    layer.smooth: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blurMax: 48
                        blur: wifiPop.blurAmt * 0.9
                        autoPaddingEnabled: true
                    }

                    PopGlassCtx { id: wifiPopGlass; pop: wifiPop; fromCC: wifiPop.fromCC; frame: ui; source: ui.glassSrc; fullW: wifiPop.fullW; fullH: wifiPop.fullH }
                    GGlass { anchors.fill: parent; gx: wifiPopGlass.ctx; cornerR: Math.min(26, 8 + 18 * wifiPop.t); thickness: 22; shadowAmt: 0; flatInner: 1 }
                    MacParts.MenuBorder { z: 2; anchors.fill: parent; cornerR: Math.min(26, 8 + 18 * wifiPop.t); dark: wifiPopGlass.ctx.dark; tint: wifiPopGlass.ctx.borderTint; amount: 1 }   // same border as the top-bar menus
                    MouseArea { anchors.fill: parent }          // swallow clicks on empty glass so the popover doesn't close

                    // the content keeps its full size and is revealed by the growing glass (clipped), fading in and settling
                    // up from a few px below, so nothing reflows while the shape morphs
                    Item {
                        id: wifiClip
                        anchors.fill: parent
                        anchors.margins: 1
                        clip: true
                    Loader {
                        id: wifiLoad
                        sourceComponent: wifiContent
                        x: 11; y: 11 + 10 * (1 - wifiPop.contentT)
                        width: wifiPop.fullW - 24
                        opacity: wifiPop.contentT
                    }
                    }
                }

                // ═════════ Bluetooth list (shared by the top-bar popover and the Control Center page) ═════════
                Component {
                    id: btContent
                    Column {
                        id: btCol
                        property var pp: pal                // palette: the panel palette in the popover, ccPal in the Control Center
                        property bool showBack: false       // Control Center page: show the back arrow
                        signal back()
                        readonly property var myDevs: root.btDevices.filter(function (d) { return d.paired || d.connected; })
                        readonly property var otherDevs: root.btDevices.filter(function (d) { return !d.paired && !d.connected; })
                        width: parent ? parent.width : 296
                        spacing: 6

                        // header: title + on/off switch
                        Item {
                            width: parent.width; height: 32
                            Item {
                                visible: btCol.showBack
                                x: 0; width: 30; height: parent.height
                                Glyph { anchors.centerIn: parent; width: 12; height: 12; kind: "chevL"; color: pp.fg }
                                MouseArea { anchors.fill: parent; onClicked: btCol.back() }
                            }
                            Text {
                                x: btCol.showBack ? 30 : 6; anchors.verticalCenter: parent.verticalCenter
                                text: I18n.tr("Bluetooth")
                                color: pp.fg
                                font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize: 15; font.weight: Font.DemiBold
                            }
                            PSwitch {
                                t: pp
                                anchors.right: parent.right; anchors.rightMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                checked: root.btOn
                                onToggled: root.toggleBt()
                            }
                        }
                        Rectangle { width: parent.width; height: 1; color: pp.sep }

                        Text {
                            visible: !root.btOn
                            width: parent.width; height: 56
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            text: I18n.tr("Bluetooth is turned off")
                            color: pp.fg2
                            font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                        }

                        Text {
                            visible: root.btOn && btCol.myDevs.length === 0 && btCol.otherDevs.length === 0
                            width: parent.width; height: 56
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            text: root.btScanning ? I18n.tr("Searching for devices\u2026") : I18n.tr("No devices found")
                            color: pp.fg2
                            font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                        }

                        Item {
                            visible: root.btOn && (btCol.myDevs.length > 0 || btCol.otherDevs.length > 0)
                            width: parent.width; height: 22
                            Text {
                                x: 6; anchors.verticalCenter: parent.verticalCenter
                                text: btCol.myDevs.length > 0 ? I18n.tr("My Devices") : I18n.tr("Nearby Devices")
                                color: pp.fg2
                                font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                            }
                            Row {
                                anchors.right: parent.right; anchors.rightMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 4
                                Text {
                                    visible: root.btScanning
                                    text: I18n.tr("Scanning\u2026")
                                    color: pp.fg2; font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 11
                                }
                                Text {
                                    visible: !root.btScanning
                                    text: I18n.tr("Scan")
                                    color: root.accent; font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                    MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: root.scanBt() }
                                }
                            }
                        }

                        // the list
                        Flickable {
                            id: btFlick
                            visible: root.btOn && (btCol.myDevs.length > 0 || btCol.otherDevs.length > 0)
                            width: parent.width
                            height: Math.min(btList.height, 300)
                            contentWidth: width
                            contentHeight: btList.height
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Column {
                                id: btList
                                width: btFlick.width
                                spacing: 2
                                Repeater {
                                    model: btCol.myDevs
                                    delegate: Item {
                                        id: devRow
                                        required property var modelData
                                        readonly property bool busy: root.btBusy === modelData.mac
                                        width: btList.width; height: 46

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 12
                                            color: pp.hover
                                            opacity: bma.containsMouse ? 1 : 0
                                            Behavior on opacity { NumberAnimation { duration: 90 } }
                                        }

                                        Rectangle {
                                            x: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 32; height: 32; radius: 16
                                            color: devRow.modelData.connected ? root.accent : pp.btnOff
                                            Behavior on color { ColorAnimation { duration: 120 } }
                                            Glyph {
                                                anchors.centerIn: parent
                                                width: 16; height: 16
                                                kind: devRow.modelData.icon || "bluetooth"
                                                color: devRow.modelData.connected ? "white" : pp.fg
                                            }
                                        }

                                        Column {
                                            x: 50
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 50 - 14
                                            spacing: 1
                                            Text {
                                                width: parent.width
                                                elide: Text.ElideRight
                                                text: devRow.modelData.name || devRow.modelData.mac
                                                color: pp.fg
                                                font.family: root.fontForWeight(devRow.modelData.connected ? Font.DemiBold : Font.Normal, pp.fam); font.pixelSize: 13
                                                font.weight: devRow.modelData.connected ? Font.DemiBold : Font.Normal
                                            }
                                            Text {
                                                width: parent.width
                                                elide: Text.ElideRight
                                                text: devRow.busy
                                                      ? (devRow.modelData.connected ? I18n.tr("Disconnecting\u2026") : I18n.tr("Connecting\u2026"))
                                                      : (devRow.modelData.connected
                                                         ? (bma.containsMouse ? I18n.tr("Click to disconnect")
                                                            : (root.podsDaemonUp && root.podsAddress !== "" && (devRow.modelData.mac || "").toUpperCase() === root.podsAddress.toUpperCase()
                                                               ? (root.podsBatSummary(true) || root.podsModeLabel(root.podsMode, true))
                                                               : (I18n.tr("Connected") + (devRow.modelData.bat !== "" ? " \u00B7 " + devRow.modelData.bat + "%" : ""))))
                                                         : (bma.containsMouse ? I18n.tr("Click to connect") : I18n.tr("Not Connected")))
                                                color: pp.fg2
                                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 11
                                            }
                                        }

                                        MouseArea {
                                            id: bma
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: !devRow.busy
                                            onClicked: root.connectBt(devRow.modelData.mac, devRow.modelData.connected)
                                        }
                                    }
                                }

                                Text {
                                    visible: btCol.myDevs.length > 0 && btCol.otherDevs.length > 0
                                    width: btList.width
                                    leftPadding: 6; topPadding: 6; bottomPadding: 2
                                    text: I18n.tr("Other Devices")
                                    color: pp.fg2
                                    font.family: root.fontForWeight(Font.DemiBold, pp.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                }

                                Repeater {
                                    model: btCol.otherDevs
                                    delegate: Item {
                                        id: otherRow
                                        required property var modelData
                                        readonly property bool busy: root.btBusy === modelData.mac
                                        width: btList.width; height: 42

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 12
                                            color: pp.hover
                                            opacity: oma.containsMouse ? 1 : 0
                                            Behavior on opacity { NumberAnimation { duration: 90 } }
                                        }

                                        Rectangle {
                                            x: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 28; height: 28; radius: 14
                                            color: pp.btnOff
                                            Glyph {
                                                anchors.centerIn: parent
                                                width: 14; height: 14
                                                kind: otherRow.modelData.icon || "bluetooth"
                                                color: pp.fg2
                                            }
                                        }

                                        Text {
                                            x: 46
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 46 - 70
                                            elide: Text.ElideRight
                                            text: otherRow.modelData.name || otherRow.modelData.mac
                                            color: pp.fg
                                            font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                                        }

                                        Text {
                                            visible: otherRow.busy || oma.containsMouse
                                            anchors.right: parent.right; anchors.rightMargin: 10
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: otherRow.busy ? I18n.tr("Connecting\u2026") : I18n.tr("Connect")
                                            color: root.accent
                                            font.family: root.fontForWeight(Font.Medium, pp.fam); font.pixelSize: 11; font.weight: Font.Medium
                                        }

                                        MouseArea {
                                            id: oma
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: !otherRow.busy
                                            onClicked: root.connectBt(otherRow.modelData.mac, false)
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: root.btError !== ""
                            width: parent.width
                            leftPadding: 6; rightPadding: 6
                            wrapMode: Text.WordWrap
                            text: root.btError
                            color: "#FF6961"
                            font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 12
                        }

                        Rectangle { width: parent.width; height: 1; color: pp.sep }
                        Item {
                            visible: root.podsKnown
                            width: parent.width; height: 30
                            Rectangle {
                                anchors.fill: parent; radius: 8
                                color: root.accent
                                visible: bpa.containsMouse
                            }
                            Glyph {
                                x: 10; anchors.verticalCenter: parent.verticalCenter
                                width: 13; height: 13; kind: "airpods"
                                color: bpa.containsMouse ? "white" : pp.fg2
                            }
                            Text {
                                x: 28; anchors.verticalCenter: parent.verticalCenter
                                text: root.podsName + " \u2026"
                                color: bpa.containsMouse ? "white" : pp.fg
                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                            }
                            Glyph {
                                anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                                width: 10; height: 10; kind: "chevR"
                                color: bpa.containsMouse ? "white" : pp.fg2
                            }
                            MouseArea {
                                id: bpa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: {
                                    root.refreshPods();
                                    ui.ccPage = "airpods";
                                    if (!btCol.showBack) ui.openPop("cc", 0);
                                }
                            }
                        }
                        Item {
                            width: parent.width; height: 30
                            Rectangle {
                                anchors.fill: parent; radius: 8
                                color: root.accent
                                visible: bsa.containsMouse
                            }
                            Text {
                                x: 10; anchors.verticalCenter: parent.verticalCenter
                                text: I18n.tr("Bluetooth Settings\u2026")
                                color: bsa.containsMouse ? "white" : pp.fg
                                font.family: root.fontForWeight(Font.Normal, pp.fam); font.pixelSize: 13
                            }
                            MouseArea {
                                id: bsa
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: { ui.pop = ""; root.openSettings("bluetooth"); }
                            }
                        }
                    }
                }

                // ═════════ bluetooth popover ═════════
                Item {
                    id: btPop
                    z: 10
                    // same morph as the Wi-Fi popover: one glass shape grows out of the bluetooth icon, blurred, and sharpens
                    // as it opens; closing folds it back into the icon.
    readonly property real ps: root.barPopupScale
                    readonly property real fullW: 320
                    readonly property real fullH: (btLoad.item ? btLoad.item.height : 120) + 24
                    // the rectangle it grows from (the bar icon, in screen px) and the one it grows into
                    readonly property real srcW: 26
                    readonly property real srcH: 22
                    readonly property real srcX: ui.menuX + 1
                    readonly property real srcY: Math.max(0, (root.barHeight - srcH) / 2)
                    readonly property real dstX: Math.max(6, Math.min(ui.width - fullW * ps - 8, ui.menuX + 14 - fullW * ps / 2))
                    readonly property real dstY: root.barHeight + 6

                    readonly property bool opening: ui.pop === "bt"
                    property real openT: opening ? 1 : 0
                    Behavior on openT {
                        NumberAnimation {
                            duration: btPop.opening ? 520 : 220
                            easing.type: btPop.opening ? Easing.OutBack : Easing.InOutCubic
                            easing.overshoot: 0.7
                        }
                    }
                    readonly property real t: Math.max(0, Math.min(1, openT))
                    readonly property real contentT: Math.max(0, Math.min(1, (openT - 0.28) / 0.55))

                    width: (srcW + (fullW * ps - srcW) * openT) / ps
                    height: (srcH + (fullH * ps - srcH) * openT) / ps
                    x: srcX + (dstX - srcX) * openT
                    y: srcY + (dstY - srcY) * openT
                    opacity: Math.min(1, t * 4)
                    visible: openT > 0.002
                    scale: ps
                    transformOrigin: Item.TopLeft

                    // morph blur: only exists while the animation runs, so the open panel is drawn directly (crisp text)
                    readonly property real blurAmt: Math.pow(1 - t, 1.3)
                    readonly property bool morphing: openT > 0.002 && Math.abs(openT - 1) > 0.002
                    layer.enabled: morphing
                    layer.smooth: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blurMax: 48
                        blur: btPop.blurAmt * 0.9
                        autoPaddingEnabled: true
                    }

                    PopGlassCtx { id: btPopGlass; pop: btPop; frame: ui; source: ui.glassSrc; fullW: btPop.fullW; fullH: btPop.fullH }
                    GGlass { anchors.fill: parent; gx: btPopGlass.ctx; cornerR: Math.min(26, 8 + 18 * btPop.t); thickness: 22; shadowAmt: 0; flatInner: 1 }
                    MacParts.MenuBorder { z: 2; anchors.fill: parent; cornerR: Math.min(26, 8 + 18 * btPop.t); dark: btPopGlass.ctx.dark; tint: btPopGlass.ctx.borderTint; amount: 1 }   // same border as the top-bar menus
                    MouseArea { anchors.fill: parent }

                    // the content keeps its full size and is revealed by the growing glass (clipped)
                    Item {
                        anchors.fill: parent
                        anchors.margins: 1
                        clip: true
                        Loader {
                            id: btLoad
                            sourceComponent: btContent
                            x: 11; y: 11 + 10 * (1 - btPop.contentT)
                            width: btPop.fullW - 24
                            opacity: btPop.contentT
                        }
                    }
                }

                // ═════════ calendar ═════════
                Item {
                    id: cal
                    z: 10
                    width: 310
                    height: calCol.height + 28
                    x: Math.max(6, ui.width - width - 8)
                    y: root.barHeight + 6
                    opacity: ui.pop === "cal" ? 1 : 0
                    visible: opacity > 0
                    scale: root.barPopupScale * (ui.pop === "cal" ? 1 : 0.96)
                    transformOrigin: Item.TopRight
                    Behavior on opacity { NumberAnimation { duration: 110 } }
                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                    LGlass {
                        anchors.fill: parent
                        backdrop: ui.glassSrc
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.effDark
                        bx: cal.x; by: cal.y
                        cornerR: 24
                        tint: root.glassOpacity
                        thickness: 22
                        strength: 0.55 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: 42
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                        shadowAmt: 0
                        flatInner: 1
                        rimTint: 1
                        ringW: 1.4
                    }
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        cornerR: 24
                        dark: root.effDark
                        tint: root.menuBorderColor
                    }
                    Column {
                        id: calCol
                        x: 16; y: 14
                        width: parent.width - 32
                        spacing: 8

                        Text {
                            text: I18n.locale().toString(clock.date, "dddd")
                            color: pal.fg2
                            font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 12; font.weight: Font.DemiBold
                        }
                        Text {
                            text: I18n.locale().toString(clock.date, I18n.tr("d MMMM yyyy"))
                            color: pal.fg
                            font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 22; font.weight: Font.DemiBold
                        }
                        Item { width: 1; height: 2 }
                        Item {
                            width: parent.width; height: 26
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.locale().monthName(ui.calMonth, Locale.LongFormat) + " " + ui.calYear
                                color: pal.fg
                                font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 14; font.weight: Font.DemiBold
                            }
                            Row {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2
                                Repeater {
                                    model: [{ k: "chevL", d: -1 }, { k: "chevR", d: 1 }]
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: 26; height: 26; radius: 13
                                        color: cna.containsMouse ? pal.hover : "transparent"
                                        Glyph { anchors.centerIn: parent; width: 13; height: 13; kind: parent.modelData.k; color: pal.fg }
                                        MouseArea { id: cna; anchors.fill: parent; hoverEnabled: true; onClicked: ui.shiftMonth(parent.modelData.d) }
                                    }
                                }
                            }
                        }
                        Row {
                            Repeater {
                                model: 7
                                delegate: Text {
                                    required property int index
                                    width: calCol.width / 7
                                    horizontalAlignment: Text.AlignHCenter
                                    text: I18n.locale().dayName((index + (root.weekStartsMonday ? 1 : 0)) % 7, Locale.ShortFormat).substring(0, 2)
                                    color: pal.fg2
                                    font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                }
                            }
                        }
                        Grid {
                            columns: 7
                            Repeater {
                                model: ui.calData
                                delegate: Item {
                                    required property var modelData
                                    width: calCol.width / 7
                                    height: 32
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 28; height: 28; radius: 14
                                        color: parent.modelData.today ? root.accent : "transparent"
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        text: parent.modelData.n
                                        color: parent.modelData.today ? "white" : (parent.modelData.cur ? pal.fg : pal.fg3)
                                        font.family: root.fontForWeight(parent.modelData.today ? Font.DemiBold : Font.Normal, pal.fam)
                                        font.pixelSize: 13
                                        font.weight: parent.modelData.today ? Font.DemiBold : Font.Normal
                                    }
                                }
                            }
                        }
                    }
                }

                // ═════════ Control Center ═════════
                // No panel behind it: every tile and every button is its own piece of Liquid Glass.
                Item {
                    id: cc
                    z: 10
                    width: 300
                    height: ui.ccPage === "" ? ccCol.height : (ui.ccPage === "wifi" ? ccWifiPage.height : (ui.ccPage === "bt" ? ccBtPage.height : (ui.ccPage === "airpods" ? ccAirPodsPage.height : (ui.ccPage === "airdrop" ? ccAirdropPage.height : (ui.ccPage === "media" ? ccMediaPage.height : ccSoundPage.height)))))
                    x: Math.max(8, ui.width - width - 10)
                    y: root.barHeight + 6
                    // opening (ColorOS 17): the panel springs out from the Control Center button, overshoots a little and
                    // settles, while the controls stretch up into place one row after another. Closing is quick and flat.
                    readonly property bool opening: ui.pop === "cc"
                    property int openSeq: 0
                    property real openT: opening ? 1 : 0
                    Behavior on openT {
                        NumberAnimation {
                            duration: cc.opening ? 520 : 150
                            easing.type: cc.opening ? Easing.OutBack : Easing.OutCubic
                            easing.overshoot: 1.5
                        }
                    }
                    opacity: Math.max(0, Math.min(1, openT * 2.2))
                    visible: opacity > 0
                    // morph: the panel grows out of the button a little while it springs open
                    scale: root.barPopupScale * (0.94 + 0.06 * Math.min(1.0, openT))
                    transformOrigin: Item.TopRight
                    // morph blur: the whole panel starts out of focus and sharpens as it opens; on close it blurs out again.
                    // The layer only exists while the animation runs, so the open panel is drawn directly (crisp text, no extra pass).
                    readonly property real blurAmt: Math.pow(Math.max(0, 1 - Math.min(1, openT)), 1.4)
                    readonly property bool morphing: openT > 0.002 && Math.abs(openT - 1) > 0.002
                    layer.enabled: morphing
                    layer.smooth: true
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blurMax: 40
                        blur: cc.blurAmt * 0.85
                        autoPaddingEnabled: true
                    }
                    // the panel itself never moves above the bar (the menu bar is transparent, so anything that did would
                    // show straight through it). The motion lives in the controls: they slide up into place inside it.
                    onOpeningChanged: if (opening) openSeq++
                    onVisibleChanged: if (visible) { root.refreshWifi(); root.refreshBt(); root.refreshBrightness(); root.refreshPods(); root.refreshAirdrop(); }

                    // Swallow right-clicks inside the Control Center background (so click-away doesn't close it) and open ccCtx
                    MouseArea {
                        anchors.fill: parent
                        z: -1
                        acceptedButtons: Qt.AllButtons
                        onPressed: mouse => {
                            if (mouse.button === Qt.RightButton) ui.openCcMenu("", mouse.x, mouse.y);
                            else ui.closeCcMenu();
                        }
                    }

                    ShaderEffectSource {
                        id: ccSrc
                        sourceItem: ui.glassSrc
                        hideSource: true
                        live: true
                        visible: false
                        sourceRect: Qt.rect(cc.x - 64 * root.barPopupScale, cc.y - 64 * root.barPopupScale,
                                            cc.width + 128 * root.barPopupScale, cc.height + 128 * root.barPopupScale)
                    }
                    MultiEffect {
                        id: ccBlurFx
                        source: ccSrc
                        width: ccSrc.sourceRect.width; height: ccSrc.sourceRect.height
                        blurEnabled: true
                        blurMax: 64
                        blur: Math.min(0.14, (1.5 + (ccg.blur * ccg.blurMul) * 0.14) / 64.0)
                        autoPaddingEnabled: false
                        visible: false
                    }
                    // real Gaussian pre-blur of the backdrop (Qt MultiEffect): the glass shader refracts THIS texture,
                    // so there are no sampled copies of the background any more
                    ShaderEffectSource {
                        id: ccBlur
                        sourceItem: ccBlurFx
                        live: true
                        mipmap: true
                        visible: false
                    }
                    MultiEffect {
                        id: ccBlur2Fx
                        source: ccBlur
                        width: ccSrc.sourceRect.width; height: ccSrc.sourceRect.height
                        blurEnabled: false
                        blurMax: 64
                        blur: 0.0
                        autoPaddingEnabled: false
                        visible: false
                    }
                    // second Gaussian pass: only active when the slider goes past a single pass's 64 px limit
                    ShaderEffectSource {
                        id: ccBlur2
                        sourceItem: null
                        live: false
                        visible: false
                    }
                    GlassCtx {
                        id: ccg
                        src: ccBlur
                        srcRect: ccSrc.sourceRect
                        frame: ui
                        liquid: root.liquidActive
                        shaderUrl: root.glassShaderUrl
                        dark: root.ccDark
                        // macOS style: the panel is the glass, so each control only keeps a faint shape on top of it
                        property bool niriTiles: root.nativeBackdrop
                        tint: root.ccStyle === "macos" ? root.glassOpacity * 0.40
                            : (root.nativeBackdrop ? root.glassOpacity * 0.65 : root.glassOpacity * 0.72)
                        strength: root.ccStyle === "macos" ? root.glassLiquid * 0.45
                            : (root.nativeBackdrop ? root.glassLiquid * 1.05 : root.glassLiquid)
                        rim: root.ccStyle === "macos" ? root.glassRim * 0.55
                            : root.glassRim * 1.15
                        blurMul: root.nativeBackdrop && root.ccStyle !== "macos" ? 0.65 : 1.0
                        rimTint: 1
                        ringW: 0                            // the border is the QML CornerBorder now (see component CornerBorder)
                        borderTint: root.menuBorderColor
                        borderAmount: 1                     // strength of the CornerBorder on every tile / button / the panel
                        whiteEdge: false                    // no light inner ring on the non-liquid fallback pane
                        grain: root.glassGrain
                        blur: Math.max(10, root.glassBlur)
                        debug: root.glassDebug
                        onFailed: root.glassState = "failed"
                    }

                    // ── the controls themselves (instantiated by the grid below) ──
                    function ccComp(id) {
                        switch (id) {
                        case "wifi": return cWifi;
                        case "bluetooth": return cBt;
                        case "airpods": return cAirPods;
                        case "airdrop": return cAirDrop;
                        case "airplane": return cAirplane;
                        case "focus": return cFocus;
                        case "nightshift": return cNight;
                        case "keepawake": return cAwake;
                        case "darkmode": return cDark;
                        case "nowplaying": return cNowPlaying;
                        case "display": return cDisplay;
                        case "sound": return cSound;
                        case "record": return cRecord;
                        case "gaming": return cGaming;
                        }
                        return null;
                    }
                    Component {
                        id: cWifi
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.wifiOn
                            kind: "wifi"; level: root.wifiOn ? (root.wifiLevel || 3) : 3
                            onTint: String(root.accent)
                            title: I18n.tr("Wi-Fi")
                            subtitle: !root.wifiOn ? I18n.tr("Off") : (root.wifiSsid !== "" ? root.wifiSsid : I18n.tr("Not Connected"))
                            hasArrow: true
                            onClicked: { root.wifiError = ""; root.scanWifi(); root.refreshConnections(); ui.ccPage = "wifi"; }
                            onArrowClicked: { root.wifiError = ""; root.scanWifi(); root.refreshConnections(); ui.ccPage = "wifi"; }
                        }
                    }
                    Component {
                        id: cBt
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.btOn
                            kind: "bluetooth"
                            onTint: String(root.accent)
                            title: I18n.tr("Bluetooth")
                            subtitle: !root.btOn ? I18n.tr("Off") : (root.btConnected > 0 ? (root.btConnectedName || (root.btConnected + I18n.tr(" Connected"))) : I18n.tr("Not Connected"))
                            hasArrow: true
                            onClicked: { root.btError = ""; root.scanBt(); root.refreshBt(); ui.ccPage = "bt"; }
                            onArrowClicked: { root.btError = ""; root.scanBt(); root.refreshBt(); ui.ccPage = "bt"; }
                        }
                    }
                    Component {
                        id: cAirPods
                        CCTile {
                            id: apTile
                            t: ccPal; gx: ccg
                            readonly property bool isSmall: width <= 110
                            readonly property bool isBig: !isSmall && height > 100
                            on: root.podsConnected
                            clickable: !isBig
                            radius: isBig ? 30 : 34
                            onClicked: { root.refreshPods(); ui.ccPage = "airpods"; }

                            // 1x1 circle mode
                            Glyph {
                                visible: apTile.isSmall
                                anchors.centerIn: parent
                                width: 23; height: 23
                                kind: "airpods"
                                color: root.podsConnected ? String(root.accent) : apTile.fg
                            }

                            // 2x1 wide pill mode
                            CCBtn {
                                visible: !apTile.isSmall && !apTile.isBig
                                z: 3
                                glass: false
                                t: ccPal; gx: ccg
                                d: 40; x: 12; y: (apTile.height - height) / 2
                                kind: "airpods"
                                on: root.podsConnected
                                onTint: String(root.accent)
                                onClicked: root.cyclePodsMode()
                            }
                            Column {
                                visible: !apTile.isSmall && !apTile.isBig
                                x: 62
                                y: (apTile.height - height) / 2
                                width: apTile.width - x - 26
                                spacing: 1
                                Text {
                                    width: parent.width; elide: Text.ElideRight
                                    text: root.podsKnown ? root.podsName : I18n.tr("AirPods")
                                    color: ccPal.fg
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 13; font.weight: Font.DemiBold
                                }
                                Text {
                                    width: parent.width; elide: Text.ElideRight
                                    text: root.podsTileSubtitle()
                                    color: ccPal.fg2
                                    font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 11
                                }
                            }
                            Glyph {
                                visible: !apTile.isSmall && !apTile.isBig
                                anchors.right: parent.right; anchors.rightMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                width: 11; height: 11; kind: "chevR"; color: ccPal.fg2
                                opacity: apTile.hovered ? 1 : 0.45
                                Behavior on opacity { NumberAnimation { duration: 150 } }
                            }

                            // 2x2 square card: quick header + battery + direct noise control pills
                            Item {
                                visible: apTile.isBig
                                anchors.fill: parent
                                Item {
                                    x: 10; y: 10
                                    width: parent.width - 20; height: 42
                                    CCBtn {
                                        z: 3; glass: false
                                        t: ccPal; gx: ccg
                                        d: 38; x: 0; y: 2
                                        kind: "airpods"
                                        on: root.podsConnected
                                        onTint: String(root.accent)
                                        onClicked: root.cyclePodsMode()
                                    }
                                    Column {
                                        x: 46; y: 4
                                        width: parent.width - 46 - 16
                                        spacing: 1
                                        Text {
                                            width: parent.width; elide: Text.ElideRight
                                            text: root.podsKnown ? root.podsName : I18n.tr("AirPods")
                                            color: ccPal.fg
                                            font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 13; font.weight: Font.DemiBold
                                        }
                                        Text {
                                            width: parent.width; elide: Text.ElideRight
                                            text: !root.podsDaemonUp ? I18n.tr("Daemon Off")
                                                : (!root.podsConnected ? (root.podsKnown ? I18n.tr("Not Connected") : I18n.tr("Unavailable"))
                                                   : (root.podsBatSummary(true) || root.podsModeLabel(root.podsMode, true)))
                                            color: ccPal.fg2
                                            font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 10
                                        }
                                    }
                                    Glyph {
                                        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                        width: 11; height: 11; kind: "chevR"; color: ccPal.fg2
                                    }
                                    MouseArea {
                                        anchors.fill: parent; anchors.leftMargin: 42
                                        onClicked: { root.refreshPods(); ui.ccPage = "airpods"; }
                                    }
                                }

                                Row {
                                    visible: root.podsDaemonUp && root.podsConnected
                                    x: 10; y: apTile.height - height - 12
                                    width: apTile.width - 20
                                    spacing: 4
                                    Repeater {
                                        model: root.podsAvailableModes()
                                        delegate: Rectangle {
                                            id: apBigModeBtn
                                            required property string modelData
                                            readonly property int cnt: Math.max(1, root.podsAvailableModes().length)
                                            readonly property bool active: root.podsMode === modelData
                                            width: (parent.width - (cnt - 1) * 4) / cnt
                                            height: 52; radius: 14
                                            color: active ? String(root.accent) : (apBmMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                            Behavior on color { ColorAnimation { duration: 140 } }
                                            Glyph {
                                                anchors.horizontalCenter: parent.horizontalCenter; y: 10
                                                width: 15; height: 15
                                                kind: apBigModeBtn.modelData === "off" ? "noise_off" : apBigModeBtn.modelData
                                                color: apBigModeBtn.active ? "white" : ccPal.fg
                                            }
                                            Text {
                                                anchors.horizontalCenter: parent.horizontalCenter; y: 31
                                                width: parent.width - 4; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                                                text: root.podsModeLabel(apBigModeBtn.modelData, true)
                                                color: apBigModeBtn.active ? "white" : ccPal.fg2
                                                font.family: root.fontForWeight(apBigModeBtn.active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                font.pixelSize: 9; font.weight: apBigModeBtn.active ? Font.DemiBold : Font.Normal
                                            }
                                            MouseArea {
                                                id: apBmMa
                                                anchors.fill: parent; hoverEnabled: true
                                                onClicked: root.setPodsMode(apBigModeBtn.modelData)
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: !root.podsDaemonUp || !root.podsConnected
                                    x: 12; y: apTile.height - height - 14
                                    width: apTile.width - 24; height: 34; radius: 12
                                    color: apBigActMa.containsMouse ? String(root.accent) : ccPal.btnOff
                                    Text {
                                        anchors.centerIn: parent
                                        text: !root.podsDaemonUp ? I18n.tr("Start Daemon") : (root.podsKnown ? I18n.tr("Connect AirPods") : I18n.tr("Open Settings"))
                                        color: apBigActMa.containsMouse ? "white" : ccPal.fg
                                        font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                    }
                                    MouseArea {
                                        id: apBigActMa; anchors.fill: parent; hoverEnabled: true
                                        onClicked: !root.podsDaemonUp ? root.startPodDaemon() : (root.podsKnown ? root.togglePodsConnect() : (ui.ccPage = "airpods"))
                                    }
                                }
                            }
                        }
                    }
                    Component {
                        id: cAirDrop
                        CCButton {
                            t: ccPal; gx: ccg
                            splitIconClick: true
                            on: root.airdropOn
                            kind: "airdrop"
                            onTint: "#007AFF"
                            title: I18n.tr("AirDrop")
                            subtitle: !root.airdropOn ? I18n.tr("Receiving Off")
                                : (root.airdropSending ? I18n.tr("Sending\u2026")
                                   : (root.airdropTrusted.length > 0 ? (I18n.tr("Trusted") + " \u00B7 " + root.airdropTrusted.length) : I18n.tr("Everyone")))
                            hasArrow: true
                            onIconClicked: root.toggleAirdrop()
                            onClicked: {
                                if (width <= 110) { root.toggleAirdrop(); return; }
                                root.refreshAirdrop();
                                root.scanAirdrop();
                                ui.ccPage = "airdrop";
                            }
                            onArrowClicked: {
                                root.refreshAirdrop();
                                root.scanAirdrop();
                                ui.ccPage = "airdrop";
                            }
                        }
                    }
                    Component {
                        id: cAirplane
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.airplane
                            kind: "airplane"
                            title: I18n.tr("Airplane Mode")
                            subtitle: root.airplane ? I18n.tr("On") : I18n.tr("Off")
                            onClicked: root.toggleAirplane()
                        }
                    }
                    Component {
                        id: cFocus
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.dnd
                            kind: "moon"
                            title: I18n.tr("Focus")
                            subtitle: root.dnd ? I18n.tr("On") : I18n.tr("Off")
                            onClicked: root.toggleDnd()
                        }
                    }
                    Component {
                        id: cGaming
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.gaming
                            kind: "gamepad"; onTint: "#30D158"
                            title: I18n.tr("Game Mode")
                            subtitle: root.gamingAutoActive && !root.gamingMode ? I18n.tr("On (game detected)") : (root.gaming ? I18n.tr("On") : (root.gamingAuto ? I18n.tr("Auto") : I18n.tr("Off")))
                            onClicked: root.gamingMode = !root.gaming
                        }
                    }
                    Component {
                        id: cRecord
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.recording
                            kind: root.recording ? "stoprec" : "record"; onTint: "#FF453A"
                            title: root.recording ? "Stop" : I18n.tr("Record")
                            subtitle: root.recording ? root.recTime() : I18n.tr("Screen")
                            onClicked: root.toggleRecording()
                        }
                    }
                    Component {
                        id: cNight
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.nightOn
                            kind: "nightshift"
                            title: I18n.tr("Night Shift")
                            subtitle: root.nightOn ? I18n.tr("On") : I18n.tr("Off")
                            onClicked: root.setNightLight(!root.nightOn)
                        }
                    }
                    Component {
                        id: cAwake
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.keepAwake
                            kind: "coffee"
                            title: I18n.tr("Keep Awake")
                            subtitle: root.keepAwake ? I18n.tr("On") : I18n.tr("Off")
                            onClicked: root.keepAwake = !root.keepAwake
                        }
                    }
                    Component {
                        id: cDark
                        CCButton {
                            t: ccPal; gx: ccg
                            on: root.darkMode
                            kind: "contrast"
                            title: I18n.tr("Dark Mode")
                            subtitle: root.darkMode ? I18n.tr("On") : I18n.tr("Off")
                            onClicked: root.setAppearance(root.darkMode ? "light" : "dark")
                        }
                    }
                    Component {
                        id: cNowPlaying
                        CCTile {
                            id: np
                            t: ccPal; gx: ccg
                            readonly property var pl: root.player
                            // macOS: a click on the module (not on its controls) expands it inside the Control Center
                            clickable: true
                            onClicked: ui.ccPage = "media"
                            readonly property bool wide: width > 200
                            readonly property bool compact: wide && height < 100
                            radius: compact ? 33 : (wide ? 30 : 34)
                            function fmt(sec) {
                                var v = Math.max(0, Math.round(sec)), m = Math.floor(v / 60), r = v % 60;
                                return m + ":" + (r < 10 ? "0" : "") + r;
                            }
                            readonly property bool hasLen: !!pl && pl.lengthSupported && pl.positionSupported && pl.length > 0
                            readonly property real frac: hasLen ? Math.max(0, Math.min(1, pl.position / pl.length)) : 0
                            Timer {
                                interval: 500; repeat: true
                                running: np.wide && !np.compact && !!np.pl && np.pl.isPlaying && ui.pop === "cc"
                                onTriggered: { try { np.pl.positionChanged(); } catch (e) { } }
                            }
                            Rectangle {
                                id: art
                                x: np.compact ? 8 : 12
                                y: x
                                width: np.compact ? np.height - 16 : (np.wide ? np.height - 30 : 52)
                                height: width
                                radius: np.compact ? 18 : (np.wide ? 18 : 10)
                                color: ccPal.btnOff
                                Glyph { visible: artImg.status !== Image.Ready; anchors.centerIn: parent; width: np.wide && !np.compact ? 40 : 22; height: width; kind: "note"; color: ccPal.fg2 }
                                Item {
                                    id: artMask
                                    anchors.fill: parent
                                    visible: false
                                    layer.enabled: true
                                    layer.smooth: true
                                    Rectangle { anchors.fill: parent; radius: art.radius; color: "black" }
                                }
                                Image {
                                    id: artImg
                                    anchors.fill: parent
                                    source: np.pl && np.pl.trackArtUrl ? np.pl.trackArtUrl : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    smooth: true
                                    layer.enabled: true
                                    layer.smooth: true
                                    layer.effect: MultiEffect {
                                        maskEnabled: true
                                        maskSource: artMask
                                        maskThresholdMin: 0.5
                                        maskSpreadAtMin: 1.0
                                    }
                                }
                                Rectangle {
                                    anchors.fill: parent
                                    radius: art.radius
                                    color: "transparent"
                                    border.width: 1
                                    border.color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.10)
                                }
                                // macOS: the artwork opens the app that is playing
                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !!np.pl
                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: { if (root.raisePlayer(np.pl)) ui.pop = ""; }
                                }
                            }
                            Column {
                                x: np.wide ? art.x + art.width + 14 : 12
                                y: np.compact ? (np.height - height) / 2 : (np.wide ? 14 : 66)
                                width: np.compact ? parent.width - x - 12 - outBtn.width - 8 - ctrlRow.width - 8
                                       : (np.wide ? parent.width - x - 12 - 40 : parent.width - 24)
                                spacing: 1
                                Text {
                                    width: parent.width; elide: Text.ElideRight
                                    text: np.pl && np.pl.trackTitle ? np.pl.trackTitle : (np.wide ? I18n.tr("Not Playing") : I18n.tr("Now Playing"))
                                    color: np.pl ? ccPal.fg : ccPal.fg2
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 13; font.weight: Font.DemiBold
                                }
                                Text {
                                    visible: np.pl !== null && np.pl !== undefined
                                    width: parent.width; elide: Text.ElideRight
                                    text: np.pl && np.pl.trackArtist ? np.pl.trackArtist : ""
                                    color: ccPal.fg2; font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12
                                }
                            }
                            CCBtn {
                                id: outBtn
                                visible: np.wide
                                t: ccPal; gx: ccg
                                d: 32
                                glass: false
                                x: parent.width - 12 - width; y: np.compact ? (np.height - height) / 2 : 12
                                kind: "speaker"
                                onClicked: ui.ccPage = "sound"
                            }
                            Row {
                                id: ctrlRow
                                x: np.compact ? np.width - 12 - outBtn.width - 8 - width
                                   : (np.wide ? art.x + art.width + 14 + (np.width - (art.x + art.width + 14) - 12 - width) / 2 : (parent.width - width) / 2)
                                y: np.compact ? (np.height - height) / 2 : (np.wide ? 52 : parent.height - 38)
                                spacing: 2
                                opacity: np.pl ? 1 : 0.4
                                Repeater {
                                    model: np.compact ? ["play", "next"] : ["prev", "play", "next"]
                                    delegate: Item {
                                        id: pbtn
                                        required property string modelData
                                        width: 32; height: 30
                                        Glyph {
                                            anchors.centerIn: parent
                                            width: 26; height: 26
                                            kind: pbtn.modelData === "play" ? (np.pl && np.pl.isPlaying ? "pause" : "play") : pbtn.modelData
                                            color: ccPal.fg
                                            scale: pma.pressed ? 0.88 : 1
                                            Behavior on scale { NumberAnimation { duration: 230; easing.type: Easing.OutBack; easing.overshoot: 3.2 } }
                                        }
                                        MouseArea {
                                            id: pma
                                            anchors.fill: parent
                                            enabled: np.pl !== null && np.pl !== undefined
                                            onClicked: {
                                                var k = root.playerKey(np.pl);
                                                if (k !== "") root.lastPlayerDbus = k;
                                                if (pbtn.modelData === "prev") np.pl.previous();
                                                else if (pbtn.modelData === "next") np.pl.next();
                                                else root.mediaToggle(np.pl);
                                            }
                                        }
                                    }
                                }
                            }
                            Item {
                                id: prog
                                visible: np.wide && !np.compact
                                x: art.x + art.width + 14
                                y: np.height - 12 - 34
                                width: np.width - x - 14
                                height: 34
                                Rectangle {
                                    id: progTrack
                                    y: 6; width: parent.width; height: 5; radius: 2.5
                                    color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.16)
                                    Rectangle {
                                        width: parent.width * np.frac; height: parent.height; radius: parent.radius
                                        color: ccPal.fg
                                        opacity: np.hasLen ? 0.85 : 0
                                    }
                                }
                                MouseArea {
                                    anchors.left: parent.left; anchors.right: parent.right
                                    y: 0; height: 18
                                    enabled: np.hasLen && np.pl.canSeek
                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: mouse => { np.pl.position = Math.max(0, Math.min(1, mouse.x / width)) * np.pl.length; }
                                }
                                Text {
                                    y: 16
                                    text: np.hasLen ? np.fmt(np.pl.position) : "-:--"
                                    color: ccPal.fg2; font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 10; font.weight: Font.DemiBold
                                }
                                Text {
                                    y: 16; anchors.right: parent.right
                                    text: np.hasLen ? "-" + np.fmt(Math.max(0, np.pl.length - np.pl.position)) : "--:--"
                                    color: ccPal.fg2; font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 10; font.weight: Font.DemiBold
                                }
                            }
                        }
                    }
                    Component {
                        id: cDisplay
                        CCTile {
                            t: ccPal; gx: ccg
                            radius: 26
                            Text {
                                x: 14; y: 8
                                text: I18n.tr("Display")
                                color: ccPal.fg; font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                            HoverHandler { id: tileHovDisplay }
                            CCSlider {
                                tileHover: tileHovDisplay.hovered
                                t: ccPal
                                gx: ccg; glassMul: root.ccStyle === "macos" ? 3 : 1
                                x: 12; y: 28
                                width: parent.width - 24
                                value: root.brightness
                                leftKind: "sun"; leftLevel: 1
                                rightKind: "sun"; rightLevel: 3
                                onMoved: v => root.setBrightness(v)
                            }
                        }
                    }
                    Component {
                        id: cSound
                        CCTile {
                            t: ccPal; gx: ccg
                            radius: 26
                            Item {
                                x: 0; y: 0; width: parent.width; height: 26
                                Text {
                                    x: 14; y: 8
                                    text: I18n.tr("Sound")
                                    color: ccPal.fg; font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 12; font.weight: Font.DemiBold
                                }
                                Row {
                                    anchors.right: parent.right; anchors.rightMargin: 14
                                    y: 8
                                    spacing: 4
                                    Text {
                                        visible: parent.parent.width >= 200
                                        width: Math.min(implicitWidth, 165)
                                        elide: Text.ElideRight
                                        text: root.sink ? root.audioSplit(root.sink.description || root.sink.name)[0] : ""
                                        color: sndHdrMa.containsMouse ? ccPal.fg : ccPal.fg2
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 11
                                    }
                                    Glyph {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 9; height: 9
                                        kind: "chevR"
                                        color: sndHdrMa.containsMouse ? ccPal.fg : ccPal.fg2
                                    }
                                }
                                MouseArea {
                                    id: sndHdrMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: ui.ccPage = "sound"
                                }
                            }
                            HoverHandler { id: tileHovSound }
                            CCSlider {
                                tileHover: tileHovSound.hovered
                                t: ccPal
                                gx: ccg; glassMul: root.ccStyle === "macos" ? 3 : 1
                                x: 12; y: 28
                                width: parent.width - 24 - 36
                                value: root.muted ? 0 : root.volume
                                leftKind: "speaker"; leftLevel: 1
                                rightKind: "speaker"; rightLevel: 3
                                onMoved: v => root.setVolume(v)
                            }
                            CCBtn {
                                t: ccPal; gx: ccg
                                d: 28
                                glass: false
                                x: parent.width - 12 - 28; y: 28
                                kind: "speaker"; level: root.muted ? 0 : 3
                                on: root.muted
                                onClicked: root.toggleMute()
                            }
                        }
                    }

                    // macOS Control Center: one frosted slab behind everything (the tiles sit on it, instead of each
                    // control being its own piece of glass)
                    Loader {
                        active: root.ccStyle === "macos"
                        x: -12; y: -12
                        width: cc.width + 24; height: cc.height + 24
                        sourceComponent: Item {
                            GGlass { anchors.fill: parent; gx: ccg; cornerR: 24; thickness: 26; strengthMul: 1.0; shadowAmt: 0.6 }
                            MacParts.CornerBorder { z: 2; anchors.fill: parent; cornerR: 24; dark: ccg.dark; tint: root.menuBorderColor; amount: ccg.borderAmount; lineW: 0.8 }
                        }
                    }

                    // Wi-Fi page: the network list opens inside the Control Center (back arrow in the header) instead of
                    // switching to the top-bar Wi-Fi popover
                    Item {
                        id: ccWifiPage
                        readonly property bool shown: ui.ccPage === "wifi"
                        width: parent.width
                        height: wifiPageLoad.height + 24
                        opacity: shown ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        GGlass { visible: root.ccStyle !== "macos"; anchors.fill: parent; gx: ccg; cornerR: 26; thickness: 22; shadowAmt: 0.45 }
                        MacParts.CornerBorder { visible: root.ccStyle !== "macos"; z: 2; anchors.fill: parent; cornerR: 26; dark: ccg.dark; tint: ccg.borderTint; amount: ccg.borderAmount; lineW: 0.8 }
                        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
                        Loader {
                            id: wifiPageLoad
                            active: ccWifiPage.shown || ccWifiPage.visible
                            x: 12; y: 12
                            width: parent.width - 24
                            sourceComponent: wifiContent
                            onLoaded: { item.pp = ccPal; item.showBack = true; item.back.connect(function () { ui.ccPage = ""; }); }
                        }
                    }

                    // Bluetooth page: the device list opens inside the Control Center, like the Wi-Fi page
                    Item {
                        id: ccBtPage
                        readonly property bool shown: ui.ccPage === "bt"
                        width: parent.width
                        height: btPageLoad.height + 24
                        opacity: shown ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        GGlass { visible: root.ccStyle !== "macos"; anchors.fill: parent; gx: ccg; cornerR: 26; thickness: 22; shadowAmt: 0.45 }
                        MacParts.CornerBorder { visible: root.ccStyle !== "macos"; z: 2; anchors.fill: parent; cornerR: 26; dark: ccg.dark; tint: ccg.borderTint; amount: ccg.borderAmount; lineW: 0.8 }
                        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
                        Loader {
                            id: btPageLoad
                            active: ccBtPage.shown || ccBtPage.visible
                            x: 12; y: 12
                            width: parent.width - 24
                            sourceComponent: btContent
                            onLoaded: { item.pp = ccPal; item.showBack = true; item.back.connect(function () { ui.ccPage = ""; }); }
                        }
                    }

                    // AirPods / podctl page inside Control Center
                    Item {
                        id: ccAirPodsPage
                        readonly property bool shown: ui.ccPage === "airpods"
                        width: parent.width
                        height: apPageCol.height + 24
                        opacity: shown ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        GGlass { visible: root.ccStyle !== "macos"; anchors.fill: parent; gx: ccg; cornerR: 26; thickness: 22; shadowAmt: 0.45 }
                        MacParts.CornerBorder { visible: root.ccStyle !== "macos"; z: 2; anchors.fill: parent; cornerR: 26; dark: ccg.dark; tint: ccg.borderTint; amount: ccg.borderAmount; lineW: 0.8 }
                        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
                        Column {
                            id: apPageCol
                            x: 12; y: 12
                            width: parent.width - 24
                            spacing: 6

                            // Header
                            Item {
                                width: parent.width; height: 34
                                Item {
                                    x: 0; width: 28; height: parent.height
                                    Glyph { anchors.centerIn: parent; width: 12; height: 12; kind: "chevL"; color: ccPal.fg }
                                    MouseArea { anchors.fill: parent; onClicked: ui.ccPage = "" }
                                }
                                Column {
                                    visible: !ui.podsRenaming
                                    x: 30; anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 30 - (apConnBtn.visible ? apConnBtn.width + 6 : 0)
                                    spacing: 0
                                    Row {
                                        width: parent.width; spacing: 5
                                        Text {
                                            width: Math.min(implicitWidth, parent.width - (apRenameIcon.visible ? 20 : 0))
                                            elide: Text.ElideRight
                                            text: root.podsKnown ? root.podsName : I18n.tr("AirPods")
                                            color: ccPal.fg
                                            font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 14; font.weight: Font.DemiBold
                                        }
                                        Item {
                                            id: apRenameIcon
                                            visible: root.podsKnown
                                            width: 16; height: 16
                                            anchors.verticalCenter: parent.verticalCenter
                                            Glyph {
                                                anchors.centerIn: parent; width: 11; height: 11; kind: "pencil"
                                                color: apRenMa.containsMouse ? ccPal.fg : ccPal.fg2
                                            }
                                            MouseArea {
                                                id: apRenMa; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true
                                                onClicked: {
                                                    apRenField.text = root.podsName;
                                                    ui.podsRenaming = true;
                                                    apRenField.forceActiveFocus();
                                                    apRenField.selectAll();
                                                }
                                            }
                                        }
                                    }
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: !root.podsDaemonUp ? I18n.tr("Daemon inactive")
                                            : (root.podsConnected ? (root.podsModelLabel(root.podsModel) || I18n.tr("Connected")) : I18n.tr("Disconnected"))
                                        color: ccPal.fg2
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 10
                                    }
                                }
                                // Inline rename field
                                Rectangle {
                                    visible: ui.podsRenaming
                                    x: 30; anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 34; height: 28; radius: 8
                                    color: ccPal.btnOff
                                    border.width: 1; border.color: String(root.accent)
                                    TextInput {
                                        id: apRenField
                                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 28
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: ccPal.fg; selectionColor: String(root.accent)
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12
                                        clip: true
                                        Keys.onEscapePressed: ui.podsRenaming = false
                                        Keys.onReturnPressed: {
                                            root.renamePods(text);
                                            ui.podsRenaming = false;
                                        }
                                    }
                                    Item {
                                        anchors.right: parent.right; anchors.rightMargin: 4; anchors.verticalCenter: parent.verticalCenter
                                        width: 20; height: 20
                                        Glyph { anchors.centerIn: parent; width: 11; height: 11; kind: "check"; color: String(root.accent) }
                                        MouseArea {
                                            anchors.fill: parent
                                            onClicked: { root.renamePods(apRenField.text); ui.podsRenaming = false; }
                                        }
                                    }
                                }
                                Rectangle {
                                    id: apConnBtn
                                    visible: root.podsKnown && !ui.podsRenaming
                                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                    width: apConnTxt.implicitWidth + 16; height: 24; radius: 12
                                    color: root.podsConnected
                                           ? (apConnMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                           : (apConnMa.containsMouse ? Qt.lighter(String(root.accent), 1.1) : String(root.accent))
                                    opacity: root.podsBusy ? 0.55 : 1
                                    Text {
                                        id: apConnTxt
                                        anchors.centerIn: parent
                                        text: root.podsBusy ? "\u2026" : (root.podsConnected ? I18n.tr("Disconnect") : I18n.tr("Connect"))
                                        color: root.podsConnected ? ccPal.fg : "white"
                                        font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        id: apConnMa; anchors.fill: parent; hoverEnabled: true; enabled: !root.podsBusy
                                        onClicked: root.togglePodsConnect()
                                    }
                                }
                            }
                            Rectangle { width: parent.width; height: 1; color: ccPal.sep }

                            Flickable {
                                id: apPageFlick
                                width: parent.width
                                height: Math.min(apPageBody.height, 440)
                                contentWidth: width
                                contentHeight: apPageBody.height
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds

                                Column {
                                    id: apPageBody
                                    width: apPageFlick.width
                                    spacing: 8

                                    // Daemon offline banner
                                    Rectangle {
                                        visible: !root.podsDaemonUp
                                        width: parent.width; height: 48; radius: 12
                                        color: ccPal.dark ? Qt.rgba(1, 0.7, 0.2, 0.14) : Qt.rgba(1, 0.6, 0, 0.12)
                                        border.width: 1; border.color: Qt.rgba(1, 0.65, 0.1, 0.35)
                                        Text {
                                            x: 12; anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 110; wrapMode: Text.WordWrap
                                            text: I18n.tr("podctld is stopped")
                                            color: ccPal.fg; font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 12; font.weight: Font.Medium
                                        }
                                        Rectangle {
                                            anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
                                            width: 82; height: 26; radius: 13
                                            color: startDmMa.containsMouse ? Qt.lighter(String(root.accent), 1.1) : String(root.accent)
                                            Text { anchors.centerIn: parent; text: I18n.tr("Start"); color: "white"; font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold }
                                            MouseArea { id: startDmMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.startPodDaemon() }
                                        }
                                    }

                                    // Battery strip (Left / Right / Case — live AAP, passive BLE, or cached last-seen)
                                    Column {
                                        visible: root.podsBatSource !== ""
                                        width: parent.width
                                        spacing: 4
                                        Row {
                                            width: parent.width
                                            spacing: 6
                                            opacity: root.podsBatSource === "cache" ? 0.74 : 1.0
                                            Repeater {
                                                model: {
                                                    var arr = [];
                                                    var showEar = root.podsConnected || root.podsBatSource === "ble";
                                                    arr.push({ label: I18n.tr("Left"), pct: root.podsShowLeft, chg: root.podsShowChgLeft, ear: showEar ? root.podsEarLabel(root.podsEarLeft) : "" });
                                                    arr.push({ label: I18n.tr("Right"), pct: root.podsShowRight, chg: root.podsShowChgRight, ear: showEar ? root.podsEarLabel(root.podsEarRight) : "" });
                                                    if (root.podsHasCaseBat)
                                                        arr.push({ label: I18n.tr("Case"), pct: root.podsShowCase, chg: root.podsShowChgCase, ear: "" });
                                                    return arr;
                                                }
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property int cnt: root.podsHasCaseBat ? 3 : 2
                                                    readonly property int pct: modelData.pct
                                                    width: (parent.width - (cnt - 1) * 6) / cnt
                                                    height: 54; radius: 12
                                                    color: ccPal.btnOff
                                                    Row {
                                                        x: 9; y: 7; spacing: 3
                                                        Text {
                                                            text: modelData.label
                                                            color: ccPal.fg2
                                                            font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 10; font.weight: Font.DemiBold
                                                        }
                                                        Glyph {
                                                            visible: modelData.chg
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: 10; height: 10; kind: "bolt"; color: "#30D158"
                                                        }
                                                        Rectangle {
                                                            visible: !modelData.chg && modelData.ear === I18n.tr("In Ear")
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            width: 5; height: 5; radius: 2.5; color: "#30D158"
                                                        }
                                                    }
                                                    Text {
                                                        x: 9; y: 21
                                                        text: pct >= 0 ? (pct + "%") : "\u2014"
                                                        color: ccPal.fg
                                                        font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 15; font.weight: Font.DemiBold
                                                    }
                                                    Rectangle {
                                                        x: 9; y: parent.height - 9
                                                        width: parent.width - 18; height: 3.5; radius: 1.75
                                                        color: ccPal.track
                                                        Rectangle {
                                                            width: pct >= 0 ? parent.width * Math.max(0.05, Math.min(1, pct / 100)) : 0
                                                            height: parent.height; radius: parent.radius
                                                            color: pct >= 0 && pct <= 20 ? "#FF453A" : "#30D158"
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                        Text {
                                            visible: root.podsBatAgeLabel() !== ""
                                            leftPadding: 4
                                            text: root.podsBatAgeLabel()
                                            color: root.podsBatSource === "ble" || (root.podsBleChgFresh && root.podsBleChgCase) ? "#30D158" : ccPal.fg2
                                            font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 10
                                        }
                                    }

                                    // Listening Mode
                                    Column {
                                        visible: root.podsDaemonUp && root.podsConnected && root.podsHasAnc
                                        width: parent.width
                                        spacing: 5
                                        Row {
                                            width: parent.width
                                            Text {
                                                leftPadding: 4
                                                text: I18n.tr("Noise Control")
                                                color: ccPal.fg2
                                                font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                            }
                                            Item { width: 1; height: 1 }
                                        }
                                        Row {
                                            width: parent.width
                                            spacing: 5
                                            Repeater {
                                                model: root.podsAvailableModes()
                                                delegate: Rectangle {
                                                    id: apModeBtn
                                                    required property string modelData
                                                    readonly property int cnt: Math.max(1, root.podsAvailableModes().length)
                                                    readonly property bool active: root.podsMode === modelData
                                                    width: (parent.width - (cnt - 1) * 5) / cnt
                                                    height: 48; radius: 12
                                                    color: active ? String(root.accent) : (apMdMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                                    Behavior on color { ColorAnimation { duration: 140 } }
                                                    Glyph {
                                                        anchors.horizontalCenter: parent.horizontalCenter; y: 8
                                                        width: 15; height: 15
                                                        kind: apModeBtn.modelData === "off" ? "noise_off" : apModeBtn.modelData
                                                        color: apModeBtn.active ? "white" : ccPal.fg
                                                    }
                                                    Text {
                                                        anchors.horizontalCenter: parent.horizontalCenter; y: 28
                                                        width: parent.width - 4; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                                                        text: root.podsModeLabel(apModeBtn.modelData, true)
                                                        color: apModeBtn.active ? "white" : ccPal.fg2
                                                        font.family: root.fontForWeight(apModeBtn.active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                        font.pixelSize: 10; font.weight: apModeBtn.active ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea {
                                                        id: apMdMa; anchors.fill: parent; hoverEnabled: true
                                                        onClicked: root.setPodsMode(apModeBtn.modelData)
                                                    }
                                                }
                                            }
                                        }
                                        // Adaptive Noise Strength (shown in Adaptive mode)
                                        Row {
                                            visible: root.podsMode === "adaptive" && root.podsHasAdaptive
                                            width: parent.width
                                            spacing: 4
                                            Repeater {
                                                model: [
                                                    { id: "less-noise", label: I18n.tr("Less Noise") },
                                                    { id: "default",    label: I18n.tr("Default") },
                                                    { id: "more-noise", label: I18n.tr("More Noise") }
                                                ]
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property bool active: root.podsAutoAnc === modelData.id
                                                    width: (parent.width - 8) / 3; height: 24; radius: 8
                                                    color: active ? ccPal.fg : (aaMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: modelData.label
                                                        color: active ? (ccPal.dark ? "#111111" : "#FFFFFF") : ccPal.fg2
                                                        font.family: root.fontForWeight(active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                        font.pixelSize: 10; font.weight: active ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea { id: aaMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsAutoAnc(modelData.id) }
                                                }
                                            }
                                        }
                                    }

                                    // Features toggles
                                    Column {
                                        visible: root.podsDaemonUp
                                        width: parent.width
                                        spacing: 2
                                        Repeater {
                                            model: [
                                                { key: "conv",  label: I18n.tr("Conversation Awareness"), sub: I18n.tr("Lowers media when speaking") },
                                                { key: "ear",   label: I18n.tr("In-Ear Auto-Pause"),      sub: I18n.tr("Pause/resume MPRIS media") },
                                                { key: "obanc", label: I18n.tr("One-Bud ANC"),            sub: I18n.tr("Keep ANC with one bud in") },
                                                { key: "auto",  label: I18n.tr("Auto-Connect"),           sub: I18n.tr("BlueZ trusted reconnect") },
                                                { key: "popup", label: I18n.tr("Case-Open Bubble"),       sub: I18n.tr("Show popup on lid/case wake") }
                                            ]
                                            delegate: Item {
                                                id: apSwRow
                                                required property var modelData
                                                readonly property bool vis: modelData.key === "conv" ? (root.podsConnected && root.podsHasConv)
                                                    : (modelData.key === "obanc" ? (root.podsConnected && root.podsHasAnc)
                                                       : ((modelData.key === "auto" || modelData.key === "popup") ? root.podsKnown : true))
                                                readonly property bool chk: modelData.key === "conv" ? root.podsConvAware
                                                    : (modelData.key === "ear" ? root.podsEarDetect
                                                       : (modelData.key === "obanc" ? root.podsOneBudAnc
                                                          : (modelData.key === "auto" ? root.podsAutoConnect : root.podsAutoPopup)))
                                                visible: vis
                                                width: parent.width; height: vis ? 38 : 0
                                                Column {
                                                    x: 4; anchors.verticalCenter: parent.verticalCenter
                                                    width: parent.width - 54
                                                    Text {
                                                        width: parent.width; elide: Text.ElideRight
                                                        text: apSwRow.modelData.label; color: ccPal.fg
                                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12
                                                    }
                                                    Text {
                                                        width: parent.width; elide: Text.ElideRight
                                                        text: apSwRow.modelData.sub; color: ccPal.fg2
                                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 10
                                                    }
                                                }
                                                PSwitch {
                                                    t: ccPal
                                                    anchors.right: parent.right; anchors.rightMargin: 2
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    checked: apSwRow.chk
                                                    onToggled: {
                                                        if (apSwRow.modelData.key === "conv") root.togglePodsConv();
                                                        else if (apSwRow.modelData.key === "ear") root.togglePodsEar();
                                                        else if (apSwRow.modelData.key === "obanc") root.togglePodsOneBudAnc();
                                                        else if (apSwRow.modelData.key === "auto") root.togglePodsAutoConnect();
                                                        else if (apSwRow.modelData.key === "popup") root.podsAutoPopup = !root.podsAutoPopup;
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Chime / Tone Volume
                                    Column {
                                        visible: root.podsDaemonUp && root.podsConnected
                                        width: parent.width
                                        spacing: 4
                                        Text {
                                            leftPadding: 4
                                            text: I18n.tr("Tone & Chime Volume") + (root.podsChime >= 0 ? (" \u00B7 " + root.podsChime + "%") : "")
                                            color: ccPal.fg2
                                            font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                        }
                                        Row {
                                            width: parent.width
                                            spacing: 4
                                            Repeater {
                                                model: [
                                                    { v: 0,   label: I18n.tr("Off") },
                                                    { v: 35,  label: I18n.tr("Low") },
                                                    { v: 70,  label: I18n.tr("Mid") },
                                                    { v: 100, label: I18n.tr("Max") }
                                                ]
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property bool active: root.podsChime >= 0 && Math.abs(root.podsChime - modelData.v) <= 15
                                                    width: (parent.width - 12) / 4; height: 24; radius: 8
                                                    color: active ? String(root.accent) : (chmMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: modelData.label
                                                        color: active ? "white" : ccPal.fg
                                                        font.family: root.fontForWeight(active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                        font.pixelSize: 10; font.weight: active ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea { id: chmMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsChime(modelData.v) }
                                                }
                                            }
                                        }
                                    }

                                    // Microphone selection
                                    Column {
                                        visible: root.podsDaemonUp
                                        width: parent.width
                                        spacing: 4
                                        Text {
                                            leftPadding: 4
                                            text: I18n.tr("Microphone")
                                            color: ccPal.fg2
                                            font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                        }
                                        Row {
                                            width: parent.width
                                            spacing: 4
                                            Repeater {
                                                model: [
                                                    { id: "auto",  label: I18n.tr("Automatic") },
                                                    { id: "left",  label: I18n.tr("Left") },
                                                    { id: "right", label: I18n.tr("Right") }
                                                ]
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property bool active: root.podsMic === modelData.id
                                                    width: (parent.width - 8) / 3; height: 26; radius: 8
                                                    color: active ? String(root.accent) : (micMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: modelData.label
                                                        color: active ? "white" : ccPal.fg
                                                        font.family: root.fontForWeight(active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                        font.pixelSize: 11; font.weight: active ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea { id: micMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsMic(modelData.id) }
                                                }
                                            }
                                        }
                                    }

                                    // Audio Profile + Codec + Latency + Default Sink
                                    Column {
                                        visible: root.podsConnected
                                        width: parent.width
                                        spacing: 4
                                        Text {
                                            leftPadding: 4
                                            text: I18n.tr("Audio Profile") + (root.podsCodec !== "" ? (" \u00B7 " + root.podsCodec.toUpperCase()) : "")
                                            color: ccPal.fg2
                                            font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                        }
                                        Row {
                                            width: parent.width
                                            spacing: 4
                                            Repeater {
                                                model: [
                                                    { id: "high",    label: I18n.tr("Hi-Fi (A2DP)") },
                                                    { id: "headset", label: I18n.tr("Headset (Mic)") }
                                                ]
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property bool active: root.podsProfile === modelData.id
                                                    width: (parent.width - 4) / 2; height: 26; radius: 8
                                                    color: active ? String(root.accent) : (profMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: modelData.label
                                                        color: active ? "white" : ccPal.fg
                                                        font.family: root.fontForWeight(active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                        font.pixelSize: 11; font.weight: active ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea { id: profMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsProfile(modelData.id) }
                                                }
                                            }
                                        }
                                        Row {
                                            visible: root.podsProfile === "high" && root.podsCodecs.length > 1
                                            width: parent.width
                                            spacing: 4
                                            Repeater {
                                                model: root.podsCodecs
                                                delegate: Rectangle {
                                                    required property string modelData
                                                    readonly property bool active: root.podsCodec === modelData
                                                    width: (parent.width - (root.podsCodecs.length - 1) * 4) / root.podsCodecs.length
                                                    height: 22; radius: 7
                                                    color: active ? ccPal.fg : (cdcMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: modelData.toUpperCase()
                                                        color: active ? (ccPal.dark ? "#111111" : "#FFFFFF") : ccPal.fg2
                                                        font.family: root.fontForWeight(active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                        font.pixelSize: 10; font.weight: active ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea { id: cdcMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsCodec(modelData) }
                                                }
                                            }
                                        }
                                        Row {
                                            width: parent.width
                                            spacing: 4
                                            Repeater {
                                                model: [
                                                    { v: -100, label: "-100 ms" },
                                                    { v: -50,  label: "-50 ms" },
                                                    { v: 0,    label: "0 ms" },
                                                    { v: 50,   label: "+50 ms" }
                                                ]
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property bool active: root.podsLatency === modelData.v
                                                    width: (parent.width - 12) / 4; height: 22; radius: 7
                                                    color: active ? ccPal.fg : (latMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                                    Text {
                                                        anchors.centerIn: parent
                                                        text: modelData.label
                                                        color: active ? (ccPal.dark ? "#111111" : "#FFFFFF") : ccPal.fg2
                                                        font.family: root.fontForWeight(active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                        font.pixelSize: 10; font.weight: active ? Font.DemiBold : Font.Normal
                                                    }
                                                    MouseArea { id: latMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsLatency(modelData.v) }
                                                }
                                            }
                                        }
                                        Rectangle {
                                            visible: !root.podsIsDefaultSink
                                            width: parent.width; height: 28; radius: 9
                                            color: defMa.containsMouse ? String(root.accent) : ccPal.btnOff
                                            Text {
                                                anchors.centerIn: parent
                                                text: I18n.tr("Set as Default Audio Output")
                                                color: defMa.containsMouse ? "white" : ccPal.fg
                                                font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                            }
                                            MouseArea { id: defMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsDefaultSink() }
                                        }
                                    }

                                    Text {
                                        visible: root.podsError !== ""
                                        width: parent.width
                                        leftPadding: 4; rightPadding: 4
                                        wrapMode: Text.WordWrap
                                        text: root.podsError
                                        color: "#FF6961"
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 11
                                    }
                                }
                            }

                            Rectangle { width: parent.width; height: 1; color: ccPal.sep }
                            Row {
                                width: parent.width; height: 28; spacing: 4
                                Item {
                                    width: parent.width - (apPopBtn.visible ? apPopBtn.width + 4 : 0); height: parent.height
                                    Rectangle { anchors.fill: parent; radius: 8; color: root.accent; visible: apSndMa.containsMouse }
                                    Text {
                                        x: 8; anchors.verticalCenter: parent.verticalCenter
                                        text: I18n.tr("Sound Output\u2026")
                                        color: apSndMa.containsMouse ? "white" : ccPal.fg
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12
                                    }
                                    Glyph {
                                        anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                                        width: 10; height: 10; kind: "chevR"
                                        color: apSndMa.containsMouse ? "white" : ccPal.fg2
                                    }
                                    MouseArea { id: apSndMa; anchors.fill: parent; hoverEnabled: true; onClicked: ui.ccPage = "sound" }
                                }
                                Rectangle {
                                    id: apPopBtn
                                    visible: root.podsDaemonUp && root.podsKnown
                                    width: apPopTxt.implicitWidth + 14; height: 24; radius: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: apPopMa.containsMouse ? String(root.accent) : ccPal.btnOff
                                    Text {
                                        id: apPopTxt
                                        anchors.centerIn: parent
                                        text: I18n.tr("Bubble")
                                        color: apPopMa.containsMouse ? "white" : ccPal.fg2
                                        font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                    }
                                    MouseArea { id: apPopMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.showPodsPopup() }
                                }
                            }
                        }
                    }

                    // AirDrop / LocalSend page inside Control Center
                    Item {
                        id: ccAirdropPage
                        readonly property bool shown: ui.ccPage === "airdrop"
                        width: parent.width
                        height: adPageCol.height + 24
                        opacity: shown ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        GGlass { visible: root.ccStyle !== "macos"; anchors.fill: parent; gx: ccg; cornerR: 26; thickness: 22; shadowAmt: 0.45 }
                        MacParts.CornerBorder { visible: root.ccStyle !== "macos"; z: 2; anchors.fill: parent; cornerR: 26; dark: ccg.dark; tint: ccg.borderTint; amount: ccg.borderAmount; lineW: 0.8 }
                        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
                        Column {
                            id: adPageCol
                            x: 12; y: 12
                            width: parent.width - 24
                            spacing: 8

                            // Header
                            Item {
                                width: parent.width; height: 34
                                Item {
                                    x: 0; width: 28; height: parent.height
                                    Glyph { anchors.centerIn: parent; width: 12; height: 12; kind: "chevL"; color: ccPal.fg }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ui.ccPage = "" }
                                }
                                Column {
                                    x: 30; anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 30 - adTogglePill.width - 8
                                    spacing: 0
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: I18n.tr("AirDrop")
                                        color: ccPal.fg
                                        font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 14; font.weight: Font.DemiBold
                                    }
                                    Text {
                                        width: parent.width; elide: Text.ElideRight
                                        text: root.airdropOn ? (root.airdropAlias + " \u00B7 " + I18n.tr("Everyone")) : I18n.tr("Receiving Off")
                                        color: ccPal.fg2
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 10
                                    }
                                }
                                Rectangle {
                                    id: adTogglePill
                                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                    width: adTogTxt.implicitWidth + 18; height: 24; radius: 12
                                    color: root.airdropOn
                                        ? (adTogMa.containsMouse ? Qt.lighter("#007AFF", 1.1) : "#007AFF")
                                        : (adTogMa.containsMouse ? ccPal.hover : ccPal.btnOff)
                                    opacity: root.airdropBusy ? 0.55 : 1
                                    Text {
                                        id: adTogTxt
                                        anchors.centerIn: parent
                                        text: root.airdropOn ? I18n.tr("On") : I18n.tr("Off")
                                        color: root.airdropOn ? "white" : ccPal.fg
                                        font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        id: adTogMa; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleAirdrop()
                                    }
                                }
                            }
                            Rectangle { width: parent.width; height: 1; color: ccPal.sep }

                            // Pending / sending status banner
                            Rectangle {
                                visible: root.airdropPendingFiles.length > 0 || root.airdropSending
                                width: parent.width; height: 34; radius: 10
                                color: Qt.rgba(0, 0.48, 1.0, 0.18)
                                border.width: 1; border.color: Qt.rgba(0, 0.48, 1.0, 0.40)
                                Text {
                                    x: 10; anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - (adClearPend.visible ? 64 : 20); elide: Text.ElideRight
                                    text: {
                                        if (root.airdropSending)
                                            return I18n.tr("Sending to ") + root.airdropSendTarget + "\u2026";
                                        var pf = root.airdropPendingFiles || [];
                                        if (pf.length === 0) return "";
                                        var first = String(pf[0] || "");
                                        var slash = first.lastIndexOf("/");
                                        var base = (slash >= 0 && slash + 1 < first.length) ? first.substring(slash + 1) : first;
                                        var extra = pf.length > 1 ? (" +" + (pf.length - 1)) : "";
                                        return base + extra + " \u2014 " + I18n.tr("tap a device");
                                    }
                                    color: ccPal.fg
                                    font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                }
                                Rectangle {
                                    id: adClearPend
                                    visible: !root.airdropSending && root.airdropPendingFiles.length > 0
                                    anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
                                    width: 44; height: 22; radius: 8
                                    color: adClrMa.containsMouse ? ccPal.hover : ccPal.btnOff
                                    Text { anchors.centerIn: parent; text: I18n.tr("Clear"); color: ccPal.fg; font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 10 }
                                    MouseArea { id: adClrMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.airdropPendingFiles = [] }
                                }
                            }

                            // Primary actions: Send Files / Open LocalSend
                            Row {
                                width: parent.width
                                spacing: 6
                                Rectangle {
                                    width: (parent.width - 6) / 2; height: 32; radius: 10
                                    color: adSendMa.containsMouse ? Qt.lighter("#007AFF", 1.1) : "#007AFF"
                                    Row {
                                        anchors.centerIn: parent; spacing: 6
                                        Glyph { anchors.verticalCenter: parent.verticalCenter; width: 13; height: 13; kind: "airdrop"; color: "white" }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: I18n.tr("Send Files\u2026")
                                            color: "white"
                                            font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                        }
                                    }
                                    MouseArea { id: adSendMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.pickAndSendAirdrop("", "") }
                                }
                                Rectangle {
                                    width: (parent.width - 6) / 2; height: 32; radius: 10
                                    color: adOpenMa.containsMouse ? ccPal.hover : ccPal.btnOff
                                    Text {
                                        anchors.centerIn: parent
                                        text: I18n.tr("Open LocalSend")
                                        color: ccPal.fg
                                        font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                    }
                                    MouseArea { id: adOpenMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openLocalsendApp() }
                                }
                            }

                            // Nearby Devices Radar header
                            Item {
                                width: parent.width; height: 22
                                Text {
                                    x: 2; anchors.verticalCenter: parent.verticalCenter
                                    text: root.airdropScanning ? I18n.tr("Scanning Nearby\u2026") : I18n.tr("Nearby Devices")
                                    color: ccPal.fg2
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                }
                                Item {
                                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                    width: 22; height: 22
                                    Glyph {
                                        anchors.centerIn: parent; width: 12; height: 12; kind: "restart"
                                        color: adRefMa.containsMouse ? ccPal.fg : ccPal.fg2
                                        opacity: root.airdropScanning ? 0.45 : 1
                                    }
                                    MouseArea {
                                        id: adRefMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: root.scanAirdrop()
                                    }
                                }
                            }

                            // Discovered devices list
                            Column {
                                width: parent.width
                                spacing: 4
                                Text {
                                    visible: root.airdropDevices.length === 0
                                    width: parent.width
                                    leftPadding: 4; rightPadding: 4; topPadding: 6; bottomPadding: 8
                                    wrapMode: Text.WordWrap
                                    text: root.airdropScanning
                                        ? I18n.tr("Looking for LocalSend devices on your local network\u2026")
                                        : I18n.tr("No nearby devices found. Open LocalSend on another device or drop files on the Dock.")
                                    color: ccPal.fg2
                                    font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 11
                                }
                                Repeater {
                                    model: root.airdropDevices
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: parent.width; height: 42; radius: 10
                                        color: adDevMa.containsMouse ? ccPal.hover : ccPal.btnOff
                                        Row {
                                            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                                            spacing: 10
                                            Rectangle {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 26; height: 26; radius: 13
                                                color: "#007AFF"
                                                Glyph { anchors.centerIn: parent; width: 13; height: 13; kind: "airdrop"; color: "white" }
                                            }
                                            Column {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: parent.width - 54
                                                spacing: 0
                                                Text {
                                                    width: parent.width; elide: Text.ElideRight
                                                    text: modelData.alias || modelData.ip
                                                    color: ccPal.fg
                                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 12; font.weight: Font.DemiBold
                                                }
                                                Text {
                                                    width: parent.width; elide: Text.ElideRight
                                                    text: (modelData.model ? (modelData.model + " \u00B7 ") : "") + modelData.ip
                                                    color: ccPal.fg2
                                                    font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 10
                                                }
                                            }
                                            Glyph { anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; kind: "chevR"; color: ccPal.fg2 }
                                        }
                                        MouseArea {
                                            id: adDevMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (root.airdropPendingFiles.length > 0)
                                                    root.sendFilesToAirdropTarget(modelData.ip, modelData.alias || modelData.ip, root.airdropPendingFiles);
                                                else
                                                    root.pickAndSendAirdrop(modelData.ip, modelData.alias || modelData.ip);
                                            }
                                        }
                                    }
                                }
                            }

                            // Trusted auto-accept devices
                            Column {
                                visible: root.airdropTrusted.length > 0
                                width: parent.width
                                spacing: 4
                                Rectangle { width: parent.width; height: 1; color: ccPal.sep }
                                Text {
                                    leftPadding: 2
                                    text: I18n.tr("Trusted Devices (Auto-Accept)")
                                    color: ccPal.fg2
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                }
                                Flow {
                                    width: parent.width
                                    spacing: 5
                                    Repeater {
                                        model: root.airdropTrusted
                                        delegate: Rectangle {
                                            required property string modelData
                                            width: trTxt.implicitWidth + 28; height: 22; radius: 11
                                            color: Qt.rgba(0.19, 0.82, 0.35, 0.16)
                                            border.width: 1; border.color: Qt.rgba(0.19, 0.82, 0.35, 0.40)
                                            Text {
                                                id: trTxt; x: 8; anchors.verticalCenter: parent.verticalCenter
                                                text: modelData
                                                color: ccPal.fg
                                                font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                            }
                                            Glyph {
                                                anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
                                                width: 8; height: 8; kind: "close"
                                                color: rmTrMa.containsMouse ? ccPal.fg : ccPal.fg2
                                            }
                                            MouseArea {
                                                id: rmTrMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                onClicked: root.removeAirdropTrust(modelData)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Now Playing, expanded (macOS): big artwork (opens the app), scrubber, controls and every other media source
                    Item {
                        id: ccMediaPage
                        readonly property bool shown: ui.ccPage === "media"
                        readonly property var pl: root.player
                        readonly property bool hasLen: !!pl && pl.lengthSupported && pl.positionSupported && pl.length > 0
                        property bool scrubbing: false
                        property real scrubFrac: 0
                        readonly property real frac: scrubbing ? scrubFrac : (hasLen ? Math.max(0, Math.min(1, pl.position / pl.length)) : 0)
                        readonly property var others: {
                            var ps = Mpris.players.values, out = [];
                            for (var i = 0; i < ps.length; i++) {
                                if (ps[i] && ps[i] !== pl && !root.isIgnoredMediaPlayer(ps[i]) && (ps[i].trackTitle || "") !== "")
                                    out.push(ps[i]);
                            }
                            return out;
                        }
                        function fmt(sec) {
                            var v = Math.max(0, Math.round(sec)), m = Math.floor(v / 60), r = v % 60;
                            return m + ":" + (r < 10 ? "0" : "") + r;
                        }
                        width: parent.width
                        height: mediaCol.height + 28
                        opacity: shown ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        Timer {
                            interval: 500; repeat: true
                            running: ccMediaPage.shown && ui.pop === "cc" && !!ccMediaPage.pl && ccMediaPage.pl.isPlaying
                            onTriggered: { try { ccMediaPage.pl.positionChanged(); } catch (e) { } }
                        }
                        GGlass { visible: root.ccStyle !== "macos"; anchors.fill: parent; gx: ccg; cornerR: 26; thickness: 22; shadowAmt: 0.45 }
                        // High-contrast scrim prevents bright windows behind the glass from washing out text (WCAG AA).
                        Rectangle {
                            anchors.fill: parent
                            radius: 26
                            color: ccPal.dark ? Qt.rgba(0.08, 0.08, 0.10, 0.80) : Qt.rgba(0.96, 0.96, 0.98, 0.86)
                            border.width: 1
                            border.color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.10)
                        }
                        MacParts.CornerBorder { visible: root.ccStyle !== "macos"; z: 2; anchors.fill: parent; cornerR: 26; dark: ccg.dark; tint: ccg.borderTint; amount: ccg.borderAmount; lineW: 0.8 }
                        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
                        Column {
                            id: mediaCol
                            z: 3
                            x: 16; y: 14
                            width: parent.width - 32
                            spacing: 12

                            // header: back + title + audio output
                            Item {
                                width: parent.width; height: 32
                                Rectangle {
                                    x: 0; anchors.verticalCenter: parent.verticalCenter
                                    width: 28; height: 28; radius: 14
                                    color: backMediaMa.containsMouse ? (ccPal.dark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08)) : "transparent"
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                    Glyph { anchors.centerIn: parent; width: 12; height: 12; kind: "chevL"; color: ccPal.fg }
                                    MouseArea {
                                        id: backMediaMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: ui.ccPage = ""
                                    }
                                }
                                Text {
                                    x: 34; anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 34 - 38; elide: Text.ElideRight
                                    text: ccMediaPage.pl && ccMediaPage.pl.identity ? ccMediaPage.pl.identity : I18n.tr("Now Playing")
                                    color: ccPal.fg
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 15; font.weight: Font.DemiBold
                                }
                                CCBtn {
                                    t: ccPal; gx: ccg
                                    d: 28
                                    glass: false
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    kind: "speaker"
                                    onClicked: ui.ccPage = "sound"
                                }
                            }

                            // artwork: click opens the app
                            Rectangle {
                                id: bigArt
                                width: Math.min(parent.width, 204); height: width
                                anchors.horizontalCenter: parent.horizontalCenter
                                radius: 16
                                color: ccPal.btnOff
                                scale: bigArtMa.pressed ? 0.97 : 1
                                Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack; easing.overshoot: 2.4 } }
                                Glyph { visible: bigArtImg.status !== Image.Ready; anchors.centerIn: parent; width: 64; height: 64; kind: "note"; color: ccPal.fg2 }
                                Item {
                                    id: bigArtMask
                                    anchors.fill: parent
                                    visible: false
                                    layer.enabled: true
                                    layer.smooth: true
                                    Rectangle { anchors.fill: parent; radius: bigArt.radius; color: "black" }
                                }
                                Image {
                                    id: bigArtImg
                                    anchors.fill: parent
                                    source: ccMediaPage.shown && ccMediaPage.pl && ccMediaPage.pl.trackArtUrl ? ccMediaPage.pl.trackArtUrl : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    smooth: true
                                    layer.enabled: true
                                    layer.smooth: true
                                    layer.effect: MultiEffect {
                                        maskEnabled: true
                                        maskSource: bigArtMask
                                        maskThresholdMin: 0.5
                                        maskSpreadAtMin: 1.0
                                    }
                                }
                                Rectangle {
                                    anchors.fill: parent
                                    radius: bigArt.radius
                                    color: "transparent"
                                    border.width: 1
                                    border.color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.10)
                                }
                                MouseArea {
                                    id: bigArtMa
                                    anchors.fill: parent
                                    enabled: !!ccMediaPage.pl
                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: { if (root.raisePlayer(ccMediaPage.pl)) ui.pop = ""; }
                                }
                            }

                            // title / artist / album
                            Column {
                                width: parent.width
                                spacing: 3
                                Text {
                                    width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                                    text: ccMediaPage.pl && ccMediaPage.pl.trackTitle ? ccMediaPage.pl.trackTitle : I18n.tr("Not Playing")
                                    color: ccMediaPage.pl ? ccPal.fg : ccPal.fg2
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 15; font.weight: Font.DemiBold
                                }
                                Text {
                                    visible: text !== ""
                                    width: parent.width; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                                    text: {
                                        var p = ccMediaPage.pl;
                                        if (!p) return "";
                                        var a = p.trackArtist || "", al = p.trackAlbum || "";
                                        return a !== "" && al !== "" ? a + " · " + al : (a || al);
                                    }
                                    color: ccPal.dark ? "#d4d4dc" : ccPal.fg2
                                    font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12.5
                                }
                            }

                            // scrubber (drag or click to seek)
                            Item {
                                width: parent.width; height: 32
                                opacity: ccMediaPage.hasLen ? 1 : 0.4
                                Rectangle {
                                    id: scrubTrack
                                    y: 7; width: parent.width
                                    height: (scrubMa.pressed || scrubMa.containsMouse) ? 7 : 5; radius: height / 2
                                    Behavior on height { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                    color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.16)
                                    Rectangle {
                                        width: parent.width * ccMediaPage.frac; height: parent.height; radius: parent.radius
                                        color: ccPal.fg; opacity: 0.92
                                    }
                                }
                                Rectangle {
                                    width: 12; height: 12; radius: 6
                                    x: Math.max(0, Math.min(parent.width - width, parent.width * ccMediaPage.frac - width / 2))
                                    y: scrubTrack.y + scrubTrack.height / 2 - height / 2
                                    color: ccPal.fg
                                    opacity: (scrubMa.containsMouse || scrubMa.pressed) && ccMediaPage.hasLen ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 120 } }
                                }
                                MouseArea {
                                    id: scrubMa
                                    anchors.left: parent.left; anchors.right: parent.right
                                    y: -2; height: 22
                                    hoverEnabled: true
                                    enabled: ccMediaPage.hasLen && ccMediaPage.pl.canSeek
                                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    preventStealing: true
                                    function fr(mx) { return Math.max(0, Math.min(1, mx / width)); }
                                    onPressed: mouse => { ccMediaPage.scrubFrac = fr(mouse.x); ccMediaPage.scrubbing = true; }
                                    onPositionChanged: mouse => { if (pressed) ccMediaPage.scrubFrac = fr(mouse.x); }
                                    onReleased: mouse => {
                                        ccMediaPage.scrubFrac = fr(mouse.x);
                                        try { ccMediaPage.pl.position = ccMediaPage.scrubFrac * ccMediaPage.pl.length; } catch (e) { }
                                        ccMediaPage.scrubbing = false;
                                    }
                                    onCanceled: ccMediaPage.scrubbing = false
                                }
                                Text {
                                    y: 18
                                    text: ccMediaPage.hasLen ? ccMediaPage.fmt(ccMediaPage.frac * ccMediaPage.pl.length) : "-:--"
                                    color: ccPal.dark ? "#c8c8d0" : ccPal.fg2
                                    font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 10.5; font.weight: Font.Medium
                                }
                                Text {
                                    y: 18; anchors.right: parent.right
                                    text: ccMediaPage.hasLen ? "-" + ccMediaPage.fmt(Math.max(0, ccMediaPage.pl.length * (1 - ccMediaPage.frac))) : "--:--"
                                    color: ccPal.dark ? "#c8c8d0" : ccPal.fg2
                                    font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 10.5; font.weight: Font.Medium
                                }
                            }

                            // transport
                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                spacing: 18
                                opacity: ccMediaPage.pl ? 1 : 0.4
                                Repeater {
                                    model: ["prev", "play", "next"]
                                    delegate: Rectangle {
                                        id: mbtn
                                        required property string modelData
                                        width: 44; height: 44; radius: 22
                                        color: mbma.containsMouse
                                            ? (ccPal.dark ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.09))
                                            : "transparent"
                                        Behavior on color { ColorAnimation { duration: 120 } }
                                        Glyph {
                                            anchors.centerIn: parent
                                            width: mbtn.modelData === "play" ? 28 : 22; height: width
                                            kind: mbtn.modelData === "play" ? (ccMediaPage.pl && ccMediaPage.pl.isPlaying ? "pause" : "play") : mbtn.modelData
                                            color: ccPal.fg
                                            scale: mbma.pressed ? 0.88 : 1
                                            Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack; easing.overshoot: 2.2 } }
                                        }
                                        MouseArea {
                                            id: mbma
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            enabled: !!ccMediaPage.pl
                                            onClicked: {
                                                var p = ccMediaPage.pl, k = root.playerKey(p);
                                                if (k !== "") root.lastPlayerDbus = k;
                                                if (mbtn.modelData === "prev") p.previous();
                                                else if (mbtn.modelData === "next") p.next();
                                                else root.mediaToggle(p);
                                            }
                                        }
                                    }
                                }
                            }

                            // other media sources (macOS lists every app / tab that has something loaded)
                            Rectangle { visible: ccMediaPage.others.length > 0; width: parent.width; height: 1; color: ccPal.sep }
                            Repeater {
                                model: ccMediaPage.others
                                delegate: Rectangle {
                                    id: oth
                                    required property var modelData
                                    width: mediaCol.width; height: 48; radius: 12
                                    color: othMa.containsMouse ? ccPal.btnOff : "transparent"
                                    Rectangle {
                                        id: othArt
                                        x: 6; anchors.verticalCenter: parent.verticalCenter
                                        width: 36; height: 36; radius: 8
                                        color: ccPal.btnOff
                                        clip: true
                                        Glyph { visible: othImg.status !== Image.Ready; anchors.centerIn: parent; width: 18; height: 18; kind: "note"; color: ccPal.fg2 }
                                        Image { id: othImg; anchors.fill: parent; source: oth.modelData.trackArtUrl || ""; fillMode: Image.PreserveAspectCrop; asynchronous: true; smooth: true }
                                    }
                                    Column {
                                        x: othArt.x + othArt.width + 10; anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - x - 44
                                        Text {
                                            width: parent.width; elide: Text.ElideRight
                                            text: oth.modelData.trackTitle || ""
                                            color: ccPal.fg; font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 12; font.weight: Font.Medium
                                        }
                                        Text {
                                            width: parent.width; elide: Text.ElideRight
                                            text: (oth.modelData.identity || "") + (oth.modelData.trackArtist ? " · " + oth.modelData.trackArtist : "")
                                            color: ccPal.fg2; font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 11
                                        }
                                    }
                                    MouseArea {
                                        id: othMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        // pick this source: it becomes the Now Playing player
                                        onClicked: { var k = root.playerKey(oth.modelData); if (k !== "") root.lastPlayerDbus = k; }
                                    }
                                    Item {
                                        anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
                                        width: 32; height: 32
                                        Glyph {
                                            anchors.centerIn: parent; width: 20; height: 20
                                            kind: oth.modelData.isPlaying ? "pause" : "play"
                                            color: ccPal.fg
                                        }
                                        MouseArea { anchors.fill: parent; onClicked: root.mediaToggle(oth.modelData) }
                                    }
                                }
                            }
                        }
                    }

                    // Sound output page: pick the default audio output inside the Control Center
                    Item {
                        id: ccSoundPage
                        readonly property bool shown: ui.ccPage === "sound"
                        width: parent.width
                        height: soundPageCol.height + 24
                        opacity: shown ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        GGlass { visible: root.ccStyle !== "macos"; anchors.fill: parent; gx: ccg; cornerR: 26; thickness: 22; shadowAmt: 0.45 }
                        MacParts.CornerBorder { visible: root.ccStyle !== "macos"; z: 2; anchors.fill: parent; cornerR: 26; dark: ccg.dark; tint: ccg.borderTint; amount: ccg.borderAmount; lineW: 0.8 }
                        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
                        Column {
                            id: soundPageCol
                            x: 12; y: 12
                            width: parent.width - 24
                            spacing: 6

                            Item {
                                width: parent.width; height: 32
                                Item {
                                    x: 0; width: 30; height: parent.height
                                    Glyph { anchors.centerIn: parent; width: 12; height: 12; kind: "chevL"; color: ccPal.fg }
                                    MouseArea { anchors.fill: parent; onClicked: ui.ccPage = "" }
                                }
                                Text {
                                    x: 30; anchors.verticalCenter: parent.verticalCenter
                                    text: I18n.tr("Sound")
                                    color: ccPal.fg
                                    font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 15; font.weight: Font.DemiBold
                                }
                                CCBtn {
                                    t: ccPal; gx: ccg
                                    d: 26
                                    glass: false
                                    anchors.right: parent.right; anchors.rightMargin: 4
                                    anchors.verticalCenter: parent.verticalCenter
                                    kind: "speaker"; level: root.muted ? 0 : 3
                                    on: root.muted
                                    onClicked: root.toggleMute()
                                }
                            }
                            Rectangle { width: parent.width; height: 1; color: ccPal.sep }
                            Item {
                                width: parent.width; height: 32
                                CCSlider {
                                    t: ccPal; gx: ccg
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width
                                    value: root.muted ? 0 : root.volume
                                    leftKind: "speaker"; leftLevel: root.volLevel
                                    rightKind: "speaker"; rightLevel: 3
                                    onMoved: v => root.setVolume(v)
                                }
                            }
                            // Quick AirPods Noise Control strip inside Sound page (macOS style)
                            Rectangle {
                                visible: root.podsDaemonUp && root.podsConnected && root.podsHasAnc
                                width: parent.width; height: 74; radius: 13
                                color: ccPal.btnOff
                                Item {
                                    x: 10; y: 6; width: parent.width - 20; height: 20
                                    Glyph { x: 0; anchors.verticalCenter: parent.verticalCenter; width: 13; height: 13; kind: "airpods"; color: ccPal.fg }
                                    Text {
                                        x: 17; anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 17 - sndApMore.width - 8; elide: Text.ElideRight
                                        text: root.podsName + (root.podsBatSummary(false) !== "" ? (" \u00B7 " + root.podsBatSummary(false)) : "")
                                        color: ccPal.fg; font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                    }
                                    Row {
                                        id: sndApMore
                                        anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                                        spacing: 2
                                        Text {
                                            text: I18n.tr("More")
                                            color: sndApMa.containsMouse ? ccPal.fg : String(root.accent)
                                            font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 11; font.weight: Font.Medium
                                        }
                                        Glyph { anchors.verticalCenter: parent.verticalCenter; width: 9; height: 9; kind: "chevR"; color: sndApMa.containsMouse ? ccPal.fg : String(root.accent) }
                                    }
                                    MouseArea { id: sndApMa; anchors.fill: parent; hoverEnabled: true; onClicked: { root.refreshPods(); ui.ccPage = "airpods"; } }
                                }
                                Row {
                                    x: 8; y: 30; width: parent.width - 16; spacing: 4
                                    Repeater {
                                        model: root.podsAvailableModes()
                                        delegate: Rectangle {
                                            id: sndModeBtn
                                            required property string modelData
                                            readonly property int cnt: Math.max(1, root.podsAvailableModes().length)
                                            readonly property bool active: root.podsMode === modelData
                                            width: (parent.width - (cnt - 1) * 4) / cnt
                                            height: 36; radius: 10
                                            color: active ? String(root.accent) : (sndMdMa.containsMouse ? ccPal.hover : (ccPal.dark ? Qt.rgba(1, 1, 1, 0.06) : Qt.rgba(0, 0, 0, 0.05)))
                                            Glyph {
                                                anchors.horizontalCenter: parent.horizontalCenter; y: 5
                                                width: 13; height: 13
                                                kind: sndModeBtn.modelData === "off" ? "noise_off" : sndModeBtn.modelData
                                                color: sndModeBtn.active ? "white" : ccPal.fg
                                            }
                                            Text {
                                                anchors.horizontalCenter: parent.horizontalCenter; y: 20
                                                width: parent.width - 4; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                                                text: root.podsModeLabel(sndModeBtn.modelData, true)
                                                color: sndModeBtn.active ? "white" : ccPal.fg2
                                                font.family: root.fontForWeight(sndModeBtn.active ? Font.DemiBold : Font.Normal, ccPal.fam)
                                                font.pixelSize: 9; font.weight: sndModeBtn.active ? Font.DemiBold : Font.Normal
                                            }
                                            MouseArea { id: sndMdMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.setPodsMode(sndModeBtn.modelData) }
                                        }
                                    }
                                }
                            }
                            Text {
                                leftPadding: 6
                                text: I18n.tr("Output")
                                color: ccPal.fg2
                                font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                            }
                            Flickable {
                                id: ccSoundFlick
                                visible: root.audioOutputs.length > 0
                                width: parent.width
                                height: Math.min(ccSoundList.height, 260)
                                contentWidth: width
                                contentHeight: ccSoundList.height
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                Column {
                                    id: ccSoundList
                                    width: ccSoundFlick.width
                                    spacing: 2
                                    Repeater {
                                        model: root.audioOutputs
                                        delegate: AudioRow {
                                            required property var modelData
                                            t: ccPal
                                            readonly property var parts: root.audioSplit(modelData.description || modelData.name)
                                            title: parts[0]
                                            sub: parts[1]
                                            kind: root.audioKind(modelData, true)
                                            selected: root.sink !== null && root.sink !== undefined && root.sink.id === modelData.id
                                            onClicked: root.chooseAudio(modelData)
                                        }
                                    }
                                }
                            }
                            Text {
                                visible: root.audioOutputs.length === 0
                                width: parent.width; height: 48
                                horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                                text: I18n.tr("No output devices")
                                color: ccPal.fg2
                                font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 13
                            }
                            Rectangle { width: parent.width; height: 1; color: ccPal.sep }
                            Item {
                                width: parent.width; height: 30
                                Rectangle {
                                    anchors.fill: parent; radius: 8
                                    color: root.accent
                                    visible: ccSsa.containsMouse
                                }
                                Text {
                                    x: 10; anchors.verticalCenter: parent.verticalCenter
                                    text: I18n.tr("Sound Settings\u2026")
                                    color: ccSsa.containsMouse ? "white" : ccPal.fg
                                    font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 13
                                }
                                MouseArea {
                                    id: ccSsa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: { ui.pop = ""; root.openSettings("sound"); }
                                }
                            }
                        }
                    }

                    Column {
                        id: ccCol
                        x: 0; y: 0
                        width: parent.width
                        spacing: 10
                        opacity: ui.ccPage === "" ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                        // ── privacy: a small glass pill (icons + the apps using them), only while something is active ──
                        Item {
                            id: ccPriv
                            visible: root.privacyAny && root.barWidgetEnabled("privacy")
                            width: parent.width
                            height: visible ? 32 : 0
                            // one icon per kind of use (screen sharing and recording share the purple one)
                            readonly property var icons: {
                                var a = [], seen = {};
                                for (var i = 0; i < root.privacyRows.length; i++) {
                                    var r = root.privacyRows[i];
                                    if (seen[r.c + r.glyph]) continue;
                                    seen[r.c + r.glyph] = true;
                                    a.push({ glyph: r.glyph, c: r.c });
                                }
                                return a;
                            }
                            // every app using the mic / camera / screen, once each
                            readonly property string names: {
                                var all = root.privacy.mic.concat(root.privacy.cam).concat(root.privacy.share), out = [];
                                for (var i = 0; i < all.length; i++) if (out.indexOf(all[i]) < 0) out.push(all[i]);
                                if (out.length === 0 && root.recording) return "Screen Recording " + root.recTime();
                                return out.join(", ");
                            }
                            Item {
                                id: privPill
                                anchors.horizontalCenter: parent.horizontalCenter
                                height: 32
                                width: Math.min(parent.width, 14 + privIcons.width + 8 + privText.implicitWidth + (root.recording ? 8 + 44 : 0) + 14)
                                CCTile { anchors.fill: parent; t: ccPal; gx: ccg; radius: 16 }
                                Row {
                                    id: privIcons
                                    x: 14
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4
                                    Repeater {
                                        model: ccPriv.icons
                                        delegate: Rectangle {
                                            required property var modelData
                                            width: 18; height: 18; radius: 9
                                            color: modelData.c
                                            Glyph { anchors.centerIn: parent; width: 10; height: 10; kind: modelData.glyph; color: "white" }
                                        }
                                    }
                                }
                                Text {
                                    id: privText
                                    x: 14 + privIcons.width + 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, privPill.width - x - 14 - (root.recording ? 52 : 0))
                                    elide: Text.ElideRight
                                    text: ccPriv.names
                                    color: ccPal.fg
                                    font.family: root.fontForWeight(Font.Medium, ccPal.fam); font.pixelSize: 13; font.weight: Font.Medium
                                }
                                // while recording, the pill also carries the Stop button
                                Rectangle {
                                    visible: root.recording
                                    anchors.right: parent.right; anchors.rightMargin: 7
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 44; height: 20; radius: 10
                                    color: "#FF453A"
                                    Text { anchors.centerIn: parent; text: "Stop"; color: "white"; font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold }
                                    MouseArea { anchors.fill: parent; onClicked: root.toggleRecording() }
                                }
                            }
                        }

                        // ── the control grid ──
                        Item {
                            id: ccGrid
                            width: parent.width
                            height: Math.max(66, root.ccPlan.total)
                            readonly property real cw: (width - 3 * root.ccGap) / 4
                            readonly property real chh: root.ccCellH

                            Text {
                                visible: root.ccPlan.items.length === 0
                                anchors.centerIn: parent
                                text: I18n.tr("No controls. Use Edit Controls to add some.")
                                color: ccPal.fg2; font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12
                            }

                            Repeater {
                                model: ui.ccEdit ? root.ccPlan.free : []
                                delegate: Rectangle {
                                    required property var modelData
                                    x: modelData.col * (ccGrid.cw + root.ccGap) + (ccGrid.cw - width) / 2
                                    y: modelData.y + (root.ccCellH - height) / 2
                                    width: 63; height: 63; radius: 31.5
                                    color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(0, 0, 0, 0.09)
                                    border.width: 1
                                    border.color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.08)
                                }
                            }
                            property var ghost: null
                            property var dragCells: []
                            Repeater {
                                model: ccGrid.dragCells
                                delegate: Rectangle {
                                    required property var modelData
                                    x: modelData.col * (ccGrid.cw + root.ccGap) + (ccGrid.cw - width) / 2
                                    y: modelData.y + (root.ccCellH - height) / 2
                                    width: 63; height: 63; radius: 31.5
                                    color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(0, 0, 0, 0.09)
                                    border.width: 1
                                    border.color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.08)
                                }
                            }

                            Repeater {
                                model: root.ccCatalog
                                delegate: Item {
                                    id: ct
                                    required property var modelData
                                    readonly property var slot: {
                                        var it = root.ccPlan.items;
                                        for (var i = 0; i < it.length; i++) if (it[i].id === modelData.id) return it[i];
                                        return null;
                                    }
                                    property real dx: 0
                                    property real dy: 0
                                    property bool dragging: false
                                    property bool sizing: false
                                    property real liveW: -1
                                    property real liveH: -1
                                    Timer { id: sizeSettle; interval: 200; onTriggered: ct.sizing = false }
                                    readonly property int sizeCount: modelData.sizes ? modelData.sizes.length : 1

                                    visible: slot !== null
                                    x: (slot ? slot.col * (ccGrid.cw + root.ccGap) : 0) + dx
                                    y: (slot ? slot.y : 0) + dy
                                    width: liveW >= 0 ? liveW : (slot ? slot.w * ccGrid.cw + (slot.w - 1) * root.ccGap : 0)
                                    height: liveH >= 0 ? liveH : (slot ? slot.hpx : 0)
                                    z: dragging ? 100 : 0
                                    // stretch-and-settle, a touch later for each row / column (ColorOS 17)
                                    property real ap: 1
                                    Connections {
                                        target: cc
                                        function onOpenSeqChanged() { ct.ap = 0; tileIn.restart(); }
                                    }
                                    SequentialAnimation {
                                        id: tileIn
                                        PauseAnimation { duration: ct.slot ? Math.min(220, ct.slot.row * 55 + ct.slot.col * 18) : 0 }
                                        NumberAnimation { target: ct; property: "ap"; from: 0; to: 1; duration: 460; easing.type: Easing.OutBack; easing.overshoot: 1.8 }
                                    }
                                    transform: Translate { y: (1 - ct.ap) * 16 }
                                    opacity: Math.max(0, Math.min(1, ct.ap * 1.6))
                                    scale: dragging ? 1.04 : 1
                                    Behavior on x { enabled: !ct.dragging; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Behavior on y { enabled: !ct.dragging; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                                    Behavior on width { enabled: ct.sizing && ct.liveW < 0; NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                                    Behavior on height { enabled: ct.sizing && ct.liveH < 0; NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }

                                    // one-cell controls (the circle buttons) are drawn as a smaller circle centred in their grid cell
                                    readonly property bool small: slot !== null && slot.w === 1 && slot.h === 1
                                    Loader {
                                        id: ctLoader
                                        anchors.centerIn: parent
                                        width: (ct.small && ct.liveW < 0) ? 63 : ct.width
                                        height: (ct.small && ct.liveH < 0) ? 63 : ct.height
                                        active: ct.slot !== null
                                        sourceComponent: cc.ccComp(ct.modelData.id)
                                    }

                                    // edit mode ONLY: corner resize knob
                                    Item {
                                        id: ctShape
                                        anchors.centerIn: parent
                                        width: (ct.small && ct.liveW < 0) ? 63 : ct.width
                                        height: (ct.small && ct.liveH < 0) ? 63 : ct.height
                                        z: 70
                                        MacParts.ResizeKnob {
                                            id: ctKnob
                                            active: ui.ccEdit && ct.slot !== null && ct.sizeCount > 1
                                            ref: ccGrid
                                            tightHit: true
                                            hitInset: 4
                                            cornerR: ct.small ? 31.5
                                                     : Math.min((ctLoader.item && ctLoader.item.radius !== undefined) ? ctLoader.item.radius : 34, ctShape.width / 2, ctShape.height / 2)
                                            inset: ct.small ? 1.5 : 1
                                            property real p0x: 0
                                            property real p0y: 0
                                            property real w0: 0
                                            property real h0: 0
                                            property bool armed: false
                                            onDragStarted: { armed = false; sizeSettle.stop(); ct.sizing = true; ct.liveW = ct.width; ct.liveH = ct.height; }
                                            onDragMoved: (x, y) => {
                                                if (!armed) { p0x = x; p0y = y; w0 = ct.width; h0 = ct.height; armed = true; return; }
                                                var gw = ccGrid.cw + root.ccGap, gh = root.ccCellH + root.ccGap;
                                                var sz = root.ccSizeForDrag(ct.modelData.id, (w0 + (x - p0x) + root.ccGap) / gw, (h0 + (y - p0y) + root.ccGap) / gh);
                                                if (sz) root.ccResize(ct.modelData.id, sz[0], sz[1]);
                                                var dd = root.ccDef(ct.modelData.id), minC = 4, maxC = 1, minR = 4, maxR = 1;
                                                if (dd && dd.sizes) for (var q = 0; q < dd.sizes.length; q++) {
                                                    minC = Math.min(minC, dd.sizes[q][0]); maxC = Math.max(maxC, dd.sizes[q][0]);
                                                    minR = Math.min(minR, dd.sizes[q][1]); maxR = Math.max(maxR, dd.sizes[q][1]);
                                                }
                                                var loW = minC * ccGrid.cw + (minC - 1) * root.ccGap, hiW = maxC * ccGrid.cw + (maxC - 1) * root.ccGap;
                                                var loH = minR * root.ccCellH + (minR - 1) * root.ccGap, hiH = maxR * root.ccCellH + (maxR - 1) * root.ccGap;
                                                ct.liveW = Math.max(loW, Math.min(hiW, w0 + (x - p0x)));
                                                ct.liveH = Math.max(loH, Math.min(hiH, h0 + (y - p0y)));
                                            }
                                            onDragEnded: { armed = false; ct.liveW = -1; ct.liveH = -1; sizeSettle.restart(); }
                                        }
                                    }

                                    // non-edit mode: catch right-click only so left-clicks reach the control and right-clicks open ccCtx without closing CC
                                    MouseArea {
                                        anchors.fill: parent
                                        z: 45
                                        enabled: !ui.ccEdit && ct.slot !== null
                                        acceptedButtons: Qt.RightButton
                                        onPressed: mouse => {
                                            var p = mapToItem(cc, mouse.x, mouse.y);
                                            ui.openCcMenu(ct.modelData.id, p.x, p.y);
                                        }
                                    }

                                    // edit mode: drag to move, right-click for size / remove / menu options
                                    MouseArea {
                                        id: dragArea
                                        anchors.fill: parent
                                        z: 50
                                        enabled: ui.ccEdit
                                        visible: ui.ccEdit      // a hidden area can't leave the grab cursor behind
                                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                                        preventStealing: true
                                        cursorShape: !ui.ccEdit ? Qt.ArrowCursor : (ct.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
                                        property point startP: Qt.point(0, 0)
                                        onPressed: mouse => {
                                            if (mouse.button === Qt.RightButton) {
                                                var cp = mapToItem(cc, mouse.x, mouse.y);
                                                ui.openCcMenu(ct.modelData.id, cp.x, cp.y);
                                                return;
                                            }
                                            ui.closeCcMenu();
                                            var q = mapToItem(ccGrid, mouse.x, mouse.y);
                                            startP = Qt.point(q.x, q.y);
                                            var cells = [];
                                            for (var rr = 0; rr < ct.slot.h; rr++)
                                                for (var cc2 = 0; cc2 < ct.slot.w; cc2++)
                                                    cells.push({ col: ct.slot.col + cc2, y: root.ccPlan.ys[ct.slot.row + rr] });
                                            ccGrid.dragCells = cells;
                                            ct.dragging = true;
                                        }
                                        onPositionChanged: mouse => {
                                            if (!pressed || !ct.dragging) return;
                                            var q = mapToItem(ccGrid, mouse.x, mouse.y);
                                            ct.dx = q.x - startP.x;
                                            ct.dy = q.y - startP.y;
                                            ccGrid.ghost = root.ccSnap(ct.modelData.id, ct.slot.col * (ccGrid.cw + root.ccGap) + ct.dx, ct.slot.y + ct.dy, ccGrid.cw);
                                        }
                                        onReleased: mouse => {
                                            if (!ct.dragging) return;
                                            var snap = ccGrid.ghost;
                                            ccGrid.ghost = null;
                                            ccGrid.dragCells = [];
                                            ct.dragging = false;
                                            ct.dx = 0; ct.dy = 0;
                                            root.ccMove(ct.modelData.id, snap);
                                        }
                                        onCanceled: { ccGrid.ghost = null; ccGrid.dragCells = []; ct.dragging = false; ct.dx = 0; ct.dy = 0; }
                                    }

                                    // remove badge
                                    Rectangle {
                                        visible: ui.ccEdit
                                        z: 60
                                        x: -5; y: -5
                                        width: 22; height: 22; radius: 11
                                        color: ccPal.dark ? "#636366" : "#8E8E93"
                                        border.width: 1.5
                                        border.color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.35) : "white"
                                        Rectangle { anchors.centerIn: parent; width: 10; height: 2; radius: 1; color: "white" }
                                        MouseArea {
                                            anchors.fill: parent; anchors.margins: -3
                                            onClicked: root.ccRemove(ct.modelData.id)
                                        }
                                    }
                                }
                            }
                        }

                        // ── edit mode: controls that are not on the grid yet ──
                        Column {
                            visible: ui.ccEdit && ccAddRep.count > 0
                            width: parent.width
                            spacing: 8
                            Text {
                                leftPadding: 4
                                text: I18n.tr("Add Controls")
                                color: ccPal.fg2
                                font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                            Flow {
                                width: parent.width
                                spacing: 8
                                Repeater {
                                    id: ccAddRep
                                    model: root.ccCatalog.filter(function (d) { return root.ccControls.indexOf(d.id) < 0; })
                                    delegate: CCTile {
                                        id: chip
                                        required property var modelData
                                        t: ccPal; gx: ccg
                                        radius: 17
                                        width: chipRow.implicitWidth + 24; height: 34
                                        Row {
                                            id: chipRow
                                            anchors.centerIn: parent
                                            spacing: 7
                                            Rectangle {
                                                width: 18; height: 18; radius: 9
                                                color: "#30D158"
                                                anchors.verticalCenter: parent.verticalCenter
                                                Text { anchors.centerIn: parent; text: "+"; color: "white"; font.family: Fonts.forWeight(Font.Bold, pal.fam); font.pixelSize: 14; font.weight: Font.Bold }
                                            }
                                            Glyph {
                                                width: 16; height: 16
                                                anchors.verticalCenter: parent.verticalCenter
                                                kind: chip.modelData.glyph; color: ccPal.fg
                                            }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: I18n.tr(chip.modelData.label)
                                                color: ccPal.fg; font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12
                                            }
                                        }
                                        opacity: root.ccCanAdd(chip.modelData.id) ? 1 : 0.4
                                        MouseArea { anchors.fill: parent; onClicked: root.ccAdd(chip.modelData.id) }
                                    }
                                }
                            }
                        }

                        // ── edit controls / done ──
                        Item {
                            id: ccEditRow
                            width: parent.width; height: 28
                            // same stretch-and-settle as the control tiles, arriving after the last row
                            property real ap: 1
                            Connections {
                                target: cc
                                function onOpenSeqChanged() { ccEditRow.ap = 0; editIn.restart(); }
                            }
                            SequentialAnimation {
                                id: editIn
                                PauseAnimation { duration: Math.min(220, root.ccPlan.rows * 55 + 40) }
                                NumberAnimation { target: ccEditRow; property: "ap"; from: 0; to: 1; duration: 460; easing.type: Easing.OutBack; easing.overshoot: 1.8 }
                            }
                            transform: Translate { y: (1 - ccEditRow.ap) * 16 }
                            opacity: Math.max(0, Math.min(1, ccEditRow.ap * 1.6))
                            Row {
                                anchors.centerIn: parent
                                spacing: 8
                                CCPill {
                                    visible: ui.ccEdit
                                    t: ccPal; gx: ccg
                                    text: I18n.tr("Reset")
                                    onClicked: { root.ccControls = root.ccDefault.slice(); root.ccPos = []; root.ccSizes = []; }
                                }
                                CCPill {
                                    t: ccPal; gx: ccg
                                    text: ui.ccEdit ? I18n.tr("Done") : I18n.tr("Edit Controls")
                                    strong: ui.ccEdit
                                    onClicked: ui.ccEdit = !ui.ccEdit
                                }
                            }
                        }
                    }

                    // ── Control Center context menu (opened on right-click without closing CC) ──
                    MouseArea {
                        anchors.fill: parent
                        z: 299
                        visible: ui.ccMenuOpen
                        acceptedButtons: Qt.AllButtons
                        onPressed: ui.closeCcMenu()
                    }
                    Item {
                        id: ccCtx
                        z: 300
                        readonly property var items: {
                            if (!ui.ccMenuOpen) return [];
                            var tid = ui.ccMenuTileId;
                            var out = [];
                            var d = tid !== "" ? root.ccDef(tid) : null;
                            if (d && ui.ccEdit) {
                                out.push({ kind: "header", text: I18n.tr(d.label) });
                                if (d.sizes && d.sizes.length > 1) {
                                    for (var i = 0; i < d.sizes.length; i++) {
                                        var sz = d.sizes[i];
                                        var cur = (d.w === sz[0] && d.h === sz[1]);
                                        var fits = cur || root.ccFitsSize(tid, sz[0], sz[1]);
                                        out.push({ kind: "size", text: root.ccSizeLabel(sz), checked: cur, enabled: fits, w: sz[0], h: sz[1], id: tid });
                                    }
                                    out.push({ kind: "sep" });
                                }
                            }
                            if (d) {
                                var bw = root.ccBarWidgetFor(tid);
                                if (bw !== "") {
                                    out.push({ kind: "barWidget", text: I18n.tr("Show in Menu Bar"), checked: root.barWidgetEnabled(bw), enabled: true, bw: bw });
                                }
                                if (ui.ccEdit) {
                                    out.push({ kind: "remove", text: I18n.tr("Remove Control"), destructive: true, enabled: true, id: tid });
                                    out.push({ kind: "sep" });
                                }
                            }
                            out.push({ kind: "toggleEdit", text: ui.ccEdit ? I18n.tr("Done Editing") : I18n.tr("Edit Controls"), enabled: true });
                            if (ui.ccEdit && tid === "") {
                                out.push({ kind: "reset", text: I18n.tr("Reset Layout"), enabled: true });
                            } else if (!ui.ccEdit) {
                                out.push({ kind: "settings", text: I18n.tr("Control Center Settings\u2026"), enabled: true });
                            }
                            return out;
                        }
                        visible: opacity > 0.01
                        opacity: ui.ccMenuOpen ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                        width: 204
                        height: ccCtxCol.height + 12
                        x: Math.max(4, Math.min(cc.width - width - 4, ui.ccMenuX - (ui.ccMenuX > cc.width / 2 ? width : 0)))
                        y: Math.max(4, Math.min(Math.max(4, cc.height - height - 4), ui.ccMenuY))
                        Rectangle {
                            anchors.fill: parent
                            radius: 14
                            color: ccPal.dark ? Qt.rgba(0.14, 0.14, 0.17, 0.94) : Qt.rgba(0.96, 0.96, 0.98, 0.95)
                            border.width: 1
                            border.color: ccPal.dark ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.12)
                        }
                        Column {
                            id: ccCtxCol
                            x: 6; y: 6
                            width: parent.width - 12
                            spacing: 2
                            Repeater {
                                model: ccCtx.items
                                delegate: Item {
                                    id: cmi
                                    required property var modelData
                                    width: ccCtxCol.width
                                    height: modelData.kind === "sep" ? 7 : (modelData.kind === "header" ? 22 : 28)
                                    Rectangle {
                                        visible: modelData.kind === "sep"
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: 8; width: parent.width - 16; height: 1
                                        color: ccPal.sep
                                    }
                                    Text {
                                        visible: modelData.kind === "header"
                                        x: 8; anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 16; elide: Text.ElideRight
                                        text: modelData.text || ""
                                        color: ccPal.fg2
                                        font.family: root.fontForWeight(Font.DemiBold, ccPal.fam); font.pixelSize: 11; font.weight: Font.DemiBold
                                    }
                                    Rectangle {
                                        visible: modelData.kind !== "sep" && modelData.kind !== "header"
                                        anchors.fill: parent
                                        radius: 8
                                        color: (cmiMa.containsMouse && modelData.enabled !== false) ? root.accent : "transparent"
                                    }
                                    Glyph {
                                        visible: !!modelData.checked
                                        x: 8; anchors.verticalCenter: parent.verticalCenter
                                        width: 12; height: 12
                                        kind: "check"
                                        color: (cmiMa.containsMouse && modelData.enabled !== false) ? "white" : ccPal.fg
                                    }
                                    Text {
                                        visible: modelData.kind !== "sep" && modelData.kind !== "header"
                                        x: 24; anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 30; elide: Text.ElideRight
                                        text: modelData.text || ""
                                        color: (cmiMa.containsMouse && modelData.enabled !== false)
                                               ? "white"
                                               : (modelData.enabled === false ? ccPal.fg2 : (modelData.destructive ? "#FF453A" : ccPal.fg))
                                        opacity: modelData.enabled === false ? 0.45 : 1
                                        font.family: root.fontForWeight(Font.Normal, ccPal.fam); font.pixelSize: 12
                                    }
                                    MouseArea {
                                        id: cmiMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        enabled: modelData.kind !== "sep" && modelData.kind !== "header" && modelData.enabled !== false
                                        onClicked: {
                                            var k = modelData.kind, id = modelData.id, w = modelData.w, h = modelData.h, bw = modelData.bw;
                                            var u = ui, r = root;
                                            u.closeCcMenu();
                                            if (k === "size") r.ccResize(id, w, h);
                                            else if (k === "barWidget") r.setBarWidget(bw, !r.barWidgetEnabled(bw));
                                            else if (k === "remove") r.ccRemove(id);
                                            else if (k === "toggleEdit") u.ccEdit = !u.ccEdit;
                                            else if (k === "reset") { r.ccControls = r.ccDefault.slice(); r.ccPos = []; r.ccSizes = []; }
                                            else if (k === "settings") { u.pop = ""; r.openSettings("controlcenter"); }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // ═════════ Window switcher (ALT + TAB) lives in its OWN layer (namespace "macswitch") ═════════
        PanelWindow {
            id: swWin
            screen: perScreen.modelData
            visible: !root.launcherOnly && ((root.swOpen && ui.toastScreen) || swPanel.opacity > 0)
            onVisibleChanged: root.popCount += (visible ? 1 : -1)     // keeps the window-geometry poller running while it is open
            anchors { left: true; right: true; top: true; bottom: true }
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            WlrLayershell.namespace: "macswitch"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: (root.swOpen && ui.toastScreen) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            Item {
                id: swRoot
                anchors.fill: parent
                focus: true

                // releasing ALT switches to the selected app; TAB / SHIFT+TAB / arrows cycle; ESC cancels
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Right) { root.swNext(1); event.accepted = true; }
                    else if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Left) { root.swNext(-1); event.accepted = true; }
                    else if (event.key === Qt.Key_Escape) { root.swCancel(); event.accepted = true; }
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { root.swCommit(); event.accepted = true; }
                }
                Keys.onReleased: event => {
                    if (event.key === Qt.Key_Alt && !event.isAutoRepeat) { root.swCommit(); event.accepted = true; }
                }

                Loader {
                    id: swBackdrop
                    active: root.liquidActive          // stays loaded (warm) so the window opens on ready-made frames
                    sourceComponent: backdropComp
                    onLoaded: { item.hostShown = Qt.binding(function () { return swWin.visible; });
                                item.region = Qt.binding(function () { return Qt.rect(swPanel.x - 96, swPanel.y - 96, swPanel.width + 192, swPanel.height + 192); }); }
                }
                MouseArea { anchors.fill: parent; onPressed: root.swCancel() }      // click outside cancels

                Item {
                    id: swPanel
                    z: 10
                    readonly property int n: root.swApps.length
                    readonly property real cw: Math.min(92, (swRoot.width - 160) / Math.max(n, 1))
                    readonly property real ico: Math.round(cw * 0.7)
                    readonly property real pad: 14
                    readonly property real cellH: Math.round(cw * 0.8)
                    readonly property real padY: 9
                    width: n * cw + 2 * pad
                    height: padY + cellH + 25
                    x: Math.round((swRoot.width - width) / 2)
                    y: Math.round(swRoot.height * 0.42 - height / 2)
                    // opens with motion + blur: grows from 92 % while coming into focus; closes quicker
                    readonly property bool shown: root.swOpen && ui.toastScreen
                    opacity: shown ? 1 : 0
                    visible: opacity > 0
                    scale: shown ? 1 : 0.92
                    transformOrigin: Item.Center
                    Behavior on opacity { NumberAnimation { duration: swPanel.shown ? 220 : 160; easing.type: Easing.OutCubic } }
                    Behavior on scale { NumberAnimation { duration: swPanel.shown ? 420 : 200; easing.type: Easing.OutQuint } }
                    property real soft: shown ? 0 : 1
                    Behavior on soft { NumberAnimation { duration: swPanel.shown ? 300 : 160; easing.type: Easing.OutCubic } }
                    layer.enabled: soft > 0.01
                    layer.effect: MultiEffect { blurEnabled: true; blurMax: 32; blur: swPanel.soft * 0.8; autoPaddingEnabled: true }

                    readonly property string style: root.switcherStyle
                    LGlass {
                        anchors.fill: parent
                        visible: swPanel.style !== "opaque"
                        backdrop: swBackdrop.item
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.effDark
                        bx: swPanel.x; by: swPanel.y
                        cornerR: 26
                        // frosted: the same glass with no refraction, a heavier blur and more tint
                        tint: swPanel.style === "frosted" ? Math.max(0.5, root.glassOpacity) : root.glassOpacity
                        thickness: swPanel.style === "frosted" ? 6 : 20
                        strength: swPanel.style === "frosted" ? 0.0 : 0.75 * root.glassLiquid
                        rim: swPanel.style === "frosted" ? 0.15 : root.glassRim
                        grain: root.glassGrain
                        blur: swPanel.style === "frosted" ? 30 : root.switcherBlur
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                        rimTint: 1
                        ringW: 1.4
                    }
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        visible: swPanel.style !== "opaque"
                        cornerR: 26
                        dark: root.effDark
                        tint: root.menuBorderColor
                    }
                    Rectangle {
                        anchors.fill: parent
                        visible: swPanel.style === "opaque"
                        radius: 26
                        color: root.effDark ? "#232325" : "#F2F2F5"
                        border.width: 1; border.color: root.effDark ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.10)
                        layer.enabled: true
                        layer.effect: MultiEffect { shadowEnabled: true; shadowBlur: 1.0; shadowOpacity: 0.35; shadowVerticalOffset: 8 }
                    }

                    // selection highlight (slides between apps)
                    Rectangle {
                        visible: swPanel.n > 0
                        x: swPanel.pad + root.swIndex * swPanel.cw
                        y: swPanel.padY
                        width: swPanel.cw; height: swPanel.cellH
                        radius: 17
                        color: root.darkMode ? Qt.rgba(1, 1, 1, 0.20) : Qt.rgba(0, 0, 0, 0.11)
                        border.width: 1
                        border.color: root.darkMode ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.06)
                        Behavior on x { NumberAnimation { duration: 320; easing.type: Easing.OutQuint } }
                    }
                    Repeater {
                        model: root.swApps
                        delegate: Item {
                            id: swCell
                            required property int index
                            required property var modelData
                            x: swPanel.pad + index * swPanel.cw
                            y: swPanel.padY
                            width: swPanel.cw; height: swPanel.cellH
                            Image {
                                anchors.centerIn: parent
                                width: swPanel.ico; height: swPanel.ico
                                source: root.swIcon(swCell.modelData)
                                sourceSize.width: 128; sourceSize.height: 128
                                fillMode: Image.PreserveAspectFit
                                smooth: true; mipmap: true
                                asynchronous: true
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                onPositionChanged: root.swIndex = swCell.index      // only on real mouse movement, so TAB keeps control
                                onClicked: { root.swIndex = swCell.index; root.swCommit(); }
                            }
                        }
                    }
                    // name of the selected app, under its icon
                    // the name blur-morphs into the next app's while it glides under the new icon
                    // (a fixed-width box centred on the new icon: it starts moving the instant the selection changes, so the
                    //  name glides and morphs at the same time — its position never waits on the morphing text's width)
                    TextMetrics { id: swNameM; font.family: root.fontForWeight(Font.Medium, pal.fam); font.pixelSize: 13; font.weight: Font.Medium; text: swName.text }
                    Item {
                        id: swNameBox
                        visible: swPanel.n > 0
                        width: 260; height: swName.implicitHeight
                        readonly property real cx: swPanel.pad + root.swIndex * swPanel.cw + swPanel.cw / 2
                        readonly property real tw: Math.min(swNameM.advanceWidth, swPanel.width - 20)
                        // keep the whole name inside the panel
                        readonly property real cxc: Math.max(10 + tw / 2, Math.min(swPanel.width - 10 - tw / 2, cx))
                        x: cxc - width / 2
                        y: swPanel.padY + swPanel.cellH + 3
                        Behavior on x { NumberAnimation { duration: 320; easing.type: Easing.OutQuint } }
                        MacParts.MorphText {
                            id: swName
                            width: parent.width
                            text: root.swApps.length > root.swIndex ? root.swApps[root.swIndex].name : ""
                            color: swPanel.style === "opaque" ? (root.effDark ? "white" : "#1D1D1F") : pal.fg
                            font.family: root.fontForWeight(Font.Medium, pal.fam); font.pixelSize: 13; font.weight: Font.Medium
                            horizontalAlignment: Text.AlignHCenter
                            animateWidth: false
                            duration: 320
                        }
                    }
                }
            }
        }

        // ═════════ Wallpaper picker (CTRL + ALT + W) lives in its OWN layer (namespace "macwall") ═════════
        PanelWindow {
            id: wpWin
            screen: perScreen.modelData
            visible: !root.launcherOnly && ((root.wpOpen && ui.toastScreen) || wpPanel.opacity > 0)
            onVisibleChanged: root.popCount += (visible ? 1 : -1)     // keeps the window-geometry poller running while it is open
            anchors { left: true; right: true; top: true; bottom: true }
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            WlrLayershell.namespace: "macwall"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: (root.wpOpen && ui.toastScreen) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            Item {
                id: wpRoot
                anchors.fill: parent
                focus: true
                Keys.onEscapePressed: event => { if (root.wpQuery !== "") root.wpQuery = ""; else root.wpOpen = false; event.accepted = true; }
                Connections {
                    target: root
                    function onWpOpenChanged() { if (root.wpOpen) { root.wpQuery = ""; wpGrid.currentIndex = 0; wpGrid.forceActiveFocus(); } }
                    function onWpQueryChanged() {
                        if (wpSearch.text !== root.wpQuery) wpSearch.text = root.wpQuery;
                        wpGrid.currentIndex = 0;
                        wpGrid.positionViewAtBeginning();
                    }
                }

                Loader {
                    id: wpBackdrop
                    active: root.liquidActive          // stays loaded (warm) so the window opens on ready-made frames
                    sourceComponent: backdropComp
                    onLoaded: { item.hostShown = Qt.binding(function () { return wpWin.visible; });
                                item.region = Qt.binding(function () { return Qt.rect(wpPanel.x - 96, wpPanel.y - 96, wpPanel.width + 192, wpPanel.height + 192); }); }
                }
                MouseArea { anchors.fill: parent; onPressed: root.wpOpen = false }      // click outside closes

                Item {
                    id: wpPanel
                    z: 10
                    width: Math.min(980, wpRoot.width - 120)
                    height: Math.min(640, wpRoot.height - 160)
                    x: Math.round((wpRoot.width - width) / 2)
                    y: Math.round((wpRoot.height - height) / 2)
                    opacity: (root.wpOpen && ui.toastScreen) ? 1 : 0
                    visible: opacity > 0
                    scale: (root.wpOpen && ui.toastScreen) ? 1 : 0.96
                    transformOrigin: Item.Center
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                    Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                    LGlass {
                        anchors.fill: parent
                        backdrop: wpBackdrop.item
                        shaderUrl: root.glassShaderUrl
                        liquid: root.liquidActive
                        dark: root.effDark
                        bx: wpPanel.x; by: wpPanel.y
                        cornerR: 28
                        tint: root.glassOpacity
                        thickness: 22
                        strength: 0.75 * root.glassLiquid
                        rim: root.glassRim
                        grain: root.glassGrain
                        blur: root.wpBlur
                        debug: root.glassDebug
                        onShaderError: root.glassState = "failed"
                        rimTint: 1
                        ringW: 1.4
                    }
                    MacParts.MenuBorder {
                        z: 2
                        anchors.fill: parent
                        cornerR: 28
                        dark: root.effDark
                        tint: root.menuBorderColor
                    }

                    // ── header: title, folder path, Choose… ──
                    Item {
                        id: wpHead
                        x: 22; y: 14
                        width: parent.width - 44; height: 34
                        Text {
                            id: wpTitle
                            anchors.verticalCenter: parent.verticalCenter
                            text: I18n.tr("Wallpapers")
                            color: pal.fg
                            font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 15; font.weight: Font.DemiBold
                        }
                        Rectangle {
                            id: wpChoose
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 84; height: 30; radius: 10
                            color: wpChooseMa.containsMouse ? pal.btnHover : pal.btnOff
                            Text { anchors.centerIn: parent; text: I18n.tr("Choose\u2026"); color: pal.fg; font.family: root.fontForWeight(Font.Medium, pal.fam); font.pixelSize: 12; font.weight: Font.Medium }
                            MouseArea { id: wpChooseMa; anchors.fill: parent; hoverEnabled: true; onClicked: root.wpPickFolder() }
                        }
                        Rectangle {
                            anchors.left: wpTitle.right; anchors.leftMargin: 18
                            anchors.right: wpChoose.left; anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            height: 30; radius: 10
                            color: pal.tile
                            border.width: 1
                            border.color: dirInput.activeFocus ? pal.accent : pal.tileBorder
                            TextInput {
                                id: dirInput
                                anchors.fill: parent
                                anchors.leftMargin: 10; anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                clip: true
                                selectByMouse: true
                                color: pal.fg
                                selectionColor: pal.accent
                                font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 12
                                text: root.wpDirEff
                                onAccepted: { root.wpSetDir(text); wpGrid.forceActiveFocus(); }
                                Connections { target: root; function onWpDirEffChanged() { dirInput.text = root.wpDirEff; } }
                            }
                        }
                    }
                    // ── search + status ──
                    Rectangle {
                        id: wpSearchBox
                        x: 22; y: 54
                        width: Math.min(260, parent.width * 0.4); height: 28; radius: 10
                        color: pal.tile
                        border.width: 1
                        border.color: wpSearch.activeFocus ? pal.accent : pal.tileBorder
                        Glyph { x: 9; anchors.verticalCenter: parent.verticalCenter; width: 13; height: 13; kind: "search"; color: pal.fg2 }
                        TextInput {
                            id: wpSearch
                            anchors.fill: parent
                            anchors.leftMargin: 30; anchors.rightMargin: 26
                            verticalAlignment: TextInput.AlignVCenter
                            clip: true
                            selectByMouse: true
                            color: pal.fg
                            selectionColor: pal.accent
                            font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 12
                            onTextChanged: if (root.wpQuery !== text) root.wpQuery = text
                            Keys.onDownPressed: wpGrid.forceActiveFocus()
                            Keys.onReturnPressed: {
                                if (root.wpShown.length > 0) { root.wpApply(root.wpShown[Math.max(0, wpGrid.currentIndex)].path); root.wpOpen = false; }
                            }
                            Text {
                                visible: wpSearch.text === "" && !wpSearch.activeFocus
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.tr("Search")
                                color: pal.fg3
                                font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 12
                            }
                        }
                        Rectangle {
                            visible: root.wpQuery !== ""
                            anchors.right: parent.right; anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 16; height: 16; radius: 8
                            color: pal.btnOff
                            Text { anchors.centerIn: parent; text: "\u00d7"; color: pal.fg; font.family: Fonts.forWeight(Font.Normal, pal.fam); font.pixelSize: 12 }
                            MouseArea { anchors.fill: parent; onClicked: { root.wpQuery = ""; wpGrid.forceActiveFocus(); } }
                        }
                    }
                    Text {
                        id: wpSub
                        anchors.left: wpSearchBox.right; anchors.leftMargin: 14
                        anchors.right: parent.right; anchors.rightMargin: 22
                        y: 54; height: 28
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: root.wpStatus !== "" ? root.wpStatus
                              : (root.wpShown.length + (root.wpShown.length === 1 ? " image" : " images")
                                 + ((root.wallpaperFavs || []).length > 0 ? "  \u00b7  \u2605 first" : "")
                                 + "  \u00b7  Type to search, Enter apply, Space favourite")
                        color: pal.fg3
                        font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 11
                    }

                    // ── grid ──
                    GridView {
                        id: wpGrid
                        x: 16; y: 94
                        width: parent.width - 38; height: parent.height - 94 - 14
                        clip: true
                        readonly property int cols: Math.max(2, Math.floor(width / 210))
                        cellWidth: Math.floor(width / cols)
                        cellHeight: Math.round(cellWidth * 0.64)
                        model: root.wpShown
                        currentIndex: 0
                        keyNavigationEnabled: true
                        highlightMoveDuration: 0
                        Keys.onPressed: event => {
                            var ok = currentIndex >= 0 && currentIndex < root.wpShown.length;
                            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && ok) {
                                root.wpApply(root.wpShown[currentIndex].path); root.wpOpen = false; event.accepted = true;
                            } else if (event.key === Qt.Key_Space && ok) {
                                root.wpToggleFav(root.wpShown[currentIndex].path); event.accepted = true;
                            } else if (event.key === Qt.Key_Slash || (event.text.length === 1 && event.text > " " && event.text !== "\u007f"
                                       && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)))) {
                                // typing anywhere starts a search
                                wpSearch.forceActiveFocus();
                                if (event.key !== Qt.Key_Slash) root.wpQuery += event.text;
                                wpSearch.cursorPosition = wpSearch.length;
                                event.accepted = true;
                            }
                        }

                        delegate: Item {
                            id: wc
                            required property int index
                            required property var modelData
                            width: wpGrid.cellWidth; height: wpGrid.cellHeight
                            readonly property bool sel: wpGrid.currentIndex === index
                            readonly property bool cur: modelData.video ? root.wallpaperVideo === modelData.path
                                                                        : (root.wallpaperVideo === "" && root.wallpaperPath === modelData.path)
                            Item {
                                id: wcBox
                                anchors.fill: parent
                                anchors.margins: 5
                                Item {
                                    id: wcMask
                                    anchors.fill: parent
                                    visible: false
                                    layer.enabled: true
                                    layer.smooth: true
                                    Rectangle { anchors.fill: parent; radius: 12; color: "black" }
                                }
                                Item {
                                    anchors.fill: parent
                                    layer.enabled: true
                                    layer.smooth: true
                                    layer.effect: MultiEffect {
                                        maskEnabled: true
                                        maskSource: wcMask
                                        maskThresholdMin: 0.5
                                        maskSpreadAtMin: 1.0
                                    }
                                    Rectangle { anchors.fill: parent; color: pal.btnOff }
                                    Image {
                                        anchors.fill: parent
                                        source: root.fileUrl(wc.modelData.video ? wc.modelData.thumb : wc.modelData.path)
                                        sourceSize.width: 420
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        cache: true
                                        smooth: true
                                    }
                                    Rectangle {
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                        height: 26
                                        color: Qt.rgba(0, 0, 0, 0.5)
                                        opacity: (wc.sel || wcMa.containsMouse) ? 1 : 0
                                        Behavior on opacity { NumberAnimation { duration: 120 } }
                                        Text {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10; anchors.rightMargin: 36
                                            verticalAlignment: Text.AlignVCenter
                                            elide: Text.ElideRight
                                            text: wc.modelData.name
                                            color: "white"
                                            font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 11
                                        }
                                    }
                                    // animated wallpaper: its looping preview plays while hovered or selected
                                    Loader {
                                        anchors.fill: parent
                                        active: wc.modelData.video && wc.modelData.preview !== "" && (wcMa.containsMouse || wc.sel) && root.wpOpen
                                        sourceComponent: AnimatedImage {
                                            source: root.fileUrl(wc.modelData.preview)
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            cache: false
                                            playing: true
                                        }
                                    }
                                    Rectangle {
                                        visible: wc.modelData.video
                                        x: 8; y: 8
                                        width: wcBadge.implicitWidth + 14; height: 20; radius: 10
                                        color: Qt.rgba(0, 0, 0, 0.5)
                                        Text {
                                            id: wcBadge
                                            anchors.centerIn: parent
                                            text: I18n.tr("\u25B6  Animated")
                                            color: "white"
                                            font.family: root.fontForWeight(Font.DemiBold, pal.fam); font.pixelSize: 10; font.weight: Font.DemiBold
                                        }
                                    }
                                }
                                // selection / current-wallpaper ring
                                Rectangle {
                                    anchors.fill: parent
                                    radius: 12
                                    color: "transparent"
                                    border.width: wc.sel ? 3 : (wc.cur ? 2 : 0)
                                    border.color: wc.sel ? pal.accent : "white"
                                }
                                MouseArea {
                                    id: wcMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onPositionChanged: wpGrid.currentIndex = wc.index      // real mouse movement only, so the keyboard keeps control
                                    onClicked: { root.wpApply(wc.modelData.path); root.wpOpen = false; }
                                }
                                // favourite star
                                Rectangle {
                                    anchors.right: parent.right; anchors.top: parent.top
                                    anchors.margins: 7
                                    width: 26; height: 26; radius: 13
                                    visible: wc.modelData.fav || wcMa.containsMouse || wcStarMa.containsMouse
                                    color: Qt.rgba(0, 0, 0, wcStarMa.containsMouse ? 0.62 : 0.45)
                                    Text {
                                        anchors.centerIn: parent
                                        text: wc.modelData.fav ? "\u2605" : "\u2606"
                                        color: wc.modelData.fav ? "#ffd60a" : "white"
                                        font.family: Fonts.forWeight(Font.Normal, pal.fam); font.pixelSize: 15
                                    }
                                    MouseArea {
                                        id: wcStarMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: root.wpToggleFav(wc.modelData.path)
                                    }
                                }
                            }
                        }
                    }
                    // ── scrollbar ──
                    Item {
                        id: wpTrack
                        visible: wpGrid.contentHeight > wpGrid.height + 1
                        x: parent.width - 16; y: wpGrid.y + 2
                        width: 10; height: wpGrid.height - 4
                        readonly property real ratio: Math.min(1, wpGrid.visibleArea.heightRatio)
                        readonly property real thumbH: Math.max(32, ratio * height)
                        readonly property real maxY: Math.max(1, height - thumbH)
                        Rectangle { anchors.horizontalCenter: parent.horizontalCenter; width: 4; height: parent.height; radius: 2; color: pal.track; opacity: 0.6 }
                        MouseArea {                      // click the track to jump
                            anchors.fill: parent
                            onPressed: mouse => wpTrack.jumpTo(mouse.y - wpTrack.thumbH / 2)
                        }
                        function jumpTo(ty) {
                            var f = Math.max(0, Math.min(1, ty / wpTrack.maxY));
                            wpGrid.contentY = wpGrid.originY + f * Math.max(0, wpGrid.contentHeight - wpGrid.height);
                        }
                        Rectangle {
                            id: wpThumb
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: wpThumbMa.containsMouse || wpThumbMa.drag.active ? 7 : 5
                            height: wpTrack.thumbH
                            radius: width / 2
                            color: wpThumbMa.drag.active ? pal.fg2 : pal.fg3
                            Behavior on width { NumberAnimation { duration: 100 } }
                            Binding {
                                target: wpThumb; property: "y"
                                when: !wpThumbMa.drag.active
                                value: (1 - wpTrack.ratio) > 0.0001 ? Math.max(0, Math.min(wpTrack.maxY, wpGrid.visibleArea.yPosition / (1 - wpTrack.ratio) * wpTrack.maxY)) : 0
                            }
                            MouseArea {
                                id: wpThumbMa
                                anchors.fill: parent
                                anchors.margins: -4
                                hoverEnabled: true
                                drag.target: wpThumb
                                drag.axis: Drag.YAxis
                                drag.minimumY: 0
                                drag.maximumY: wpTrack.maxY
                                onPositionChanged: if (drag.active) wpTrack.jumpTo(wpThumb.y)
                            }
                        }
                    }
                    Text {
                        visible: root.wpShown.length === 0
                        anchors.centerIn: parent
                        width: parent.width - 80
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: root.wpQuery !== "" ? I18n.tr("No wallpapers match \u201c") + root.wpQuery + "\u201d"
                              : I18n.tr("No images in ") + root.wpDirEff + I18n.tr("\nDrop some in, or pick another folder with Choose\u2026")
                        color: pal.fg2
                        font.family: root.fontForWeight(Font.Normal, pal.fam); font.pixelSize: 13
                    }
                }
            }
        }

        // ═════════ Spotlight lives in its OWN layer (namespace "macspot") ═════════
        // Hyprland blurs a whole layer or none of it, so Spotlight has its own layer: put the blur layerrule on
        // "macspot" and leave "macbar" without blur.
        PanelWindow {
            id: spotWin
            screen: perScreen.modelData
            // The Gokko bar no longer owns a Spotlight surface; the independent launcher is the only instance that maps it.
            visible: root.launcherOnly
            readonly property bool openish: root.launcherOnly && (ui.pop === "spot" || spot.vis > 0)
            onOpenishChanged: {
                root.popCount += (openish ? 1 : -1);
                if (openish && root.nativeBackdrop)
                    Qt.callLater(function () {
                        spSrc.scheduleUpdate();
                        spBlur.scheduleUpdate();
                    });
            }     // keeps the window-geometry poller running while Spotlight is open
            mask: Region { item: spotWin.openish ? spotRoot : spotNoInput }
            Item { id: spotNoInput; width: 0; height: 0 }
            anchors { left: true; right: true; top: true; bottom: true }
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore

            WlrLayershell.namespace: "macspot"
            BackgroundEffect.blurRegion: Region {
                x: spot.x; y: spot.y
                width: 0 // no compositor blur bridge between Spotlight controls
                height: spot.height
                radius: 24
            }
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: (!root.perfNoFocus && ui.pop === "spot") ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            Item {
                id: spotRoot
                anchors.fill: parent

                // Niri Spotlight is a DIFFERENT PanelWindow from the main bar.
                // Its glass source must belong to this window's scene graph.
                // Capture the output before opening and freeze it while open,
                // so Spotlight never captures/refractions its own controls.
                ScreencopyView {
                    id: niriSpotSnap
                    anchors.fill: parent
                    opacity: 0
                    paintCursor: false
                    captureSource: root.liquidActive && root.nativeBackdrop
                        ? spotWin.screen : null
                    live: false
                    function grab() {
                        if (captureSource !== null && typeof captureFrame === "function")
                            captureFrame();
                    }
                    onHasContentChanged: if (root.nativeBackdrop)
                        console.log("[gokko-niri] Spotlight capture:", hasContent)
                }
                Timer {
                    interval: 320
                    repeat: true
                    triggeredOnStart: true
                    running: root.launcherOnly && root.liquidActive
                        && !!(root.nativeBackdrop)
                        && !spotWin.openish
                    onTriggered: niriSpotSnap.grab()
                }

                Loader {
                    id: spotBackdrop
                    // Keep the Hyprland backdrop; Niri now has an independent
                    // output capture in this same Spotlight window.
                    active: root.liquidActive && !(root.nativeBackdrop)          // stays loaded (warm) so the window opens on ready-made frames
                    sourceComponent: backdropComp
                    onLoaded: { item.hostShown = Qt.binding(function () { return !root.gaming; });
                                item.region = Qt.binding(function () { return Qt.rect(spot.x - 128, spot.y - 128, spot.width + 256, spot.height + 256); }); }
                }

                // a clipboard entry being dragged out of Spotlight
                Item {
                    id: clipGhost
                    z: 50
                    property var en: null
                    property real px: 0
                    property real py: 0
                    property real zoom: 1
                    property real wob: 0
                    property real homeX: 0
                    property real homeY: 0
                    visible: en !== null
                    width: 220; height: en && en.kind === "image" ? 150 : 64
                    x: px - width / 2; y: py - height / 2
                    scale: zoom; rotation: wob
                    function start(e) { en = e; zoom = 1.06; opacity = 1; homeX = px; homeY = py; wiggleClip.restart(); }
                    function drop(out) {
                        wiggleClip.stop();
                        if (out) { clipLaunch.restart(); }
                        else { clipBack.restart(); }
                    }
                    Rectangle {
                        anchors.fill: parent; radius: 14
                        color: root.panelDarkMode ? Qt.rgba(0.16, 0.16, 0.18, 0.92) : Qt.rgba(0.97, 0.97, 0.98, 0.95)
                        border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.18)
                    }
                    Image {
                        visible: clipGhost.en && clipGhost.en.kind === "image"
                        anchors.fill: parent; anchors.margins: 6
                        source: clipGhost.en && clipGhost.en.thumb ? clipGhost.en.thumb : ""
                        fillMode: Image.PreserveAspectCrop; asynchronous: true
                    }
                    Text {
                        visible: !(clipGhost.en && clipGhost.en.kind === "image")
                        anchors.fill: parent; anchors.margins: 12
                        text: clipGhost.en ? clipGhost.en.text : ""
                        wrapMode: Text.Wrap; elide: Text.ElideRight; maximumLineCount: 2
                        color: root.panelDarkMode ? "white" : "#1d1d1f"; font.family: root.fontForWeight(Font.Normal, root.fontFamily); font.pixelSize: 13
                    }
                    SequentialAnimation {
                        id: wiggleClip; loops: Animation.Infinite
                        NumberAnimation { target: clipGhost; property: "wob"; to: 3; duration: 90; easing.type: Easing.InOutSine }
                        NumberAnimation { target: clipGhost; property: "wob"; to: -3; duration: 180; easing.type: Easing.InOutSine }
                        NumberAnimation { target: clipGhost; property: "wob"; to: 0; duration: 90; easing.type: Easing.InOutSine }
                    }
                    SequentialAnimation {
                        id: clipLaunch
                        ParallelAnimation {
                            NumberAnimation { target: clipGhost; property: "zoom"; to: 2.2; duration: 460; easing.type: Easing.OutQuint }
                            NumberAnimation { target: clipGhost; property: "opacity"; to: 0; duration: 460; easing.type: Easing.OutCubic }
                            NumberAnimation { target: clipGhost; property: "wob"; to: 0; duration: 200 }
                        }
                        ScriptAction { script: { var e = clipGhost.en; clipGhost.en = null; ui.pop = ""; if (e) root.clipOpen(e); } }
                    }
                    SequentialAnimation {
                        id: clipBack
                        ParallelAnimation {
                            NumberAnimation { target: clipGhost; property: "px"; to: clipGhost.homeX; duration: 380; easing.type: Easing.OutQuint }
                            NumberAnimation { target: clipGhost; property: "py"; to: clipGhost.homeY; duration: 380; easing.type: Easing.OutQuint }
                            NumberAnimation { target: clipGhost; property: "wob"; to: 0; duration: 200 }
                            NumberAnimation { target: clipGhost; property: "opacity"; to: 0; duration: 380; easing.type: Easing.InCubic }
                        }
                        ScriptAction { script: clipGhost.en = null }
                    }
                }

                // click outside Spotlight closes it
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.AllButtons
                    onPressed: ui.pop = ""
                }

                // Backdrop capture + blur for Spotlight's glass. Deliberately NOT inside `spot`: as children they inherited
                // spot's opacity while it faded, so the glass refracted a half-transparent backdrop and turned into a milky
                // blob mid-fade (the fade looked broken). Out here they always produce the real backdrop.
                ShaderEffectSource {
                    id: spSrc
                    // Cross-window ShaderEffectSource from the menu bar is unreliable.
                    // This source now stays inside the same spotlight PanelWindow.
                    sourceItem: (root.nativeBackdrop)
                        ? (niriSpotSnap.hasContent ? niriSpotSnap : null)
                        : spotBackdrop.item
                    hideSource: true
                    // Niri screen capture is already frozen while the picker is
                    // open. Prevent render-thread work on every text edit.
                    live: !(root.nativeBackdrop) && spotWin.openish
                    visible: false
                    sourceRect: Qt.rect(spot.x - 128, spot.y - 128, spot.width + 256, Math.max(760, spot.height + 256))
                }
                MultiEffect {
                    id: spBlurFx
                    source: spSrc
                    width: spSrc.sourceRect.width; height: spSrc.sourceRect.height
                    blurEnabled: true
                    blurMax: 6
                    blur: Math.min(1.0, (spg.blur * spg.blurMul) * 1.4 / 6.0)
                    autoPaddingEnabled: false
                    visible: false
                }
                // real Gaussian pre-blur of the backdrop (Qt MultiEffect): the glass shader refracts THIS texture,
                // so there are no sampled copies of the background any more
                ShaderEffectSource {
                    id: spBlur
                    sourceItem: spBlurFx
                    live: !(root.nativeBackdrop) && spotWin.openish
                    visible: false
                }
                MultiEffect {
                    id: spBlur2Fx
                    source: spBlur
                    width: spSrc.sourceRect.width; height: spSrc.sourceRect.height
                    blurEnabled: true
                    blurMax: 64
                    blur: Math.max(0.0, Math.min(1.0, (spg.blur * spg.blurMul) * 1.4 / 64.0 - 1.0))
                    autoPaddingEnabled: false
                    visible: false
                }
                // second Gaussian pass: stacks on the first one so Spotlight can blur past a single pass's 64 px limit
                ShaderEffectSource {
                    id: spBlur2
                    sourceItem: spBlur2Fx
                    live: spotWin.openish
                    visible: false
                }
                GlassCtx {
                    id: spg
                    src: spBlur2
                    srcRect: spSrc.sourceRect
                    frame: spotRoot
                    // If Niri has no frame yet, use GGlass's honest fallback
                    // rather than feeding an empty shader pipeline.
                    liquid: root.liquidActive && (!(root.nativeBackdrop)
                        || niriSpotSnap.hasContent)
                    shaderUrl: root.glassShaderUrl
                    dark: root.panelDarkMode
                    // Niri previously forced 0.86+ opaque tint, hiding the image entirely.
                    tint: root.nativeBackdrop ? Math.min(0.42, root.glassOpacity * 0.70) : root.glassOpacity
                    strength: root.glassLiquid               // full refraction, like the Dock / Control Center
                    rim: root.glassRim                       // same wallpaper-coloured rim + border line as the top-bar menus
                    rimTint: 1
                    ringW: 0.9
                    whiteEdge: false
                    grain: root.glassGrain
                    blur: 15                                // Spotlight has its own blur: it ignores the global blur slider
                    blurMul: root.nativeBackdrop ? 2.25 : 10.0
                    // Niri: preserve actual wallpaper detail in the search pill.
                    debug: root.glassDebug
                    onFailed: root.glassState = "failed"
                }

                // ═════════ Spotlight (Liquid Glass) ═════════
                Item {
                    id: spot
                    z: 10
                    width: 720
                    readonly property var curPanel: ui.spMode === "apps" ? appsPanel : (ui.spMode === "clip" ? clipPanel : emojiPanel)
                    height: ui.spFull ? curPanel.height : (resPanel.visible ? resPanel.y + resPanel.height : spRow.height)
                    x: Math.round((spotRoot.width - width) / 2)
                    y: Math.max(48, Math.round(ui.spFull ? (spotRoot.height * 0.5 - curPanel.height / 2) : (spotRoot.height * 0.28 - 24)))
                    Behavior on y { enabled: spot.vis > 0.99; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                    // opens with a springy pop; dismiss: quick fade + shrink
                    property real vis: 0
                    opacity: vis
                    visible: vis > 0.001
                    scale: ui.spCalm ? 0.98 : 0.94
                    transformOrigin: Item.Center
                    states: State {
                        name: "open"
                        when: ui.pop === "spot"
                        PropertyChanges { target: spot; vis: 1; scale: 1 }
                    }
                    transitions: [
                        Transition {
                            from: ""; to: "open"
                            ParallelAnimation {
                                NumberAnimation { property: "vis"; duration: 260; easing.type: Easing.OutCubic }
                                NumberAnimation { property: "scale"; duration: ui.spCalm ? 240 : 300; easing.type: Easing.OutQuint }
                            }
                        },
                        Transition {
                            from: "open"; to: ""
                            ParallelAnimation {
                                NumberAnimation { property: "vis"; duration: 190; easing.type: Easing.OutCubic }
                                NumberAnimation { property: "scale"; to: 0.95; duration: 190; easing.type: Easing.OutCubic }
                            }
                        }
                    ]

                    Timer { id: spHoverClear; interval: 350; onTriggered: ui.spHoverLabel = "" }
                    Timer {
                        id: spLagWatch
                        interval: 100
                        repeat: true
                        running: spotWin.openish
                        property double previousBeat: 0
                        onRunningChanged: previousBeat = 0
                        onTriggered: {
                            var now = Date.now();
                            if (previousBeat > 0 && now - previousBeat > 450)
                                console.warn("[gokko-spotlight] UI event-loop stall: "
                                    + (now - previousBeat) + "ms mode=" + ui.spMode);
                            previousBeat = now;
                        }
                    }
                    Timer {
                        id: spFocusTimer
                        interval: 60
                        onTriggered: (ui.spMode === "apps" ? appsInput : (ui.spMode === "clip" ? clipInput : (ui.spMode === "emoji" ? emojiInput : spInput))).forceActiveFocus()
                    }

                    // ── search pill + the five round buttons ──
                    Row {
                        id: spRow
                        spacing: 12
                        opacity: !ui.spFull ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

                        Item {
                            id: spPill
                            width: spot.width - 5 * 60
                            height: 48
                            GGlass { anchors.fill: parent; gx: spg; cornerR: 24; thickness: 22; strengthMul: 1.0; shadowAmt: 0.08 }
                            HoverHandler { id: pillHover }
                            ContourGlow { cornerR: 24; hovered: pillHover.hovered; at: pillHover.point.position; glowColor: root.panelDarkMode ? "white" : root.accent }
                            MacParts.MenuBorder { amount: 0.5; anchors.fill: parent; cornerR: 24; dark: root.panelDarkMode; tint: root.menuBorderColor }
                            Glyph {
                                x: 18; anchors.verticalCenter: parent.verticalCenter
                                width: 18; height: 18
                                kind: "search"; color: panelPal.fg2
                            }
                            // placeholder: blur-morphs between mode prompt / hovered button name
                            MacParts.MorphText {
                                x: spInput.x + 3
                                width: spInput.width
                                anchors.verticalCenter: parent.verticalCenter
                                visible: spInput.text === ""
                                animateWidth: false
                                duration: 460
                                blurMax: 48
                                text: ui.spHoverLabel !== "" ? ui.spHoverLabel
                                    : (ui.spMode === "files" ? I18n.tr("Files & ~/dev Projects")
                                    : (ui.spMode === "actions" ? I18n.tr("Actions & Settings")
                                    : I18n.tr("Spotlight Search")))
                                color: panelPal.fg2
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 17
                                elide: Text.ElideRight
                            }
                            TextInput {
                                id: spInput
                                x: 46
                                width: parent.width - 46 - 18
                                anchors.verticalCenter: parent.verticalCenter
                                clip: true
                                color: panelPal.fg
                                selectionColor: root.accent
                                selectedTextColor: "white"
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 17
                                horizontalAlignment: /[\u0590-\u08ff]/.test(text) ? Text.AlignRight : Text.AlignLeft
                                onTextChanged: {
                                    if (!ui.spFull) {
                                        ui.spQuery = text;
                                        ui.spSel = 0;
                                        ui.armed = "";
                                        if (text === "") {
                                            ui.spPaintQuery = "";
                                            spResultDebounce.stop();
                                            root.updateFileSearch("");
                                        } else {
                                            spResultDebounce.restart();
                                            var fq = text.replace(/^(file|find)\s+/i, "").trim();
                                            if (/^(file|find)\s+/i.test(text) || ui.spMode === "files" || fq.length >= 2)
                                                root.updateFileSearch(fq);
                                            else
                                                root.updateFileSearch("");
                                        }
                                    }
                                }
                                Keys.onPressed: event => ui.spKey(event)
                            }
                        }
                        Repeater {
                            model: [
                                { k: "appstore", id: "apps", label: I18n.tr("Apps") }, { k: "folder", id: "files", label: I18n.tr("Files") },
                                { k: "layers", id: "actions", label: I18n.tr("Actions") }, { k: "clipboard", id: "clip", label: I18n.tr("Clipboard") }, { k: "smile", id: "emoji", label: I18n.tr("Emoji") }
                            ]
                            delegate: CCBtn {
                                required property var modelData
                                t: pal; gx: spg
                                d: 48
                                matchMenuBorder: true
                                bounce: true
                                shadow: 0.18
                                kind: modelData.k
                                on: ui.spMode === modelData.id
                                HoverHandler {
                                    id: btnHover
                                    // crossing the gap to the next button must not flash "Spotlight Search": only go back
                                    // to it once the pointer has been off every button for 0.35 s
                                    onHoveredChanged: {
                                        if (hovered) { spHoverClear.stop(); ui.spHoverLabel = modelData.label; }
                                        else if (ui.spHoverLabel === modelData.label) spHoverClear.restart();
                                    }
                                }
                                ContourGlow { cornerR: 24; hovered: btnHover.hovered; at: btnHover.point.position; glowColor: root.panelDarkMode ? "white" : root.accent }
                                onClicked: {
                                    if (modelData.id === "apps") ui.spSetMode(ui.spMode === "apps" ? "home" : "apps");
                                    else if (modelData.id === "actions") ui.spSetMode(ui.spMode === "actions" ? "home" : "actions");
                                    else if (modelData.id === "files") ui.spSetMode(ui.spMode === "files" ? "home" : "files");
                                    else if (modelData.id === "clip") ui.spSetMode(ui.spMode === "clip" ? "home" : "clip");
                                    else ui.spSetMode(ui.spMode === "emoji" ? "home" : "emoji");
                                }
                            }
                        }
                    }

                    // ── results + macOS Split Preview Pane under the pill ──
                    Item {
                        id: resPanel
                        y: spRow.height + 10
                        width: spot.width
                        readonly property var items: ui.spFull ? [] : ui.spResults
                        readonly property int selIdx: items.length > 0 ? Math.max(0, Math.min(ui.spSel, items.length - 1)) : -1
                        readonly property var selItem: selIdx >= 0 ? items[selIdx] : null
                        readonly property int maxH: Math.min(410, Math.max(220, Math.round(spotRoot.height * 0.52)))
                        readonly property int listW: 382
                        readonly property int naturalH: Math.min(maxH, Math.max(186, spList.contentHeight + 16))
                        opacity: (!ui.spFull && items.length > 0) ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        height: items.length > 0 ? naturalH : 186
                        Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutQuint } }

                        GGlass { anchors.fill: parent; gx: spg; cornerR: 26; thickness: 26; strengthMul: 1.0; shadowAmt: 0.12 }
                        MacParts.MenuBorder { amount: 0.5; anchors.fill: parent; cornerR: 26; dark: root.panelDarkMode; tint: root.menuBorderColor }

                        // Left: scrollable grouped results list
                        ListView {
                            id: spList
                            x: 8; y: 8
                            width: resPanel.listW - 12
                            height: parent.height - 16
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: resPanel.items
                            Connections {
                                target: ui
                                function onSpSelChanged() {
                                    if (ui.spHover) { ui.spHover = false; return; }
                                    if (!ui.spFull && resPanel.items.length > 0)
                                        spList.positionViewAtIndex(resPanel.selIdx, ListView.Contain);
                                }
                            }
                            delegate: Column {
                                id: rrCol
                                required property var modelData
                                required property int index
                                readonly property bool showSec: {
                                    if (!modelData || !modelData.section) return false;
                                    if (index === 0) return true;
                                    var prev = resPanel.items[index - 1];
                                    return !prev || prev.section !== modelData.section;
                                }
                                width: spList.width
                                Item {
                                    visible: rrCol.showSec
                                    width: parent.width
                                    height: rrCol.index === 0 ? 20 : 24
                                    Text {
                                        x: 10
                                        anchors.bottom: parent.bottom
                                        anchors.bottomMargin: 4
                                        text: (rrCol.modelData && rrCol.modelData.section) ? I18n.tr(rrCol.modelData.section).toUpperCase() : ""
                                        color: panelPal.fg3
                                        font.family: root.fontForWeight(Font.DemiBold, panelPal.fam)
                                        font.pixelSize: 10
                                        font.letterSpacing: 0.6
                                        font.weight: Font.DemiBold
                                    }
                                }
                                Item {
                                    id: rr
                                    readonly property string ico: (rrCol.modelData && rrCol.modelData.icon) ? String(rrCol.modelData.icon) : ""
                                    readonly property bool sel: rrCol.index === resPanel.selIdx
                                    readonly property bool armedNow: rrCol.modelData && rrCol.modelData.confirm === true && ui.armed === rrCol.modelData.title
                                    width: parent.width
                                    height: 44
                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 14
                                        color: rr.armedNow ? "#FF453A" : root.accent
                                        opacity: rr.sel ? 1 : 0
                                        Behavior on opacity { NumberAnimation { duration: 80 } }
                                    }
                                    Item {
                                        x: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 28; height: 28
                                        Image {
                                            visible: rr.ico !== ""
                                            anchors.fill: parent
                                            source: rr.ico
                                            sourceSize: Qt.size(64, 64)
                                            fillMode: Image.PreserveAspectFit
                                            asynchronous: true
                                            smooth: true
                                        }
                                        Glyph {
                                            visible: rr.ico === ""
                                            anchors.centerIn: parent
                                            width: 18; height: 18
                                            kind: (rrCol.modelData && rrCol.modelData.glyph) ? rrCol.modelData.glyph : ""
                                            color: rr.sel ? "white" : panelPal.fg
                                        }
                                    }
                                    Text {
                                        x: 46
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 46 - (subLbl.visible ? Math.min(110, subLbl.implicitWidth + 14) : 10)
                                        elide: Text.ElideRight
                                        text: rr.armedNow ? I18n.tr("Press Return again to confirm") : (rrCol.modelData ? rrCol.modelData.title : "")
                                        color: rr.sel ? "white" : panelPal.fg
                                        font.family: root.fontForWeight(rr.sel ? Font.Medium : Font.Normal, panelPal.fam)
                                        font.pixelSize: 13
                                        font.weight: rr.sel ? Font.Medium : Font.Normal
                                    }
                                    Text {
                                        id: subLbl
                                        visible: !rr.armedNow && rrCol.modelData && rrCol.modelData.sub !== undefined && rrCol.modelData.sub !== ""
                                        anchors.right: parent.right
                                        anchors.rightMargin: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: Math.min(100, implicitWidth)
                                        elide: Text.ElideRight
                                        horizontalAlignment: Text.AlignRight
                                        text: rrCol.modelData ? (rrCol.modelData.sub || "") : ""
                                        color: rr.sel ? Qt.rgba(1, 1, 1, 0.82) : panelPal.fg2
                                        font.family: root.fontForWeight(Font.Normal, panelPal.fam)
                                        font.pixelSize: 11
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onEntered: {
                                            if (ui.spSel !== rrCol.index) { ui.spHover = true; ui.spSel = rrCol.index; }
                                        }
                                        onClicked: ui.spActivate(rrCol.index)
                                    }
                                }
                            }
                        }

                        // Vertical hairline separator
                        Rectangle {
                            x: resPanel.listW
                            y: 12
                            width: 1
                            height: parent.height - 24
                            color: panelPal.sep
                        }

                        // Right: macOS Preview / Inspector Pane
                        Item {
                            id: spPreview
                            x: resPanel.listW + 1
                            y: 8
                            width: parent.width - resPanel.listW - 9
                            height: parent.height - 16
                            readonly property var cur: resPanel.selItem
                            readonly property string kind: cur && cur.previewKind ? cur.previewKind : ""

                            Column {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.bottom: previewFooter.top
                                anchors.margins: 14
                                anchors.topMargin: 16
                                spacing: 10
                                visible: spPreview.cur !== null

                                // Calculator / Conversion hero
                                Column {
                                    visible: spPreview.kind === "calc"
                                    width: parent.width
                                    spacing: 6
                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: calcTag.implicitWidth + 14; height: 20; radius: 10
                                        color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, root.panelDarkMode ? 0.24 : 0.14)
                                        Text {
                                            id: calcTag
                                            anchors.centerIn: parent
                                            text: (spPreview.cur && spPreview.cur.sub) ? spPreview.cur.sub : I18n.tr("Calculator")
                                            color: root.accent
                                            font.family: root.fontForWeight(Font.DemiBold, panelPal.fam)
                                            font.pixelSize: 10
                                            font.weight: Font.DemiBold
                                        }
                                    }
                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WrapAnywhere
                                        text: (spPreview.cur && spPreview.cur.answer) ? spPreview.cur.answer : (spPreview.cur ? spPreview.cur.title : "")
                                        color: panelPal.fg
                                        font.family: root.fontForWeight(Font.DemiBold, panelPal.fam)
                                        font.pixelSize: 28
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WordWrap
                                        text: (spPreview.cur && spPreview.cur.formula) ? ("= " + spPreview.cur.formula) : ""
                                        color: panelPal.fg2
                                        font.family: root.fontForWeight(Font.Normal, panelPal.fam)
                                        font.pixelSize: 12
                                    }
                                }

                                // App / File / Window / Action / Web hero
                                Column {
                                    visible: spPreview.kind !== "calc"
                                    width: parent.width
                                    spacing: 10
                                    Item {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 62; height: 62
                                        Rectangle {
                                            visible: !spPreview.cur || !spPreview.cur.icon || spPreview.cur.icon === ""
                                            anchors.fill: parent
                                            radius: 16
                                            color: root.panelDarkMode ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06)
                                            border.width: 1
                                            border.color: panelPal.sep
                                        }
                                        Image {
                                            visible: spPreview.cur && spPreview.cur.icon && spPreview.cur.icon !== ""
                                            anchors.fill: parent
                                            source: (spPreview.cur && spPreview.cur.icon) ? spPreview.cur.icon : ""
                                            sourceSize: Qt.size(128, 128)
                                            fillMode: Image.PreserveAspectFit
                                            asynchronous: true
                                            smooth: true
                                        }
                                        Glyph {
                                            visible: !spPreview.cur || !spPreview.cur.icon || spPreview.cur.icon === ""
                                            anchors.centerIn: parent
                                            width: 28; height: 28
                                            kind: (spPreview.cur && spPreview.cur.glyph) ? spPreview.cur.glyph : "search"
                                            color: spPreview.kind === "project" ? root.accent : panelPal.fg
                                        }
                                    }
                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        maximumLineCount: 2
                                        wrapMode: Text.Wrap
                                        text: spPreview.cur ? spPreview.cur.title : ""
                                        color: panelPal.fg
                                        font.family: root.fontForWeight(Font.DemiBold, panelPal.fam)
                                        font.pixelSize: 15
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WrapAnywhere
                                        maximumLineCount: 3
                                        elide: Text.ElideMiddle
                                        text: {
                                            if (!spPreview.cur) return "";
                                            if (spPreview.cur.path) return spPreview.cur.path;
                                            if (spPreview.cur.detail) return spPreview.cur.detail;
                                            return spPreview.cur.sub || "";
                                        }
                                        color: panelPal.fg2
                                        font.family: root.fontForWeight(Font.Normal, panelPal.fam)
                                        font.pixelSize: 11
                                    }
                                }
                            }

                            // Bottom Quick Actions footer inside Preview Pane
                            Item {
                                id: previewFooter
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 12
                                height: 34
                                visible: spPreview.cur !== null
                                Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: panelPal.sep }
                                Row {
                                    anchors.centerIn: parent
                                    anchors.verticalCenterOffset: 4
                                    spacing: 8
                                    Rectangle {
                                        width: priTxt.implicitWidth + 18; height: 24; radius: 8
                                        color: priMa.containsMouse ? root.accent : (root.panelDarkMode ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08))
                                        Text {
                                            id: priTxt
                                            anchors.centerIn: parent
                                            text: {
                                                if (!spPreview.cur) return "";
                                                if (spPreview.kind === "calc") return I18n.tr("Copy (\u21b5)");
                                                if (spPreview.kind === "web") return I18n.tr("Firefox (\u21b5)");
                                                if (spPreview.kind === "window") return I18n.tr("Focus (\u21b5)");
                                                if (spPreview.kind === "action") return I18n.tr("Run (\u21b5)");
                                                return I18n.tr("Open (\u21b5)");
                                            }
                                            color: priMa.containsMouse ? "white" : panelPal.fg
                                            font.family: root.fontForWeight(Font.Medium, panelPal.fam)
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                        }
                                        MouseArea {
                                            id: priMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: ui.spActivate(resPanel.selIdx)
                                        }
                                    }
                                    Rectangle {
                                        visible: spPreview.cur && spPreview.cur.altRun !== undefined
                                        width: altTxt.implicitWidth + 18; height: 24; radius: 8
                                        color: altMa.containsMouse ? root.accent : (root.panelDarkMode ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(0, 0, 0, 0.08))
                                        Text {
                                            id: altTxt
                                            anchors.centerIn: parent
                                            text: (spPreview.cur && spPreview.cur.altLabel) ? (spPreview.cur.altLabel + " (\u21e7\u21b5)") : ""
                                            color: altMa.containsMouse ? "white" : panelPal.fg
                                            font.family: root.fontForWeight(Font.Medium, panelPal.fam)
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                        }
                                        MouseArea {
                                            id: altMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: {
                                                if (!spPreview.cur || !spPreview.cur.altRun) return;
                                                var fn = spPreview.cur.altRun;
                                                ui.pop = "";
                                                fn();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── Clipboard history panel (macOS Tahoe style) ──
                    Item {
                        id: clipPanel
                        opacity: ui.spMode === "clip" ? 1 : 0
                        visible: opacity > 0
                        scale: ui.spMode === "clip" ? 1 : 0.96
                        transformOrigin: Item.Top
                        Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        width: spot.width
                        readonly property var items: ui.spMode === "clip" ? ui.spResults : []
                        readonly property int rowH: 56
                        readonly property int shown: Math.min(items.length, 7)
                        readonly property string emptyTitle: root.clipState === "missing" ? "Clipboard history isn't set up"
                            : (!root.clipHistory ? "Clipboard history is off"
                            : (root.clipLoading && root.clipEntries.length === 0 ? "Loading\u2026"
                            : (ui.spQuery.trim() !== "" ? "No Results" : "Nothing copied yet")))
                        readonly property string emptySub: root.clipState === "missing" ? "Install cliphist and wl-clipboard, then open this tab again"
                            : (!root.clipHistory ? "Turn it on in System Settings \u2192 Menu Bar"
                            : (ui.spQuery.trim() === "" && !root.clipLoading ? "Copy some text or an image and it will show up here" : ""))
                        height: 64 + (items.length > 0 ? shown * rowH + 14 : 118)
                        Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        GGlass { anchors.fill: parent; gx: spg; cornerR: 32; thickness: 34; strengthMul: 1.0; shadowAmt: 0.22 }
                        MacParts.MenuBorder { amount: 0.5; anchors.fill: parent; cornerR: 32; dark: root.panelDarkMode; tint: root.menuBorderColor }

                        Item {
                            id: clipHeader
                            x: 20
                            width: parent.width - 40
                            height: 64
                            Rectangle {
                                id: clipChip
                                anchors.verticalCenter: parent.verticalCenter
                                width: 34; height: 34; radius: 10
                                color: root.accent
                                Glyph { anchors.centerIn: parent; width: 20; height: 20; kind: "clipboard"; color: "white" }
                            }
                            Text {
                                id: clipLabel
                                x: 46
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.tr("Clipboard")
                                color: panelPal.fg
                                font.family: root.fontForWeight(Font.Medium, panelPal.fam); font.pixelSize: 24; font.weight: Font.Medium
                            }
                            TextInput {
                                id: clipInput
                                x: clipLabel.x + clipLabel.width + 14
                                width: parent.width - x - 48
                                anchors.verticalCenter: parent.verticalCenter
                                clip: true
                                color: panelPal.fg
                                selectionColor: root.accent
                                selectedTextColor: "white"
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 24
                                onTextChanged: { if (ui.spMode === "clip") { ui.spQuery = text; ui.spSel = 0; } }
                                Keys.onPressed: event => ui.spKey(event)
                            }
                            CCBtn {
                                t: pal; gx: spg
                                d: 34
                                bounce: true
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                kind: "dots"
                                on: ui.clipMenu
                                onClicked: ui.clipMenu = !ui.clipMenu
                            }
                        }

                        ListView {
                            id: clipListView
                            x: 8; y: 64
                            width: parent.width - 16
                            height: clipPanel.shown * clipPanel.rowH
                            visible: clipPanel.items.length > 0
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: clipPanel.items
                            Connections {
                                target: ui
                                function onSpSelChanged() {
                                    if (ui.spHover) { ui.spHover = false; return; }
                                    if (ui.spMode === "clip" && clipPanel.items.length > 0)
                                        clipListView.positionViewAtIndex(Math.min(ui.spSel, clipPanel.items.length - 1), ListView.Contain);
                                }
                            }
                            delegate: Item {
                                id: cr
                                required property var modelData
                                required property int index
                                readonly property bool sel: index === Math.min(ui.spSel, clipPanel.items.length - 1)
                                width: ListView.view.width
                                height: clipPanel.rowH
                                Rectangle {
                                    anchors.fill: parent
                                    anchors.topMargin: 2; anchors.bottomMargin: 2
                                    radius: 16
                                    color: root.accent
                                    opacity: cr.sel ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 90 } }
                                }
                                Item {
                                    x: 14
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 36; height: 36
                                    Rectangle {
                                        visible: cr.modelData.kind === "text" || cr.modelData.kind === "url"
                                        anchors.fill: parent
                                        radius: 10
                                        color: cr.sel ? Qt.rgba(1, 1, 1, 0.22) : (root.panelDarkMode ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06))
                                        Glyph {
                                            anchors.centerIn: parent
                                            width: 20; height: 20
                                            kind: cr.modelData.kind === "url" ? "link" : "doc"
                                            color: cr.sel ? "white" : panelPal.fg2
                                        }
                                    }
                                    Rectangle {
                                        visible: cr.modelData.kind === "color"
                                        anchors.fill: parent
                                        radius: 10
                                        color: cr.modelData.kind === "color" ? cr.modelData.color : "transparent"
                                        border.width: 1; border.color: Qt.rgba(0, 0, 0, 0.25)
                                    }
                                    Item {
                                        visible: cr.modelData.kind === "image"
                                        anchors.fill: parent
                                        Rectangle { anchors.fill: parent; radius: 10; color: root.panelDarkMode ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.06) }
                                        Image {
                                            anchors.fill: parent
                                            source: cr.modelData.kind === "image" ? cr.modelData.thumb : ""
                                            sourceSize: Qt.size(72, 72)
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            layer.enabled: true
                                            layer.effect: MultiEffect {
                                                maskEnabled: true
                                                maskSource: thMask
                                                maskThresholdMin: 0.5
                                                maskSpreadAtMin: 1.0
                                            }
                                        }
                                        Item {
                                            id: thMask
                                            anchors.fill: parent
                                            visible: false
                                            layer.enabled: true
                                            Rectangle { anchors.fill: parent; radius: 10; color: "black" }
                                        }
                                    }
                                }
                                Text {
                                    x: 62; y: 9
                                    width: parent.width - 62 - 56
                                    elide: Text.ElideRight
                                    text: cr.modelData ? cr.modelData.title : ""
                                    color: cr.sel ? "white" : panelPal.fg
                                    font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 14
                                }
                                Text {
                                    x: 62; y: 31
                                    width: parent.width - 62 - 56
                                    elide: Text.ElideRight
                                    text: cr.modelData ? cr.modelData.sub : ""
                                    color: cr.sel ? Qt.rgba(1, 1, 1, 0.8) : panelPal.fg2
                                    font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 12
                                }
                                Glyph {
                                    visible: cr.sel
                                    anchors.right: parent.right
                                    anchors.rightMargin: 18
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 18; height: 18
                                    kind: "return"; color: "white"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    property point press: Qt.point(0, 0)
                                    property bool dragged: false
                                    onEntered: { if (ui.spSel !== cr.index) { ui.spHover = true; ui.spSel = cr.index; } }
                                    onPressed: mouse => { press = mapToItem(spotRoot, mouse.x, mouse.y); dragged = false; }
                                    onPositionChanged: mouse => {
                                        if (!pressed) return;
                                        var p = mapToItem(spotRoot, mouse.x, mouse.y);
                                        if (!dragged && Math.abs(p.x - press.x) + Math.abs(p.y - press.y) > 14) { dragged = true; clipGhost.start(cr.modelData); }
                                        if (dragged) { clipGhost.px = p.x; clipGhost.py = p.y; }
                                    }
                                    onReleased: mouse => {
                                        if (!dragged) return;
                                        var p = mapToItem(spotRoot, mouse.x, mouse.y);
                                        // outside Spotlight = on the desktop → open it; inside → it flies back
                                        var out = p.x < spot.x || p.x > spot.x + spot.width || p.y < spot.y || p.y > spot.y + spot.height;
                                        clipGhost.drop(out);
                                    }
                                    onClicked: if (!dragged) ui.spActivate(cr.index)
                                }
                            }
                        }

                        Column {
                            visible: clipPanel.items.length === 0
                            x: 20; y: 64
                            width: parent.width - 40
                            height: 118
                            spacing: 6
                            topPadding: 30
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: clipPanel.emptyTitle
                                color: panelPal.fg
                                font.family: root.fontForWeight(Font.Medium, panelPal.fam); font.pixelSize: 15; font.weight: Font.Medium
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                                text: clipPanel.emptySub
                                color: panelPal.fg2
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 12
                            }
                        }

                        // the round "..." menu
                        MouseArea { anchors.fill: parent; z: 4; visible: ui.clipMenu; onClicked: ui.clipMenu = false }
                        Item {
                            id: clipMenuPop
                            z: 5
                            visible: ui.clipMenu
                            x: parent.width - width - 20
                            y: 58
                            width: 250
                            height: 3 * 40 + 12
                            GGlass { anchors.fill: parent; gx: spg; cornerR: 20; thickness: 26; strengthMul: 1.0; shadowAmt: 0.26 }
                            MacParts.MenuBorder { amount: 0.5; anchors.fill: parent; cornerR: 20; dark: root.panelDarkMode; tint: root.menuBorderColor }
                            Column {
                                x: 6; y: 6
                                width: parent.width - 12
                                Repeater {
                                    model: ["auto", "del", "clear"]
                                    delegate: Item {
                                        id: cm
                                        required property string modelData
                                        width: parent.width; height: 40
                                        readonly property bool armedNow: modelData === "clear" && ui.armed === "clipclear"
                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 14
                                            color: cm.armedNow ? "#FF453A" : root.accent
                                            opacity: cmMa.containsMouse ? 1 : 0
                                        }
                                        Glyph {
                                            visible: cm.modelData === "auto" && root.clipAutoPaste
                                            x: 12; anchors.verticalCenter: parent.verticalCenter
                                            width: 16; height: 16
                                            kind: "check"; color: cmMa.containsMouse ? "white" : panelPal.fg
                                        }
                                        Text {
                                            x: 38
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: cm.modelData === "auto" ? I18n.tr("Paste Automatically")
                                                  : (cm.modelData === "del" ? "Delete Selected"
                                                  : (cm.armedNow ? "Click again to confirm" : "Clear History"))
                                            color: cmMa.containsMouse ? "white" : ((cm.modelData === "clear") ? "#FF453A" : panelPal.fg)
                                            font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 14
                                        }
                                        MouseArea {
                                            id: cmMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: {
                                                if (cm.modelData === "auto") root.clipAutoPaste = !root.clipAutoPaste;
                                                else if (cm.modelData === "del") {
                                                    var n = clipPanel.items.length;
                                                    if (n > 0) root.clipDelete(clipPanel.items[Math.min(ui.spSel, n - 1)]);
                                                    ui.clipMenu = false;
                                                } else {
                                                    if (ui.armed === "clipclear") { ui.armed = ""; root.clipClear(); ui.clipMenu = false; }
                                                    else ui.armed = "clipclear";
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── Emoji panel ──
                    Item {
                        id: emojiPanel
                        opacity: ui.spMode === "emoji" ? 1 : 0
                        visible: opacity > 0
                        scale: ui.spMode === "emoji" ? 1 : 0.96
                        transformOrigin: Item.Top
                        Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        width: spot.width
                        readonly property int cell: 50
                        readonly property int gridRows: 6
                        readonly property var items: ui.spMode === "emoji" ? ui.spResults : []
                        readonly property var cur: items[Math.min(ui.spSel, items.length - 1)]
                        height: 64 + 42 + gridRows * cell + 46
                        GGlass { anchors.fill: parent; gx: spg; cornerR: 32; thickness: 34; strengthMul: 1.0; shadowAmt: 0.22 }
                        MacParts.MenuBorder { amount: 0.5; anchors.fill: parent; cornerR: 32; dark: root.panelDarkMode; tint: root.menuBorderColor }

                        Item {
                            x: 20
                            width: parent.width - 40
                            height: 64
                            Rectangle {
                                id: emojiChip
                                anchors.verticalCenter: parent.verticalCenter
                                width: 34; height: 34; radius: 10
                                color: root.accent
                                Glyph { anchors.centerIn: parent; width: 20; height: 20; kind: "smile"; color: "white" }
                            }
                            Text {
                                id: emojiLabel
                                x: 46
                                anchors.verticalCenter: parent.verticalCenter
                                text: I18n.tr("Emoji")
                                color: panelPal.fg
                                font.family: root.fontForWeight(Font.Medium, panelPal.fam); font.pixelSize: 24; font.weight: Font.Medium
                            }
                            TextInput {
                                id: emojiInput
                                x: emojiLabel.x + emojiLabel.width + 14
                                width: parent.width - x
                                anchors.verticalCenter: parent.verticalCenter
                                clip: true
                                color: panelPal.fg
                                selectionColor: root.accent
                                selectedTextColor: "white"
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 24
                                onTextChanged: { if (ui.spMode === "emoji") { ui.spQuery = text; ui.spSel = 0; } }
                                Keys.onPressed: event => ui.spKey(event)
                            }
                        }

                        // category tabs
                        Row {
                            x: 20; y: 64
                            opacity: ui.spQuery.trim() === "" ? 1 : 0.35
                            Repeater {
                                model: ["\uD83D\uDD58", "\uD83D\uDE00", "\uD83E\uDDD1", "\uD83D\uDC3B", "\uD83C\uDF54", "\u2708\uFE0F", "\u26BD", "\uD83D\uDCA1", "\uD83D\uDD23", "\uD83C\uDFF3\uFE0F"]
                                delegate: Item {
                                    id: tab
                                    required property string modelData
                                    required property int index
                                    width: 68; height: 36
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 48; height: 32; radius: 12
                                        color: root.accent
                                        opacity: (ui.emCat === tab.index && ui.spQuery.trim() === "") ? 0.9 : (tabMa.containsMouse ? 0.25 : 0)
                                        Behavior on opacity { NumberAnimation { duration: 100 } }
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        text: tab.modelData
                                        font.family: root.emojiFont; font.pixelSize: 22
                                    }
                                    MouseArea {
                                        id: tabMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: {
                                            emojiInput.text = "";
                                            ui.emCat = tab.index; ui.spSel = 0;
                                            emojiInput.forceActiveFocus();
                                        }
                                    }
                                }
                            }
                        }

                        GridView {
                            id: emojiGrid
                            x: Math.round((parent.width - width) / 2); y: 64 + 42
                            width: ui.emCols * emojiPanel.cell
                            height: emojiPanel.gridRows * emojiPanel.cell
                            cellWidth: emojiPanel.cell
                            cellHeight: emojiPanel.cell
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            model: emojiPanel.items
                            Connections {
                                target: ui
                                function onSpSelChanged() {
                                    if (ui.spHover) { ui.spHover = false; return; }
                                    if (ui.spMode === "emoji" && emojiPanel.items.length > 0)
                                        emojiGrid.positionViewAtIndex(Math.min(ui.spSel, emojiPanel.items.length - 1), GridView.Contain);
                                }
                            }
                            delegate: Item {
                                id: ec
                                required property var modelData
                                required property int index
                                readonly property bool sel: index === Math.min(ui.spSel, emojiPanel.items.length - 1)
                                width: emojiPanel.cell; height: emojiPanel.cell
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width - 4; height: parent.height - 4
                                    radius: 14
                                    color: root.accent
                                    opacity: ec.sel ? 1 : 0
                                }
                                Text {
                                    anchors.centerIn: parent
                                    text: ec.modelData ? ec.modelData[0] : ""
                                    font.family: root.emojiFont; font.pixelSize: 36
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onEntered: { if (ui.spSel !== ec.index) { ui.spHover = true; ui.spSel = ec.index; } }
                                    onClicked: { ui.pop = ""; root.emojiPick(ec.modelData); }
                                }
                            }
                        }
                        Text {
                            visible: emojiPanel.items.length === 0
                            x: 20; y: 64 + 42
                            width: parent.width - 40
                            height: emojiPanel.gridRows * emojiPanel.cell
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: ui.spQuery.trim() !== "" ? I18n.tr("No Results") : I18n.tr("No recently used emoji")
                            color: panelPal.fg2
                            font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 14
                        }

                        // footer: name of the highlighted emoji
                        Item {
                            x: 20; y: parent.height - 46
                            width: parent.width - 40; height: 46
                            Rectangle { width: parent.width; height: 1; color: panelPal.sep }
                            Text {
                                x: 4
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 180
                                elide: Text.ElideRight
                                text: emojiPanel.cur ? (emojiPanel.cur[0] + "  " + emojiPanel.cur[1]) : ""
                                color: panelPal.fg2
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 13
                            }
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.clipAutoPaste ? I18n.tr("Return to insert") : I18n.tr("Return to copy")
                                color: panelPal.fg3
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 12
                            }
                        }
                    }

                    // ── Applications panel ──
                    Item {
                        id: appsPanel
                        opacity: ui.spMode === "apps" ? 1 : 0
                        visible: opacity > 0
                        scale: ui.spMode === "apps" ? 1 : 0.96
                        transformOrigin: Item.Top
                        Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        width: spot.width
                        height: Math.min(64 + appsCol.height + 14, 520)
                        GGlass { anchors.fill: parent; gx: spg; cornerR: 32; thickness: 34; strengthMul: 1.0; shadowAmt: 0.22 }
                        MacParts.MenuBorder { amount: 0.5; anchors.fill: parent; cornerR: 32; dark: root.panelDarkMode; tint: root.menuBorderColor }

                        Item {
                            id: appsHeader
                            x: 24
                            width: parent.width - 48
                            height: 64
                            Glyph {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 24; height: 24
                                kind: "appstore"; color: panelPal.fg2
                            }
                            Text {
                                x: 40 + 3
                                anchors.verticalCenter: parent.verticalCenter
                                visible: appsInput.text === ""
                                text: I18n.tr("Applications")
                                color: panelPal.fg3
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 24
                            }
                            TextInput {
                                id: appsInput
                                x: 40
                                width: parent.width - 40 - 48
                                anchors.verticalCenter: parent.verticalCenter
                                clip: true
                                color: panelPal.fg
                                selectionColor: root.accent
                                selectedTextColor: "white"
                                font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 24
                                onTextChanged: { if (ui.spMode === "apps") { ui.spQuery = text; ui.spSel = 0; } }
                                Keys.onPressed: event => ui.spKey(event)
                            }
                            CCBtn {
                                t: pal; gx: spg
                                d: 34
                                bounce: true
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                kind: "dots"
                                onClicked: ui.spSetMode("home")
                            }
                        }

                        Flickable {
                            id: appsFlick
                            y: 64
                            width: parent.width
                            height: parent.height - 64 - 6
                            contentWidth: width
                            contentHeight: appsCol.height + 8
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Column {
                                id: appsCol
                                x: 24
                                width: appsFlick.width - 48

                                Repeater {
                                    id: appsRep
                                    // Only instantiate an Apps grid while its panel is selected.
                                    // Hidden QML Repeaters remain live otherwise and can block typing.
                                    model: ui.spMode === "apps"
                                        ? (ui.spQuery.trim() === "" ? root.appSections : root.appSearchSection(ui.spQuery))
                                        : []
                                    delegate: Column {
                                        id: sec
                                        required property var modelData
                                        readonly property bool searching: ui.spQuery.trim() !== ""
                                        readonly property bool expanded: searching || ui.spExpanded[modelData.name] === true
                                        readonly property int shown: expanded ? modelData.apps.length : Math.min(5, modelData.apps.length)
                                        width: appsCol.width

                                        Rectangle { width: parent.width; height: 1; color: panelPal.sep }
                                        Item {
                                            width: parent.width
                                            height: 38
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: I18n.tr(sec.modelData.name)
                                                color: panelPal.fg
                                                font.family: root.fontForWeight(Font.Bold, panelPal.fam); font.pixelSize: 13; font.weight: Font.Bold
                                            }
                                            Text {
                                                visible: !sec.searching && sec.modelData.apps.length > 5
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: sec.expanded ? I18n.tr("Show Less") : I18n.tr("Show More")
                                                color: root.accent
                                                font.family: root.fontForWeight(Font.Bold, panelPal.fam); font.pixelSize: 12; font.weight: Font.Bold
                                                MouseArea {
                                                    anchors.fill: parent
                                                    anchors.margins: -6
                                                    onClicked: ui.spToggleSection(sec.modelData.name)
                                                }
                                            }
                                        }
                                        Grid {
                                            columns: 5
                                            Repeater {
                                                model: sec.shown
                                                delegate: Item {
                                                    id: cell
                                                    required property int index
                                                    readonly property var e: sec.modelData.apps[index]
                                                    width: appsCol.width / 5
                                                    height: 96
                                                                                                                                                            Rectangle {
                                                        anchors.fill: parent
                                                        anchors.margins: 2
                                                        radius: 16
                                                        color: cma.containsMouse ? panelPal.hover : "transparent"
                                                    }
                                                    Image {
                                                        anchors.horizontalCenter: parent.horizontalCenter
                                                        y: 10
                                                        width: 56; height: 56
                                                        source: root.iconSrc(cell.e.icon)
                                                        sourceSize: Qt.size(128, 128)
                                                        fillMode: Image.PreserveAspectFit
                                                        asynchronous: true
                                                        smooth: true
                                                    }
                                                    Text {
                                                        y: 72
                                                        width: parent.width - 8
                                                        x: 4
                                                        horizontalAlignment: Text.AlignHCenter
                                                        elide: Text.ElideRight
                                                        text: cell.e.name
                                                        color: panelPal.fg
                                                        font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 12
                                                    }
                                                    MouseArea {
                                                        id: cma
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        onClicked: { ui.pop = ""; root.launchApp(cell.e); }
                                                    }
                                                }
                                            }
                                        }
                                        Item { width: 1; height: 10 }
                                    }
                                }
                                Text {
                                    visible: ui.spQuery.trim() !== "" && appsRep.count === 0
                                    width: parent.width
                                    height: 90
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: I18n.tr("No Results")
                                    color: panelPal.fg2
                                    font.family: root.fontForWeight(Font.Normal, panelPal.fam); font.pixelSize: 14
                                }
                            }
                        }
                    }
                }

            }
        }
        }
    }
}
