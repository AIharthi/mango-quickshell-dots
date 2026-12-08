pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import ".."

Rectangle {
    id: root

    property bool active: true
    property string screenName: ""
    property var player: null
    property double _lastTagWheelMs: 0
    readonly property string currentLayout: MangoState.layoutForScreen(root.screenName)
    readonly property string activeWindowTitle: MangoState.activeWindowTitle
    readonly property real cpuPercent: SystemTelemetry.cpuPercent
    readonly property real ramPercent: SystemTelemetry.memPercent
    readonly property int volPercent: MangoState.volPercent
    readonly property bool volMuted: MangoState.volMuted
    readonly property string kbLayoutShort: MangoState.kbLayoutShort
    readonly property var tagsModel: MangoState.tagsForScreen(root.screenName)
    readonly property bool isPlaying: root.player ? !!root.player.isPlaying : false
    readonly property string mediaLabel: {
        if (!root.player)
            return "";
        const t = String(root.player.trackTitle || "").trim();
        const a = String(root.player.trackArtist || "").trim();
        if (t.length === 0)
            return "";
        return a.length > 0 ? (t + " - " + a) : t;
    }

    function cycleTag(step: int): void {
        const now = Date.now();
        if (now - root._lastTagWheelMs < 110)
            return;
        root._lastTagWheelMs = now;
        const tags = root.tagsModel || [];
        if (tags.length === 0)
            return;
        let cur = 0;
        for (let i = 0; i < tags.length; i++) {
            if (tags[i].is_active) {
                cur = i;
                break;
            }
        }
        const nextIdx = (cur + step + tags.length) % tags.length;
        Quickshell.execDetached(["mmsg", "dispatch", "view," + tags[nextIdx].index + ",0"]);
    }

    signal toggleDashboardRequested()
    signal toggleLauncherRequested()
    signal toggleSettingsRequested()
    signal openSettingsRequested(string page)
    signal toggleFilesRequested()
    signal openStoreRequested()
    signal toggleNotificationsRequested()

    color: Theme.m3Surface
    radius: 0
    clip: true

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: ShellState.simpleBarPosition === "bottom" ? parent.top : undefined
        anchors.bottom: ShellState.simpleBarPosition === "bottom" ? undefined : parent.bottom
        height: 1
        color: Theme.m3Line
        z: 5
    }

    SystemClock {
        id: clock
        precision: ShellState.clockShowSeconds ? SystemClock.Seconds : SystemClock.Minutes
    }

    // Left: Launcher + Flat Square MangoWC Tags + Layout Indicator + Active Window Title + Media Strip
    Item {
        id: leftWrap
        anchors.left: parent.left
        anchors.right: centerClockBox.left
        anchors.rightMargin: 6
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        clip: true

        Row {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            spacing: 0

        // App Launcher Trigger
        Rectangle {
            width: 28
            height: parent.height
            radius: 0
            color: launcherBtnMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰍉"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(13)
                color: launcherBtnMouse.containsMouse ? Theme.primary : Theme.fgSurfaceVariant
            }

            MouseArea {
                id: launcherBtnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleLauncherRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        Repeater {
            model: root.tagsModel

            delegate: Rectangle {
                id: tagCell
                required property var modelData
                readonly property bool isActive: tagCell.modelData.is_active
                readonly property bool isUrgent: tagCell.modelData.is_urgent
                readonly property bool isOccupied: tagCell.modelData.client_count > 0
                readonly property string customName: ShellState.workspaceNameFor(tagCell.modelData.index)
                readonly property string tagText: tagCell.customName.length > 0
                    ? (tagCell.modelData.index + " " + tagCell.customName)
                    : String(tagCell.modelData.index)

                width: Math.max(26, tagLbl.implicitWidth + 12)
                height: parent.height
                radius: 0
                color: {
                    if (tagCell.isUrgent)
                        return Theme.error;
                    if (tagCell.isActive)
                        return Theme.primary;
                    if (tagMouse.containsMouse)
                        return Theme.hoverBg;
                    return "transparent";
                }

                Behavior on color {
                    enabled: !Theme.reducedMotion
                    ColorAnimation { duration: Theme.animFast }
                }

                Text {
                    id: tagLbl
                    anchors.centerIn: parent
                    text: tagCell.tagText
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    font.weight: tagCell.isActive ? Font.Bold : Font.Medium
                    color: {
                        if (tagCell.isUrgent)
                            return Theme.fgError;
                        if (tagCell.isActive)
                            return Theme.fgPrimary;
                        if (tagCell.isOccupied)
                            return Theme.fgSurface;
                        return Theme.withAlpha(Theme.fgSurfaceVariant, 0.5);
                    }
                }

                // Minimal 2px bottom square indicator for occupied inactive tags
                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 2
                    radius: 0
                    visible: tagCell.isOccupied && !tagCell.isActive && !tagCell.isUrgent
                    color: Theme.secondary
                }

                MouseArea {
                    id: tagMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton)
                            Quickshell.execDetached(["mmsg", "dispatch", "toggletag," + tagCell.modelData.index + ",0"]);
                        else if (mouse.button === Qt.MiddleButton)
                            Quickshell.execDetached(["mmsg", "dispatch", "toggleoverview"]);
                        else
                            Quickshell.execDetached(["mmsg", "dispatch", "view," + tagCell.modelData.index + ",0"]);
                    }
                    onWheel: wheel => root.cycleTag(wheel.angleDelta.y > 0 ? -1 : 1)
                }
            }
        }

        // Crisp 1px separator
        Rectangle {
            visible: ShellState.simpleBarShowLayout
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Flat Layout Switcher
        Rectangle {
            visible: ShellState.simpleBarShowLayout
            width: layoutTxt.implicitWidth + 14
            height: parent.height
            radius: 0
            color: layoutMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                id: layoutTxt
                anchors.centerIn: parent
                text: "[" + root.currentLayout + "]"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Bold
                color: Theme.fgSurfaceVariant
            }

            MouseArea {
                id: layoutMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Quickshell.execDetached(["mmsg", "dispatch", "switch_layout"])
            }
        }

        Rectangle {
            visible: ShellState.barShowWindow && root.activeWindowTitle.length > 0
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        Text {
            visible: ShellState.barShowWindow && root.activeWindowTitle.length > 0
            anchors.verticalCenter: parent.verticalCenter
            leftPadding: 10
            rightPadding: 8
            width: Math.min(root.mediaLabel.length > 0 ? 180 : 260, implicitWidth)
            elide: Text.ElideRight
            maximumLineCount: 1
            text: root.activeWindowTitle
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(10)
            font.weight: Font.Medium
            color: Theme.fgSurfaceVariant
        }

        Rectangle {
            visible: ShellState.pillShowMedia && root.mediaLabel.length > 0
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Flat Clickable Media Strip
        Rectangle {
            visible: ShellState.pillShowMedia && root.mediaLabel.length > 0
            width: Math.min(180, sbMediaRow.implicitWidth + 14)
            height: parent.height
            radius: 0
            color: sbMediaMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbMediaRow
                anchors.centerIn: parent
                spacing: 5

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.isPlaying ? "󰎈" : "󰏤"
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(11)
                    color: root.isPlaying ? Theme.primary : Theme.fgSurfaceVariant
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(144, implicitWidth)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    text: root.mediaLabel
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Medium
                    color: root.isPlaying ? Theme.fgSurface : Theme.fgSurfaceVariant
                }
            }

            MouseArea {
                id: sbMediaMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    if (mouse.button === Qt.MiddleButton) {
                        if (root.player && typeof root.player.togglePlaying === "function")
                            root.player.togglePlaying();
                    } else {
                        root.toggleDashboardRequested();
                    }
                }
                onWheel: wheel => {
                    if (!root.player)
                        return;
                    if (wheel.angleDelta.y > 0 && root.player.canGoNext)
                        root.player.next();
                    else if (wheel.angleDelta.y < 0 && root.player.canGoPrevious)
                        root.player.previous();
                }
            }
        }
    }
    }

    // Center: Plain Square Monospace Clock (Click opens Notifications)
    Rectangle {
        id: centerClockBox
        anchors.centerIn: parent
        width: Math.min(Math.max(60, root.width - 24), clockCenterRow.implicitWidth + 16)
        height: parent.height
        radius: 0
        z: 3
        color: clockBarMouse.containsMouse ? Theme.hoverBg : "transparent"

        Behavior on color {
            enabled: !Theme.reducedMotion
            ColorAnimation { duration: Theme.animFast }
        }

        Row {
            id: clockCenterRow
            anchors.centerIn: parent
            spacing: 8

            Text {
                text: ShellState.formatTime(clock.date)
                font.family: Theme.monoFont
                font.pixelSize: Theme.fs(12)
                font.weight: Font.Bold
                color: Theme.fgSurface
            }

            Text {
                visible: ShellState.simpleBarShowDate || ShellState.barShowDate
                text: ShellState.formatDate(clock.date)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                color: Theme.fgSurfaceVariant
            }
        }

        MouseArea {
            id: clockBarMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleNotificationsRequested()
        }
    }

    // Right: CPU/RAM + Net + Volume + MicMute + KB Layout + Tray + Status Chips + Battery + Controls
    Item {
        id: rightWrap
        anchors.left: centerClockBox.right
        anchors.leftMargin: 6
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        clip: true

        Row {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            spacing: 0

        // Optional CPU & RAM monitor (Click opens Dashboard)
        Rectangle {
            visible: ShellState.barShowSystem
            width: sysBarRow.implicitWidth + 14
            height: parent.height
            radius: 0
            color: sysBarMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sysBarRow
                anchors.centerIn: parent
                spacing: 8

                Text {
                    text: "CPU " + Math.round(root.cpuPercent) + "%"
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: root.cpuPercent > 85 ? Theme.error : Theme.fgSurface
                }

                Text {
                    text: "RAM " + Math.round(root.ramPercent) + "%"
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: root.ramPercent > 85 ? Theme.warning : Theme.fgSurfaceVariant
                }
            }

            MouseArea {
                id: sysBarMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleDashboardRequested()
            }
        }

        Rectangle {
            visible: ShellState.barShowSystem
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Optional Live Network Throughput (Click opens Dashboard)
        Rectangle {
            visible: ShellState.barShowNetSpeed
            width: netBarRow.implicitWidth + 14
            height: parent.height
            radius: 0
            color: netBarMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: netBarRow
                anchors.centerIn: parent
                spacing: 6

                Text {
                    text: "↓" + SystemTelemetry.netDown
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurfaceVariant
                }

                Text {
                    text: "↑" + SystemTelemetry.netUp
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurfaceVariant
                }
            }

            MouseArea {
                id: netBarMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleDashboardRequested()
            }
        }

        Rectangle {
            visible: ShellState.barShowNetSpeed
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Optional Interactive Volume Indicator (Right-click cycles sink, Left/Middle toggles mute)
        Rectangle {
            visible: ShellState.barShowVolume && DeviceCaps.hasAudio
            width: volBarTxt.implicitWidth + 14
            height: parent.height
            radius: 0
            color: volBarMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                id: volBarTxt
                anchors.centerIn: parent
                text: root.volMuted ? "VOL MUTE" : ("VOL " + root.volPercent + "%")
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                font.weight: Font.Bold
                color: root.volMuted ? Theme.error : Theme.fgSurfaceVariant
            }

            MouseArea {
                id: volBarMouse
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    if (mouse.button === Qt.RightButton)
                        Qt.callLater(() => MangoState.cycleAudioSink());
                    else
                        MangoState.toggleMute();
                }
                onWheel: wheel => MangoState.adjustVolumePct(wheel.angleDelta.y > 0 ? 5 : -5)
            }
        }

        Rectangle {
            visible: ShellState.barShowVolume && DeviceCaps.hasAudio
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Active Mic Muted Pill
        Rectangle {
            visible: DeviceCaps.hasAudio && MangoState.micMuted
            width: 28
            height: parent.height
            radius: 0
            color: sbMicMouse.containsMouse ? Theme.withAlpha(Theme.error, 0.28) : Theme.withAlpha(Theme.error, 0.14)

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰍭"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(12)
                color: Theme.error
            }

            MouseArea {
                id: sbMicMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: MangoState.toggleMicMute()
            }
        }

        Rectangle {
            visible: DeviceCaps.hasAudio && MangoState.micMuted
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Optional Keyboard Layout Badge (Click cycles layout)
        Rectangle {
            visible: ShellState.barShowKbLayout && root.kbLayoutShort.length > 0
            width: kbBarTxt.implicitWidth + 14
            height: parent.height
            radius: 0
            color: kbBarMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                id: kbBarTxt
                anchors.centerIn: parent
                text: root.kbLayoutShort
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                font.weight: Font.Bold
                color: Theme.fgSurface
            }

            MouseArea {
                id: kbBarMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: MangoState.switchKeyboardLayout()
            }
        }

        Rectangle {
            visible: ShellState.barShowKbLayout && root.kbLayoutShort.length > 0
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // System Tray (shown only when tray module enabled and tray apps exist)
        Item {
            width: trayStrip.implicitWidth + 10
            height: parent.height
            visible: ShellState.barShowTray && trayStrip.hasItems

            SystemTrayStrip {
                id: trayStrip
                anchors.centerIn: parent
                compact: true
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.barShowTray && trayStrip.hasItems
            color: Theme.outlineVariant
        }

        // Live Game Mode Chip (Simple Mode)
        Rectangle {
            width: sbGmRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.gameModeActive
            color: sbGmMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbGmRow
                anchors.centerIn: parent
                spacing: 4
                Text { text: "󰊴"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                Text {
                    text: "Game"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurface
                }
            }

            MouseArea {
                id: sbGmMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ShellState.toggleGameMode()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.gameModeActive
            color: Theme.outlineVariant
        }

        // Live Ethernet Share Chip (Simple Mode)
        Rectangle {
            width: sbEthRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.ethShareActive
            color: sbEthMouse.containsMouse ? Theme.hoverBg : Theme.withAlpha(Theme.primary, 0.14)

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbEthRow
                anchors.centerIn: parent
                spacing: 4
                Text { text: "󰈀"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.primary }
                Text {
                    text: ShellState.ethShareRole === "host" ? "Share" : "Bridge"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.primary
                }
            }

            MouseArea {
                id: sbEthMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSettingsRequested("network")
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.ethShareActive
            color: Theme.outlineVariant
        }

        // Live File Operation Progress Chip (Simple Mode)
        Rectangle {
            width: sbFmOpRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.fmOpActive
            color: sbFmOpMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbFmOpRow
                anchors.centerIn: parent
                spacing: 4
                Text { text: "󰉋"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(10); color: Theme.primary }
                Text {
                    text: Math.round(ShellState.fmOpProgress * 100) + "%"
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurface
                }
            }

            MouseArea {
                id: sbFmOpMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleFilesRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.fmOpActive
            color: Theme.outlineVariant
        }

        // Live Stopwatch Chip (Simple Mode)
        Rectangle {
            width: sbSwRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.stopwatchActive
            color: sbSwMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbSwRow
                anchors.centerIn: parent
                spacing: 4
                Text { text: "󱎫"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.fgSurfaceVariant }
                Text {
                    text: ShellState.formatTimer(ShellState.stopwatchElapsedSec)
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurface
                }
            }

            MouseArea {
                id: sbSwMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleNotificationsRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.stopwatchActive
            color: Theme.outlineVariant
        }

        // Opt-In Weather Chip (Simple Mode)
        Rectangle {
            width: sbWRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.weatherEnabled && ShellState.barShowWeather && ShellState.weatherAvailable
            color: sbWMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbWRow
                anchors.centerIn: parent
                spacing: 4
                Text { text: ShellState.weatherIcon; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.fgSurfaceVariant }
                Text {
                    text: ShellState.weatherTemp
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurface
                }
            }

            MouseArea {
                id: sbWMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleNotificationsRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.weatherEnabled && ShellState.barShowWeather && ShellState.weatherAvailable
            color: Theme.outlineVariant
        }

        // Live Recording Chip (Simple Mode)
        Rectangle {
            width: sbRecRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.recordingActive
            color: sbRecMouse.containsMouse ? Theme.withAlpha(Theme.error, 0.30) : Theme.withAlpha(Theme.error, 0.18)

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbRecRow
                anchors.centerIn: parent
                spacing: 4

                Text {
                    id: sbRecDot
                    text: "󰑊"
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(11)
                    color: Theme.error

                    SequentialAnimation on opacity {
                        running: root.active && root.visible && ShellState.recordingActive && !Theme.reducedMotion
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.30; duration: 650; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1.00; duration: 650; easing.type: Easing.InOutSine }
                        onRunningChanged: if (!running) sbRecDot.opacity = 1.0
                    }
                }
                Text {
                    text: "REC " + ShellState.formatTimer(ShellState.recordingElapsedSec)
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.error
                }
            }

            MouseArea {
                id: sbRecMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Quickshell.execDetached([Quickshell.shellPath("scripts/record-screen.sh"), "stop"])
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.recordingActive
            color: Theme.outlineVariant
        }

        // Live Focus Timer Chip (Simple Mode)
        Rectangle {
            width: sbTimerRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.timerActive
            color: sbTimerMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbTimerRow
                anchors.centerIn: parent
                spacing: 4

                Text {
                    text: "󰔛"
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurfaceVariant
                }
                Text {
                    text: ShellState.formatTimer(ShellState.timerRemainingSec)
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurface
                }
            }

            MouseArea {
                id: sbTimerMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleNotificationsRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.timerActive
            color: Theme.outlineVariant
        }

        // Sleep Timer Chip (Simple Mode)
        Rectangle {
            width: sbSleepRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: ShellState.sleepTimerActive
            color: sbSleepMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbSleepRow
                anchors.centerIn: parent
                spacing: 4

                Text {
                    text: "󰐥"
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(11)
                    color: Theme.primary
                }
                Text {
                    text: ShellState.formatSleepTimer(ShellState.sleepTimerRemainingSec)
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurface
                }
            }

            MouseArea {
                id: sbSleepMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Quickshell.execDetached(["qs", "ipc", "call", "island", "togglePowerOverlay"])
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.sleepTimerActive
            color: Theme.outlineVariant
        }

        // Unread Notifications Chip (Simple Mode)
        Rectangle {
            width: sbUnreadRow.implicitWidth + 12
            height: parent.height
            radius: 0
            visible: ShellState.unreadCount > 0
            color: sbUnreadMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: sbUnreadRow
                anchors.centerIn: parent
                spacing: 3

                Text {
                    text: "󰂚"
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }
                Text {
                    text: String(ShellState.unreadCount)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.fgSurface
                }
            }

            MouseArea {
                id: sbUnreadMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleNotificationsRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.unreadCount > 0
            color: Theme.outlineVariant
        }

        // Active-Only Status Indicators (DND / Keep Awake)
        Rectangle {
            width: 28
            height: parent.height
            radius: 0
            visible: ShellState.dnd
            color: dndBarMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰂛"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(12)
                color: Theme.fgSurfaceVariant
            }

            MouseArea {
                id: dndBarMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ShellState.toggleDnd()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.dnd
            color: Theme.outlineVariant
        }

        Rectangle {
            width: 28
            height: parent.height
            radius: 0
            visible: ShellState.keepAwake
            color: awakeBarMouse.containsMouse ? Theme.controlFillHover : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰅶"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(12)
                color: Theme.fgSurfaceVariant
            }

            MouseArea {
                id: awakeBarMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: ShellState.toggleKeepAwake()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.keepAwake
            color: Theme.outlineVariant
        }

        // Hardware-Aware Battery Indicator (Hover shows Watts/ETA, Click opens Settings)
        Rectangle {
            width: batRow.implicitWidth + 14
            height: parent.height
            radius: 0
            visible: DeviceCaps.hasBattery && ShellState.barShowBattery
            color: batBarMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Row {
                id: batRow
                anchors.centerIn: parent
                spacing: 4

                Text {
                    text: DeviceCaps.batteryIcon
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(12)
                    color: DeviceCaps.batteryLow
                        ? Theme.error
                        : (DeviceCaps.batteryCharging ? Theme.success : Theme.fgSurfaceVariant)
                }

                Text {
                    readonly property string hoverDetail: {
                        const w = DeviceCaps.batteryWatts > 0 ? (DeviceCaps.batteryWatts.toFixed(1) + "W") : "";
                        const eta = String(DeviceCaps.batteryEta || "").trim();
                        if (w.length > 0 && eta.length > 0)
                            return w + " " + eta;
                        if (w.length > 0)
                            return w;
                        if (eta.length > 0)
                            return eta;
                        return DeviceCaps.batteryPercent + "%";
                    }
                    text: batBarMouse.containsMouse ? hoverDetail : (DeviceCaps.batteryPercent + "%")
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: DeviceCaps.batteryLow
                        ? Theme.error
                        : (DeviceCaps.batteryCharging ? Theme.success : Theme.fgSurface)
                }
            }

            MouseArea {
                id: batBarMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSettingsRequested("system")
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: DeviceCaps.hasBattery && ShellState.barShowBattery
            color: Theme.outlineVariant
        }

        // File Manager Toggle
        Rectangle {
            width: 30
            height: parent.height
            radius: 0
            visible: ShellState.barShowFiles || ShellState.barShowQuickIcons
            color: filesSbMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰉋"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(13)
                color: filesSbMouse.containsMouse ? Theme.primary : Theme.fgSurfaceVariant
            }

            MouseArea {
                id: filesSbMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleFilesRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.barShowFiles || ShellState.barShowQuickIcons
            color: Theme.outlineVariant
        }

        // App Store Toggle
        Rectangle {
            width: 30
            height: parent.height
            radius: 0
            visible: ShellState.barShowQuickIcons
            color: storeSbMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰏖"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(13)
                color: storeSbMouse.containsMouse ? Theme.primary : Theme.fgSurfaceVariant
            }

            MouseArea {
                id: storeSbMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openStoreRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            visible: ShellState.barShowQuickIcons
            color: Theme.outlineVariant
        }

        // Settings Window Toggle
        Rectangle {
            width: 30
            height: parent.height
            radius: 0
            color: settingsBtnMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰒓"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(13)
                color: Theme.fgSurfaceVariant
            }

            MouseArea {
                id: settingsBtnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleSettingsRequested()
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Simple Mode Toggle (click to return to Default mode)
        Rectangle {
            width: simpleLbl.implicitWidth + 16
            height: parent.height
            radius: 0
            color: simpleBtnMouse.containsMouse
                ? Qt.lighter(Theme.primary, 1.08)
                : Theme.primary

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                id: simpleLbl
                anchors.centerIn: parent
                text: "Simple"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                font.weight: Font.Bold
                color: Theme.fgPrimary
            }

            MouseArea {
                id: simpleBtnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Theme.toggleShellMode("simple")
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Blur Mode Switch
        Rectangle {
            width: blurLbl.implicitWidth + 16
            height: parent.height
            radius: 0
            color: blurBtnMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                id: blurLbl
                anchors.centerIn: parent
                text: "Blur"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                font.weight: Font.Bold
                color: Theme.fgSurfaceVariant
            }

            MouseArea {
                id: blurBtnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Theme.setShellMode("blur")
            }
        }

        Rectangle {
            width: 1
            height: parent.height
            color: Theme.outlineVariant
        }

        // Quick Hub / Controls Toggle
        Rectangle {
            width: 34
            height: parent.height
            radius: 0
            color: hubBtnMouse.containsMouse ? Theme.hoverBg : "transparent"

            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animFast }
            }

            Text {
                anchors.centerIn: parent
                text: "󰍜"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(13)
                color: Theme.fgSurface
            }

            MouseArea {
                id: hubBtnMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleDashboardRequested()
            }
        }
        }
    }
}
