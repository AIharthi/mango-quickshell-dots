pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import ".."
import "../m3"

PanelWindow {
    id: root

    property bool isOpen: false
    property bool _entered: false
    property bool _closing: false
    readonly property bool shown: root.isOpen && root._entered

    property string query: ""
    property string kindFilter: "all"       // "all" | "screenshot" | "recording"
    property string sortOrder: "newest"     // "newest" | "oldest" | "largest"
    property int selectedIndex: 0
    property var allItems: []
    property int screenshotCount: 0
    property int recordingCount: 0
    property string totalSizeLabel: "0 B"
    property string screenshotDir: "~/Pictures/Screenshots"
    property string recordingDir: "~/Videos/Recordings"
    property bool loading: false
    property string errorMessage: ""
    property string statusBanner: ""
    property string copiedName: ""
    property var previewItem: null
    property var _lastPreviewItem: null

    signal closeRequested()
    signal openFilesRequested(string path)
    signal openSnipRequested(string kind, string mode)
    signal openStoreRequested()

    visible: root.isOpen || root._closing
    color: "transparent"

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

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-captures"
    WlrLayershell.keyboardFocus: root.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function fileUrl(path: string): string {
        if (!path || path.length === 0)
            return "";
        return "file://" + encodeURI(path).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }

    function refresh(): void {
        if (listProc.running)
            return;
        root.loading = true;
        root.errorMessage = "";
        listProc.running = true;
    }

    function showStatus(msg: string): void {
        root.statusBanner = msg;
        statusClearTimer.restart();
    }

    function triggerCapture(flag: string): void {
        root.closeRequested();
        Quickshell.execDetached([
            "sh", "-c",
            "sleep 0.22 && exec \"$1\" \"$2\"",
            "_", Quickshell.shellPath("scripts/screenshot.sh"), flag
        ]);
    }

    function toggleRecord(): void {
        if (ShellState.recordingActive) {
            Quickshell.execDetached([Quickshell.shellPath("scripts/record-screen.sh"), "stop"]);
            refreshAfterActionTimer.restart();
        } else {
            root.openSnipRequested("video", "area");
        }
    }

    function openCaptureItem(item: var): void {
        if (!item)
            return;
        if (item.kind !== "screenshot" && item.path) {
            root.closeRequested();
            Quickshell.execDetached(["qs", "ipc", "call", "island", "openPlayer", String(item.path)]);
            return;
        }
        Quickshell.execDetached([
            Quickshell.shellPath("scripts/run-bin.sh"),
            "aurora-backend", "captures", "open", String(item.kind || "screenshot"), String(item.name || "")
        ]);
    }

    function showPreview(item: var): void {
        if (!item)
            return;
        if (item.kind === "screenshot") {
            root._lastPreviewItem = item;
            root.previewItem = item;
        } else {
            root.openCaptureItem(item);
        }
    }

    function stepPreview(delta: int): void {
        if (!root.previewItem)
            return;
        const shots = root.filteredItems.filter(it => it && it.kind === "screenshot");
        if (shots.length === 0)
            return;
        const curName = String(root.previewItem.name || "");
        let idx = -1;
        for (let i = 0; i < shots.length; i++) {
            if (String(shots[i].name || "") === curName) {
                idx = i;
                break;
            }
        }
        const nextIdx = idx < 0 ? 0 : (idx + delta + shots.length) % shots.length;
        root._lastPreviewItem = shots[nextIdx];
        root.previewItem = shots[nextIdx];
    }

    function copyCapturePath(item: var): void {
        if (!item || !item.path)
            return;
        const p = String(item.path);
        Quickshell.clipboardText = p;
        if (DeviceCaps.hasClipboard)
            Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy -n --type text/plain", "_", p]);
        root.showStatus("Copied path: " + String(item.name || p));
    }

    function cycleSort(): void {
        const order = ["newest", "oldest", "largest"];
        const idx = order.indexOf(root.sortOrder);
        root.sortOrder = order[(idx + 1) % order.length];
        root.selectedIndex = 0;
    }

    function cycleDelay(): void {
        const cur = ShellState.screenshotDelay;
        const next = cur < 3 ? 3 : (cur < 5 ? 5 : (cur < 10 ? 10 : 0));
        ShellState.setPref("screenshotDelay", next);
    }

    function copyCapture(item: var): void {
        if (!item || actionProc.running)
            return;
        root._pendingAction = "copy";
        root._pendingName = String(item.name || "");
        actionProc.command = [
            Quickshell.shellPath("scripts/run-bin.sh"),
            "aurora-backend", "captures", "copy", String(item.kind || "screenshot"), String(item.name || "")
        ];
        actionProc.running = true;
    }

    function trashCapture(item: var): void {
        if (!item || actionProc.running)
            return;
        root._pendingAction = "trash";
        root._pendingName = String(item.name || "");
        actionProc.command = [
            Quickshell.shellPath("scripts/run-bin.sh"),
            "aurora-backend", "captures", "trash", String(item.kind || "screenshot"), String(item.name || "")
        ];
        actionProc.running = true;
    }

    function annotateCapture(item: var): void {
        if (!item || item.kind !== "screenshot")
            return;
        const p = String(item.path || "");
        if (p.length === 0)
            return;
        root.closeRequested();
        if (DeviceCaps.hasSatty) {
            Quickshell.execDetached(["satty", "--filename", p, "--output-filename", p]);
        } else if (DeviceCaps.hasSwappy) {
            Quickshell.execDetached(["swappy", "-f", p, "-o", p]);
        }
    }

    function openContainingFolder(item: var): void {
        const dir = item && item.dirPath ? String(item.dirPath) : root.screenshotDir;
        root.closeRequested();
        root.openFilesRequested(dir);
    }

    property string _pendingAction: ""
    property string _pendingName: ""

    readonly property var filteredItems: {
        const items = root.allItems || [];
        const kf = root.kindFilter;
        const q = root.query.trim().toLowerCase();
        const out = [];
        for (let i = 0; i < items.length; i++) {
            const it = items[i];
            if (kf !== "all" && it.kind !== kf)
                continue;
            if (q.length > 0 && String(it.name || "").toLowerCase().indexOf(q) === -1)
                continue;
            out.push(it);
        }
        if (root.sortOrder === "oldest") {
            out.sort((a, b) => Number(a.mtimeSec || 0) - Number(b.mtimeSec || 0));
        } else if (root.sortOrder === "largest") {
            out.sort((a, b) => Number(b.sizeBytes || 0) - Number(a.sizeBytes || 0));
        } else {
            out.sort((a, b) => Number(b.mtimeSec || 0) - Number(a.mtimeSec || 0));
        }
        return out;
    }

    onFilteredItemsChanged: {
        if (root.selectedIndex >= filteredItems.length)
            root.selectedIndex = Math.max(0, filteredItems.length - 1);
    }

    function moveSelection(delta: int): void {
        const cnt = root.filteredItems.length;
        if (cnt === 0)
            return;
        root.selectedIndex = (root.selectedIndex + delta + cnt) % cnt;
        capGrid.positionViewAtIndex(root.selectedIndex, GridView.Contain);
    }

    Component.onCompleted: {
        if (Theme.reducedMotion)
            root._entered = root.isOpen;
        else
            Qt.callLater(() => { if (root.isOpen) root._entered = true; });
        if (root.isOpen) {
            refresh();
            focusTimer.restart();
        }
    }

    onIsOpenChanged: {
        if (isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            if (Theme.reducedMotion)
                root._entered = true;
            else if (!root._entered)
                Qt.callLater(() => { if (root.isOpen) root._entered = true; });
            searchInput.text = "";
            root.query = "";
            root.kindFilter = "all";
            root.selectedIndex = 0;
            root.statusBanner = "";
            root.copiedName = "";
            root.previewItem = null;
            ShellState.syncRecordingState();
            refresh();
            focusTimer.restart();
        } else {
            if (!Theme.reducedMotion) {
                root._closing = true;
                hideWinTimer.restart();
            } else {
                root._closing = false;
                root._entered = false;
            }
        }
    }

    Timer {
        id: focusTimer
        interval: 35
        repeat: false
        onTriggered: {
            if (root.isOpen)
                searchInput.forceActiveFocus();
        }
    }

    Timer {
        id: statusClearTimer
        interval: 2600
        repeat: false
        onTriggered: {
            root.statusBanner = "";
            root.copiedName = "";
        }
    }

    Timer {
        id: refreshAfterActionTimer
        interval: 450
        repeat: false
        onTriggered: {
            if (root.isOpen)
                root.refresh();
        }
    }

    Process {
        id: listProc
        command: [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "captures", "list", "--limit", "60"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.loading = false;
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root.errorMessage = "Capture backend returned an empty response";
                    return;
                }
                try {
                    const d = JSON.parse(raw);
                    if (d.ok === false) {
                        root.errorMessage = String(d.error || "Unable to inspect captures");
                        return;
                    }
                    root.errorMessage = "";
                    root.screenshotCount = Number(d.screenshotCount || 0);
                    root.recordingCount = Number(d.recordingCount || 0);
                    root.totalSizeLabel = String(d.totalSizeLabel || "0 B");
                    root.screenshotDir = String(d.screenshotDir || "~/Pictures/Screenshots");
                    root.recordingDir = String(d.recordingDir || "~/Videos/Recordings");
                    root.allItems = Array.isArray(d.items) ? d.items : [];
                } catch (err) {
                    root.errorMessage = "Unable to parse capture index";
                }
            }
        }
        onExited: (code) => {
            root.loading = false;
            if (code !== 0 && root.errorMessage.length === 0)
                root.errorMessage = "aurora-backend captures exited with code " + code;
        }
    }

    Process {
        id: actionProc
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                const act = root._pendingAction;
                const nm = root._pendingName;
                root._pendingAction = "";
                root._pendingName = "";
                if (raw.length === 0)
                    return;
                try {
                    const d = JSON.parse(raw);
                    if (d.ok === false) {
                        root.showStatus(String(d.error || "Action failed"));
                        return;
                    }
                    if (act === "copy") {
                        root.copiedName = nm;
                        root.showStatus("Copied " + nm + " to clipboard");
                    } else if (act === "trash") {
                        root.screenshotCount = Number(d.screenshotCount || 0);
                        root.recordingCount = Number(d.recordingCount || 0);
                        root.totalSizeLabel = String(d.totalSizeLabel || "0 B");
                        root.allItems = Array.isArray(d.items) ? d.items : [];
                        if (root.previewItem && String(root.previewItem.name || "") === nm)
                            root.previewItem = null;
                        root.showStatus("Moved " + nm + " to Trash");
                    }
                } catch (err) {
                    root.showStatus("Action response failed");
                }
            }
        }
    }

    // Backdrop Scrim
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.48)
        opacity: root.shown ? 1.0 : 0.0

        Behavior on opacity {
            enabled: !Theme.reducedMotion
            NumberAnimation {
                duration: root.shown ? Theme.animFast : Theme.animNormal
                easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.closeRequested()
        }
    }

    // Main Modal
    Rectangle {
        id: dialog
        anchors.centerIn: parent
        width: Math.min(840, Math.max(480, root.width - 56))
        height: Math.min(580, Math.max(400, root.height - 56))
        radius: Theme.r(32)
        color: Theme.m3PanelBg
        clip: true
        border.width: 1
        border.color: Theme.m3Line
        Keys.onLeftPressed: event => {
            if (root.previewItem !== null) {
                root.stepPreview(-1);
                event.accepted = true;
            }
        }
        Keys.onRightPressed: event => {
            if (root.previewItem !== null) {
                root.stepPreview(1);
                event.accepted = true;
            }
        }
        Keys.onEscapePressed: {
            if (root.previewItem !== null)
                root.previewItem = null;
            else
                root.closeRequested();
        }

        opacity: root.shown ? 1.0 : 0.0
        scale: root.shown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)

        Behavior on opacity {
            enabled: !Theme.reducedMotion
            NumberAnimation {
                duration: root.shown ? Theme.animNormal : Theme.animFast
                easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
            }
        }
        Behavior on scale {
            enabled: !Theme.reducedMotion
            NumberAnimation {
                duration: root.shown ? Theme.animNormal : Theme.animFast
                easing.type: root.shown ? Theme.m3Springy : Easing.InCubic
                easing.overshoot: 1.25
            }
        }

        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12

            // Header Row
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Item {
                    implicitWidth: 40
                    implicitHeight: 40

                    M3Blob {
                        anchors.fill: parent
                        kind: ShellState.m3Shape
                        color: Theme.m3PrimaryContainer
                    }

                    Text {
                        anchors.centerIn: parent
                        text: "󰹑"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(18)
                        color: Theme.m3OnPrimaryContainer
                    }
                }

                Text {
                    text: "Capture Studio"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(16)
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Rectangle {
                    implicitHeight: 24
                    implicitWidth: summaryTxt.implicitWidth + 16
                    radius: Theme.r(12)
                    color: Theme.m3SecondaryContainer

                    Text {
                        id: summaryTxt
                        anchors.centerIn: parent
                        text: root.screenshotCount + " shots · " + root.recordingCount + " clips · " + root.totalSizeLabel
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(9)
                        font.weight: Font.Bold
                        color: Theme.m3OnSecondaryContainer
                    }
                }

                Rectangle {
                    visible: ShellState.recordingActive
                    implicitHeight: 24
                    implicitWidth: recPillTxt.implicitWidth + 16
                    radius: Theme.r(12)
                    color: Theme.m3Error

                    Text {
                        id: recPillTxt
                        anchors.centerIn: parent
                        text: "REC · Stop"
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(9)
                        font.weight: Font.Bold
                        color: Theme.m3OnError
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleRecord()
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: root.statusBanner.length > 0
                    text: root.statusBanner
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    color: Theme.m3Primary
                }

                Rectangle {
                    implicitWidth: 34
                    implicitHeight: 34
                    radius: Theme.r(refBtnMouse.pressed ? 10 : 17)
                    color: refBtnMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    scale: refBtnMouse.pressed ? 0.94 : (refBtnMouse.containsMouse ? 1.04 : 1.0)

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: refIcon
                        anchors.centerIn: parent
                        text: "󰑐"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(13)
                        color: refBtnMouse.containsMouse || root.loading ? Theme.m3Primary : Theme.m3InkDim

                        RotationAnimation on rotation {
                            from: 0
                            to: 360
                            duration: 850
                            loops: Animation.Infinite
                            running: root.loading && !Theme.reducedMotion
                        }
                    }

                    MouseArea {
                        id: refBtnMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.refresh()
                    }
                }

                Rectangle {
                    implicitWidth: 34
                    implicitHeight: 34
                    radius: Theme.r(clsBtnMouse.pressed ? 10 : 17)
                    color: clsBtnMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceC
                    scale: clsBtnMouse.pressed ? 0.94 : (clsBtnMouse.containsMouse ? 1.04 : 1.0)

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰅖"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(13)
                        color: clsBtnMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                    }

                    MouseArea {
                        id: clsBtnMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.closeRequested()
                    }
                }
            }

            // Quick Capture Action Bar (responsive Flow for laptop screens)
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: actionFlow.implicitHeight + 16
                radius: Theme.r(20)
                color: Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line

                Flow {
                    id: actionFlow
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 6

                    Rectangle {
                        implicitHeight: 34
                        implicitWidth: snipPhotoRow.implicitWidth + 20
                        radius: Theme.r(snipPhotoMouse.pressed ? 11 : 17)
                        color: snipPhotoMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }

                        RowLayout {
                            id: snipPhotoRow
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                text: "󰩭"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(13)
                                color: Theme.m3OnPrimary
                            }

                            Text {
                                text: "Snip Photo"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: Theme.m3OnPrimary
                            }
                        }

                        MouseArea {
                            id: snipPhotoMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.openSnipRequested("photo", "area")
                        }
                    }

                    Rectangle {
                        implicitHeight: 34
                        implicitWidth: recActRow.implicitWidth + 18
                        radius: Theme.r(recMouse.pressed ? 11 : 17)
                        color: ShellState.recordingActive
                            ? Theme.m3Error
                            : (recMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }

                        RowLayout {
                            id: recActRow
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                text: ShellState.recordingActive ? "󰓛" : "󰑊"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(12)
                                color: ShellState.recordingActive ? Theme.m3OnError : Theme.m3Error
                            }

                            Text {
                                text: ShellState.recordingActive ? "Stop REC" : "Snip Video"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.DemiBold
                                color: ShellState.recordingActive ? Theme.m3OnError : Theme.m3Ink
                            }
                        }

                        MouseArea {
                            id: recMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleRecord()
                        }
                    }

                    Repeater {
                        model: [
                            { id: "snip-window", icon: "󰖯", label: "Window" },
                            { id: "--full",      icon: "󰍹", label: "Full screen" },
                            { id: "--color",     icon: "󰈊", label: "Color picker" }
                        ]

                        delegate: Rectangle {
                            id: actPill
                            required property var modelData
                            implicitHeight: 34
                            implicitWidth: actRow.implicitWidth + 18
                            radius: Theme.r(actMouse.pressed ? 11 : 17)
                            color: actMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }

                            RowLayout {
                                id: actRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: actPill.modelData.icon
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.m3Primary
                                }

                                Text {
                                    text: actPill.modelData.label
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                    color: Theme.m3Ink
                                }
                            }

                            MouseArea {
                                id: actMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (actPill.modelData.id === "snip-window")
                                        root.openSnipRequested("photo", "window");
                                    else
                                        root.triggerCapture(actPill.modelData.id);
                                }
                            }
                        }
                    }

                    Rectangle {
                        implicitHeight: 34
                        implicitWidth: dlyTxt.implicitWidth + 18
                        radius: Theme.r(dlyMouse.pressed ? 11 : 17)
                        color: dlyMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                        scale: dlyMouse.pressed ? 0.96 : 1.0

                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: dlyTxt
                            anchors.centerIn: parent
                            text: "Delay: " + ShellState.screenshotDelay + "s"
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: ShellState.screenshotDelay > 0 ? Theme.m3Primary : Theme.m3InkDim
                        }

                        MouseArea {
                            id: dlyMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.cycleDelay()
                        }
                    }
                }
            }

            // Filter & Search Row
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    implicitHeight: 40
                    implicitWidth: filterRow.implicitWidth + 10
                    radius: Theme.r(20)
                    color: Theme.m3SurfaceC
                    border.width: 1
                    border.color: Theme.m3Line

                    RowLayout {
                        id: filterRow
                        anchors.centerIn: parent
                        spacing: 4

                        Repeater {
                            model: [
                                { id: "all",        label: "All" },
                                { id: "screenshot", label: "Screenshots" },
                                { id: "recording",  label: "Recordings" }
                            ]

                            delegate: Rectangle {
                                id: fltBtn
                                required property var modelData
                                readonly property bool selected: root.kindFilter === fltBtn.modelData.id

                                implicitHeight: 30
                                implicitWidth: fltLbl.implicitWidth + 18
                                radius: Theme.r(fltBtn.selected ? 11 : 15)
                                color: fltBtn.selected
                                    ? Theme.m3Primary
                                    : (fltMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                                scale: fltMouse.pressed ? 0.96 : 1.0

                                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    id: fltLbl
                                    anchors.centerIn: parent
                                    text: (fltBtn.selected ? "󰄬 " : "") + fltBtn.modelData.label
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: fltBtn.selected ? Font.Bold : Font.Medium
                                    color: fltBtn.selected ? Theme.m3OnPrimary : Theme.m3InkDim
                                }

                                MouseArea {
                                    id: fltMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.kindFilter = fltBtn.modelData.id;
                                        root.selectedIndex = 0;
                                    }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    id: sortPill
                    implicitHeight: 40
                    implicitWidth: sortRow.implicitWidth + 20
                    radius: Theme.r(sortMouse.pressed ? 14 : 20)
                    color: sortMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    border.width: 1
                    border.color: Theme.m3Line
                    scale: sortMouse.pressed ? 0.96 : 1.0

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    RowLayout {
                        id: sortRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: "󰒺"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(12)
                            color: Theme.m3Primary
                        }

                        Text {
                            text: "Sort: " + (root.sortOrder === "oldest" ? "Oldest" : (root.sortOrder === "largest" ? "Largest" : "Newest"))
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                            color: Theme.m3Ink
                        }
                    }

                    MouseArea {
                        id: sortMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.cycleSort()
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 40
                    radius: Theme.r(20)
                    color: searchInput.activeFocus ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                    border.width: 1
                    border.color: searchInput.activeFocus ? Theme.m3Primary : Theme.m3Line

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 8

                        Text {
                            text: "󰍉"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(14)
                            color: searchInput.activeFocus ? Theme.m3Primary : Theme.m3InkDim
                        }

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: searchInput.text.length === 0
                                text: "Filter captures by filename..."
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Theme.m3InkDim
                            }

                            TextInput {
                                id: searchInput
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.m3Ink
                                selectionColor: Theme.m3Primary
                                selectedTextColor: Theme.m3OnPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                clip: true

                                onTextChanged: {
                                    root.query = text;
                                    root.selectedIndex = 0;
                                }

                                Keys.onUpPressed: root.moveSelection(-capGrid.cols)
                                Keys.onDownPressed: root.moveSelection(capGrid.cols)
                                Keys.onLeftPressed: event => {
                                    if (root.previewItem !== null) {
                                        root.stepPreview(-1);
                                        event.accepted = true;
                                    } else if (text.length === 0) {
                                        root.moveSelection(-1);
                                    }
                                }
                                Keys.onRightPressed: event => {
                                    if (root.previewItem !== null) {
                                        root.stepPreview(1);
                                        event.accepted = true;
                                    } else if (text.length === 0) {
                                        root.moveSelection(1);
                                    }
                                }
                                Keys.onTabPressed: root.moveSelection(1)
                                Keys.onBacktabPressed: root.moveSelection(-1)
                                Keys.onReturnPressed: {
                                    if (root.selectedIndex < root.filteredItems.length)
                                        root.copyCapture(root.filteredItems[root.selectedIndex]);
                                }
                                Keys.onEnterPressed: {
                                    if (root.selectedIndex < root.filteredItems.length)
                                        root.copyCapture(root.filteredItems[root.selectedIndex]);
                                }
                                Keys.onDeletePressed: {
                                    if (root.selectedIndex < root.filteredItems.length)
                                        root.trashCapture(root.filteredItems[root.selectedIndex]);
                                }
                                Keys.onSpacePressed: event => {
                                    if (text.length === 0 && root.selectedIndex < root.filteredItems.length) {
                                        root.showPreview(root.filteredItems[root.selectedIndex]);
                                        event.accepted = true;
                                    }
                                }
                                Keys.onEscapePressed: {
                                    if (root.previewItem !== null)
                                        root.previewItem = null;
                                    else if (text.length > 0)
                                        text = "";
                                    else
                                        root.closeRequested();
                                }
                            }
                        }
                    }
                }
            }

            // Captures Gallery Grid + Loading / Error / Empty States
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.r(24)
                color: Theme.m3PaneBg
                border.width: 1
                border.color: Theme.m3Line
                clip: true

                GridView {
                    id: capGrid
                    visible: !root.loading && root.errorMessage.length === 0 && root.filteredItems.length > 0
                    anchors.fill: parent
                    anchors.margins: 10
                    readonly property int cols: Math.max(1, Math.floor(width / 252))
                    cellWidth: Math.floor(width / cols)
                    cellHeight: 208
                    clip: true
                    model: root.filteredItems

                    delegate: Item {
                        id: cellWrap
                        required property var modelData
                        required property int index

                        width: capGrid.cellWidth
                        height: capGrid.cellHeight

                        readonly property bool isSelected: cellWrap.index === root.selectedIndex
                        readonly property bool isShot: cellWrap.modelData.kind === "screenshot"
                        readonly property bool isCopied: root.copiedName === String(cellWrap.modelData.name || "")
                        readonly property string thumbPath: cellWrap.isShot
                            ? String(cellWrap.modelData.path || "")
                            : String(cellWrap.modelData.thumbPath || "")

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 5
                            radius: Theme.r(20)
                            color: cellWrap.isSelected
                                ? Theme.m3PrimaryContainer
                                : (cardHover.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC)
                            border.width: cellWrap.isSelected ? 2 : 1
                            border.color: cellWrap.isSelected ? Theme.m3Primary : Theme.m3Line
                            scale: cardHover.pressed ? 0.98 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            MouseArea {
                                id: cardHover
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: root.selectedIndex = cellWrap.index
                                onClicked: root.copyCapture(cellWrap.modelData)
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 6

                                // Thumbnail / Recording Frame (click to preview screenshot or play video)
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 98
                                    radius: Theme.r(14)
                                    color: Theme.m3SurfaceLowest
                                    clip: true

                                    Image {
                                        id: thumbImg
                                        anchors.fill: parent
                                        visible: cellWrap.thumbPath.length > 0 && status === Image.Ready
                                        opacity: status === Image.Ready ? 1.0 : 0.0
                                        asynchronous: true
                                        cache: false
                                        fillMode: Image.PreserveAspectCrop
                                        sourceSize: Qt.size(380, 200)
                                        source: cellWrap.thumbPath.length > 0 ? root.fileUrl(cellWrap.thumbPath) : ""

                                        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    }

                                    ColumnLayout {
                                        anchors.centerIn: parent
                                        visible: cellWrap.thumbPath.length === 0 || thumbImg.status !== Image.Ready
                                        spacing: 4

                                        Text {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: cellWrap.isShot ? "󰹑" : "󰑊"
                                            font.family: Theme.iconFont
                                            font.pixelSize: Theme.fs(22)
                                            color: cellWrap.isShot ? Theme.m3InkDim : Theme.m3Primary
                                        }

                                        Text {
                                            visible: !cellWrap.isShot
                                            Layout.alignment: Qt.AlignHCenter
                                            text: "Video clip"
                                            font.family: Theme.monoFont
                                            font.pixelSize: Theme.fs(9)
                                            color: Theme.m3InkDim
                                        }
                                    }

                                    // Corner VIDEO badge
                                    Rectangle {
                                        visible: !cellWrap.isShot
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.margins: 6
                                        height: 20
                                        width: vidBadgeRow.implicitWidth + 10
                                        radius: Theme.r(10)
                                        color: Theme.m3PanelBg

                                        RowLayout {
                                            id: vidBadgeRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Text { text: "󰐊"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(10); color: Theme.m3Primary }
                                            Text { text: "VIDEO"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(8); font.weight: Font.Bold; color: Theme.m3Ink }
                                        }
                                    }

                                    // Hover Preview / Play Pill
                                    Rectangle {
                                        visible: thumbHover.containsMouse
                                        anchors.bottom: parent.bottom
                                        anchors.right: parent.right
                                        anchors.margins: 6
                                        height: 22
                                        width: prevHintRow.implicitWidth + 12
                                        radius: Theme.r(11)
                                        color: Theme.m3PanelBg

                                        RowLayout {
                                            id: prevHintRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Text {
                                                text: cellWrap.isShot ? "󰍉" : "󰐊"
                                                font.family: Theme.iconFont
                                                font.pixelSize: Theme.fs(10)
                                                color: Theme.m3Primary
                                            }
                                            Text {
                                                text: cellWrap.isShot ? "Preview" : "Play"
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(8)
                                                font.weight: Font.Bold
                                                color: Theme.m3Ink
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: thumbHover
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: root.selectedIndex = cellWrap.index
                                        onClicked: root.showPreview(cellWrap.modelData)
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: String(cellWrap.modelData.name || "")
                                    elide: Text.ElideMiddle
                                    maximumLineCount: 1
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: cellWrap.isSelected ? Font.Bold : Font.DemiBold
                                    color: cellWrap.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                                }

                                Text {
                                    Layout.fillWidth: true
                                    readonly property int w: Number(cellWrap.modelData.width || 0)
                                    readonly property int h: Number(cellWrap.modelData.height || 0)
                                    text: (w > 0 && h > 0 ? (w + "x" + h + " · ") : "")
                                        + String(cellWrap.modelData.sizeLabel || "")
                                        + " · "
                                        + String(cellWrap.modelData.ageLabel || "")
                                    elide: Text.ElideRight
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    color: cellWrap.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                }

                                // Card Actions Row
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 5

                                    Rectangle {
                                        implicitHeight: 26
                                        implicitWidth: copyBtnTxt.implicitWidth + 16
                                        radius: Theme.r(13)
                                        color: cellWrap.isCopied
                                            ? Theme.m3Primary
                                            : (cpMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)

                                        Text {
                                            id: copyBtnTxt
                                            anchors.centerIn: parent
                                            text: cellWrap.isCopied ? "Copied" : "Copy"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Bold
                                            color: cellWrap.isCopied ? Theme.m3OnPrimary : Theme.m3Ink
                                        }

                                        MouseArea {
                                            id: cpMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.copyCapture(cellWrap.modelData)
                                        }
                                    }

                                    Rectangle {
                                        implicitHeight: 26
                                        implicitWidth: opnTxt.implicitWidth + 14
                                        radius: Theme.r(13)
                                        color: opnMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh

                                        Text {
                                            id: opnTxt
                                            anchors.centerIn: parent
                                            text: cellWrap.isShot ? "Open" : "Play"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Medium
                                            color: Theme.m3Ink
                                        }

                                        MouseArea {
                                            id: opnMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.openCaptureItem(cellWrap.modelData)
                                        }
                                    }

                                    Rectangle {
                                        visible: cellWrap.isShot && (DeviceCaps.hasSatty || DeviceCaps.hasSwappy)
                                        implicitHeight: 26
                                        implicitWidth: annTxt.implicitWidth + 14
                                        radius: Theme.r(13)
                                        color: annMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh

                                        Text {
                                            id: annTxt
                                            anchors.centerIn: parent
                                            text: "Annotate"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Medium
                                            color: Theme.m3Ink
                                        }

                                        MouseArea {
                                            id: annMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.annotateCapture(cellWrap.modelData)
                                        }
                                    }

                                    Rectangle {
                                        implicitHeight: 26
                                        implicitWidth: fldTxt.implicitWidth + 14
                                        radius: Theme.r(13)
                                        color: fldMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh

                                        Text {
                                            id: fldTxt
                                            anchors.centerIn: parent
                                            text: "Files"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Medium
                                            color: Theme.m3InkDim
                                        }

                                        MouseArea {
                                            id: fldMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.openContainingFolder(cellWrap.modelData)
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    Rectangle {
                                        implicitWidth: 26
                                        implicitHeight: 26
                                        radius: Theme.r(13)
                                        color: trMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"

                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰆴"
                                            font.family: Theme.iconFont
                                            font.pixelSize: Theme.fs(11)
                                            color: trMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                                        }

                                        MouseArea {
                                            id: trMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.trashCapture(cellWrap.modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Loading State
                ColumnLayout {
                    anchors.centerIn: parent
                    visible: root.loading && root.allItems.length === 0
                    spacing: 6

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "󰑐"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(24)
                        color: Theme.m3Primary

                        RotationAnimation on rotation {
                            from: 0
                            to: 360
                            duration: 850
                            loops: Animation.Infinite
                            running: root.loading && root.allItems.length === 0 && !Theme.reducedMotion
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "Loading recent captures..."
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Theme.m3InkDim
                    }
                }

                // Error State
                ColumnLayout {
                    anchors.centerIn: parent
                    visible: !root.loading && root.errorMessage.length > 0 && root.allItems.length === 0
                    spacing: 8

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "󰀦"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(24)
                        color: Theme.m3Error
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: root.errorMessage
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Theme.m3Ink
                    }

                    M3Btn {
                        Layout.alignment: Qt.AlignHCenter
                        text: "Retry"
                        variant: "tonal"
                        compact: true
                        onClicked: root.refresh()
                    }
                }

                // Empty State
                ColumnLayout {
                    anchors.centerIn: parent
                    visible: !root.loading && root.errorMessage.length === 0 && root.filteredItems.length === 0
                    spacing: 10
                    width: Math.min(parent.width - 48, 420)

                    Item {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 64
                        implicitHeight: 64

                        M3Blob {
                            anchors.fill: parent
                            kind: ShellState.m3Shape
                            color: Theme.m3PrimaryContainer
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "󰹑"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(26)
                            color: Theme.m3OnPrimaryContainer
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: root.query.length > 0 || root.kindFilter !== "all"
                            ? "No captures match the current filter."
                            : "No screenshots or recordings found yet. Capture an area or full screen above to inspect and copy files here."
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Theme.m3InkDim
                    }

                    M3Btn {
                        visible: root.query.length === 0 && root.kindFilter === "all"
                        Layout.alignment: Qt.AlignHCenter
                        text: "Snip area"
                        icon: "󰩭"
                        primary: true
                        compact: true
                        onClicked: root.openSnipRequested("photo", "area")
                    }
                }
            }
        }

        // Inline Lightbox Preview Overlay (screenshots)
        Rectangle {
            id: lightboxScrim
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.74)
            opacity: root.previewItem !== null ? 1.0 : 0.0
            visible: opacity > 0.01

            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation {
                    duration: root.previewItem !== null ? Theme.animNormal : Theme.animFast
                    easing.type: root.previewItem !== null ? Easing.OutCubic : Easing.InCubic
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: root.previewItem = null
            }

            Rectangle {
                id: lightboxCard
                readonly property var activeItem: root.previewItem !== null ? root.previewItem : root._lastPreviewItem
                anchors.fill: parent
                anchors.margins: 18
                radius: Theme.r(24)
                color: Theme.m3PanelBg
                border.width: 1
                border.color: Theme.m3Line
                clip: true
                scale: root.previewItem !== null ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)

                Behavior on scale {
                    enabled: !Theme.reducedMotion
                    NumberAnimation {
                        duration: root.previewItem !== null ? Theme.animNormal : Theme.animFast
                        easing.type: root.previewItem !== null ? Theme.m3Springy : Easing.InCubic
                        easing.overshoot: 1.25
                    }
                }

                MouseArea {
                    anchors.fill: parent
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideMiddle
                            text: lightboxCard.activeItem ? String(lightboxCard.activeItem.name || "") : ""
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }

                        Text {
                            readonly property int pw: lightboxCard.activeItem ? Number(lightboxCard.activeItem.width || 0) : 0
                            readonly property int ph: lightboxCard.activeItem ? Number(lightboxCard.activeItem.height || 0) : 0
                            text: (pw > 0 && ph > 0 ? (pw + "×" + ph + " · ") : "")
                                + (lightboxCard.activeItem ? String(lightboxCard.activeItem.sizeLabel || "") + " · " + String(lightboxCard.activeItem.ageLabel || "") : "")
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(10)
                            color: Theme.m3InkDim
                        }

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(lbPrevMouse.pressed ? 9 : 15)
                            color: lbPrevMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                            scale: lbPrevMouse.pressed ? 0.92 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰅁"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(13)
                                color: lbPrevMouse.containsMouse ? Theme.m3Primary : Theme.m3InkDim
                            }

                            MouseArea {
                                id: lbPrevMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.stepPreview(-1)
                            }
                        }

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(lbNextMouse.pressed ? 9 : 15)
                            color: lbNextMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                            scale: lbNextMouse.pressed ? 0.92 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰅂"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(13)
                                color: lbNextMouse.containsMouse ? Theme.m3Primary : Theme.m3InkDim
                            }

                            MouseArea {
                                id: lbNextMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.stepPreview(1)
                            }
                        }

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(lbClsMouse.pressed ? 9 : 15)
                            color: lbClsMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceC
                            scale: lbClsMouse.pressed ? 0.92 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(12)
                                color: lbClsMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                            }

                            MouseArea {
                                id: lbClsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.previewItem = null
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.r(16)
                        color: Theme.m3SurfaceLowest
                        clip: true

                        Image {
                            anchors.fill: parent
                            anchors.margins: 6
                            asynchronous: true
                            cache: false
                            fillMode: Image.PreserveAspectFit
                            source: lightboxCard.activeItem ? root.fileUrl(String(lightboxCard.activeItem.path || "")) : ""
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        M3Btn {
                            text: "Copy"
                            icon: "󰆏"
                            primary: true
                            compact: true
                            onClicked: root.copyCapture(lightboxCard.activeItem)
                        }

                        M3Btn {
                            text: "Copy Path"
                            icon: "󰌹"
                            variant: "tonal"
                            compact: true
                            onClicked: root.copyCapturePath(lightboxCard.activeItem)
                        }

                        M3Btn {
                            text: "Open"
                            icon: "󰏌"
                            variant: "tonal"
                            compact: true
                            onClicked: root.openCaptureItem(lightboxCard.activeItem)
                        }

                        M3Btn {
                            visible: DeviceCaps.hasSatty || DeviceCaps.hasSwappy
                            text: "Annotate"
                            icon: "󰏫"
                            variant: "tonal"
                            compact: true
                            onClicked: root.annotateCapture(lightboxCard.activeItem)
                        }

                        M3Btn {
                            text: "Files"
                            icon: "󰉋"
                            variant: "tonal"
                            compact: true
                            onClicked: root.openContainingFolder(lightboxCard.activeItem)
                        }

                        Item { Layout.fillWidth: true }

                        M3Btn {
                            text: "Trash"
                            icon: "󰆴"
                            variant: "danger"
                            compact: true
                            onClicked: root.trashCapture(lightboxCard.activeItem)
                        }

                        M3Btn {
                            text: "Close"
                            variant: "outlined"
                            compact: true
                            onClicked: root.previewItem = null
                        }
                    }
                }
            }
        }
    }
}
