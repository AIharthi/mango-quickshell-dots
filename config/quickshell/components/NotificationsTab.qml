pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import ".."
import "../m3"

RowLayout {
    id: root

    property bool active: false

    signal inputFocusChanged(bool focused)

    spacing: 10

    // --- Calendar & Left Column State ---
    property int viewYear: (new Date()).getFullYear()
    property int viewMonth: (new Date()).getMonth()    // 0..11
    property real calSlideX: 0
    property string timerMode: "timer"               // "timer" | "stopwatch"
    property string bottomWidget: "timer"            // "timer" | "notes"
    property string notifQuery: ""
    property int expandedNotifUid: -1
    property bool notesCopied: false

    readonly property var monthNames: [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    function shiftMonth(delta: int): void {
        let m = root.viewMonth + delta;
        let y = root.viewYear;
        while (m < 0) {
            m += 12;
            y -= 1;
        }
        while (m >= 12) {
            m -= 12;
            y += 1;
        }
        root.viewMonth = m;
        root.viewYear = y;
        if (!Theme.reducedMotion) {
            calSlideAnim.stop();
            root.calSlideX = delta > 0 ? 12 : -12;
            calSlideAnim.start();
        }
    }

    function goToday(): void {
        const now = new Date();
        const changed = root.viewYear !== now.getFullYear() || root.viewMonth !== now.getMonth();
        root.viewYear = now.getFullYear();
        root.viewMonth = now.getMonth();
        if (changed && !Theme.reducedMotion) {
            calSlideAnim.stop();
            root.calSlideX = -10;
            calSlideAnim.start();
        }
    }

    function copyTextToClipboard(textVal: string): void {
        if (!textVal || textVal.length === 0)
            return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "_", textVal]);
    }

    readonly property var calendarCells: {
        const y = root.viewYear;
        const m = root.viewMonth;
        const now = new Date();
        const todayY = now.getFullYear();
        const todayM = now.getMonth();
        const todayD = now.getDate();

        const firstWeekday = (new Date(y, m, 1)).getDay(); // 0=Sun..6=Sat
        const daysInMonth = (new Date(y, m + 1, 0)).getDate();
        const daysInPrev = (new Date(y, m, 0)).getDate();

        const cells = [];
        for (let i = firstWeekday - 1; i >= 0; i--) {
            cells.push({ day: daysInPrev - i, inMonth: false, isToday: false });
        }
        for (let d = 1; d <= daysInMonth; d++) {
            cells.push({
                day: d,
                inMonth: true,
                isToday: (y === todayY && m === todayM && d === todayD)
            });
        }
        let nextDay = 1;
        while (cells.length < 42) {
            cells.push({ day: nextDay++, inMonth: false, isToday: false });
        }
        return cells;
    }

    readonly property var filteredNotifications: {
        const list = ShellState.notificationHistory || [];
        const q = (root.notifQuery || "").trim().toLowerCase();
        if (q.length === 0)
            return list;
        return list.filter(item => {
            const hay = (String(item.appName || "") + " " + String(item.summary || "") + " " + String(item.body || "")).toLowerCase();
            return hay.indexOf(q) !== -1;
        });
    }

    NumberAnimation {
        id: calSlideAnim
        target: root
        property: "calSlideX"
        to: 0
        duration: Theme.animNormal
        easing.type: Easing.OutCubic
    }

    Timer {
        id: copiedResetTimer
        interval: 1400
        repeat: false
        onTriggered: root.notesCopied = false
    }

    // Sync scratchpad text from ShellState without fighting active user edits
    Connections {
        target: ShellState
        function onScratchpadTextChanged(): void {
            if (!scratchInput.activeFocus && scratchInput.text !== ShellState.scratchpadText)
                scratchInput.text = ShellState.scratchpadText;
        }
    }

    Timer {
        id: scratchSaveTimer
        interval: 450
        repeat: false
        onTriggered: {
            if (scratchInput.text !== ShellState.scratchpadText)
                ShellState.setPref("scratchpadText", scratchInput.text);
        }
    }

    onActiveChanged: {
        if (active) {
            ShellState.clearUnread();
            if (!scratchInput.activeFocus && scratchInput.text !== ShellState.scratchpadText)
                scratchInput.text = ShellState.scratchpadText;
        } else {
            if (scratchInput.activeFocus)
                scratchInput.focus = false;
            if (notifSearchInput.activeFocus)
                notifSearchInput.focus = false;
            inputFocusChanged(false);
        }
    }

    // ==================== LEFT COLUMN: Calendar + Focus Timer + Scratchpad ====================
    ColumnLayout {
        Layout.preferredWidth: Math.min(296, Math.max(230, Math.round(root.width * 0.42)))
        Layout.minimumWidth: 224
        Layout.maximumWidth: 304
        Layout.fillHeight: true
        spacing: 8

        // --- Month Calendar Card ---
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.preferredHeight: 204
            Layout.minimumHeight: 200
            Layout.maximumHeight: 210
            radius: Theme.r(26)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line
            clip: true

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: function(e) {
                    const dy = (e.pixelDelta && e.pixelDelta.y !== 0) ? e.pixelDelta.y : e.angleDelta.y;
                    if (Math.abs(dy) >= 24)
                        root.shiftMonth(dy < 0 ? 1 : -1);
                }
            }

            ColumnLayout {
                id: calCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 4

                    Text {
                        text: root.monthNames[root.viewMonth] + " " + root.viewYear
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                        color: Theme.m3Ink
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        implicitWidth: 26
                        implicitHeight: 26
                        radius: Theme.r(prevM.pressed ? 8 : 13)
                        color: prevM.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                        scale: prevM.pressed ? 0.90 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰅁"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(12)
                            color: Theme.m3InkDim
                        }

                        MouseArea {
                            id: prevM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.shiftMonth(-1)
                        }
                    }

                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: todayLbl.implicitWidth + 14
                        radius: Theme.r(todayM.pressed ? 8 : 13)
                        color: todayM.containsMouse ? Theme.m3SecondaryContainer : Theme.m3SurfaceHigh
                        scale: todayM.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: todayLbl
                            anchors.centerIn: parent
                            text: "Today"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: todayM.containsMouse ? Theme.m3OnSecondaryContainer : Theme.m3Primary
                        }

                        MouseArea {
                            id: todayM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.goToday()
                        }
                    }

                    Rectangle {
                        implicitWidth: 26
                        implicitHeight: 26
                        radius: Theme.r(nextM.pressed ? 8 : 13)
                        color: nextM.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                        scale: nextM.pressed ? 0.90 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰅂"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(12)
                            color: Theme.m3InkDim
                        }

                        MouseArea {
                            id: nextM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.shiftMonth(1)
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 7
                    rowSpacing: 2
                    columnSpacing: 2
                    transform: Translate { x: root.calSlideX }

                    Repeater {
                        model: ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
                        delegate: Text {
                            required property string modelData
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.weight: Font.Bold
                            color: Theme.m3InkDim
                        }
                    }

                    Repeater {
                        model: root.calendarCells
                        delegate: Item {
                            id: dayCell
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 23

                            M3Blob {
                                visible: dayCell.modelData.isToday
                                anchors.centerIn: parent
                                width: 23
                                height: 23
                                kind: ShellState.m3Shape
                                color: Theme.m3Primary
                            }

                            Rectangle {
                                visible: !dayCell.modelData.isToday
                                anchors.centerIn: parent
                                width: 22
                                height: 22
                                radius: 11
                                color: (dayHover.containsMouse && dayCell.modelData.inMonth) ? Theme.m3SurfaceHigh : "transparent"
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: dayCell.modelData.day
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                font.weight: dayCell.modelData.isToday ? Font.Bold : Font.Medium
                                color: {
                                    if (dayCell.modelData.isToday)
                                        return Theme.m3OnPrimary;
                                    return dayCell.modelData.inMonth
                                        ? Theme.m3Ink
                                        : Theme.withAlpha(Theme.m3InkDim, 0.50);
                                }
                            }

                            MouseArea {
                                id: dayHover
                                anchors.fill: parent
                                hoverEnabled: true
                            }
                        }
                    }
                }
            }
        }

        // --- 2-Segment Bottom Drawer Switcher (Focus | Notes) ---
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.preferredHeight: 34
            Layout.minimumHeight: 34
            Layout.maximumHeight: 34
            radius: Theme.r(17)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            RowLayout {
                anchors.fill: parent
                anchors.margins: 3
                spacing: 4

                Repeater {
                    model: [
                        { id: "timer", label: "󰔛 Focus" },
                        { id: "notes", label: "󰎞 Notes" }
                    ]

                    delegate: Rectangle {
                        id: bwTab
                        required property var modelData
                        readonly property bool sel: root.bottomWidget === bwTab.modelData.id
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.r(bwMouse.pressed ? 10 : 14)
                        color: bwTab.sel ? Theme.m3Primary : (bwMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                        scale: bwMouse.pressed ? 0.96 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: bwTab.modelData.label
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: bwTab.sel ? Font.Bold : Font.Medium
                            color: bwTab.sel ? Theme.m3OnPrimary : Theme.m3InkDim
                        }

                        MouseArea {
                            id: bwMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.bottomWidget = bwTab.modelData.id
                        }
                    }
                }
            }
        }

        // --- Stacked Crossfading Focus / Weather vs Notes Container ---
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                anchors.fill: parent
                spacing: 8
                opacity: root.bottomWidget === "timer" ? 1.0 : 0.0
                visible: opacity > 0.01

                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                // --- Focus / Pomodoro Timer & Stopwatch Card ---
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Theme.r(24)
                    color: Theme.m3SurfaceC
                    border.width: 1
                    border.color: (ShellState.timerActive || ShellState.stopwatchActive) ? Theme.m3Primary : Theme.m3Line
                    clip: true

                    Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

            ColumnLayout {
                id: timerCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 4

                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: modeSegRow.implicitWidth + 6
                        radius: Theme.r(13)
                        color: Theme.m3SurfaceHigh

                        RowLayout {
                            id: modeSegRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: [
                                    { id: "timer",     label: "Timer" },
                                    { id: "stopwatch", label: "Stopwatch" }
                                ]
                                delegate: Rectangle {
                                    id: tmSeg
                                    required property var modelData
                                    readonly property bool sel: root.timerMode === tmSeg.modelData.id
                                    implicitHeight: 20
                                    implicitWidth: tmSegLbl.implicitWidth + 12
                                    radius: Theme.r(10)
                                    color: tmSeg.sel ? Theme.m3SecondaryContainer : (tmMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                                    scale: tmMouse.pressed ? 0.95 : 1.0
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        id: tmSegLbl
                                        anchors.centerIn: parent
                                        text: tmSeg.modelData.label
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: tmSeg.sel ? Font.Bold : Font.Medium
                                        color: tmSeg.sel ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: tmMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.timerMode = tmSeg.modelData.id
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Pomodoro Cycle Toggle
                    Rectangle {
                        visible: root.timerMode === "timer"
                        implicitHeight: 24
                        implicitWidth: pomoLbl.implicitWidth + 12
                        radius: Theme.r(12)
                        color: ShellState.pomodoroEnabled
                            ? Theme.m3PrimaryContainer
                            : (pomoMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                        scale: pomoMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: pomoLbl
                            anchors.centerIn: parent
                            text: ShellState.pomodoroEnabled ? ("Pomo " + ShellState.pomodoroSession + "/4") : "Pomo"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.weight: Font.Bold
                            color: ShellState.pomodoroEnabled ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                        }

                        MouseArea {
                            id: pomoMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ShellState.setPomodoroEnabled(!ShellState.pomodoroEnabled)
                        }
                    }

                    // Auto-DND Toggle during Focus
                    Rectangle {
                        visible: root.timerMode === "timer" && ShellState.pomodoroEnabled
                        implicitWidth: 24
                        implicitHeight: 24
                        radius: Theme.r(12)
                        color: ShellState.pomodoroAutoDnd
                            ? Theme.m3SecondaryContainer
                            : (autoDndMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                        scale: autoDndMouse.pressed ? 0.92 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: ShellState.pomodoroAutoDnd ? "󰂛" : "󰂚"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(11)
                            color: ShellState.pomodoroAutoDnd ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                        }

                        MouseArea {
                            id: autoDndMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ShellState.togglePomodoroAutoDnd()
                        }
                    }

                    Text {
                        visible: ShellState.weatherEnabled
                        text: root.timerMode === "timer"
                            ? ShellState.formatTimer(ShellState.timerRemainingSec)
                            : ShellState.formatTimer(ShellState.stopwatchElapsedSec)
                        font.family: Theme.monoFont
                        font.pixelSize: 16
                        font.weight: Font.Bold
                        color: (root.timerMode === "timer" ? ShellState.timerActive : ShellState.stopwatchActive)
                            ? Theme.m3Primary
                            : Theme.m3Ink
                    }
                }

                // Expanded M3 Focus Hero Time (when Weather card is hidden)
                Item {
                    Layout.fillHeight: !ShellState.weatherEnabled
                    visible: !ShellState.weatherEnabled
                }

                ColumnLayout {
                    visible: !ShellState.weatherEnabled
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 2

                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 8

                        Rectangle {
                            visible: root.timerMode === "timer"
                            implicitWidth: 24
                            implicitHeight: 24
                            radius: Theme.r(12)
                            color: minusMinMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                            scale: minusMinMouse.pressed ? 0.90 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "-1"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.m3InkDim }
                            MouseArea { id: minusMinMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.adjustTimerMinutes(-1) }
                        }

                        Text {
                            text: root.timerMode === "timer"
                                ? ShellState.formatTimer(ShellState.timerRemainingSec)
                                : ShellState.formatTimer(ShellState.stopwatchElapsedSec)
                            font.family: Theme.monoFont
                            font.pixelSize: 26
                            font.weight: Font.Bold
                            color: (root.timerMode === "timer" ? ShellState.timerActive : ShellState.stopwatchActive)
                                ? Theme.m3Primary
                                : Theme.m3Ink
                        }

                        Rectangle {
                            visible: root.timerMode === "timer"
                            implicitWidth: 24
                            implicitHeight: 24
                            radius: Theme.r(12)
                            color: plusMinMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                            scale: plusMinMouse.pressed ? 0.90 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "+1"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.m3InkDim }
                            MouseArea { id: plusMinMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.adjustTimerMinutes(1) }
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: {
                            if (root.timerMode === "stopwatch")
                                return ShellState.stopwatchActive ? "Stopwatch running" : "Stopwatch Ready";
                            if (ShellState.pomodoroEnabled) {
                                const phaseLabel = ShellState.pomodoroPhase === "work"
                                    ? ("Focus " + ShellState.pomodoroSession + "/4")
                                    : (ShellState.pomodoroPhase === "longBreak" ? "Long Break" : "Short Break");
                                return phaseLabel + (ShellState.timerActive ? " · Active" : " · Ready")
                                    + (ShellState.pomodoroCompleted > 0 ? (" · " + ShellState.pomodoroCompleted + " done") : "");
                            }
                            return ShellState.timerActive ? "Focus session running" : "Focus Timer Ready";
                        }
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.m3InkDim
                    }
                }

                // M3 Wavy Progress Track during Timer
                M3WavyLine {
                    visible: root.timerMode === "timer" && ShellState.timerDurationSec > 0
                    Layout.fillWidth: true
                    implicitHeight: 12
                    value: Math.max(0.0, Math.min(1.0, ShellState.timerRemainingSec / Math.max(1, ShellState.timerDurationSec)))
                    moving: root.active && ShellState.timerActive
                    handle: false
                    color: Theme.m3Primary
                    track: Theme.m3Track
                }

                Item {
                    Layout.fillHeight: !ShellState.weatherEnabled
                    visible: !ShellState.weatherEnabled
                }

                // Timer Presets + Controls
                RowLayout {
                    visible: root.timerMode === "timer"
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    spacing: 4

                    Repeater {
                        model: [5, 15, 25, 45]
                        delegate: Rectangle {
                            id: preBtn
                            required property int modelData
                            readonly property bool isSel: ShellState.timerDurationSec === preBtn.modelData * 60
                            implicitHeight: 28
                            Layout.fillWidth: true
                            radius: Theme.r(preMouse.pressed ? 9 : 14)
                            color: preBtn.isSel
                                ? Theme.m3SecondaryContainer
                                : (preMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                            scale: preMouse.pressed ? 0.94 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: preBtn.modelData + "m"
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: preBtn.isSel ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                            }

                            MouseArea {
                                id: preMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ShellState.resetTimer(preBtn.modelData * 60)
                            }
                        }
                    }

                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: startLbl.implicitWidth + 16
                        radius: Theme.r(startTimerMouse.pressed ? 9 : 14)
                        color: ShellState.timerActive
                            ? (startTimerMouse.containsMouse ? Theme.m3ErrorContainerHover : Theme.m3ErrorContainer)
                            : (startTimerMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary)
                        scale: startTimerMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: startLbl
                            anchors.centerIn: parent
                            text: ShellState.timerActive ? "Pause" : "Start"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: ShellState.timerActive ? Theme.m3OnErrorContainer : Theme.m3OnPrimary
                        }

                        MouseArea {
                            id: startTimerMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ShellState.toggleTimer()
                        }
                    }

                    Rectangle {
                        visible: ShellState.pomodoroEnabled
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Theme.r(skipMouse.pressed ? 9 : 14)
                        color: skipMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                        scale: skipMouse.pressed ? 0.90 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰒭"
                            font.family: Theme.iconFont
                            font.pixelSize: 12
                            color: Theme.m3InkDim
                        }

                        MouseArea {
                            id: skipMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ShellState.skipPomodoroPhase()
                        }
                    }

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Theme.r(rstMouse.pressed ? 9 : 14)
                        color: rstMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                        scale: rstMouse.pressed ? 0.90 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: "󰑐"
                            font.family: Theme.iconFont
                            font.pixelSize: 12
                            color: Theme.m3InkDim
                        }

                        MouseArea {
                            id: rstMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ShellState.resetTimer(ShellState.timerDurationSec)
                        }
                    }
                }

                // Stopwatch Controls + Scrollable Laps with Split Deltas
                ColumnLayout {
                    visible: root.timerMode === "stopwatch"
                    Layout.fillWidth: true
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 5

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 28
                            radius: Theme.r(swStartMouse.pressed ? 9 : 14)
                            color: ShellState.stopwatchActive
                                ? (swStartMouse.containsMouse ? Theme.m3ErrorContainerHover : Theme.m3ErrorContainer)
                                : (swStartMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary)
                            scale: swStartMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: ShellState.stopwatchActive ? "Pause" : "Start"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: ShellState.stopwatchActive ? Theme.m3OnErrorContainer : Theme.m3OnPrimary
                            }
                            MouseArea {
                                id: swStartMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ShellState.toggleStopwatch()
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 28
                            radius: Theme.r(lapMouse.pressed ? 9 : 14)
                            color: lapMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SecondaryContainer
                            scale: lapMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "Lap"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: Theme.m3OnSecondaryContainer
                            }
                            MouseArea {
                                id: lapMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ShellState.addStopwatchLap()
                            }
                        }

                        Rectangle {
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: Theme.r(swRstMouse.pressed ? 9 : 14)
                            color: swRstMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                            scale: swRstMouse.pressed ? 0.90 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰑐"
                                font.family: Theme.iconFont
                                font.pixelSize: 12
                                color: Theme.m3InkDim
                            }
                            MouseArea {
                                id: swRstMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ShellState.resetStopwatch()
                            }
                        }
                    }

                    Flickable {
                        visible: (ShellState.stopwatchLaps || []).length > 0
                        Layout.fillWidth: true
                        implicitHeight: Math.min(44, lapsCol.implicitHeight)
                        contentWidth: width
                        contentHeight: lapsCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Flow {
                            id: lapsCol
                            width: parent.width
                            spacing: 4

                            Repeater {
                                model: ShellState.stopwatchLaps || []
                                delegate: Rectangle {
                                    id: lapBadge
                                    required property var modelData
                                    required property int index
                                    readonly property string totalTxt: typeof lapBadge.modelData === "string"
                                        ? lapBadge.modelData
                                        : String(lapBadge.modelData.text || "")
                                    readonly property string splitTxt: (lapBadge.modelData && typeof lapBadge.modelData === "object" && lapBadge.modelData.splitText)
                                        ? String(lapBadge.modelData.splitText)
                                        : ""
                                    implicitHeight: 18
                                    implicitWidth: lapTxt.implicitWidth + 10
                                    radius: Theme.r(9)
                                    color: Theme.m3SurfaceHigh

                                    Text {
                                        id: lapTxt
                                        anchors.centerIn: parent
                                        text: "#" + ((ShellState.stopwatchLaps || []).length - lapBadge.index)
                                            + " " + lapBadge.totalTxt
                                            + (lapBadge.splitTxt.length > 0 ? (" (" + lapBadge.splitTxt + ")") : "")
                                        font.family: Theme.monoFont
                                        font.pixelSize: 8
                                        color: Theme.m3InkDim
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

            // --- Opt-In Compact Weather Card ---
            Rectangle {
                visible: ShellState.weatherEnabled
                Layout.fillWidth: true
                Layout.fillHeight: false
                implicitHeight: wCol.implicitHeight + 20
                radius: Theme.r(24)
                color: Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line
                clip: true

                RowLayout {
                    id: wCol
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    Text {
                        text: ShellState.weatherIcon
                        font.family: Theme.iconFont
                        font.pixelSize: 22
                        color: Theme.m3Primary
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: ShellState.weatherAvailable
                                ? (ShellState.weatherTemp + " · " + ShellState.weatherCondition)
                                : "Weather unavailable"
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: ShellState.weatherAvailable
                                ? (ShellState.weatherCity + " · 󰖎 " + ShellState.weatherHumidity + " · " + ShellState.weatherWind)
                                : "Click refresh or check Settings under Shell"
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                            color: Theme.m3InkDim
                        }
                    }

                    Rectangle {
                        implicitWidth: 26
                        implicitHeight: 26
                        radius: Theme.r(wRefMouse.pressed ? 8 : 13)
                        color: wRefMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                        scale: wRefMouse.pressed ? 0.90 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: wRefIcon
                            anchors.centerIn: parent
                            text: "󰑐"
                            font.family: Theme.iconFont
                            font.pixelSize: 11
                            color: Theme.m3InkDim

                            RotationAnimation {
                                id: wSpinAnim
                                target: wRefIcon
                                property: "rotation"
                                from: 0
                                to: 360
                                duration: Theme.reducedMotion ? 0 : 420
                                easing.type: Easing.OutCubic
                            }
                        }

                        MouseArea {
                            id: wRefMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!Theme.reducedMotion)
                                    wSpinAnim.restart();
                                ShellState.refreshWeather(true);
                            }
                        }
                    }
                }
            }
        }

        // --- Quick Scratchpad Card (Scrollable + Copy All) ---
        Rectangle {
            anchors.fill: parent
            visible: opacity > 0.01
            opacity: root.bottomWidget === "notes" ? 1.0 : 0.0
            radius: Theme.r(24)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: scratchInput.activeFocus ? Theme.m3Primary : Theme.m3Line
            clip: true

            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "Notes"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Bold
                        color: Theme.m3InkDim
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        visible: scratchInput.text.length > 0
                        text: root.notesCopied ? "Copied" : "Copy"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: root.notesCopied ? Theme.m3Primary : (copyNoteMouse.containsMouse ? Theme.m3Primary : Theme.m3InkDim)
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                        MouseArea {
                            id: copyNoteMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.copyTextToClipboard(scratchInput.text);
                                root.notesCopied = true;
                                copiedResetTimer.restart();
                            }
                        }
                    }

                    Text {
                        visible: scratchInput.text.length > 0
                        text: "Clear"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: clrNoteMouse.containsMouse ? Theme.m3Error : Theme.m3InkDim
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                        MouseArea {
                            id: clrNoteMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                scratchInput.text = "";
                                ShellState.setPref("scratchpadText", "");
                            }
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    Text {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        visible: scratchInput.text.length === 0
                        text: "Type a quick note (auto-saved)..."
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.m3InkDim
                    }

                    Flickable {
                        id: notesFlick
                        anchors.fill: parent
                        contentWidth: width
                        contentHeight: Math.max(height, scratchInput.contentHeight + 8)
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true

                        TextEdit {
                            id: scratchInput
                            width: notesFlick.width
                            height: Math.max(notesFlick.height, contentHeight + 8)
                            wrapMode: TextEdit.Wrap
                            color: Theme.m3Ink
                            selectionColor: Theme.m3Primary
                            selectedTextColor: Theme.m3OnPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            text: ShellState.scratchpadText

                            onCursorRectangleChanged: {
                                if (cursorRectangle.y + cursorRectangle.height > notesFlick.contentY + notesFlick.height)
                                    notesFlick.contentY = cursorRectangle.y + cursorRectangle.height - notesFlick.height;
                                else if (cursorRectangle.y < notesFlick.contentY)
                                    notesFlick.contentY = cursorRectangle.y;
                            }

                            onTextChanged: {
                                if (activeFocus)
                                    scratchSaveTimer.restart();
                            }
                            onActiveFocusChanged: {
                                root.inputFocusChanged(activeFocus || notifSearchInput.activeFocus);
                                if (!activeFocus && scratchInput.text !== ShellState.scratchpadText)
                                    ShellState.setPref("scratchpadText", scratchInput.text);
                            }
                        }
                    }
                }
            }
        }
        }
    }

    // ==================== RIGHT COLUMN: M3 Notification Feed + Search ====================
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: Theme.r(26)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: false
                spacing: 6

                Text {
                    text: "Notifications"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.DemiBold
                    color: Theme.m3Ink
                }

                Rectangle {
                    implicitHeight: 22
                    implicitWidth: Math.max(22, cntLbl.implicitWidth + 12)
                    radius: Theme.r(11)
                    color: Theme.m3PrimaryContainer

                    Text {
                        id: cntLbl
                        anchors.centerIn: parent
                        text: String(root.filteredNotifications.length)
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: Theme.m3OnPrimaryContainer
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitHeight: 28
                    implicitWidth: dndRow.implicitWidth + 16
                    radius: Theme.r(dndMouse.pressed ? 9 : 14)
                    color: ShellState.dnd
                        ? Theme.m3Primary
                        : (dndMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                    scale: dndMouse.pressed ? 0.94 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    RowLayout {
                        id: dndRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: ShellState.dnd ? "󰂛" : "󰂚"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(12)
                            color: ShellState.dnd ? Theme.m3OnPrimary : Theme.m3InkDim
                        }
                        Text {
                            text: ShellState.dnd ? "DND On" : "DND"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                            color: ShellState.dnd ? Theme.m3OnPrimary : Theme.m3Ink
                        }
                    }

                    MouseArea {
                        id: dndMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.toggleDnd()
                    }
                }

                Rectangle {
                    visible: (ShellState.notificationHistory || []).length > 0
                    implicitHeight: 28
                    implicitWidth: clrAllLbl.implicitWidth + 16
                    radius: Theme.r(clrAllMouse.pressed ? 9 : 14)
                    color: clrAllMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceHigh
                    scale: clrAllMouse.pressed ? 0.94 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: clrAllLbl
                        anchors.centerIn: parent
                        text: "Clear All"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Medium
                        color: clrAllMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3Ink
                    }

                    MouseArea {
                        id: clrAllMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.clearHistory()
                    }
                }
            }

            // Notification Search Pill (shown when history has items)
            Rectangle {
                visible: (ShellState.notificationHistory || []).length > 2
                Layout.fillWidth: true
                Layout.fillHeight: false
                implicitHeight: 32
                radius: Theme.r(16)
                color: notifSearchInput.activeFocus ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                border.width: notifSearchInput.activeFocus ? 1 : 0
                border.color: Theme.m3Primary
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 11
                    anchors.rightMargin: 8
                    spacing: 6

                    Text {
                        text: "󰍉"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(13)
                        color: notifSearchInput.activeFocus ? Theme.m3Primary : Theme.m3InkDim
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: notifSearchInput.text.length === 0
                            text: "Filter alerts by app or message..."
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: Theme.m3InkDim
                        }

                        TextInput {
                            id: notifSearchInput
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.m3Ink
                            selectionColor: Theme.m3Primary
                            selectedTextColor: Theme.m3OnPrimary
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            clip: true
                            onTextChanged: root.notifQuery = text
                            onActiveFocusChanged: root.inputFocusChanged(activeFocus || scratchInput.activeFocus)
                        }
                    }

                    Rectangle {
                        visible: notifSearchInput.text.length > 0
                        implicitWidth: 18
                        implicitHeight: 18
                        radius: 9
                        color: clrNSMouse.containsMouse ? Theme.m3SurfaceC : "transparent"
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: 9; color: Theme.m3InkDim }
                        MouseArea {
                            id: clrNSMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                notifSearchInput.text = "";
                                root.notifQuery = "";
                            }
                        }
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: notifList
                    anchors.fill: parent
                    spacing: 8
                    clip: true
                    model: root.filteredNotifications

                    add: Transition {
                        enabled: !Theme.reducedMotion
                        ParallelAnimation {
                            NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: Theme.animNormal; easing.type: Easing.OutCubic }
                            NumberAnimation { property: "x"; from: 18; to: 0; duration: Theme.animNormal; easing.type: Easing.OutCubic }
                        }
                    }
                    remove: Transition {
                        enabled: !Theme.reducedMotion
                        ParallelAnimation {
                            NumberAnimation { property: "opacity"; to: 0.0; duration: Theme.animFast; easing.type: Easing.InCubic }
                            NumberAnimation { property: "x"; to: 32; duration: Theme.animFast; easing.type: Easing.InCubic }
                        }
                    }
                    displaced: Transition {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { properties: "x,y"; duration: Theme.animNormal; easing.type: Easing.OutCubic }
                    }

                    delegate: Rectangle {
                        id: nCard
                        required property var modelData
                        readonly property bool urgent: Number(nCard.modelData.urgency || 0) === 2
                        readonly property bool expanded: root.expandedNotifUid === Number(nCard.modelData.uid || -1)

                        width: notifList.width
                        implicitHeight: nCol.implicitHeight + 22
                        radius: Theme.r(24)
                        color: nCardMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                        border.width: nCard.urgent ? 1 : 0
                        border.color: Theme.m3Error
                        clip: true

                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on implicitHeight { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        MouseArea {
                            id: nCardMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const uid = Number(nCard.modelData.uid || -1);
                                root.expandedNotifUid = (root.expandedNotifUid === uid) ? -1 : uid;
                            }
                        }

                        RowLayout {
                            id: nCol
                            anchors.fill: parent
                            anchors.margins: 11
                            spacing: 10

                            Item {
                                Layout.alignment: Qt.AlignTop
                                implicitWidth: 38
                                implicitHeight: 38

                                M3Blob {
                                    anchors.fill: parent
                                    kind: ShellState.m3Shape
                                    color: nCard.urgent ? Theme.m3ErrorContainer : Theme.m3PrimaryContainer
                                }

                                IconImage {
                                    id: cardAppIcon
                                    anchors.centerIn: parent
                                    width: 20
                                    height: 20
                                    asynchronous: true
                                    readonly property string resolvedIcon: (nCard.modelData && nCard.modelData.appIcon)
                                        ? Quickshell.iconPath(nCard.modelData.appIcon, true)
                                        : ""
                                    visible: resolvedIcon.length > 0 && status === Image.Ready
                                    source: resolvedIcon
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !cardAppIcon.visible
                                    text: nCard.urgent ? "󰀨" : "󰂚"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(15)
                                    color: nCard.urgent ? Theme.m3OnErrorContainer : Theme.m3OnPrimaryContainer
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        Layout.maximumWidth: 150
                                        elide: Text.ElideRight
                                        text: nCard.modelData.appName || "System"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: Font.Bold
                                        color: nCard.urgent ? Theme.m3Error : Theme.m3Primary
                                    }

                                    Text {
                                        text: nCard.modelData.timeStr || ""
                                        font.family: Theme.monoFont
                                        font.pixelSize: Theme.fs(9)
                                        color: Theme.m3InkDim
                                    }

                                    Item { Layout.fillWidth: true }

                                    Rectangle {
                                        visible: nCardMouse.containsMouse
                                        implicitWidth: 22
                                        implicitHeight: 22
                                        radius: Theme.r(11)
                                        color: copyNotifMouse.containsMouse ? Theme.m3SurfaceC : "transparent"
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰆏"
                                            font.family: Theme.iconFont
                                            font.pixelSize: Theme.fs(11)
                                            color: copyNotifMouse.containsMouse ? Theme.m3Primary : Theme.m3InkDim
                                        }

                                        MouseArea {
                                            id: copyNotifMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const txt = ((nCard.modelData.summary || "") + "\n" + (nCard.modelData.body || "")).trim();
                                                root.copyTextToClipboard(txt);
                                            }
                                        }
                                    }

                                    Rectangle {
                                        implicitWidth: 24
                                        implicitHeight: 24
                                        radius: Theme.r(dismissMouse.pressed ? 8 : 12)
                                        color: dismissMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                                        scale: dismissMouse.pressed ? 0.90 : 1.0
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰅖"
                                            font.family: Theme.iconFont
                                            font.pixelSize: Theme.fs(11)
                                            color: dismissMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                                        }

                                        MouseArea {
                                            id: dismissMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: ShellState.dismissNotification(nCard.modelData.uid)
                                        }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: {
                                        const s = String(nCard.modelData.summary || "").trim();
                                        const a = String(nCard.modelData.appName || "System").trim();
                                        return s.length > 0 && s.toLowerCase() !== a.toLowerCase();
                                    }
                                    text: nCard.modelData.summary || ""
                                    elide: Text.ElideRight
                                    maximumLineCount: nCard.expanded ? 3 : 1
                                    wrapMode: nCard.expanded ? Text.WordWrap : Text.NoWrap
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.DemiBold
                                    color: Theme.m3Ink
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: text.length > 0
                                    text: nCard.expanded
                                        ? String(nCard.modelData.body || "")
                                        : String(nCard.modelData.body || "").replace(/\n+/g, " ")
                                    wrapMode: Text.WordWrap
                                    elide: nCard.expanded ? Text.ElideNone : Text.ElideRight
                                    maximumLineCount: nCard.expanded ? 12 : 2
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.m3InkDim
                                }
                            }
                        }
                    }
                }

                ColumnLayout {
                    anchors.centerIn: parent
                    visible: root.filteredNotifications.length === 0
                    spacing: 10

                    Item {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 64
                        implicitHeight: 64

                        M3Blob {
                            anchors.fill: parent
                            kind: ShellState.m3Shape
                            color: ShellState.dnd ? Theme.m3SecondaryContainer : Theme.m3SurfaceHigh
                        }

                        Text {
                            anchors.centerIn: parent
                            text: root.notifQuery.length > 0 ? "󰍉" : (ShellState.dnd ? "󰂛" : "󰂜")
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(24)
                            color: ShellState.dnd ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.notifQuery.length > 0
                            ? "No matching alerts"
                            : (ShellState.dnd ? "Do Not Disturb is active" : "All caught up")
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                        color: Theme.m3Ink
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.notifQuery.length > 0
                            ? "Try another keyword"
                            : (ShellState.dnd ? "Desktop alerts are silenced" : "No notifications")
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Theme.m3InkDim
                    }
                }
            }
        }
    }
}
