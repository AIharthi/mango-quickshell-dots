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
    property string panelMode: ""               // "left" | "center" | "controls" | "notifications" | "launcher" | "osd" | "notification"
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
    signal openNotificationsRequested()
    signal switchControlsTab(string tab)
    signal togglePowerMenuRequested()

    property bool _entered: false
    property bool _closing: false
    readonly property bool shown: root.isOpen && root._entered
    readonly property bool isPassive: root.panelMode === "osd" || root.panelMode === "notification"
    readonly property int topBarOffset: ShellState.splitTopMargin + ShellState.splitBarHeight

    // Sticky warm loaders for sub-views while SplitHub stays loaded (0ms switches)
    property bool _leftPanelLoaded: false
    property bool _centerPanelLoaded: false
    property bool _controlsMainLoaded: false
    property bool _themesTabLoaded: false
    property bool _filesTabLoaded: false
    property bool _notifsPanelLoaded: false
    property bool _launcherPanelLoaded: false

    function _syncWarmPanels(): void {
        if (!root.isOpen && root.panelMode.length === 0)
            return;
        if (root.panelMode === "left") {
            root._leftPanelLoaded = true;
        } else if (root.panelMode === "center") {
            root._centerPanelLoaded = true;
        } else if (root.panelMode === "controls") {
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

    readonly property bool _needsTags: root.isOpen && (
        root.panelMode === "left" || (root.panelMode === "controls" && root.controlsTab === "controls")
    )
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
    WlrLayershell.namespace: "quickshell-split-hub"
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

    // ==================== 1. LEFT POD POPOVER: DYNISLAND SYSTEM RINGS & SPACES ====================
    Rectangle {
        id: leftCard
        readonly property bool cardShown: root.shown && root.panelMode === "left"
        readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
        layer.enabled: leftCard._animating
        layer.smooth: true
        visible: opacity > 0.01
        anchors.top: parent.top
        anchors.topMargin: root.topBarOffset + 8
        anchors.left: parent.left
        anchors.leftMargin: ShellState.splitSideMargin
        width: Math.min(420, Math.max(300, root.width - ShellState.splitSideMargin * 2))
        height: Math.min(Math.max(220, root.height - root.topBarOffset - 24), leftHubCol.implicitHeight + 28)
        radius: Theme.r(30)
        color: Theme.m3PanelBg
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        opacity: leftCard.cardShown ? 1.0 : 0.0
        scale: leftCard.cardShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.95)
        transformOrigin: Item.TopLeft

        Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: leftCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: leftCard.cardShown ? Easing.OutCubic : Easing.InCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: leftCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: leftCard.cardShown ? Theme.m3Springy : Easing.InCubic } }

        MouseArea { anchors.fill: parent }

        ColumnLayout {
            id: leftHubCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 14
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    implicitWidth: 32; implicitHeight: 32; radius: Theme.r(16)
                    color: Theme.m3PrimaryContainer
                    Text { anchors.centerIn: parent; text: "󰕰"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(15); color: Theme.m3OnPrimaryContainer }
                }

                Text { Layout.fillWidth: true; text: "Spaces & System"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(14); font.weight: Font.DemiBold; color: Theme.m3Ink }

                Rectangle {
                    implicitHeight: 28
                    implicitWidth: lhLayTxt.implicitWidth + 16
                    radius: Theme.r(lhLayMouse.pressed ? 9 : 14)
                    scale: lhLayMouse.pressed ? 0.94 : 1.0
                    color: lhLayMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SecondaryContainer
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Text { id: lhLayTxt; anchors.centerIn: parent; text: "Layout: " + MangoState.layoutForScreen(root.screenName); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.m3OnSecondaryContainer }
                    MouseArea { id: lhLayMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Quickshell.execDetached(["mmsg", "dispatch", "switch_layout"]) }
                }
            }

            // DarkShadowShell DynIsland System 3 WavyArc Gauges (clickable -> Settings Monitor)
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Repeater {
                    model: [
                        { label: "CPU", val: Math.round(SystemTelemetry.cpuPercent), ratio: SystemTelemetry.cpuPercent / 100.0 },
                        { label: "RAM", val: Math.round(SystemTelemetry.memPercent), ratio: SystemTelemetry.memPercent / 100.0 },
                        { label: DeviceCaps.hasBattery ? "Battery" : "Disk", val: DeviceCaps.hasBattery ? DeviceCaps.batteryPercent : Math.round(SystemTelemetry.diskPercent), ratio: (DeviceCaps.hasBattery ? DeviceCaps.batteryPercent : SystemTelemetry.diskPercent) / 100.0 }
                    ]

                    delegate: Rectangle {
                        id: gItem
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        implicitHeight: 112
                        radius: Theme.r(gItemMouse.pressed ? 16 : 22)
                        color: gItemMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        scale: gItemMouse.pressed ? 0.96 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        MouseArea {
                            id: gItemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.closeRequested();
                                root.openSettingsRequested("monitor");
                            }
                        }

                        Item {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 10
                            width: 72
                            height: 72

                            M3WavyArc {
                                anchors.fill: parent
                                value: gItem.modelData.ratio
                                moving: root.isOpen && root.panelMode === "left"
                                wavy: ShellState.m3WavyProgress && !Theme.isSimple
                                thick: 3.5
                                color: Theme.m3Primary
                                track: Theme.m3Track
                            }

                            Text {
                                anchors.centerIn: parent
                                text: gItem.modelData.val + "%"
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                                color: Theme.m3Ink
                            }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 8
                            text: gItem.modelData.label
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                            color: Theme.m3InkDim
                        }
                    }
                }
            }

            // Focused Window Readout
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: fwRow.implicitHeight + 16
                radius: Theme.r(20)
                color: Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line

                RowLayout {
                    id: fwRow
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 10

                    Text { text: "󰖯"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(15); color: Theme.m3Primary }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Text { Layout.fillWidth: true; elide: Text.ElideRight; text: MangoState.activeAppName.length > 0 ? MangoState.activeAppName : "Desktop"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(12); font.weight: Font.DemiBold; color: Theme.m3Ink }
                        Text { Layout.fillWidth: true; elide: Text.ElideRight; text: MangoState.activeWindowTitle.length > 0 ? MangoState.activeWindowTitle : ("Workspace " + MangoState.activeTagForScreen(root.screenName) + " ready"); font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.m3InkDim }
                    }
                }
            }

            // Interactive 3x3 M3 Spaces Grid
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: wsGrid.implicitHeight + 18
                radius: Theme.r(22)
                color: Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line

                GridLayout {
                    id: wsGrid
                    anchors.fill: parent
                    anchors.margins: 9
                    columns: 3
                    rowSpacing: 7
                    columnSpacing: 7

                    Repeater {
                        model: MangoState.tagsForScreen(root.screenName)

                        delegate: Rectangle {
                            id: lgTag
                            required property var modelData
                            readonly property bool isActive: lgTag.modelData.is_active
                            readonly property bool isUrgent: lgTag.modelData.is_urgent
                            readonly property bool isOccupied: lgTag.modelData.client_count > 0

                            Layout.fillWidth: true
                            implicitHeight: 36
                            radius: Theme.r(lgTagMouse.pressed ? 10 : (lgTag.isActive ? 18 : 12))
                            scale: lgTagMouse.pressed ? 0.94 : 1.0
                            color: {
                                if (lgTag.isUrgent) return Theme.m3Error;
                                if (lgTag.isActive) return Theme.m3Primary;
                                if (lgTag.isOccupied) return Theme.m3SecondaryContainer;
                                return lgTagMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh;
                            }

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    text: {
                                        const custom = ShellState.workspaceNameFor(lgTag.modelData.index);
                                        return custom.length > 0 ? (lgTag.modelData.index + " " + custom) : ("Space " + lgTag.modelData.index);
                                    }
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: lgTag.isActive ? Font.Bold : Font.Medium
                                    color: lgTag.isUrgent ? Theme.m3OnErrorContainer : (lgTag.isActive ? Theme.m3OnPrimary : (lgTag.isOccupied ? Theme.m3OnSecondaryContainer : Theme.m3Ink))
                                }
                                Text {
                                    visible: lgTag.modelData.client_count > 0
                                    text: String(lgTag.modelData.client_count)
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Bold
                                    color: lgTag.isActive ? Theme.m3OnPrimary : Theme.m3Primary
                                }
                            }

                            MouseArea {
                                id: lgTagMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Quickshell.execDetached(["mmsg", "dispatch", "view," + lgTag.modelData.index + ",0"])
                            }
                        }
                    }
                }
            }

            // Quick Actions 2x3 M3 Tiles
            GridLayout {
                Layout.fillWidth: true
                columns: 3
                rowSpacing: 8
                columnSpacing: 8

                Repeater {
                    model: [
                        { id: "launcher", icon: "󰍉", label: "Spotlight" },
                        { id: "windows",  icon: "󰖯", label: "Windows" },
                        { id: "files",    icon: "󰉋", label: "Files" },
                        { id: "store",    icon: "󰏖", label: "App Store" },
                        { id: "captures", icon: "󰹑", label: "Captures" },
                        { id: "debloat",  icon: "󰃢", label: "Debloater" }
                    ]

                    delegate: Rectangle {
                        id: qaTile
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 50
                        radius: Theme.r(qaMouse.pressed ? 12 : 20)
                        scale: qaMouse.pressed ? 0.95 : 1.0
                        color: qaMouse.containsMouse ? Theme.m3SecondaryContainer : Theme.m3SurfaceC

                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 2
                            Text { Layout.alignment: Qt.AlignHCenter; text: qaTile.modelData.icon; font.family: Theme.iconFont; font.pixelSize: Theme.fs(15); color: Theme.m3Primary }
                            Text { Layout.alignment: Qt.AlignHCenter; text: qaTile.modelData.label; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Medium; color: Theme.m3Ink }
                        }

                        MouseArea {
                            id: qaMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const aid = qaTile.modelData.id;
                                root.closeRequested();
                                if (aid === "launcher") Quickshell.execDetached(["qs", "ipc", "call", "island", "toggleLauncher"]);
                                else if (aid === "windows") Quickshell.execDetached(["qs", "ipc", "call", "island", "toggleWindowSwitcher"]);
                                else if (aid === "files") root.openFilesRequested("");
                                else if (aid === "store") root.openStoreRequested();
                                else if (aid === "captures") root.openCaptureHubRequested();
                                else if (aid === "debloat") root.openSettingsRequested("debloat");
                            }
                        }
                    }
                }
            }

            // Footer: Split Settings + Keybinds + Power
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                M3Btn {
                    Layout.fillWidth: true
                    icon: "󰒓"
                    text: "Split Settings"
                    onClicked: { root.closeRequested(); root.openSettingsRequested("split"); }
                }

                M3Btn {
                    implicitWidth: 44
                    icon: "󰌌"
                    onClicked: { root.closeRequested(); root.openKeybindsRequested(); }
                }

                M3Btn {
                    implicitWidth: 44
                    variant: "danger"
                    icon: "󰐥"
                    onClicked: { root.closeRequested(); Quickshell.execDetached(["qs", "ipc", "call", "island", "togglePowerOverlay"]); }
                }
            }
        }
    }

    // ==================== 2. CENTER POD POPOVER: MEDIA, FOCUS TIMER & AGENDA ====================
    Rectangle {
        id: centerCard
        readonly property bool cardShown: root.shown && root.panelMode === "center"
        readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
        layer.enabled: centerCard._animating
        layer.smooth: true
        visible: opacity > 0.01
        anchors.top: parent.top
        anchors.topMargin: root.topBarOffset + 8
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(472, Math.max(360, root.width - ShellState.splitSideMargin * 2))
        height: Math.min(Math.max(220, root.height - root.topBarOffset - 24), centerHubCol.implicitHeight + 28)
        radius: Theme.r(30)
        color: Theme.m3PanelBg
        border.width: 1
        border.color: Theme.m3Line
        clip: true

        opacity: centerCard.cardShown ? 1.0 : 0.0
        scale: centerCard.cardShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.95)
        transformOrigin: Item.Top

        Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: centerCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: centerCard.cardShown ? Easing.OutCubic : Easing.InCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: centerCard.cardShown ? Theme.animNormal : Theme.animFast; easing.type: centerCard.cardShown ? Theme.m3Springy : Easing.InCubic } }

        MouseArea { anchors.fill: parent }

        ColumnLayout {
            id: centerHubCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 14
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    implicitWidth: 32; implicitHeight: 32; radius: Theme.r(16)
                    color: Theme.m3PrimaryContainer
                    Text { anchors.centerIn: parent; text: "󰓇"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.m3OnPrimaryContainer }
                }

                Text { Layout.fillWidth: true; text: "Media, Focus & Agenda"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(14); font.weight: Font.DemiBold; color: Theme.m3Ink }

                M3Btn {
                    compact: true
                    icon: "󰂚"
                    text: "Calendar"
                    onClicked: root.openNotificationsRequested()
                }
            }

            // Now Playing Media Card
            Loader {
                Layout.fillWidth: true
                Layout.preferredHeight: item ? Math.max(158, Math.ceil(item.implicitHeight)) : 162
                active: root._centerPanelLoaded
                visible: root.panelMode === "center"
                source: "MediaCard.qml"
                onLoaded: {
                    if (item) {
                        item.player = Qt.binding(() => root.player);
                        item.active = Qt.binding(() => root.isOpen && root.panelMode === "center");
                    }
                }
            }

            // Audio Output Device Switcher
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 38
                radius: Theme.r(chSinkMouse.pressed ? 12 : 19)
                color: chSinkMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line
                scale: chSinkMouse.pressed ? 0.98 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 8
                    Text { text: "󰋋"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.m3Primary }
                    Text { Layout.fillWidth: true; elide: Text.ElideRight; text: MangoState.defaultSinkLabel; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); font.weight: Font.DemiBold; color: Theme.m3Ink }
                    Rectangle {
                        implicitHeight: 22
                        implicitWidth: cycleSinkLbl.implicitWidth + 12
                        radius: Theme.r(11)
                        color: Theme.m3SecondaryContainer
                        Text { id: cycleSinkLbl; anchors.centerIn: parent; text: "Cycle"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.m3OnSecondaryContainer }
                    }
                }

                MouseArea {
                    id: chSinkMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton) {
                            Qt.callLater(() => {
                                root.closeRequested();
                                root.openSettingsRequested("audio");
                            });
                        } else {
                            MangoState.cycleAudioSink();
                        }
                    }
                }
            }

            // Focus Timer & Stopwatch Card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: ftCol.implicitHeight + 20
                radius: Theme.r(24)
                color: Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line

                ColumnLayout {
                    id: ftCol
                    anchors.fill: parent
                    anchors.margins: 11
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text { text: "󰔛"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.m3Primary }
                        Text { text: "Focus Timer"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); font.weight: Font.DemiBold; color: Theme.m3Ink }
                        Item { Layout.fillWidth: true }
                        Text { text: ShellState.formatTimer(ShellState.timerRemainingSec); font.family: Theme.monoFont; font.pixelSize: Theme.fs(13); font.weight: Font.Bold; color: ShellState.timerActive ? Theme.m3Primary : Theme.m3Ink }

                        Rectangle {
                            implicitWidth: ftGoTxt.implicitWidth + 16
                            implicitHeight: 26
                            radius: Theme.r(ftGoMouse.pressed ? 8 : 13)
                            scale: ftGoMouse.pressed ? 0.93 : 1.0
                            color: ShellState.timerActive ? Theme.m3SecondaryContainer : Theme.m3Primary
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { id: ftGoTxt; anchors.centerIn: parent; text: ShellState.timerActive ? "Pause" : "Start"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: ShellState.timerActive ? Theme.m3OnSecondaryContainer : Theme.m3OnPrimary }
                            MouseArea { id: ftGoMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.toggleTimer() }
                        }

                        Rectangle {
                            implicitWidth: ftRstTxt.implicitWidth + 12
                            implicitHeight: 26
                            radius: Theme.r(ftRstMouse.pressed ? 8 : 13)
                            scale: ftRstMouse.pressed ? 0.93 : 1.0
                            color: ftRstMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { id: ftRstTxt; anchors.centerIn: parent; text: "Reset"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Medium; color: Theme.m3InkDim }
                            MouseArea { id: ftRstMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.resetTimer(ShellState.timerDurationSec) }
                        }

                        Repeater {
                            model: [5, 15, 25]
                            delegate: Rectangle {
                                id: ftMinChip
                                required property int modelData
                                implicitWidth: 32; implicitHeight: 26
                                radius: Theme.r(ftMinMouse.pressed ? 8 : 13)
                                scale: ftMinMouse.pressed ? 0.93 : 1.0
                                color: ftMinMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Text { anchors.centerIn: parent; text: ftMinChip.modelData + "m"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Medium; color: Theme.m3Ink }
                                MouseArea { id: ftMinMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.resetTimer(ftMinChip.modelData * 60) }
                            }
                        }
                    }

                    M3WavyLine {
                        Layout.fillWidth: true
                        implicitHeight: 12
                        value: ShellState.timerDurationSec > 0
                            ? Math.max(0.0, Math.min(1.0, (ShellState.timerDurationSec - ShellState.timerRemainingSec) / ShellState.timerDurationSec))
                            : 0.0
                        moving: ShellState.timerActive && root.isOpen && root.panelMode === "center"
                        handle: false
                        color: Theme.m3Primary
                        track: Theme.m3Track
                    }

                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.m3Line }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text { text: "󱎫"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.m3Primary }
                        Text { text: "Stopwatch"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); font.weight: Font.DemiBold; color: Theme.m3Ink }
                        Item { Layout.fillWidth: true }
                        Text { text: ShellState.formatTimer(ShellState.stopwatchElapsedSec); font.family: Theme.monoFont; font.pixelSize: Theme.fs(13); font.weight: Font.Bold; color: ShellState.stopwatchActive ? Theme.m3Primary : Theme.m3Ink }

                        Rectangle {
                            implicitWidth: swGoTxt.implicitWidth + 16
                            implicitHeight: 26
                            radius: Theme.r(swGoMouse.pressed ? 8 : 13)
                            scale: swGoMouse.pressed ? 0.93 : 1.0
                            color: ShellState.stopwatchActive ? Theme.m3Primary : Theme.m3SurfaceHigh
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { id: swGoTxt; anchors.centerIn: parent; text: ShellState.stopwatchActive ? "Stop" : "Run"; font.family: Theme.fontFamily; font.pixelSize: 10; font.weight: Font.Bold; color: ShellState.stopwatchActive ? Theme.m3OnPrimary : Theme.m3Ink }
                            MouseArea { id: swGoMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.toggleStopwatch() }
                        }

                        Rectangle {
                            implicitWidth: swLapTxt.implicitWidth + 14
                            implicitHeight: 26
                            visible: ShellState.stopwatchActive || ShellState.stopwatchElapsedSec > 0
                            radius: Theme.r(swLapMouse.pressed ? 8 : 13)
                            scale: swLapMouse.pressed ? 0.93 : 1.0
                            color: swLapMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SecondaryContainer
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { id: swLapTxt; anchors.centerIn: parent; text: "Lap"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.DemiBold; color: Theme.m3OnSecondaryContainer }
                            MouseArea { id: swLapMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.addStopwatchLap() }
                        }

                        Rectangle {
                            implicitWidth: swRstTxt.implicitWidth + 14
                            implicitHeight: 26
                            radius: Theme.r(swRstMouse.pressed ? 8 : 13)
                            scale: swRstMouse.pressed ? 0.93 : 1.0
                            color: swRstMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { id: swRstTxt; anchors.centerIn: parent; text: "Reset"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Medium; color: Theme.m3InkDim }
                            MouseArea { id: swRstMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.resetStopwatch() }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: ShellState.stopwatchLaps.length > 0
                        elide: Text.ElideRight
                        text: {
                            if (ShellState.stopwatchLaps.length === 0)
                                return "";
                            const latest = ShellState.stopwatchLaps[0];
                            return "Lap " + ShellState.stopwatchLaps.length + ": " + latest.text + " (" + latest.splitText + ")";
                        }
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(9)
                        color: Theme.m3InkDim
                    }
                }
            }

            // Compact Weather + Agenda Footer
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 38
                radius: Theme.r(19)
                color: Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 8
                    Text { text: ShellState.weatherAvailable ? ShellState.weatherIcon : "󰖐"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.m3Primary }
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: ShellState.weatherAvailable
                            ? (ShellState.weatherTemp + " · " + ShellState.weatherCondition + (ShellState.weatherCity ? (" (" + ShellState.weatherCity + ")") : ""))
                            : "Weather & Calendar ready in Notification Center"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.m3InkDim
                    }
                    Text {
                        text: ShellState.unreadCount > 0 ? (ShellState.unreadCount + " unread") : "0 unread"
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(9)
                        font.weight: Font.Bold
                        color: ShellState.unreadCount > 0 ? Theme.m3Primary : Theme.m3InkDim
                    }
                }
            }
        }
    }

    // ==================== 3. DARKSHADOWSHELL CONTROL CENTER DRAWER ====================
    Rectangle {
        id: controlsCard
        readonly property bool cardShown: root.shown && root.panelMode === "controls"
        readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
        layer.enabled: controlsCard._animating
        layer.smooth: true
        readonly property bool isMediaStyle: ShellState.splitHubStyle === "media"
        visible: opacity > 0.01
        anchors.top: parent.top
        anchors.topMargin: root.topBarOffset + 8
        anchors.right: parent.right
        anchors.rightMargin: ShellState.splitSideMargin
        readonly property int targetControlsWidth: root.controlsTab === "files"
            ? 680
            : (root.controlsTab === "themes" ? 560 : 456)
        readonly property int maxDrawerH: Math.max(260, root.height - root.topBarOffset - 22)
        readonly property int tabViewportH: Math.min(500, Math.max(280, root.height - root.topBarOffset - 96))
        width: Math.min(Math.max(360, root.width - ShellState.splitSideMargin * 2), targetControlsWidth)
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

        ColumnLayout {
            id: controlsCol
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 14
            spacing: 12

            // DarkShadowShell ControlCenter Header: Close button, 4 Pill Tabs, Settings & Power
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    implicitWidth: 34; implicitHeight: 34
                    radius: Theme.r(ccClsMouse.pressed ? 10 : 17)
                    scale: ccClsMouse.pressed ? 0.92 : 1.0
                    color: ccClsMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                    MouseArea { id: ccClsMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.closeRequested() }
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
                            id: ccTab
                            required property var modelData
                            readonly property bool active: root.controlsTab === ccTab.modelData.id
                            implicitHeight: 34
                            implicitWidth: ccTabTxt.implicitWidth + 18
                            radius: Theme.r(ccTabMouse.pressed ? 11 : 17)
                            scale: ccTabMouse.pressed ? 0.94 : 1.0
                            color: ccTab.active
                                ? Theme.m3Primary
                                : (ccTabMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: ccTabTxt
                                anchors.centerIn: parent
                                text: ccTab.modelData.label
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                                color: ccTab.active ? Theme.m3OnPrimary : Theme.m3Ink
                            }

                            MouseArea {
                                id: ccTabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.switchControlsTab(ccTab.modelData.id)
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: 34; implicitHeight: 34
                    radius: Theme.r(ccGearMouse.pressed ? 10 : 17)
                    scale: ccGearMouse.pressed ? 0.92 : 1.0
                    color: ccGearMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Text { anchors.centerIn: parent; text: "󰒓"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                    MouseArea { id: ccGearMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openSettingsRequested("split") }
                }

                Rectangle {
                    implicitWidth: 34; implicitHeight: 34
                    radius: Theme.r(ccPwrMouse.pressed ? 10 : 17)
                    scale: ccPwrMouse.pressed ? 0.92 : 1.0
                    color: root.powerMenuOpen ? Theme.m3ErrorContainer : (ccPwrMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Text { anchors.centerIn: parent; text: "󰐥"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: root.powerMenuOpen ? Theme.m3OnErrorContainer : Theme.m3Error }
                    MouseArea { id: ccPwrMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.togglePowerMenuRequested() }
                }
            }

            Item {
                id: splitPowerSlot
                Layout.fillWidth: true
                Layout.preferredHeight: root.powerMenuOpen ? 40 : 0
                opacity: root.powerMenuOpen ? 1.0 : 0.0
                visible: opacity > 0.01
                clip: true

                Behavior on Layout.preferredHeight { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Loader {
                    anchors.fill: parent
                    active: root.powerMenuOpen || splitPowerSlot.opacity > 0.01
                    source: "PowerMenu.qml"
                    onLoaded: {
                        if (item)
                            item.actionTriggered.connect(root.closeRequested);
                    }
                }
            }

            Item {
                id: spControlsStack
                Layout.fillWidth: true
                readonly property int availH: Math.max(200, controlsCard.maxDrawerH - (root.powerMenuOpen ? 124 : 76))
                Layout.preferredHeight: {
                    if (root.controlsTab === "controls")
                        return Math.min(controlsInnerCol.implicitHeight, availH);
                    if (root.controlsTab === "overview")
                        return Math.min(overviewTab.implicitHeight, availH);
                    return controlsCard.tabViewportH;
                }
                clip: true

                Behavior on Layout.preferredHeight { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }

                // Sub-Tab 1: Control Center (Sliders + Wide Tiles + 4-col M3 Tiles + Music Card + Spaces Strip)
                Flickable {
                    id: spControlsFlick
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
                        y: (spControlsFlick.isTab || Theme.reducedMotion) ? 0 : 8
                        Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    }
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    ColumnLayout {
                        id: controlsInnerCol
                        width: parent.width
                        spacing: 10

                        // Dedicated Media-First Hub Header (when splitHubStyle === "media")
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

                        // Compact WavyArc Telemetry Rings Row (when splitHubStyle === "media")
                        Rectangle {
                            Layout.fillWidth: true
                            visible: controlsCard.isMediaStyle
                            implicitHeight: 92
                            radius: Theme.r(24)
                            color: spMediaRingsMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                            border.width: 1
                            border.color: Theme.m3Line
                            scale: spMediaRingsMouse.pressed ? 0.985 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            MouseArea {
                                id: spMediaRingsMouse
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
                                        id: spMRing
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Item {
                                            Layout.alignment: Qt.AlignHCenter
                                            implicitWidth: 52
                                            implicitHeight: 52

                                            M3WavyArc {
                                                anchors.fill: parent
                                                value: Math.max(0.0, Math.min(1.0, spMRing.modelData.pct / 100.0))
                                                moving: root.isOpen && controlsCard.isMediaStyle && root.panelMode === "controls" && root.controlsTab === "controls"
                                                wavy: ShellState.m3WavyProgress && !Theme.isSimple
                                                thick: 3.0
                                                color: spMRing.modelData.hot ? Theme.m3Error : Theme.m3Primary
                                                track: Theme.m3Track
                                            }

                                            Text {
                                                anchors.centerIn: parent
                                                text: spMRing.modelData.val
                                                font.family: Theme.monoFont
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: Font.Bold
                                                color: Theme.m3Ink
                                            }
                                        }

                                        Text {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: spMRing.modelData.label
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
                                && ShellState.splitHubStyle === "controlcenter"
                            Layout.preferredHeight: showMedia ? (item ? Math.max(158, Math.ceil(item.implicitHeight)) : 162) : 0
                            active: root._controlsMainLoaded && ShellState.splitHubStyle === "controlcenter"
                            visible: showMedia
                            source: "MediaCard.qml"
                            onLoaded: {
                                if (item) {
                                    item.player = Qt.binding(() => root.player);
                                    item.active = Qt.binding(() => root.isOpen && root.panelMode === "controls" && root.controlsTab === "controls");
                                }
                            }
                        }

                        // Compact Workspaces + Store Strip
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
                                            id: spCcTag
                                            required property var modelData
                                            readonly property bool isActive: spCcTag.modelData.is_active
                                            readonly property bool isUrgent: spCcTag.modelData.is_urgent
                                            readonly property bool isOccupied: spCcTag.modelData.client_count > 0

                                            Layout.fillWidth: true
                                            implicitHeight: 26
                                            radius: Theme.r(spCcTagMouse.pressed ? 8 : (spCcTag.isActive ? 13 : 9))
                                            scale: spCcTagMouse.pressed ? 0.92 : 1.0
                                            color: {
                                                if (spCcTag.isUrgent) return Theme.m3Error;
                                                if (spCcTag.isActive) return Theme.m3Primary;
                                                if (spCcTagMouse.containsMouse) return Theme.m3SurfaceHighest;
                                                return spCcTag.isOccupied ? Theme.m3SecondaryContainer : "transparent";
                                            }
                                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                            Text {
                                                anchors.centerIn: parent
                                                text: spCcTag.modelData.index
                                                font.family: Theme.monoFont
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: spCcTag.isActive ? Font.Bold : Font.Medium
                                                color: spCcTag.isUrgent ? Theme.m3OnErrorContainer : (spCcTag.isActive ? Theme.m3OnPrimary : (spCcTag.isOccupied ? Theme.m3OnSecondaryContainer : Theme.m3InkDim))
                                            }

                                            MouseArea {
                                                id: spCcTagMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: Quickshell.execDetached(["mmsg", "dispatch", "view," + spCcTag.modelData.index + ",0"])
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    implicitWidth: 28; implicitHeight: 28
                                    radius: Theme.r(spCcStoreM.pressed ? 9 : 14)
                                    scale: spCcStoreM.pressed ? 0.92 : 1.0
                                    color: spCcStoreM.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SecondaryContainer
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Text { anchors.centerIn: parent; text: "󰏖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.m3OnSecondaryContainer }
                                    MouseArea { id: spCcStoreM; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openStoreRequested() }
                                }
                            }
                        }
                    }
                }

                // Sub-Tab 2: DarkShadowShell Overview (Hero Clock + Calendar + 3 M3Blob Gauges)
                Flickable {
                    id: spOverviewFlick
                    anchors.fill: parent
                    readonly property bool isTab: root.controlsTab === "overview"
                    opacity: isTab ? 1.0 : 0.0
                    visible: opacity > 0.01
                    interactive: isTab && contentHeight > height
                    contentWidth: width
                    contentHeight: overviewTab.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    transform: Translate {
                        y: (spOverviewFlick.isTab || Theme.reducedMotion) ? 0 : 8
                        Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    }
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    M3OverviewTab {
                        id: overviewTab
                        width: parent.width
                        active: root.isOpen && root.panelMode === "controls" && root.controlsTab === "overview"
                        onOpenMonitorRequested: {
                            root.closeRequested();
                            root.openSettingsRequested("monitor");
                        }
                    }
                }

                Loader {
                    id: spThemesLoader
                    anchors.fill: parent
                    readonly property bool isTab: root.panelMode === "controls" && root.controlsTab === "themes"
                    opacity: isTab ? 1.0 : 0.0
                    visible: opacity > 0.01
                    asynchronous: true
                    active: root._themesTabLoaded
                    source: "ThemeSwitcher.qml"

                    transform: Translate {
                        y: (spThemesLoader.isTab || Theme.reducedMotion) ? 0 : 8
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

                Loader {
                    id: spFilesLoader
                    anchors.fill: parent
                    readonly property bool isTab: root.panelMode === "controls" && root.controlsTab === "files"
                    opacity: isTab ? 1.0 : 0.0
                    visible: opacity > 0.01
                    asynchronous: true
                    active: root._filesTabLoaded
                    source: "../files/QuickFilesTab.qml"

                    transform: Translate {
                        y: (spFilesLoader.isTab || Theme.reducedMotion) ? 0 : 8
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

    // ==================== 4. TOP-RIGHT NOTIFICATION & CALENDAR CENTER ====================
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
        anchors.rightMargin: ShellState.splitSideMargin
        width: Math.min(720, Math.max(360, root.width - ShellState.splitSideMargin * 2))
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

    // ==================== 5. CENTERED FLOATING M3 LAUNCHER ====================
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

    // ==================== 6. PASSIVE TOAST NOTIFICATION & HUD OSD ====================
    Item {
        id: toastContainer
        readonly property bool toastShown: root.shown && root.isPassive
        visible: toastRect.opacity > 0.01 || (root.isOpen && root.isPassive)
        anchors.top: parent.top
        anchors.topMargin: root.topBarOffset + 8
        anchors.right: root.panelMode === "notification" ? parent.right : undefined
        anchors.rightMargin: root.panelMode === "notification" ? ShellState.splitSideMargin : 0
        anchors.horizontalCenter: root.panelMode === "osd" ? parent.horizontalCenter : undefined
        width: root.panelMode === "notification" ? 420 : 320
        height: root.panelMode === "notification"
            ? Math.max(82, Math.min(164, Math.round(osdOverlay.notificationHeight) + 24))
            : 60

        HoverHandler {
            id: toastHover
            onHoveredChanged: {
                if (hovered)
                    notifHideTimer.stop();
                else if (root.isOpen && root.panelMode === "notification")
                    notifHideTimer.restart();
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
