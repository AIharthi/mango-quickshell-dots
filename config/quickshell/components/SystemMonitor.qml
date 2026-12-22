pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ".."
import "../m3"

// Material 3 Expressive System Monitor card (DarkShadowShell Blob resource trio + live sparkline).
Rectangle {
    id: root

    property bool active: false

    signal openMonitorRequested()

    readonly property real cpuPercent: SystemTelemetry.cpuPercent
    readonly property var cpuHistory: SystemTelemetry.cpuHistory
    readonly property real ramPercent: SystemTelemetry.memPercent
    readonly property real ramUsedGb: SystemTelemetry.memUsedGb
    readonly property real ramTotalGb: SystemTelemetry.memTotalGb
    readonly property int cpuTempC: SystemTelemetry.cpuTempC
    readonly property real diskPercent: SystemTelemetry.diskPercent
    readonly property string uptimeLabel: SystemTelemetry.uptimeLabel
    readonly property string loadAvgLabel: SystemTelemetry.loadLabel
    readonly property string diskUsedLabel: SystemTelemetry.diskLabel

    property bool _telemetryAcquired: false

    function _syncTelemetry(): void {
        if (root.active && !root._telemetryAcquired) {
            root._telemetryAcquired = true;
            SystemTelemetry.acquire();
        } else if (!root.active && root._telemetryAcquired) {
            root._telemetryAcquired = false;
            SystemTelemetry.release();
        }
    }

    onActiveChanged: {
        _syncTelemetry();
        if (root.active)
            cpuSpark.requestPaint();
    }

    Component.onCompleted: _syncTelemetry()
    Component.onDestruction: {
        if (root._telemetryAcquired) {
            root._telemetryAcquired = false;
            SystemTelemetry.release();
        }
    }

    Connections {
        target: SystemTelemetry
        function onCpuHistoryChanged(): void {
            if (root.active)
                cpuSpark.requestPaint();
        }
    }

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
                text: "System"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Bold
                color: Theme.m3InkDim
            }

            Item { Layout.fillWidth: true }

            Text {
                visible: SystemTelemetry.netDown.length > 0
                text: "↓ " + SystemTelemetry.netDown + "  ↑ " + SystemTelemetry.netUp
                font.family: Theme.monoFont
                font.pixelSize: Theme.fs(9)
                color: Theme.m3InkDim
            }

            Rectangle {
                implicitHeight: 18
                implicitWidth: upTxt.implicitWidth + 12
                radius: Theme.r(9)
                color: Theme.m3SurfaceHigh

                Text {
                    id: upTxt
                    anchors.centerIn: parent
                    text: "up " + root.uptimeLabel
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(9)
                    color: Theme.m3InkDim
                }
            }
        }

        // DarkShadowShell Overview M3Blob Resource Trio + M3WavyArc Progress Rings (clickable -> Settings Monitor)
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 8

            Repeater {
                model: [
                    {
                        shape: "pentagon",
                        label: "CPU",
                        val: Math.round(root.cpuPercent) + "%",
                        ratio: Math.max(0.0, Math.min(1.0, root.cpuPercent / 100.0)),
                        sub: root.cpuTempC > 0 ? (root.cpuTempC + "°C") : ("Load " + root.loadAvgLabel),
                        hot: root.cpuPercent > 85
                    },
                    {
                        shape: "cookie",
                        label: "RAM",
                        val: Math.round(root.ramPercent) + "%",
                        ratio: Math.max(0.0, Math.min(1.0, root.ramPercent / 100.0)),
                        sub: root.ramUsedGb.toFixed(1) + "/" + root.ramTotalGb.toFixed(0) + "G",
                        hot: root.ramPercent > 85
                    },
                    {
                        shape: DeviceCaps.hasBattery ? "flower" : "circle",
                        label: DeviceCaps.hasBattery ? "Battery" : "Disk",
                        val: DeviceCaps.hasBattery ? (DeviceCaps.batteryPercent + "%") : (Math.round(root.diskPercent) + "%"),
                        ratio: Math.max(0.0, Math.min(1.0, (DeviceCaps.hasBattery ? DeviceCaps.batteryPercent : root.diskPercent) / 100.0)),
                        sub: DeviceCaps.hasBattery ? DeviceCaps.batteryStatus : root.diskUsedLabel,
                        hot: DeviceCaps.hasBattery ? DeviceCaps.batteryLow : (root.diskPercent > 90)
                    }
                ]

                delegate: Rectangle {
                    id: metricTile
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 1
                    implicitHeight: 98
                    radius: Theme.r(metricMouse.pressed ? 14 : 20)
                    color: metricMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                    border.width: 1
                    border.color: metricTile.modelData.hot ? Theme.withAlpha(Theme.m3Error, 0.55) : (metricMouse.containsMouse ? Theme.withAlpha(Theme.m3Primary, 0.42) : Theme.m3Line)
                    scale: metricMouse.pressed ? 0.96 : 1.0

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 4

                        Item {
                            Layout.alignment: Qt.AlignHCenter
                            implicitWidth: 58
                            implicitHeight: 58

                            M3WavyArc {
                                anchors.fill: parent
                                value: metricTile.modelData.ratio
                                moving: root.active
                                wavy: ShellState.m3WavyProgress && !Theme.isSimple
                                thick: 2.5
                                color: metricTile.modelData.hot ? Theme.m3Error : Theme.m3Primary
                                track: Theme.m3Track
                            }

                            M3Blob {
                                anchors.centerIn: parent
                                width: 42
                                height: 42
                                kind: metricTile.modelData.shape
                                color: metricTile.modelData.hot ? Theme.m3ErrorContainer : Theme.m3PrimaryContainer
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: metricTile.modelData.val
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Bold
                                color: metricTile.modelData.hot ? Theme.m3OnErrorContainer : Theme.m3OnPrimaryContainer
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            }
                        }

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: metricTile.modelData.label + " · " + metricTile.modelData.sub
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            color: Theme.m3InkDim
                        }
                    }

                    MouseArea {
                        id: metricMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openMonitorRequested()
                    }
                }
            }
        }

        // Live CPU Sparkline (smooth quadratic Bezier curve)
        Canvas {
            id: cpuSpark
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 20
            Layout.preferredHeight: 30
            Layout.maximumHeight: 44
            renderStrategy: Canvas.Cooperative

            readonly property color strokeCol: root.cpuPercent > 85 ? Theme.m3Error : Theme.m3Primary
            onStrokeColChanged: requestPaint()

            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                const pts = root.cpuHistory || [];
                if (pts.length < 2 || width <= 4 || height <= 4)
                    return;
                const padY = 2;
                const usableH = height - padY * 2;
                const stepX = width / Math.max(1, pts.length - 1);
                const getX = idx => idx * stepX;
                const getY = idx => height - padY - (Math.max(0, Math.min(100, pts[idx])) / 100.0) * usableH;

                ctx.beginPath();
                ctx.moveTo(getX(0), getY(0));
                if (pts.length === 2) {
                    ctx.lineTo(getX(1), getY(1));
                } else {
                    for (let i = 1; i < pts.length - 1; i++) {
                        const xc = (getX(i) + getX(i + 1)) * 0.5;
                        const yc = (getY(i) + getY(i + 1)) * 0.5;
                        ctx.quadraticCurveTo(getX(i), getY(i), xc, yc);
                    }
                    ctx.lineTo(getX(pts.length - 1), getY(pts.length - 1));
                }
                ctx.strokeStyle = strokeCol;
                ctx.lineWidth = 2.0;
                ctx.stroke();

                ctx.lineTo(width, height);
                ctx.lineTo(0, height);
                ctx.closePath();
                const grad = ctx.createLinearGradient(0, 0, 0, height);
                grad.addColorStop(0, Qt.rgba(strokeCol.r, strokeCol.g, strokeCol.b, 0.28));
                grad.addColorStop(1, Qt.rgba(strokeCol.r, strokeCol.g, strokeCol.b, 0.02));
                ctx.fillStyle = grad;
                ctx.fill();
            }
        }
    }
}
