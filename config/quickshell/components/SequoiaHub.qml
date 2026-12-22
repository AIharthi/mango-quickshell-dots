pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../m3"

PanelWindow {
    id: root

    property bool isOpen: false
    property string panelMode: ""               // "controls" | "notifications" | "launcher" | "osd" | "notification"
    property string launcherMode: "apps"
    property string controlsTab: "controls"     // "controls" | "themes" | "files"
    property bool powerMenuOpen: false
    property string screenName: ""
    property var player: null

    property string osdType: "volume"
    property int osdTriggerSeq: 0
    property var pendingNotif: null
    property int notifTriggerSeq: 0

    signal closeRequested()
    signal openSettingsRequested(string page)
    signal openFilesRequested(string path)
    signal openKeybindsRequested()
    signal openCaptureHubRequested()
    signal openStoreRequested()
    signal switchControlsTab(string tab)
    signal togglePowerMenuRequested()

    property bool _entered: false
    property bool _closing: false
    readonly property bool shown: root.isOpen && root._entered
    readonly property bool isPassive: root.panelMode === "osd" || root.panelMode === "notification"
    readonly property int topBarOffset: ShellState.sequoiaBarHeight + (ShellState.sequoiaBarFloating ? 8 : 0)

    // Keep visited sub-views warm while SequoiaHub is loaded (0ms panel/tab switches)
    property bool _controlsMainLoaded: false
    property bool _themesTabLoaded: false
    property bool _filesTabLoaded: false
    property bool _notifsPanelLoaded: false
    property bool _launcherPanelLoaded: false

    function _syncWarmPanels(): void {
        if (!root.isOpen && root.panelMode.length === 0)
            return;
        if (root.panelMode === "controls") {
            if (root.controlsTab === "controls") root._controlsMainLoaded = true;
            else if (root.controlsTab === "themes") root._themesTabLoaded = true;
            else if (root.controlsTab === "files") root._filesTabLoaded = true;
        } else if (root.panelMode === "notifications") {
            root._notifsPanelLoaded = true;
        } else if (root.panelMode === "launcher") {
            root._launcherPanelLoaded = true;
        }
    }

    Timer {
        id: hideWinTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.isOpen) {
                root._closing = false;
                root._entered = false;
            }
        }
    }

    Timer {
        id: osdHideTimer
        interval: Math.max(400, ShellState.osdTimeoutMs)
        repeat: false
        onTriggered: {
            if (root.isOpen && root.panelMode === "osd")
                root.closeRequested();
        }
    }

    Timer {
        id: notifHideTimer
        interval: Math.max(1500, ShellState.notifTimeoutMs)
        repeat: false
        onTriggered: {
            if (root.isOpen && root.panelMode === "notification" && !toastHover.hovered)
                root.closeRequested();
        }
    }

    function _armPassiveTimer(): void {
        if (root.panelMode === "osd") {
            notifHideTimer.stop();
            osdHideTimer.interval = Math.max(400, ShellState.osdTimeoutMs);
            osdHideTimer.restart();
        } else if (root.panelMode === "notification") {
            osdHideTimer.stop();
            const expire = (root.pendingNotif && root.pendingNotif.expireTimeout > 0)
                ? Math.max(1500, Math.min(15000, root.pendingNotif.expireTimeout))
                : Math.max(1500, ShellState.notifTimeoutMs);
            notifHideTimer.interval = expire;
            if (!toastHover.hovered)
                notifHideTimer.restart();
        } else {
            osdHideTimer.stop();
            notifHideTimer.stop();
        }
    }

    readonly property bool _needsTags: root.isOpen && root.panelMode === "controls" && root.controlsTab === "controls"
    readonly property bool _needsTelemetry: root.isOpen && root.panelMode === "controls" && (root.controlsTab === "controls" || root.controlsTab === "overview")
    property bool _countedConsumer: false
    property bool _telemetryAcquired: false

    function _syncConsumer(): void {
        if (root._needsTags && !root._countedConsumer) {
            root._countedConsumer = true;
            MangoState.hubConsumers += 1;
        } else if (!root._needsTags && root._countedConsumer) {
            root._countedConsumer = false;
            MangoState.hubConsumers = Math.max(0, MangoState.hubConsumers - 1);
        }
    }

    function _syncTelemetry(): void {
        if (root._needsTelemetry && !root._telemetryAcquired) {
            root._telemetryAcquired = true;
            SystemTelemetry.acquire();
        } else if (!root._needsTelemetry && root._telemetryAcquired) {
            root._telemetryAcquired = false;
            SystemTelemetry.release();
        }
    }

    on_NeedsTagsChanged: _syncConsumer()
    on_NeedsTelemetryChanged: _syncTelemetry()
    onControlsTabChanged: _syncWarmPanels()
    onIsOpenChanged: {
        if (root.isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            _syncWarmPanels();
            if (root.panelMode === "osd")
                osdOverlay.showOsd(root.osdType);
            else if (root.panelMode === "notification" && root.pendingNotif)
                osdOverlay.showNotification(root.pendingNotif);
            else if (root.panelMode === "notifications")
                ShellState.clearUnread();
            _armPassiveTimer();
            if (Theme.reducedMotion)
                root._entered = true;
            else if (!root._entered)
                Qt.callLater(() => { if (root.isOpen) root._entered = true; });
        } else {
            osdHideTimer.stop();
            notifHideTimer.stop();
            if (!Theme.reducedMotion) {
                root._closing = true;
                hideWinTimer.restart();
            } else {
                root._closing = false;
                root._entered = false;
            }
        }
    }
    Component.onDestruction: {
        if (root._countedConsumer) {
            root._countedConsumer = false;
            MangoState.hubConsumers = Math.max(0, MangoState.hubConsumers - 1);
        }
        if (root._telemetryAcquired) {
            root._telemetryAcquired = false;
            SystemTelemetry.release();
        }
    }

    function triggerOsd(kind: string): void {
        if (root.panelMode === "controls" && root.isOpen)
            return;
        osdOverlay.showOsd(kind || "volume");
        _armPassiveTimer();
    }

    function refreshOsdValue(kind: string): void {
        osdOverlay.refreshOsdValue(kind || "volume");
    }

    function showNotification(notif: var): void {
        if (!notif)
            return;
        osdOverlay.showNotification(notif);
        _armPassiveTimer();
    }

    onOsdTriggerSeqChanged: {
        if (root.isOpen && root.panelMode === "osd") {
            osdOverlay.showOsd(root.osdType);
            _armPassiveTimer();
        }
    }

    onNotifTriggerSeqChanged: {
        if (root.isOpen && root.panelMode === "notification" && root.pendingNotif) {
            osdOverlay.showNotification(root.pendingNotif);
            _armPassiveTimer();
        }
    }

    onPanelModeChanged: {
        _syncWarmPanels();
        if (root.isOpen && root.panelMode === "notifications")
            ShellState.clearUnread();
        if (!root.isPassive) {
            osdHideTimer.stop();
            notifHideTimer.stop();
        }
    }

    Component.onCompleted: {
        _syncConsumer();
        _syncWarmPanels();
        if (root.isOpen) {
            if (root.panelMode === "osd") {
                osdOverlay.showOsd(root.osdType);
                _armPassiveTimer();
            } else if (root.panelMode === "notification" && root.pendingNotif) {
                osdOverlay.showNotification(root.pendingNotif);
                _armPassiveTimer();
            } else if (root.panelMode === "notifications") {
                ShellState.clearUnread();
            }
        }
        Qt.callLater(() => { if (root.isOpen) root._entered = true; });
    }

    readonly property var targetScreen: {
        const screens = Quickshell.screens;
        if (!screens || screens.length === 0)
            return null;
        if (root.screenName && root.screenName.length > 0) {
            for (let i = 0; i < screens.length; i++) {
                if (screens[i] && screens[i].name === root.screenName)
                    return screens[i];
            }
        }
        return screens[0];
    }

    screen: root.targetScreen

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    visible: root.isOpen || root._closing
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0

    WlrLayershell.layer: root.panelMode === "launcher" ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.namespace: "quickshell-sequoia-hub"
    WlrLayershell.keyboardFocus: !root.isOpen || root.isPassive
        ? WlrKeyboardFocus.None
        : ((root.panelMode === "launcher" || root.panelMode === "notifications" || (root.panelMode === "controls" && root.controlsTab === "files"))
            ? WlrKeyboardFocus.Exclusive
            : WlrKeyboardFocus.OnDemand)

    Item {
        id: emptyMask
        width: 0
        height: 0
    }

    mask: Region {
        item: !root.isOpen ? emptyMask : (root.isPassive ? toastContainer : backdropItem)
    }

    // Interactive click-outside backdrop below SequoiaBar (click-through immediately when closed)
    Item {
        id: backdropItem
        anchors {
            top: parent.top
            topMargin: root.topBarOffset
            bottom: parent.bottom
            left: parent.left
            right: parent.right
        }
        focus: root.isOpen && !root.isPassive

        Keys.onEscapePressed: root.closeRequested()

        MouseArea {
            anchors.fill: parent
            enabled: root.isOpen && !root.isPassive
            onClicked: root.closeRequested()
        }
    }

    // ==================== 1. TOP-RIGHT M3 CONTROL CENTER DRAWER ====================
    Rectangle {
        id: controlsCard
        readonly property bool cardShown: root.shown && root.panelMode === "controls"
        readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
        layer.enabled: controlsCard._animating
        layer.smooth: true
        readonly property bool isMediaStyle: ShellState.sequoiaHubStyle === "media"
        visible: opacity > 0.01
        anchors.top: parent.top
        anchors.topMargin: root.topBarOffset + 8
        anchors.right: parent.right
        anchors.rightMargin: 12
        readonly property int targetControlsWidth: root.controlsTab === "files"
            ? 680
            : (root.controlsTab === "themes" ? 560 : 456)
        readonly property int maxDrawerH: Math.max(260, root.height - root.topBarOffset - 22)
        readonly property int tabViewportH: Math.min(500, Math.max(280, root.height - root.topBarOffset - 96))
        width: Math.min(Math.max(360, root.width - 24), targetControlsWidth)
        height: Math.min(maxDrawerH, controlsCol.implicitHeight + 28)
        radius: Theme.r(32)
        color: Theme.m3PanelBg
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        opacity: controlsCard.cardShown ? 1.0 : 0.0
        scale: controlsCard.cardShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.95)
        transformOrigin: Item.TopRight

        Behavior on width { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: controlsCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: controlsCard.cardShown ? Easing.OutCubic : Easing.InCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: controlsCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: controlsCard.cardShown ? Theme.m3Springy : Easing.InCubic } }

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.fill: parent
            radius: controlsCard.radius
            visible: Theme.showGlassSheen
            z: 0
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.22) }
                GradientStop { position: 0.45; color: "transparent" }
            }
        }

        Rectangle {
            visible: Theme.showNeonAccentBar
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: 2
            width: Math.max(48, Math.round(controlsCard.width * 0.42))
            height: 2
            radius: 1
            color: Theme.m3Primary
            opacity: 0.82
            z: 5
        }

        ColumnLayout {
            id: controlsCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 14
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    implicitWidth: 34; implicitHeight: 34
                    radius: Theme.r(sqClsMouse.pressed ? 10 : 17)
                    color: sqClsMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    scale: sqClsMouse.pressed ? 0.92 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                    MouseArea { id: sqClsMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.closeRequested() }
                }

                Item { Layout.fillWidth: true }

                RowLayout {
                    id: ccSegRow
                    spacing: 4

                    Repeater {
                        model: [
                            { id: "controls", label: "Controls" },
                            { id: "overview", label: "Overview" },
                            { id: "themes",   label: "Themes" },
                            { id: "files",    label: "Files" }
                        ]

                        delegate: Rectangle {
                            id: segBtn
                            required property var modelData
                            readonly property bool selected: root.controlsTab === segBtn.modelData.id

                            implicitHeight: 34
                            implicitWidth: segTxt.implicitWidth + 18
                            radius: Theme.r(segMouse.pressed ? 11 : 17)
                            scale: segMouse.pressed ? 0.94 : 1.0
                            color: segBtn.selected
                                ? Theme.m3Primary
                                : (segMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)
                            border.width: 1
                            border.color: segBtn.selected ? Theme.m3Primary : Theme.m3Line

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: segTxt
                                anchors.centerIn: parent
                                text: segBtn.modelData.label
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                                color: segBtn.selected ? Theme.m3OnPrimary : Theme.m3Ink
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            }

                            MouseArea {
                                id: segMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.switchControlsTab(segBtn.modelData.id)
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: 34; implicitHeight: 34
                    radius: Theme.r(ccSetMouse.pressed ? 10 : 17)
                    color: ccSetMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    scale: ccSetMouse.pressed ? 0.92 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Text { anchors.centerIn: parent; text: "󰒓"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                    MouseArea { id: ccSetMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.closeRequested(); root.openSettingsRequested("sequoia"); } }
                }

                Rectangle {
                    implicitWidth: 34; implicitHeight: 34
                    radius: Theme.r(ccPwrMouse.pressed ? 10 : 17)
                    color: root.powerMenuOpen ? Theme.m3ErrorContainer : (ccPwrMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)
                    scale: ccPwrMouse.pressed ? 0.92 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Text { anchors.centerIn: parent; text: "󰐥"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: root.powerMenuOpen ? Theme.m3OnErrorContainer : Theme.m3Error }
                    MouseArea { id: ccPwrMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.togglePowerMenuRequested() }
                }
            }

            Item {
                id: seqPowerSlot
                Layout.fillWidth: true
                Layout.preferredHeight: root.powerMenuOpen ? 40 : 0
                opacity: root.powerMenuOpen ? 1.0 : 0.0
                visible: opacity > 0.01
                clip: true

                Behavior on Layout.preferredHeight { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Loader {
                    anchors.fill: parent
                    active: root.powerMenuOpen || seqPowerSlot.opacity > 0.01
                    source: "PowerMenu.qml"
                    onLoaded: {
                        if (item)
                            item.actionTriggered.connect(root.closeRequested);
                    }
                }
            }

            Item {
                id: controlsStack
                Layout.fillWidth: true
                readonly property int availH: Math.max(200, controlsCard.maxDrawerH - (root.powerMenuOpen ? 124 : 76))
                Layout.preferredHeight: {
                    if (root.controlsTab === "controls")
                        return Math.min(controlsInnerCol.implicitHeight, availH);
                    if (root.controlsTab === "overview")
                        return Math.min(seqOverviewTab.implicitHeight, availH);
                    return controlsCard.tabViewportH;
                }
                clip: true

                Behavior on Layout.preferredHeight { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }

                Flickable {
                    id: seqControlsFlick
                    anchors.fill: parent
                    readonly property bool isTab: root.controlsTab === "controls"
                    opacity: isTab ? 1.0 : 0.0
                    visible: opacity > 0.01
                    interactive: isTab && contentHeight > height
                    contentWidth: width
                    contentHeight: controlsInnerCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    transform: Translate {
                        y: (seqControlsFlick.isTab || Theme.reducedMotion) ? 0 : 8
                        Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    }
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    ColumnLayout {
                        id: controlsInnerCol
                        width: parent.width
                        spacing: 10

                        // Media-First Studio Layout Hero Player (when sequoiaHubStyle === "media")
                        Loader {
                            Layout.fillWidth: true
                            readonly property bool showTopMedia: root.panelMode === "controls"
                                && root.controlsTab === "controls"
                                && controlsCard.isMediaStyle
                            Layout.preferredHeight: showTopMedia ? (item ? Math.max(158, Math.ceil(item.implicitHeight)) : 162) : 0
                            active: root._controlsMainLoaded && controlsCard.isMediaStyle
                            visible: showTopMedia
                            source: "MediaCard.qml"
                            onLoaded: {
                                if (item) {
                                    item.player = Qt.binding(() => root.player);
                                    item.active = Qt.binding(() => root.isOpen && root.panelMode === "controls" && root.controlsTab === "controls" && controlsCard.isMediaStyle);
                                }
                            }
                        }

                        // Compact WavyArc Telemetry Rings Row (when sequoiaHubStyle === "media")
                        Rectangle {
                            id: mediaRingsCard
                            Layout.fillWidth: true
                            visible: controlsCard.isMediaStyle
                            implicitHeight: 92
                            radius: Theme.r(24)
                            color: mediaRingsMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                            border.width: 1
                            border.color: Theme.m3Line
                            scale: mediaRingsMouse.pressed ? 0.985 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            MouseArea {
                                id: mediaRingsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.closeRequested();
                                    root.openSettingsRequested("monitor");
                                }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 8

                                Repeater {
                                    model: [
                                        {
                                            label: "CPU",
                                            pct: SystemTelemetry.cpuPercent,
                                            val: Math.round(SystemTelemetry.cpuPercent) + "%",
                                            hot: SystemTelemetry.cpuPercent > 85
                                        },
                                        {
                                            label: "Memory",
                                            pct: SystemTelemetry.memPercent,
                                            val: Math.round(SystemTelemetry.memPercent) + "%",
                                            hot: SystemTelemetry.memPercent > 85
                                        },
                                        {
                                            label: SystemTelemetry.cpuTempC > 0 ? "Temp" : (DeviceCaps.hasBattery ? "Battery" : "Disk"),
                                            pct: SystemTelemetry.cpuTempC > 0
                                                ? Math.min(100, SystemTelemetry.cpuTempC)
                                                : (DeviceCaps.hasBattery ? DeviceCaps.batteryPercent : SystemTelemetry.diskPercent),
                                            val: SystemTelemetry.cpuTempC > 0
                                                ? (SystemTelemetry.cpuTempC + "°C")
                                                : ((DeviceCaps.hasBattery ? DeviceCaps.batteryPercent : Math.round(SystemTelemetry.diskPercent)) + "%"),
                                            hot: SystemTelemetry.cpuTempC >= 85
                                        }
                                    ]

                                    delegate: ColumnLayout {
                                        id: mRing
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Item {
                                            Layout.alignment: Qt.AlignHCenter
                                            implicitWidth: 52
                                            implicitHeight: 52

                                            M3WavyArc {
                                                anchors.fill: parent
                                                value: Math.max(0.0, Math.min(1.0, mRing.modelData.pct / 100.0))
                                                moving: root.isOpen && controlsCard.isMediaStyle && root.panelMode === "controls" && root.controlsTab === "controls"
                                                wavy: ShellState.m3WavyProgress && !Theme.isSimple
                                                thick: 3.0
                                                color: mRing.modelData.hot ? Theme.m3Error : Theme.m3Primary
                                                track: Theme.m3Track
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                text: mRing.modelData.val
                                                font.family: Theme.monoFont
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: Font.Bold
                                                color: Theme.m3Ink
                                            }
                                        }

                                        Text {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: mRing.modelData.label
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Medium
                                            color: Theme.m3InkDim
                                        }
                                    }
                                }
                            }
                        }

                        Loader {
                            id: qcLoader
                            Layout.fillWidth: true
                            readonly property int qcH: 250
                                + (DeviceCaps.hasBacklight ? 56 : 0)
                                + ((DeviceCaps.hasWifi || DeviceCaps.hasBluetooth) ? 72 : 0)
                            readonly property bool showQc: root.panelMode === "controls" && root.controlsTab === "controls"
                            Layout.preferredHeight: showQc ? (item ? Math.max(120, Math.ceil(item.implicitHeight)) : qcH) : 0
                            active: root._controlsMainLoaded
                            visible: showQc
                            source: "QuickControls.qml"
                            onLoaded: {
                                if (item) {
                                    item.active = Qt.binding(() => root.isOpen && root.panelMode === "controls" && root.controlsTab === "controls");
                                    item.compactLayout = Qt.binding(() => controlsCard.isMediaStyle);
                                    item.hideHeader = true;
                                    item.hideStyleFooter = true;
                                    item.hideDuplicateToggles = true;
                                    item.tallActionTiles = true;
                                    item.openSettingsRequested.connect(page => {
                                        root.closeRequested();
                                        root.openSettingsRequested(page);
                                    });
                                }
                            }
                        }

                        Loader {
                            Layout.fillWidth: true
                            readonly property bool showMedia: root.panelMode === "controls"
                                && root.controlsTab === "controls"
                                && ShellState.sequoiaHubStyle === "controlcenter"
                            Layout.preferredHeight: showMedia ? (item ? Math.max(158, Math.ceil(item.implicitHeight)) : 162) : 0
                            active: root._controlsMainLoaded && ShellState.sequoiaHubStyle === "controlcenter"
                            visible: showMedia
                            source: "MediaCard.qml"
                            onLoaded: {
                                if (item) {
                                    item.player = Qt.binding(() => root.player);
                                    item.active = Qt.binding(() => root.isOpen && root.panelMode === "controls" && root.controlsTab === "controls");
                                }
                            }
                        }

                        // Spaces + Store Strip
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 42
                            radius: Theme.r(21)
                            color: Theme.m3SurfaceC
                            border.width: 1
                            border.color: Theme.m3Line

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Repeater {
                                        model: MangoState.tagsForScreen(root.screenName)

                                        delegate: Rectangle {
                                            id: spTag
                                            required property var modelData
                                            readonly property bool isActive: spTag.modelData.is_active
                                            readonly property bool isUrgent: spTag.modelData.is_urgent
                                            readonly property bool isOccupied: spTag.modelData.client_count > 0

                                            Layout.fillWidth: true
                                            implicitHeight: 26
                                            radius: Theme.r(spTagMouse.pressed ? 8 : (spTag.isActive ? 13 : 9))
                                            scale: spTagMouse.pressed ? 0.92 : 1.0
                                            color: {
                                                if (spTag.isUrgent) return Theme.m3Error;
                                                if (spTag.isActive) return Theme.m3Primary;
                                                if (spTagMouse.containsMouse) return Theme.m3SurfaceHighest;
                                                return spTag.isOccupied ? Theme.m3SecondaryContainer : "transparent";
                                            }
                                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: spTag.modelData.index
                                                font.family: Theme.monoFont
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: spTag.isActive ? Font.Bold : Font.Medium
                                                color: spTag.isUrgent ? Theme.m3OnErrorContainer : (spTag.isActive ? Theme.m3OnPrimary : (spTag.isOccupied ? Theme.m3OnSecondaryContainer : Theme.m3InkDim))
                                            }

                                            MouseArea {
                                                id: spTagMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: Quickshell.execDetached(["mmsg", "dispatch", "view," + spTag.modelData.index + ",0"])
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    implicitWidth: 28; implicitHeight: 28
                                    radius: Theme.r(ccStM.pressed ? 9 : 14)
                                    scale: ccStM.pressed ? 0.92 : 1.0
                                    color: ccStM.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SecondaryContainer
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Text { anchors.centerIn: parent; text: "󰏖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.m3OnSecondaryContainer }
                                    MouseArea { id: ccStM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { root.closeRequested(); root.openStoreRequested(); } }
                                }
                            }
                        }
                    }
                }

                Flickable {
                    id: seqOverviewFlick
                    anchors.fill: parent
                    readonly property bool isTab: root.controlsTab === "overview"
                    opacity: isTab ? 1.0 : 0.0
                    visible: opacity > 0.01
                    interactive: isTab && contentHeight > height
                    contentWidth: width
                    contentHeight: seqOverviewTab.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    transform: Translate {
                        y: (seqOverviewFlick.isTab || Theme.reducedMotion) ? 0 : 8
                        Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    }
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    M3OverviewTab {
                        id: seqOverviewTab
                        width: parent.width
                        active: root.isOpen && root.panelMode === "controls" && root.controlsTab === "overview"
                        onOpenMonitorRequested: {
                            root.closeRequested();
                            root.openSettingsRequested("monitor");
                        }
                    }
                }

                // Sub-Tab 2: Theme & Wallpaper Switcher (sticky warm loader)
                Loader {
                    id: seqThemesLoader
                    anchors.fill: parent
                    readonly property bool isTab: root.panelMode === "controls" && root.controlsTab === "themes"
                    opacity: isTab ? 1.0 : 0.0
                    visible: opacity > 0.01
                    asynchronous: true
                    active: root._themesTabLoaded
                    source: "ThemeSwitcher.qml"

                    transform: Translate {
                        y: (seqThemesLoader.isTab || Theme.reducedMotion) ? 0 : 8
                        Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    }
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    onLoaded: {
                        if (item) {
                            item.active = Qt.binding(() => root.isOpen && root.panelMode === "controls" && root.controlsTab === "themes");
                            item.openSettingsRequested.connect(page => {
                                root.closeRequested();
                                root.openSettingsRequested(page);
                            });
                        }
                    }
                }

                // Sub-Tab 3: Quick Files Browser (sticky warm loader)
                Loader {
                    id: seqFilesLoader
                    anchors.fill: parent
                    readonly property bool isTab: root.panelMode === "controls" && root.controlsTab === "files"
                    opacity: isTab ? 1.0 : 0.0
                    visible: opacity > 0.01
                    asynchronous: true
                    active: root._filesTabLoaded
                    source: "../files/QuickFilesTab.qml"

                    transform: Translate {
                        y: (seqFilesLoader.isTab || Theme.reducedMotion) ? 0 : 8
                        Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    }
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    onLoaded: {
                        if (item) {
                            item.active = Qt.binding(() => root.isOpen && root.panelMode === "controls" && root.controlsTab === "files");
                            item.openFullManagerRequested.connect(path => {
                                root.closeRequested();
                                root.openFilesRequested(path);
                            });
                        }
                    }
                }
            }
        }
    }

    // ==================== 2. TOP-RIGHT NOTIFICATION & CALENDAR CENTER ====================
    Rectangle {
        id: notifsCard
        readonly property bool cardShown: root.shown && root.panelMode === "notifications"
        readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
        layer.enabled: notifsCard._animating
        layer.smooth: true
        visible: opacity > 0.01
        anchors.top: parent.top
        anchors.topMargin: root.topBarOffset + 8
        anchors.right: parent.right
        anchors.rightMargin: 12
        width: Math.min(720, Math.max(360, root.width - 24))
        height: Math.min(548, Math.max(320, root.height - root.topBarOffset - 24))
        radius: Theme.r(32)
        color: Theme.m3PanelBg
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        opacity: notifsCard.cardShown ? 1.0 : 0.0
        scale: notifsCard.cardShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.95)
        transformOrigin: Item.TopRight

        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: notifsCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: notifsCard.cardShown ? Easing.OutCubic : Easing.InCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: notifsCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: notifsCard.cardShown ? Theme.m3Springy : Easing.InCubic } }

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.fill: parent
            radius: notifsCard.radius
            visible: Theme.showGlassSheen
            z: 0
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.22) }
                GradientStop { position: 0.45; color: "transparent" }
            }
        }

        Rectangle {
            visible: Theme.showNeonAccentBar
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: 2
            width: Math.max(48, Math.round(notifsCard.width * 0.42))
            height: 2
            radius: 1
            color: Theme.m3Primary
            opacity: 0.82
            z: 5
        }

        Loader {
            anchors.fill: parent
            anchors.margins: 14
            asynchronous: true
            active: root._notifsPanelLoaded
            visible: root.panelMode === "notifications"
            source: "NotificationsTab.qml"
            onLoaded: {
                if (item)
                    item.active = Qt.binding(() => root.isOpen && root.panelMode === "notifications");
            }
        }
    }

    // ==================== 3. CENTERED FLOATING M3 LAUNCHER ====================
    Rectangle {
        id: launcherCard
        readonly property bool cardShown: root.shown && root.panelMode === "launcher"
        readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
        layer.enabled: launcherCard._animating
        layer.smooth: true
        visible: opacity > 0.01
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: Math.max(52, root.topBarOffset + 28)
        width: Math.min(780, Math.max(460, root.width - 48))
        height: Math.min(580, Math.max(380, root.height - root.topBarOffset - 56))
        radius: Theme.r(34)
        color: Theme.m3PanelBg
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        opacity: launcherCard.cardShown ? 1.0 : 0.0
        scale: launcherCard.cardShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.95)

        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: launcherCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: launcherCard.cardShown ? Easing.OutCubic : Easing.InCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: launcherCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: launcherCard.cardShown ? Theme.m3Springy : Easing.InCubic } }

        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.fill: parent
            radius: launcherCard.radius
            visible: Theme.showGlassSheen
            z: 0
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.22) }
                GradientStop { position: 0.45; color: "transparent" }
            }
        }

        Rectangle {
            visible: Theme.showNeonAccentBar
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: 2
            width: Math.max(48, Math.round(launcherCard.width * 0.42))
            height: 2
            radius: 1
            color: Theme.m3Primary
            opacity: 0.82
            z: 5
        }

        Loader {
            anchors.fill: parent
            anchors.margins: 14
            asynchronous: true
            active: root._launcherPanelLoaded
            visible: root.panelMode === "launcher"
            source: "AppLauncher.qml"
            onLoaded: {
                if (item) {
                    item.initialMode = Qt.binding(() => root.launcherMode);
                    item.active = Qt.binding(() => root.isOpen && root.panelMode === "launcher");
                    item.closeRequested.connect(root.closeRequested);
                    item.openSettingsRequested.connect(page => {
                        root.closeRequested();
                        root.openSettingsRequested(page);
                    });
                    item.openFilesRequested.connect(path => {
                        root.closeRequested();
                        root.openFilesRequested(path);
                    });
                    item.openKeybindsRequested.connect(() => {
                        root.closeRequested();
                        root.openKeybindsRequested();
                    });
                    item.openCaptureHubRequested.connect(() => {
                        root.closeRequested();
                        root.openCaptureHubRequested();
                    });
                    item.openStoreRequested.connect(() => {
                        root.closeRequested();
                        root.openStoreRequested();
                    });
                }
            }
        }
    }

    // ==================== 4. PASSIVE SEQUOIA TOAST NOTIFICATION & HUD OSD ====================
    Item {
        id: toastContainer
        readonly property bool toastShown: root.shown && root.isPassive
        visible: toastRect.opacity > 0.01 || (root.isOpen && root.isPassive)
        anchors.top: parent.top
        anchors.topMargin: root.topBarOffset + 8
        anchors.right: root.panelMode === "notification" ? parent.right : undefined
        anchors.rightMargin: root.panelMode === "notification" ? 12 : 0
        anchors.horizontalCenter: root.panelMode === "osd" ? parent.horizontalCenter : undefined
        width: root.panelMode === "notification" ? 420 : 320
        height: root.panelMode === "notification"
            ? Math.max(82, Math.min(164, Math.round(osdOverlay.notificationHeight) + 24))
            : 60

        HoverHandler {
            id: toastHover
            onHoveredChanged: {
                if (hovered) {
                    notifHideTimer.stop();
                } else if (root.isOpen && root.panelMode === "notification") {
                    notifHideTimer.restart();
                }
            }
        }

        Rectangle {
            id: toastRect
            anchors.fill: parent
            radius: Theme.r(28)
            color: Theme.m3PanelBg
            border.width: 1
            border.color: (root.panelMode === "notification" && osdOverlay.isUrgent) ? Theme.m3Error : Theme.m3Line
            clip: true

            opacity: toastContainer.toastShown ? 1.0 : 0.0
            scale: toastContainer.toastShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)
            transform: Translate {
                y: (toastContainer.toastShown || Theme.reducedMotion) ? 0 : -10
                Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.shown ? Easing.OutCubic : Easing.InCubic } }
            }
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.shown ? Easing.OutCubic : Easing.InCubic } }
            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: toastContainer.toastShown ? Theme.animNormal : Theme.animFast; easing.type: toastContainer.toastShown ? Theme.m3Springy : Easing.InCubic } }

            Rectangle {
                anchors.fill: parent
                radius: toastRect.radius
                visible: Theme.showGlassSheen
                z: 0
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.22) }
                    GradientStop { position: 0.45; color: "transparent" }
                }
            }

            Rectangle {
                visible: Theme.showNeonAccentBar
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.topMargin: 2
                width: Math.max(40, Math.round(toastRect.width * 0.40))
                height: 2
                radius: 1
                color: (root.panelMode === "notification" && osdOverlay.isUrgent) ? Theme.m3Error : Theme.m3Primary
                opacity: 0.85
                z: 5
            }

            OsdOverlay {
                id: osdOverlay
                anchors.fill: parent
                anchors.margins: 10
                mode: root.panelMode === "notification" ? "notification" : "osd"
                active: root.isPassive && root.isOpen
                onDismissRequested: root.closeRequested()
            }
        }
    }
}
