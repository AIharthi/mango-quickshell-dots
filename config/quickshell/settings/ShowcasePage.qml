pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ".."
import "../m3"

ColumnLayout {
    id: root
    spacing: 12

    signal openPageRequested(string page)

    property bool confirmResetShowcase: false
    property string statusMsg: ""

    Timer {
        id: resetConfirmTimer
        interval: 4000
        repeat: false
        onTriggered: root.confirmResetShowcase = false
    }

    Timer {
        id: statusClearTimer
        interval: 3200
        repeat: false
        onTriggered: root.statusMsg = ""
    }

    function showToast(msg: string): void {
        root.statusMsg = msg;
        statusClearTimer.restart();
    }

    // --- Header Card ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: headerCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: headerCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: Theme.r(12)
                    color: Theme.withAlpha(Theme.m3Primary, 0.16)
                    border.width: 1
                    border.color: Theme.withAlpha(Theme.m3Primary, 0.35)

                    Text {
                        anchors.centerIn: parent
                        text: "󱂬"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(18)
                        color: Theme.m3Primary
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        text: "Dock, Widgets & Live Audio"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                        color: Theme.m3Ink
                    }

                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: root.statusMsg.length > 0
                            ? root.statusMsg
                            : "Configure the floating app dock, draggable desktop widgets, audio spectrum visualizer, and synced lyrics."
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: root.statusMsg.length > 0 ? Font.DemiBold : Font.Normal
                        color: root.statusMsg.length > 0 ? Theme.success : Theme.m3InkDim
                    }
                }

                Rectangle {
                    implicitWidth: rstTxt.implicitWidth + 20
                    implicitHeight: 30
                    radius: Theme.r(10)
                    color: root.confirmResetShowcase
                        ? Theme.warning
                        : (rstMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                    border.width: 1
                    border.color: root.confirmResetShowcase ? Theme.warning : Theme.cardBorder

                    Text {
                        id: rstTxt
                        anchors.centerIn: parent
                        text: root.confirmResetShowcase ? "Confirm Reset?" : "󰑐 Reset Defaults"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: root.confirmResetShowcase ? Theme.contrastInk(Theme.warning) : Theme.warning
                    }

                    MouseArea {
                        id: rstMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!root.confirmResetShowcase) {
                                root.confirmResetShowcase = true;
                                resetConfirmTimer.restart();
                                return;
                            }
                            root.confirmResetShowcase = false;
                            resetConfirmTimer.stop();
                            ShellState.resetShowcase();
                            root.showToast("Dock, widgets, and audio visualizer restored to defaults");
                        }
                    }
                }
            }

            Rectangle {
                visible: Theme.isSimple
                Layout.fillWidth: true
                implicitHeight: simpleNoteRow.implicitHeight + 14
                radius: Theme.r(12)
                color: Theme.withAlpha(Theme.tertiary, 0.14)
                border.width: 1
                border.color: Theme.withAlpha(Theme.tertiary, 0.35)

                RowLayout {
                    id: simpleNoteRow
                    anchors.fill: parent
                    anchors.margins: 7
                    spacing: 8

                    Text { text: "󰋼"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.tertiary }
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: "Simple flat mode is currently active — Floating Dock, Desktop Widgets, and live spectrum animations pause automatically while Simple mode is enabled."
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.m3Ink
                    }
                }
            }
        }
    }

    // --- 1. Live Audio Spectrum Visualizer & Synced Lyrics ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: audioCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: audioCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                spacing: 8

                Text { text: "󰎈"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.m3Primary }
                Text {
                    Layout.fillWidth: true
                    text: "Live Audio Spectrum & Synced Lyrics"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }
                Text {
                    text: "Super+Alt+V / Y"
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(9)
                    color: Theme.m3InkDim
                }
            }

            // Embedded Live Preview Banner
            Rectangle {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                implicitHeight: 58
                radius: Theme.r(16)
                color: Theme.m3SurfaceLowest
                border.width: 1
                border.color: Theme.m3Line

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 14

                    AudioSpectrum {
                        Layout.preferredWidth: 168
                        Layout.preferredHeight: 32
                        active: root.visible && ShellState.audioSpectrumEnabled
                        playing: MediaAudioState.isPlaying || ShellState.audioSpectrumEnabled
                        barCount: ShellState.audioSpectrumBars
                        style: ShellState.audioSpectrumStyle
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: MediaAudioState.hasPlayer
                                ? (MediaAudioState.trackTitle || "Active Player")
                                : "Live Spectrum Engine Ready"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: MediaAudioState.currentLyricLine.length > 0
                                ? ("♪ " + MediaAudioState.currentLyricLine)
                                : (MediaAudioState.isPlaying
                                    ? (MediaAudioState.liveStreamActive ? "Streaming real-time FFT bands" : "Synthesizing audio wave")
                                    : "Starts automatically when media plays (0% idle CPU)")
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: MediaAudioState.currentLyricLine.length > 0 ? Theme.m3Primary : Theme.m3InkDim
                        }
                    }
                }
            }

            M3SettingRow {
                joinNext: true
                icon: "󰐰"
                lit: ShellState.audioSpectrumEnabled
                label: "Live Audio Spectrum Visualizer"
                desc: "Uses real cava / PipeWire FFT audio bars inside Media Cards, Stage Hub, Lock Screen & Top Bars."

                ToggleSwitch {
                    checked: ShellState.audioSpectrumEnabled
                    onToggled: ShellState.setPref("audioSpectrumEnabled", !ShellState.audioSpectrumEnabled)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰡀"
                lit: false
                label: "Spectrum Bar Style"
                desc: "Choose waveform symmetry and dot segmentation across all visualizers."

                M3Seg {
                    compact: true
                    current: ShellState.audioSpectrumStyle
                    options: [
                        { value: "mirror", label: "Mirror", icon: "󰐰" },
                        { value: "bars",   label: "Bars",   icon: "󰄨" },
                        { value: "dots",   label: "Dots",   icon: "󰇙" }
                    ]
                    onChosen: val => ShellState.setPref("audioSpectrumStyle", val)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: specStep.implicitHeight + 20
                topLeftRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                topRightRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                bottomLeftRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                bottomRightRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                color: Theme.m3SurfaceC
                border.width: Theme.isSimple ? 1 : 0
                border.color: Theme.m3Line

                StepControl {
                    id: specStep
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 10
                    anchors.bottomMargin: 10
                    label: "Frequency Band Count"
                    displayValue: ShellState.audioSpectrumBars + " bars"
                    controlEnabled: ShellState.audioSpectrumEnabled
                    onDecremented: ShellState.setPref("audioSpectrumBars", Math.max(8, ShellState.audioSpectrumBars - 2))
                    onIncremented: ShellState.setPref("audioSpectrumBars", Math.min(28, ShellState.audioSpectrumBars + 2))
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰝚"
                lit: ShellState.lyricsEnabled
                label: "Synced Lyrics Display"
                desc: "Reads local .lrc sidecar files first, then caches time-synced lyrics per track."

                ToggleSwitch {
                    checked: ShellState.lyricsEnabled
                    onToggled: ShellState.setPref("lyricsEnabled", !ShellState.lyricsEnabled)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰖟"
                lit: ShellState.lyricsEnabled && ShellState.lyricsOnlineLookup
                label: "Online LRCLIB Lyrics Lookup"
                desc: "Query lrclib.net when no local .lrc sidecar exists; disable for strictly offline playback."

                ToggleSwitch {
                    checked: ShellState.lyricsOnlineLookup
                    onToggled: ShellState.setPref("lyricsOnlineLookup", !ShellState.lyricsOnlineLookup)
                }
            }

            M3SettingRow {
                joinPrev: true
                icon: "󰎇"
                lit: ShellState.pillShowLyrics
                label: "Show Active Lyric in Top Bar Pill"
                desc: "Display the live singing lyric line inside the Dynamic Island / Sequoia / Split media pill."

                ToggleSwitch {
                    checked: ShellState.pillShowLyrics
                    onToggled: ShellState.setPref("pillShowLyrics", !ShellState.pillShowLyrics)
                }
            }
        }
    }

    // --- 2. Floating App Dock ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: dockCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: dockCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                spacing: 8

                Text { text: "󰀻"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.secondary }
                Text {
                    Layout.fillWidth: true
                    text: "Floating Auto-Hiding App Dock"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }
                Text {
                    text: "Super+Alt+B"
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(9)
                    color: Theme.m3InkDim
                }
            }

            M3SettingRow {
                joinNext: true
                icon: "󰕰"
                lit: ShellState.dockEnabled
                label: "Enable Floating App Dock"
                desc: "Glass pill dock with pinned launchers, live MangoWC running windows & right-click window actions."

                ToggleSwitch {
                    checked: ShellState.dockEnabled
                    onToggled: ShellState.setPref("dockEnabled", !ShellState.dockEnabled)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰆤"
                label: "Screen Edge Position"
                desc: "Dock along the bottom, left, or right screen edge."

                M3Seg {
                    compact: true
                    current: ShellState.dockPosition
                    options: [
                        { value: "bottom", label: "Bottom", icon: "󰁅" },
                        { value: "left",   label: "Left",   icon: "󰁍" },
                        { value: "right",  label: "Right",  icon: "󰁔" }
                    ]
                    onChosen: val => ShellState.setPref("dockPosition", val)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰘔"
                label: "Hide Behavior"
                desc: "Intellihide stays visible on empty workspaces and slides away cleanly when windows open."

                M3Seg {
                    compact: true
                    current: ShellState.dockHideMode
                    options: [
                        { value: "intellihide", label: "Intellihide", icon: "󰄨" },
                        { value: "autohide",    label: "Auto-Hide",   icon: "󰍹" },
                        { value: "always",      label: "Always",      icon: "󰐃" }
                    ]
                    onChosen: val => ShellState.setPref("dockHideMode", val)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: dockStepsCol.implicitHeight + 20
                topLeftRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                topRightRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                bottomLeftRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                bottomRightRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                color: Theme.m3SurfaceC
                border.width: Theme.isSimple ? 1 : 0
                border.color: Theme.m3Line

                ColumnLayout {
                    id: dockStepsCol
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 10
                    anchors.bottomMargin: 10
                    spacing: 10

                    StepControl {
                        label: "Dock Icon Size"
                        displayValue: ShellState.dockIconSize + " px"
                        controlEnabled: ShellState.dockEnabled
                        onDecremented: ShellState.setPref("dockIconSize", Math.max(34, ShellState.dockIconSize - 2))
                        onIncremented: ShellState.setPref("dockIconSize", Math.min(64, ShellState.dockIconSize + 2))
                    }

                    StepControl {
                        label: "Auto-Hide Delay"
                        displayValue: ShellState.dockHideDelayMs + " ms"
                        controlEnabled: ShellState.dockEnabled && ShellState.dockHideMode !== "always"
                        onDecremented: ShellState.setPref("dockHideDelayMs", Math.max(200, ShellState.dockHideDelayMs - 100))
                        onIncremented: ShellState.setPref("dockHideDelayMs", Math.min(2500, ShellState.dockHideDelayMs + 100))
                    }
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰍉"
                lit: ShellState.dockMagnify
                label: "Hover Magnification"
                desc: "Smoothly scale and lift hovered icons with neighbor parabolic falloff."

                ToggleSwitch {
                    checked: ShellState.dockMagnify
                    onToggled: ShellState.setPref("dockMagnify", !ShellState.dockMagnify)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰖯"
                lit: ShellState.dockShowRunning
                label: "Show Unpinned Running Apps"
                desc: "Append open windows that are not already pinned after a subtle divider."

                ToggleSwitch {
                    checked: ShellState.dockShowRunning
                    onToggled: ShellState.setPref("dockShowRunning", !ShellState.dockShowRunning)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰏖"
                lit: ShellState.dockShowUtilities
                label: "Show Aurora Utility Shortcuts"
                desc: "Include quick buttons for Launcher, Files, Capture Studio, and Settings."

                ToggleSwitch {
                    checked: ShellState.dockShowUtilities
                    onToggled: ShellState.setPref("dockShowUtilities", !ShellState.dockShowUtilities)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰍹"
                lit: ShellState.dockAllMonitors
                label: "Show Dock on All Monitors"
                desc: "Display the floating dock across every connected screen instead of only the primary output."

                ToggleSwitch {
                    checked: ShellState.dockAllMonitors
                    onToggled: ShellState.setPref("dockAllMonitors", !ShellState.dockAllMonitors)
                }
            }

            M3SettingRow {
                joinPrev: true
                icon: "󰐃"
                label: "Pinned Dock Apps"
                desc: (Array.isArray(ShellState.dockPinnedApps) && ShellState.dockPinnedApps.length > 0)
                    ? (ShellState.dockPinnedApps.length + " custom pinned apps (right-click any dock icon to pin/unpin)")
                    : "Using default pinned apps synced to your preferred Browser, Terminal & Editor."

                Rectangle {
                    implicitHeight: 28
                    implicitWidth: rstPinsTxt.implicitWidth + 18
                    radius: Theme.r(14)
                    color: rstPinsMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                    border.width: 1
                    border.color: Theme.cardBorder

                    Text {
                        id: rstPinsTxt
                        anchors.centerIn: parent
                        text: "Reset Pins"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                        color: Theme.m3Ink
                    }

                    MouseArea {
                        id: rstPinsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ShellState.resetDockPinned();
                            root.showToast("Pinned dock apps reset to defaults");
                        }
                    }
                }
            }
        }
    }

    // --- 3. Interactive Desktop Widgets Layer ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: wgCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: wgCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                spacing: 8

                Text { text: "󱂬"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.tertiary }
                Text {
                    Layout.fillWidth: true
                    text: "Interactive Desktop Widgets Layer"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }
                Text {
                    text: "Super+Alt+G"
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(9)
                    color: Theme.m3InkDim
                }
            }

            M3SettingRow {
                joinNext: true
                icon: "󰚗"
                lit: ShellState.desktopWidgetsEnabled
                label: "Enable Desktop Widgets"
                desc: "Render interactive draggable widgets directly on the wallpaper layer behind all windows."

                ToggleSwitch {
                    checked: ShellState.desktopWidgetsEnabled
                    onToggled: ShellState.setPref("desktopWidgetsEnabled", !ShellState.desktopWidgetsEnabled)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰌾"
                lit: ShellState.widgetsLocked
                label: "Lock Widget Positions"
                desc: "Prevent accidental dragging and hide hover handles (hold Alt + Drag to move anytime)."

                ToggleSwitch {
                    checked: ShellState.widgetsLocked
                    onToggled: ShellState.setPref("widgetsLocked", !ShellState.widgetsLocked)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰍺"
                lit: ShellState.widgetsAllMonitors
                label: "Show Widgets on All Monitors"
                desc: "Mirror the desktop widget layout onto secondary displays."

                ToggleSwitch {
                    checked: ShellState.widgetsAllMonitors
                    onToggled: ShellState.setPref("widgetsAllMonitors", !ShellState.widgetsAllMonitors)
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: wgOpStep.implicitHeight + 20
                topLeftRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                topRightRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                bottomLeftRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                bottomRightRadius: Theme.isSimple ? 0 : Theme.m3RowIn
                color: Theme.m3SurfaceC
                border.width: Theme.isSimple ? 1 : 0
                border.color: Theme.m3Line

                StepControl {
                    id: wgOpStep
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.topMargin: 10
                    anchors.bottomMargin: 10
                    label: "Widget Card Opacity"
                    displayValue: Math.round(ShellState.widgetsOpacity * 100) + "%"
                    controlEnabled: ShellState.desktopWidgetsEnabled
                    onDecremented: ShellState.setPref("widgetsOpacity", Math.max(0.35, Math.round((ShellState.widgetsOpacity - 0.05) * 100) / 100))
                    onIncremented: ShellState.setPref("widgetsOpacity", Math.min(1.0, Math.round((ShellState.widgetsOpacity + 0.05) * 100) / 100))
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰥔"
                lit: ShellState.widgetShowClock
                label: "Kinetic Clock & Date"
                desc: "Large desktop timepiece with configurable typography style."

                ToggleSwitch {
                    checked: ShellState.widgetShowClock
                    onToggled: ShellState.setPref("widgetShowClock", !ShellState.widgetShowClock)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰉼"
                label: "Clock Widget Style"
                desc: "Choose between stacked two-tone card, editorial glass card, or frameless wallpaper type."

                M3Seg {
                    compact: true
                    current: ShellState.widgetClockStyle
                    options: [
                        { value: "stacked",   label: "Stacked",   icon: "󰥔" },
                        { value: "editorial", label: "Editorial", icon: "󰕮" },
                        { value: "minimal",   label: "Minimal",   icon: "󰙩" }
                    ]
                    onChosen: val => ShellState.setPref("widgetClockStyle", val)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰀥"
                lit: ShellState.widgetShowMedia
                label: "Spinning Vinyl Media Platter"
                desc: "Animated vinyl disc with live album art, synced lyrics, spectrum wave & transport buttons."

                ToggleSwitch {
                    checked: ShellState.widgetShowMedia
                    onToggled: ShellState.setPref("widgetShowMedia", !ShellState.widgetShowMedia)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰏤"
                lit: ShellState.widgetMediaHideIdle
                label: "Hide Vinyl Widget When No Player Open"
                desc: "Automatically collapse the desktop vinyl card when no MPRIS player is running."

                ToggleSwitch {
                    checked: ShellState.widgetMediaHideIdle
                    onToggled: ShellState.setPref("widgetMediaHideIdle", !ShellState.widgetMediaHideIdle)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰍛"
                lit: ShellState.widgetShowTelemetry
                label: "System Telemetry Gauges"
                desc: "Wavy CPU/RAM rings, live CPU history sparkbars, thermals, disk, net, and battery readout."

                ToggleSwitch {
                    checked: ShellState.widgetShowTelemetry
                    onToggled: ShellState.setPref("widgetShowTelemetry", !ShellState.widgetShowTelemetry)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰖐"
                lit: ShellState.widgetShowWeather
                label: "Ambient Weather Card"
                desc: "Current conditions, temperature, and 3-day outlook synced with Aurora Weather."

                ToggleSwitch {
                    checked: ShellState.widgetShowWeather
                    onToggled: ShellState.setPref("widgetShowWeather", !ShellState.widgetShowWeather)
                }
            }

            M3SettingRow {
                joinPrev: true
                joinNext: true
                icon: "󰄲"
                lit: ShellState.widgetShowTasks
                label: "Pinned Quick Tasks Sticky Note"
                desc: "Interactive checklist synchronized live with the Alerts & Agenda Hub."

                ToggleSwitch {
                    checked: ShellState.widgetShowTasks
                    onToggled: ShellState.setPref("widgetShowTasks", !ShellState.widgetShowTasks)
                }
            }

            M3SettingRow {
                joinPrev: true
                icon: "󰆾"
                label: "Widget Positions"
                desc: "Drag widgets on a 16px snap grid anytime unlocked, or reset back to balanced screen corners."

                Rectangle {
                    implicitHeight: 28
                    implicitWidth: rstPosTxt.implicitWidth + 18
                    radius: Theme.r(14)
                    color: rstPosMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                    border.width: 1
                    border.color: Theme.cardBorder

                    Text {
                        id: rstPosTxt
                        anchors.centerIn: parent
                        text: "Reset Layout"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                        color: Theme.m3Ink
                    }

                    MouseArea {
                        id: rstPosMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ShellState.resetWidgetPositions();
                            root.showToast("Desktop widget positions reset to default corners");
                        }
                    }
                }
            }
        }
    }
}
