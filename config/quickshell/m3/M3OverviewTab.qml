pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import ".."
import "."

// DarkShadowShell ControlCenter Overview tab: 136px M3 PrimaryContainer hero clock + spinning Blob,
// interactive monthly calendar with Blob marking today, and 3 clickable M3Blob CPU / RAM / Battery-or-Disk resource cards.
ColumnLayout {
    id: ov

    property bool active: false
    property int viewYear: (new Date()).getFullYear()
    property int viewMonth: (new Date()).getMonth()
    property real calSlideX: 0

    signal openMonitorRequested()

    property bool _telemetryAcquired: false

    function _syncTelemetry(): void {
        if (ov.active && !ov._telemetryAcquired) {
            ov._telemetryAcquired = true;
            SystemTelemetry.acquire();
        } else if (!ov.active && ov._telemetryAcquired) {
            ov._telemetryAcquired = false;
            SystemTelemetry.release();
        }
    }

    onActiveChanged: _syncTelemetry()
    Component.onCompleted: _syncTelemetry()
    Component.onDestruction: {
        if (ov._telemetryAcquired) {
            ov._telemetryAcquired = false;
            SystemTelemetry.release();
        }
    }

    function shiftMonth(delta: int): void {
        let m = ov.viewMonth + delta;
        let y = ov.viewYear;
        while (m < 0) {
            m += 12;
            y -= 1;
        }
        while (m >= 12) {
            m -= 12;
            y += 1;
        }
        ov.viewMonth = m;
        ov.viewYear = y;
        if (!Theme.reducedMotion) {
            calSlideAnim.stop();
            ov.calSlideX = delta > 0 ? 12 : -12;
            calSlideAnim.start();
        } else {
            calSlideAnim.stop();
            ov.calSlideX = 0;
        }
    }

    function goToday(): void {
        const now = new Date();
        const wasDifferent = ov.viewYear !== now.getFullYear() || ov.viewMonth !== now.getMonth();
        ov.viewYear = now.getFullYear();
        ov.viewMonth = now.getMonth();
        if (wasDifferent && !Theme.reducedMotion) {
            calSlideAnim.stop();
            ov.calSlideX = -10;
            calSlideAnim.start();
        } else {
            calSlideAnim.stop();
            ov.calSlideX = 0;
        }
    }

    readonly property var monthNames: [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    spacing: 12

    SystemClock {
        id: ovClock
        precision: SystemClock.Minutes
    }

    NumberAnimation {
        id: calSlideAnim
        target: ov
        property: "calSlideX"
        to: 0
        duration: Theme.animNormal
        easing.type: Easing.OutCubic
    }

    // 1. Hero Time & Date Platter with Spinning Background M3Blob
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 136
        radius: Theme.r(28)
        color: Theme.m3PrimaryContainer
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        M3Blob {
            width: 152
            height: 152
            x: parent.width - 118
            y: -28
            kind: ShellState.m3Shape
            color: Qt.rgba(Theme.m3Primary.r, Theme.m3Primary.g, Theme.m3Primary.b, Theme.isDark ? 0.16 : 0.14)

            RotationAnimation on rotation {
                from: 0
                to: 360
                duration: 38000
                loops: Animation.Infinite
                running: ov.active && ov.visible && !Theme.reducedMotion && !Theme.isSimple
            }
        }

        Column {
            anchors.left: parent.left
            anchors.leftMargin: 22
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2

            Text {
                text: ShellState.formatTime(ovClock.date)
                font.family: Theme.monoFont
                font.pixelSize: Theme.fs(44)
                font.weight: Font.Medium
                color: Theme.m3OnPrimaryContainer
            }

            Text {
                text: Qt.formatDate(ovClock.date, "dddd, d MMMM")
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(13)
                color: Theme.withAlpha(Theme.m3OnPrimaryContainer, 0.84)
            }
        }
    }

    // 2. Interactive Month Calendar Card with M3Blob on Today
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: calCol.implicitHeight + 28
        radius: Theme.r(26)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        readonly property int yr: ov.viewYear
        readonly property int mo: ov.viewMonth
        readonly property int todayDay: ovClock.date.getDate()
        readonly property bool showingCurrentMonth: ov.viewYear === ovClock.date.getFullYear() && ov.viewMonth === ovClock.date.getMonth()
        readonly property int lead: (new Date(yr, mo, 1).getDay() + 6) % 7
        readonly property int daysInMonth: new Date(yr, mo + 1, 0).getDate()

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: function(e) {
                const dy = (e.pixelDelta && e.pixelDelta.y !== 0) ? e.pixelDelta.y : e.angleDelta.y;
                if (Math.abs(dy) >= 24)
                    ov.shiftMonth(dy < 0 ? 1 : -1);
            }
        }

        ColumnLayout {
            id: calCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 4

                Text {
                    text: ov.monthNames[ov.viewMonth] + " " + ov.viewYear
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    font.weight: Font.DemiBold
                    color: Theme.m3Ink
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: ShellState.weatherEnabled && ShellState.weatherAvailable
                    text: ShellState.weatherIcon + " " + ShellState.weatherTemp
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Bold
                    color: Theme.m3Primary
                    rightPadding: 6
                }

                Rectangle {
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: Theme.r(12)
                    color: prevOv.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                    scale: prevOv.pressed ? 0.90 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text { anchors.centerIn: parent; text: "󰅁"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.m3InkDim }
                    MouseArea { id: prevOv; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ov.shiftMonth(-1) }
                }

                Rectangle {
                    implicitHeight: 24
                    implicitWidth: tdTxt.implicitWidth + 12
                    radius: Theme.r(12)
                    color: todayOv.containsMouse ? Theme.m3SecondaryContainer : Theme.m3SurfaceHigh
                    scale: todayOv.pressed ? 0.92 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text { id: tdTxt; anchors.centerIn: parent; text: "Today"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: todayOv.containsMouse ? Theme.m3OnSecondaryContainer : Theme.m3Primary }
                    MouseArea { id: todayOv; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ov.goToday() }
                }

                Rectangle {
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: Theme.r(12)
                    color: nextOv.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                    scale: nextOv.pressed ? 0.90 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text { anchors.centerIn: parent; text: "󰅂"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.m3InkDim }
                    MouseArea { id: nextOv; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ov.shiftMonth(1) }
                }
            }

            Item {
                Layout.fillWidth: true
                implicitHeight: ovCalGrid.implicitHeight
                clip: true

                Item {
                    width: parent.width
                    implicitHeight: ovCalGrid.implicitHeight
                    transform: Translate { x: ov.calSlideX }

                    GridLayout {
                        id: ovCalGrid
                        width: parent.width
                        columns: 7
                        rowSpacing: 2
                        columnSpacing: 0

                    Repeater {
                        model: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
                        delegate: Text {
                            required property string modelData
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: Theme.m3InkDim
                        }
                    }

                    Repeater {
                        model: (new Date(ov.viewYear, ov.viewMonth, 1).getDay() + 6) % 7
                            + new Date(ov.viewYear, ov.viewMonth + 1, 0).getDate()

                        delegate: Item {
                            id: ovDay
                            required property int index
                            readonly property int leadCount: (new Date(ov.viewYear, ov.viewMonth, 1).getDay() + 6) % 7
                            readonly property int dayNum: index - leadCount + 1
                            readonly property bool isToday: dayNum > 0
                                && ov.viewYear === ovClock.date.getFullYear()
                                && ov.viewMonth === ovClock.date.getMonth()
                                && dayNum === ovClock.date.getDate()

                            Layout.fillWidth: true
                            implicitHeight: 30

                            M3Blob {
                                visible: ovDay.isToday
                                anchors.centerIn: parent
                                width: 28
                                height: 28
                                kind: ShellState.m3Shape
                                color: Theme.m3Primary
                            }

                            Rectangle {
                                visible: !ovDay.isToday && ovDay.dayNum > 0
                                anchors.centerIn: parent
                                width: 26
                                height: 26
                                radius: Theme.r(13)
                                color: ovDayHover.containsMouse ? Theme.m3SurfaceHigh : "transparent"
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: ovDay.dayNum > 0
                                text: String(ovDay.dayNum)
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(11)
                                font.weight: ovDay.isToday ? Font.Bold : Font.Normal
                                color: ovDay.isToday ? Theme.m3OnPrimary : Theme.m3Ink
                            }

                            MouseArea {
                                id: ovDayHover
                                anchors.fill: parent
                                enabled: ovDay.dayNum > 0
                                hoverEnabled: true
                            }
                        }
                    }
                }
                }
            }
        }
    }

    // 3. DarkShadowShell 3 Resource Cards (pentagon CPU, cookie RAM, flower/circle Battery or Disk)
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Repeater {
            model: [
                {
                    shape: "pentagon",
                    label: "CPU",
                    val: Math.round(SystemTelemetry.cpuPercent) + "%",
                    hot: SystemTelemetry.cpuPercent > 85
                },
                {
                    shape: "cookie",
                    label: "RAM",
                    val: Math.round(SystemTelemetry.memPercent) + "%",
                    hot: SystemTelemetry.memPercent > 85
                },
                {
                    shape: DeviceCaps.hasBattery ? "flower" : "circle",
                    label: DeviceCaps.hasBattery ? "Battery" : "Disk",
                    val: DeviceCaps.hasBattery ? (DeviceCaps.batteryPercent + "%") : (Math.round(SystemTelemetry.diskPercent) + "%"),
                    hot: DeviceCaps.hasBattery ? DeviceCaps.batteryLow : (SystemTelemetry.diskPercent > 90)
                }
            ]

            delegate: Rectangle {
                id: resCard
                required property var modelData
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                implicitHeight: 118
                radius: Theme.r(resMouse.pressed ? 16 : 24)
                color: resMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line
                scale: resMouse.pressed ? 0.96 : 1.0

                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Item {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 12
                    width: 68
                    height: 68

                    M3Blob {
                        anchors.fill: parent
                        kind: resCard.modelData.shape
                        color: resCard.modelData.hot ? Theme.m3ErrorContainer : Theme.m3PrimaryContainer
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: resCard.modelData.val
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(16)
                        font.weight: Font.DemiBold
                        color: resCard.modelData.hot ? Theme.m3OnErrorContainer : Theme.m3OnPrimaryContainer
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 10
                    text: resCard.modelData.label
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.m3InkDim
                }

                MouseArea {
                    id: resMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ov.openMonitorRequested()
                }
            }
        }
    }
}
