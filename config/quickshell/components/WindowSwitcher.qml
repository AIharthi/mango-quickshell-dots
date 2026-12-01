pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import ".."
import "../m3"

PanelWindow {
    id: root

    property bool isOpen: false
    property bool _entered: false
    property bool _closing: false
    property bool _needsDefaultPick: false
    readonly property bool shown: root.isOpen && root._entered
    property string query: ""
    property int selectedIndex: 0
    property var clients: []
    property var sessions: []
    property bool sessionsLoading: false
    property string sessionsError: ""
    property bool saveSessionOpen: false
    property string sessionStatus: ""
    property string _pendingSessionOp: ""
    property string filterMode: "all"         // "all" | "floating" | "monitor"
    property int filterTag: 0                 // 0 = all tags, 1..9 = tag N
    property int moveTagClientId: 0           // client id showing inline 1..9 tag picker
    property bool skipRunningRestore: true
    property int confirmDeleteSessionId: 0
    property string previewSessionText: ""
    property string hoveredActionLabel: ""
    property bool sessionRestoring: false

    signal closeRequested()

    visible: root.isOpen || root._closing
    color: "transparent"

    Timer {
        id: hideWinTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.isOpen)
                root._closing = false;
        }
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-switcher"
    WlrLayershell.keyboardFocus: root.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function refresh(): void {
        if (!clientsProc.running)
            clientsProc.running = true;
        refreshSessions();
    }

    function refreshSessions(): void {
        if (sessionsProc.running)
            return;
        root.sessionsLoading = true;
        root.sessionsError = "";
        root._pendingSessionOp = "list";
        sessionsProc.command = [Quickshell.shellPath("bin/aurora-backend"), "workspaces", "list"];
        sessionsProc.running = true;
    }

    function saveCurrentSession(): void {
        const nm = sessionNameInput.text.trim();
        if (nm.length === 0) {
            root.sessionsError = "Enter a session name";
            return;
        }
        if (sessionsProc.running)
            return;
        root.sessionsLoading = true;
        root.sessionsError = "";
        root._pendingSessionOp = "save";
        sessionsProc.command = [Quickshell.shellPath("bin/aurora-backend"), "workspaces", "save", nm];
        sessionsProc.running = true;
    }

    function restoreSession(id: int): void {
        if (sessionActProc.running)
            return;
        root.sessionRestoring = true;
        root.sessionsError = "";
        const cmd = [Quickshell.shellPath("bin/aurora-backend"), "workspaces", "restore", String(id)];
        if (root.skipRunningRestore)
            cmd.push("--skip-running");
        sessionActProc.command = cmd;
        sessionActProc.running = true;
    }

    function deleteSession(id: int): void {
        if (sessionsProc.running)
            return;
        if (root.confirmDeleteSessionId !== id) {
            root.confirmDeleteSessionId = id;
            confirmDelSessionTimer.restart();
            return;
        }
        confirmDelSessionTimer.stop();
        root.confirmDeleteSessionId = 0;
        root.sessionsLoading = true;
        root.sessionsError = "";
        root._pendingSessionOp = "delete";
        sessionsProc.command = [Quickshell.shellPath("bin/aurora-backend"), "workspaces", "delete", String(id)];
        sessionsProc.running = true;
    }

    function setSessionStatusMsg(msg: string): void {
        root.sessionStatus = msg;
        if (msg.length > 0)
            sessionStatusClearTimer.restart();
    }

    Timer {
        id: confirmDelSessionTimer
        interval: 3000
        repeat: false
        onTriggered: root.confirmDeleteSessionId = 0
    }

    Timer {
        id: sessionStatusClearTimer
        interval: 3500
        repeat: false
        onTriggered: root.sessionStatus = ""
    }

    Component.onCompleted: Qt.callLater(() => {
        root._entered = true;
        if (root.isOpen) {
            refresh();
            focusTimer.restart();
        }
    })

    onIsOpenChanged: {
        if (isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            root._needsDefaultPick = true;
            searchInput.text = "";
            root.query = "";
            root.selectedIndex = 0;
            root.saveSessionOpen = false;
            root.sessionStatus = "";
            root.sessionsError = "";
            root.filterMode = "all";
            root.filterTag = 0;
            root.moveTagClientId = 0;
            root.confirmDeleteSessionId = 0;
            root.previewSessionText = "";
            root.hoveredActionLabel = "";
            refresh();
            focusTimer.restart();
        } else {
            if (!Theme.reducedMotion) {
                root._closing = true;
                hideWinTimer.restart();
            } else {
                root._closing = false;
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
        id: refreshDelay
        interval: 90
        repeat: false
        onTriggered: root.refresh()
    }

    Process {
        id: clientsProc
        command: ["mmsg", "get", "all-clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root.clients = [];
                    return;
                }
                try {
                    const parsed = JSON.parse(raw);
                    const arr = Array.isArray(parsed) ? parsed : (Array.isArray(parsed.clients) ? parsed.clients : []);
                    root.clients = arr;
                } catch (err) {
                    root.clients = [];
                }
            }
        }
    }

    Process {
        id: sessionsProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.sessionsLoading = false;
                const op = root._pendingSessionOp;
                root._pendingSessionOp = "";
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root.sessionsError = "Workspace backend returned empty response";
                    return;
                }
                try {
                    const parsed = JSON.parse(raw);
                    if (Array.isArray(parsed)) {
                        root.sessionsError = "";
                        root.sessions = parsed;
                        if (op === "save") {
                            root.saveSessionOpen = false;
                            sessionNameInput.text = "";
                            root.setSessionStatusMsg("Session saved");
                            searchInput.forceActiveFocus();
                        } else if (op === "delete") {
                            root.setSessionStatusMsg("Session removed");
                        }
                    } else if (parsed && parsed.ok === false) {
                        root.sessionsError = String(parsed.error || "Unable to update sessions");
                    }
                } catch (err) {
                    root.sessionsError = "Unable to parse workspace sessions";
                }
            }
        }
    }

    Process {
        id: sessionActProc
        onExited: root.sessionRestoring = false
        stdout: StdioCollector {
            onStreamFinished: {
                root.sessionRestoring = false;
                const raw = (text || "").trim();
                try {
                    const d = JSON.parse(raw);
                    if (d && d.ok) {
                        const launched = Number(d.launched || 0);
                        const skipped = Number(d.skipped || 0);
                        if (skipped > 0)
                            root.setSessionStatusMsg("Launched " + launched + ", skipped " + skipped + " open");
                        root.closeRequested();
                    } else if (d && d.error) {
                        root.sessionsError = String(d.error);
                    }
                } catch (err) {
                    root.sessionsError = "Failed restoring session";
                }
            }
        }
    }

    function resolveClientIcon(appId: string): string {
        const clean = String(appId || "").trim();
        if (clean.length === 0)
            return "";
        const low = clean.replace(/\.desktop$/i, "").toLowerCase();
        const apps = DesktopEntries.applications.values;
        if (apps) {
            for (let i = 0; i < apps.length; i++) {
                const a = apps[i];
                const aid = String(a.id || "").replace(/\.desktop$/i, "").toLowerCase();
                const wm = String(a.startupClass || "").toLowerCase();
                const nm = String(a.name || "").toLowerCase();
                if (aid === low || wm === low || nm === low) {
                    const resolved = Quickshell.iconPath(a.icon, true);
                    if (resolved.length > 0)
                        return resolved;
                }
            }
        }
        return Quickshell.iconPath(clean, true);
    }

    function wsLabel(tagNum: int): string {
        if (tagNum <= 0)
            return "";
        const custom = ShellState.workspaceNameFor(tagNum);
        return (custom && custom.length > 0 && custom !== String(tagNum))
            ? (tagNum + " · " + custom)
            : ("Tag " + tagNum);
    }

    function fuzzyScoreClient(c: var, q: string): int {
        const title = String(c.title || "").toLowerCase();
        const appid = String(c.appid || "").toLowerCase();
        const mon = String(c.monitor || "").toLowerCase();
        const tagsArr = Array.isArray(c.tags) ? c.tags : [];
        const tagNames = tagsArr.map(t => ("tag " + t + " " + root.wsLabel(Number(t))).toLowerCase()).join(" ");
        const hay = title + " " + appid + " " + mon + " " + tagNames;
        if (hay.indexOf(q) !== -1) {
            let bonus = 100;
            if (title.startsWith(q) || appid.startsWith(q)) bonus += 80;
            if (c.is_focused) bonus += 10;
            return bonus;
        }
        let qi = 0;
        for (let hi = 0; hi < hay.length && qi < q.length; hi++) {
            if (hay[hi] === q[qi])
                qi++;
        }
        return qi === q.length ? 30 : 0;
    }

    readonly property var occupiedClientTags: {
        const seen = {};
        const out = [];
        const list = root.clients || [];
        for (let i = 0; i < list.length; i++) {
            const tags = Array.isArray(list[i].tags) ? list[i].tags : [];
            for (let t = 0; t < tags.length; t++) {
                const tn = Number(tags[t]);
                if (tn >= 1 && tn <= 9 && !seen[tn]) {
                    seen[tn] = true;
                    out.push(tn);
                }
            }
        }
        out.sort((a, b) => a - b);
        return out;
    }

    readonly property string focusedMonitorName: {
        const list = root.clients || [];
        for (let i = 0; i < list.length; i++) {
            if (list[i].is_focused && list[i].monitor)
                return String(list[i].monitor);
        }
        return "";
    }

    readonly property var filteredClients: {
        const list = root.clients || [];
        const base = list.filter(c => {
            if (root.filterMode === "floating" && !c.is_floating)
                return false;
            if (root.filterMode === "monitor" && root.focusedMonitorName.length > 0 && String(c.monitor || "") !== root.focusedMonitorName)
                return false;
            if (root.filterTag > 0) {
                const tags = Array.isArray(c.tags) ? c.tags : [];
                if (!tags.some(t => Number(t) === root.filterTag))
                    return false;
            }
            return true;
        });
        const q = root.query.trim().toLowerCase();
        if (q.length === 0)
            return base;
        const scored = [];
        for (let i = 0; i < base.length; i++) {
            const s = root.fuzzyScoreClient(base[i], q);
            if (s > 0)
                scored.push({ c: base[i], score: s });
        }
        scored.sort((a, b) => b.score - a.score);
        return scored.map(x => x.c);
    }

    onFilteredClientsChanged: {
        if (root._needsDefaultPick && root.query.trim().length === 0 && filteredClients.length > 0) {
            root.selectedIndex = (filteredClients.length > 1 && !!filteredClients[0].is_focused) ? 1 : 0;
            root._needsDefaultPick = false;
            winList.positionViewAtIndex(root.selectedIndex, ListView.Contain);
        } else if (root.selectedIndex >= filteredClients.length) {
            root.selectedIndex = Math.max(0, filteredClients.length - 1);
        }
    }

    function moveSelection(delta: int): void {
        root._needsDefaultPick = false;
        const cnt = root.filteredClients.length;
        if (cnt === 0)
            return;
        root.selectedIndex = (root.selectedIndex + delta + cnt) % cnt;
        winList.positionViewAtIndex(root.selectedIndex, ListView.Contain);
    }

    function focusClient(c: var): void {
        if (!c)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        const tag = (Array.isArray(c.tags) && c.tags.length > 0) ? parseInt(c.tags[0], 10) : 0;
        const mon = String(c.monitor || "").trim();
        const safeMon = /^[A-Za-z0-9_.\-:]+$/.test(mon) ? mon : "";
        if (!isNaN(tag) && tag > 0) {
            const monCmd = safeMon.length > 0 ? ("mmsg dispatch focusmon," + safeMon + " >/dev/null 2>&1; ") : "";
            Quickshell.execDetached([
                "sh", "-c",
                monCmd + "mmsg dispatch view," + tag + ",0 >/dev/null 2>&1; mmsg dispatch focusid," + cid + " >/dev/null 2>&1"
            ]);
        } else {
            Quickshell.execDetached(["mmsg", "dispatch", "focusid," + cid]);
        }
        root.closeRequested();
    }

    function toggleClientState(c: var, action: string): void {
        if (!c)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        Quickshell.execDetached(["mmsg", "dispatch", action, "client," + cid]);
        refreshDelay.restart();
    }

    function moveClientToTag(c: var, tagNum: int): void {
        if (!c || tagNum < 1 || tagNum > 9)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        Quickshell.execDetached(["mmsg", "dispatch", "tag," + tagNum + ",0", "client," + cid]);
        root.moveTagClientId = 0;
        refreshDelay.restart();
    }

    function closeClient(c: var): void {
        if (!c)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        Quickshell.execDetached(["mmsg", "dispatch", "killclient", "client," + cid]);
        refreshDelay.restart();
    }

    // Backdrop
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.48)
        opacity: root.shown ? 1.0 : 0.0

        Behavior on opacity {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: Theme.animFast; easing.type: root.isOpen ? Easing.OutCubic : Easing.InCubic }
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
        width: Math.min(760, Math.max(420, root.width - 64))
        height: Math.min(640, Math.max(330, 310 + (root.sessions.length > 0 ? 36 : 0) + (root.saveSessionOpen ? 42 : 0) + Math.max(1, root.filteredClients.length) * 62))
        Behavior on height {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
        }
        radius: Theme.r(30)
        color: Theme.m3PanelBg
        clip: true
        border.width: 1
        border.color: Theme.m3Line

        opacity: root.shown ? 1.0 : 0.0
        scale: root.shown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.95)

        Behavior on opacity {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: root.isOpen ? Theme.animNormal : Theme.animFast; easing.type: root.isOpen ? Easing.OutCubic : Easing.InCubic }
        }
        Behavior on scale {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: root.isOpen ? Theme.animNormal : Theme.animFast; easing.type: root.isOpen ? Theme.m3Springy : Easing.InCubic }
        }

        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 20
            spacing: 12

            // Header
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
                        text: "󰖯"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(18)
                        color: Theme.m3OnPrimaryContainer
                    }
                }

                Text {
                    text: "Window Switcher"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(16)
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Rectangle {
                    implicitHeight: 24
                    implicitWidth: cntTxt.implicitWidth + 16
                    radius: Theme.r(12)
                    color: Theme.m3SecondaryContainer

                    Text {
                        id: cntTxt
                        anchors.centerIn: parent
                        text: root.filteredClients.length + " open"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: Theme.m3OnSecondaryContainer
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    implicitWidth: 36
                    implicitHeight: 36
                    radius: Theme.r(clsBtnMouse.pressed ? 11 : 18)
                    scale: clsBtnMouse.pressed ? 0.92 : 1.0
                    color: clsBtnMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceC
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰅖"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(14)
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

            // Search Bar
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 48
                radius: Theme.r(24)
                color: searchInput.activeFocus ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                border.width: 1
                border.color: searchInput.activeFocus ? Theme.m3Primary : Theme.m3Line
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    spacing: 10

                    Text {
                        text: "󰍉"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(16)
                        color: searchInput.activeFocus ? Theme.m3Primary : Theme.m3InkDim
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: searchInput.text.length === 0
                            text: "Switch window by title, app, or workspace..."
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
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
                            font.pixelSize: Theme.fs(12)
                            clip: true

                            onTextChanged: {
                                root.query = text;
                                root.selectedIndex = 0;
                            }

                            Keys.onPressed: event => {
                                if ((event.modifiers & Qt.ControlModifier) && root.selectedIndex < root.filteredClients.length) {
                                    const curC = root.filteredClients[root.selectedIndex];
                                    if (event.key === Qt.Key_J) { root.moveSelection(1); event.accepted = true; return; }
                                    if (event.key === Qt.Key_K) { root.moveSelection(-1); event.accepted = true; return; }
                                    if (event.key === Qt.Key_F) { root.toggleClientState(curC, "togglefloating"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_M) { root.toggleClientState(curC, "togglefullscreen"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_G) { root.toggleClientState(curC, "toggleglobal"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_O) { root.toggleClientState(curC, "toggleoverlay"); event.accepted = true; return; }
                                    if (event.key === Qt.Key_W) { root.closeClient(curC); event.accepted = true; return; }
                                    if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                                        root.moveClientToTag(curC, event.key - Qt.Key_0);
                                        event.accepted = true;
                                        return;
                                    }
                                }
                                if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) {
                                    root.saveSessionOpen = !root.saveSessionOpen;
                                    if (root.saveSessionOpen) sessionNameInput.forceActiveFocus();
                                    event.accepted = true;
                                    return;
                                }
                                if ((event.modifiers & Qt.AltModifier) && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                                    const pickIdx = event.key - Qt.Key_1;
                                    if (pickIdx < root.filteredClients.length)
                                        root.focusClient(root.filteredClients[pickIdx]);
                                    event.accepted = true;
                                    return;
                                }
                            }

                            Keys.onUpPressed: root.moveSelection(-1)
                            Keys.onDownPressed: root.moveSelection(1)
                            Keys.onTabPressed: root.moveSelection(1)
                            Keys.onBacktabPressed: root.moveSelection(-1)
                            Keys.onReturnPressed: {
                                if (root.selectedIndex < root.filteredClients.length)
                                    root.focusClient(root.filteredClients[root.selectedIndex]);
                            }
                            Keys.onEnterPressed: {
                                if (root.selectedIndex < root.filteredClients.length)
                                    root.focusClient(root.filteredClients[root.selectedIndex]);
                            }
                            Keys.onDeletePressed: event => {
                                if (root.selectedIndex < root.filteredClients.length && (text.length === 0 || (event.modifiers & Qt.ShiftModifier))) {
                                    root.closeClient(root.filteredClients[root.selectedIndex]);
                                    event.accepted = true;
                                }
                            }
                            Keys.onEscapePressed: {
                                if (root.moveTagClientId > 0)
                                    root.moveTagClientId = 0;
                                else if (text.length > 0)
                                    text = "";
                                else
                                    root.closeRequested();
                            }
                        }
                    }

                    Rectangle {
                        visible: searchInput.text.length > 0
                        implicitWidth: 24
                        implicitHeight: 24
                        radius: 12
                        color: clrSrchMouse.containsMouse ? Theme.m3SurfaceC : "transparent"
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.m3InkDim }
                        MouseArea {
                            id: clrSrchMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { searchInput.text = ""; searchInput.forceActiveFocus(); }
                        }
                    }
                }
            }

            // Filter Strip: All | Floating | Monitor | Occupied Tags
            Flickable {
                Layout.fillWidth: true
                implicitHeight: 28
                contentWidth: wsFilterRow.implicitWidth
                contentHeight: 28
                clip: true

                RowLayout {
                    id: wsFilterRow
                    spacing: 6

                    Repeater {
                        model: [
                            { id: "all",      label: "All" },
                            { id: "monitor",  label: "This Screen" },
                            { id: "floating", label: "Floating" }
                        ]
                        delegate: Rectangle {
                            id: wfChip
                            required property var modelData
                            readonly property bool active: root.filterMode === wfChip.modelData.id && root.filterTag === 0
                            implicitHeight: 26
                            implicitWidth: wfLbl.implicitWidth + 14
                            radius: Theme.r(13)
                            scale: wfMouse.pressed ? 0.94 : 1.0
                            color: wfChip.active ? Theme.m3Primary : (wfMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: wfLbl
                                anchors.centerIn: parent
                                text: wfChip.modelData.label
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: wfChip.active ? Font.Bold : Font.Medium
                                color: wfChip.active ? Theme.m3OnPrimary : Theme.m3InkDim
                            }

                            MouseArea {
                                id: wfMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.filterMode = wfChip.modelData.id;
                                    root.filterTag = 0;
                                    root.selectedIndex = 0;
                                }
                            }
                        }
                    }

                    Repeater {
                        model: root.occupiedClientTags
                        delegate: Rectangle {
                            id: tgFChip
                            required property int modelData
                            readonly property bool active: root.filterTag === tgFChip.modelData
                            implicitHeight: 26
                            implicitWidth: tgFLbl.implicitWidth + 14
                            radius: Theme.r(13)
                            scale: tgFMouse.pressed ? 0.94 : 1.0
                            color: tgFChip.active ? Theme.m3Secondary : (tgFMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: tgFLbl
                                anchors.centerIn: parent
                                text: root.wsLabel(tgFChip.modelData)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                font.weight: tgFChip.active ? Font.Bold : Font.Medium
                                color: tgFChip.active ? Theme.m3OnSecondary : Theme.m3InkDim
                            }

                            MouseArea {
                                id: tgFMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.filterMode = "all";
                                    root.filterTag = tgFChip.active ? 0 : tgFChip.modelData;
                                    root.selectedIndex = 0;
                                }
                            }
                        }
                    }
                }
            }

            // Saved Workspace Sessions Strip (Rust-backed)
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: wsStripCol.implicitHeight + 18
                radius: Theme.r(20)
                color: Theme.m3SurfaceC
                border.width: 1
                border.color: Theme.m3Line

                ColumnLayout {
                    id: wsStripCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: "Saved sessions"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: Theme.m3InkDim
                        }

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: {
                                if (root.sessionsError.length > 0) return root.sessionsError;
                                if (root.sessionRestoring) return "Restoring session...";
                                if (root.sessionsLoading && root.sessions.length === 0) return "Loading sessions...";
                                if (root.previewSessionText.length > 0) return root.previewSessionText;
                                if (root.sessionStatus.length > 0) return root.sessionStatus;
                                if (root.sessions.length === 0) return "No saved sessions · Save open windows to restore later";
                                return "";
                            }
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            color: root.sessionsError.length > 0 ? Theme.m3Error : Theme.m3InkDim
                        }

                        Rectangle {
                            visible: root.sessions.length > 0
                            implicitHeight: 26
                            implicitWidth: skipOpenLbl.implicitWidth + 14
                            radius: Theme.r(13)
                            color: root.skipRunningRestore ? Theme.m3SecondaryContainer : Theme.m3SurfaceHigh
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Text {
                                id: skipOpenLbl
                                anchors.centerIn: parent
                                text: root.skipRunningRestore ? "Skip open: On" : "Skip open: Off"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                font.weight: Font.Medium
                                color: root.skipRunningRestore ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.skipRunningRestore = !root.skipRunningRestore
                            }
                        }

                        Rectangle {
                            implicitHeight: 28
                            implicitWidth: saveWsTxt.implicitWidth + 18
                            radius: Theme.r(saveWsMouse.pressed ? 9 : 14)
                            scale: saveWsMouse.pressed ? 0.93 : 1.0
                            color: root.saveSessionOpen
                                ? Theme.m3Primary
                                : (saveWsMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SecondaryContainer)
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: saveWsTxt
                                anchors.centerIn: parent
                                text: root.saveSessionOpen ? "Cancel" : "+ Save session"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: root.saveSessionOpen ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                            }

                            MouseArea {
                                id: saveWsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.saveSessionOpen = !root.saveSessionOpen;
                                    root.sessionsError = "";
                                    if (root.saveSessionOpen) {
                                        sessionNameInput.text = "";
                                        sessionNameInput.forceActiveFocus();
                                    } else {
                                        searchInput.forceActiveFocus();
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: root.saveSessionOpen ? 36 : 0
                        opacity: root.saveSessionOpen ? 1.0 : 0.0
                        visible: opacity > 0.01
                        clip: true

                        Behavior on Layout.preferredHeight { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        RowLayout {
                            anchors.fill: parent
                            spacing: 8

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 34
                                radius: Theme.r(17)
                                color: Theme.m3SurfaceHigh
                                border.width: sessionNameInput.activeFocus ? 1 : 0
                                border.color: Theme.m3Primary

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.leftMargin: 12
                                    visible: sessionNameInput.text.length === 0
                                    text: "Session name, e.g. Dev"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    color: Theme.m3InkDim
                                }

                                TextInput {
                                    id: sessionNameInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: Theme.m3Ink
                                    selectionColor: Theme.m3Primary
                                    selectedTextColor: Theme.m3OnPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    clip: true
                                    Keys.onReturnPressed: root.saveCurrentSession()
                                    Keys.onEnterPressed: root.saveCurrentSession()
                                    Keys.onEscapePressed: {
                                        root.saveSessionOpen = false;
                                        searchInput.forceActiveFocus();
                                    }
                                }
                            }

                            Rectangle {
                                implicitHeight: 34
                                implicitWidth: commitWsTxt.implicitWidth + 20
                                radius: Theme.r(commitWsMouse.pressed ? 11 : 17)
                                scale: commitWsMouse.pressed ? 0.94 : 1.0
                                color: commitWsMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    id: commitWsTxt
                                    anchors.centerIn: parent
                                    text: "Save"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Bold
                                    color: Theme.m3OnPrimary
                                }

                                MouseArea {
                                    id: commitWsMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.saveCurrentSession()
                                }
                            }
                        }
                    }

                    Flickable {
                        id: wsPillsFlick
                        visible: root.sessions.length > 0
                        Layout.fillWidth: true
                        implicitHeight: 30
                        contentWidth: wsPillRow.implicitWidth
                        contentHeight: 30
                        clip: true

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                const d = Math.abs(event.pixelDelta.x) > Math.abs(event.pixelDelta.y)
                                    ? event.pixelDelta.x
                                    : (event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y);
                                const maxX = Math.max(0, wsPillsFlick.contentWidth - wsPillsFlick.width);
                                wsPillsFlick.contentX = Math.max(0, Math.min(maxX, wsPillsFlick.contentX - d * 0.6));
                                event.accepted = true;
                            }
                        }

                        Row {
                            id: wsPillRow
                            spacing: 6

                            Repeater {
                                model: root.sessions

                                delegate: Rectangle {
                                    id: wsPill
                                    required property var modelData
                                    readonly property bool confirmingDel: root.confirmDeleteSessionId === Number(wsPill.modelData.id || -1)
                                    implicitHeight: 30
                                    implicitWidth: wsPillInner.implicitWidth + 14
                                    radius: Theme.r(wsOpenMouse.pressed ? 10 : 15)
                                    scale: wsOpenMouse.pressed ? 0.95 : 1.0
                                    color: confirmingDel
                                        ? Theme.m3ErrorContainer
                                        : (wsOpenMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    RowLayout {
                                        id: wsPillInner
                                        anchors.centerIn: parent
                                        spacing: 4

                                        Item {
                                            implicitHeight: 28
                                            implicitWidth: wsNameLbl.implicitWidth + 6

                                            Text {
                                                id: wsNameLbl
                                                anchors.centerIn: parent
                                                text: String(wsPill.modelData.name || "") + " · " + Number(wsPill.modelData.windowCount || 0)
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: Font.DemiBold
                                                color: wsPill.confirmingDel ? Theme.m3OnErrorContainer : Theme.m3Ink
                                            }

                                            MouseArea {
                                                id: wsOpenMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onEntered: {
                                                    const apps = Array.isArray(wsPill.modelData.apps) ? wsPill.modelData.apps : [];
                                                    if (apps.length > 0) {
                                                        const desc = apps.slice(0, 4).map(a => String(a.appid || a.execBin || "app") + "@T" + a.tag).join(", ");
                                                        root.previewSessionText = (wsPill.modelData.created ? (wsPill.modelData.created + " · ") : "") + desc + (apps.length > 4 ? (" +" + (apps.length - 4)) : "");
                                                    }
                                                }
                                                onExited: root.previewSessionText = ""
                                                onClicked: root.restoreSession(wsPill.modelData.id)
                                            }
                                        }

                                        Rectangle {
                                            implicitWidth: wsPill.confirmingDel ? (delConfLbl.implicitWidth + 10) : 18
                                            implicitHeight: 18
                                            radius: Theme.r(9)
                                            scale: wsDelMouse.pressed ? 0.88 : 1.0
                                            color: wsPill.confirmingDel ? Theme.m3Error : (wsDelMouse.containsMouse ? Theme.m3ErrorContainer : "transparent")
                                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                            Text {
                                                id: delConfLbl
                                                anchors.centerIn: parent
                                                text: wsPill.confirmingDel ? "Del?" : "󰅖"
                                                font.family: wsPill.confirmingDel ? Theme.fontFamily : Theme.iconFont
                                                font.pixelSize: Theme.fs(9)
                                                font.weight: Font.Bold
                                                color: wsPill.confirmingDel ? Theme.m3OnError : (wsDelMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim)
                                            }

                                            MouseArea {
                                                id: wsDelMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.deleteSession(wsPill.modelData.id)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Windows List
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.r(24)
                color: Theme.m3PaneBg
                border.width: 1
                border.color: Theme.m3Line
                clip: true

                ListView {
                    id: winList
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6
                    clip: true
                    model: root.filteredClients

                    add: Transition {
                        enabled: !Theme.reducedMotion
                        ParallelAnimation {
                            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.animFast; easing.type: Easing.OutCubic }
                            NumberAnimation { property: "scale"; from: 0.96; to: 1.0; duration: Theme.animFast; easing.type: Easing.OutCubic }
                        }
                    }
                    remove: Transition {
                        enabled: !Theme.reducedMotion
                        ParallelAnimation {
                            NumberAnimation { property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.OutCubic }
                            NumberAnimation { property: "scale"; to: 0.94; duration: Theme.animFast; easing.type: Easing.OutCubic }
                        }
                    }
                    displaced: Transition {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { property: "y"; duration: Theme.animFast; easing.type: Easing.OutCubic }
                    }

                    delegate: Rectangle {
                        id: winRow
                        required property var modelData
                        required property int index

                        readonly property bool isSelected: winRow.index === root.selectedIndex
                        readonly property string appId: String(winRow.modelData.appid || "")
                        readonly property int cid: parseInt(winRow.modelData.id || 0, 10)
                        readonly property int firstTag: (Array.isArray(winRow.modelData.tags) && winRow.modelData.tags.length > 0)
                            ? Number(winRow.modelData.tags[0])
                            : 0
                        readonly property bool moveTagOpen: winRow.cid > 0 && root.moveTagClientId === winRow.cid

                        width: winList.width
                        height: winRow.moveTagOpen ? 92 : 54
                        radius: Theme.r(rowMouse.pressed ? 14 : 20)
                        scale: rowMouse.pressed ? 0.985 : 1.0
                        color: winRow.isSelected
                            ? Theme.m3PrimaryContainer
                            : (rowMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        MouseArea {
                            id: rowMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: root.selectedIndex = winRow.index
                            onClicked: root.focusClient(winRow.modelData)
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            anchors.topMargin: 8
                            anchors.bottomMargin: 8
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    implicitWidth: 34
                                    implicitHeight: 34
                                    radius: Theme.r(12)
                                    color: appIc.visible ? "transparent" : (winRow.isSelected ? Theme.m3Primary : Theme.m3SurfaceHigh)

                                    IconImage {
                                        id: appIc
                                        anchors.fill: parent
                                        asynchronous: true
                                        readonly property string resolvedIcon: root.resolveClientIcon(winRow.appId)
                                        source: resolvedIcon
                                        visible: resolvedIcon.length > 0 && status === Image.Ready
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: !appIc.visible
                                        text: "󰖯"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(16)
                                        color: winRow.isSelected ? Theme.m3OnPrimary : Theme.m3Primary
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Rectangle {
                                            visible: !!winRow.modelData.is_focused
                                            implicitWidth: 7
                                            implicitHeight: 7
                                            radius: 3.5
                                            color: winRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Primary
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: String(winRow.modelData.title || winRow.appId || "Untitled")
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(12)
                                            font.weight: winRow.isSelected ? Font.Bold : Font.DemiBold
                                            color: winRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                                        }
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: winRow.appId
                                            + (winRow.modelData.monitor ? (" · " + winRow.modelData.monitor) : "")
                                            + (winRow.modelData.is_focused ? " · Active" : "")
                                            + (winRow.modelData.is_floating ? " · Float" : "")
                                            + (winRow.modelData.is_fullscreen ? " · Full" : "")
                                            + (winRow.modelData.is_global ? " · Global" : "")
                                            + (winRow.modelData.is_overlay ? " · Top" : "")
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                        color: winRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                    }
                                }

                                // Clickable Workspace Tag Chip -> Move to Tag 1..9
                                Rectangle {
                                    visible: winRow.firstTag > 0
                                    implicitHeight: 24
                                    implicitWidth: tagChipLbl.implicitWidth + 14
                                    radius: Theme.r(12)
                                    scale: mvTagMouse.pressed ? 0.93 : 1.0
                                    color: winRow.moveTagOpen
                                        ? Theme.m3Primary
                                        : (winRow.isSelected ? Theme.m3Primary : Theme.m3SecondaryContainer)
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        id: tagChipLbl
                                        anchors.centerIn: parent
                                        text: root.wsLabel(winRow.firstTag)
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(9)
                                        font.weight: Font.Bold
                                        color: (winRow.moveTagOpen || winRow.isSelected) ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                                    }

                                    MouseArea {
                                        id: mvTagMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: root.hoveredActionLabel = "Move window to another tag (Ctrl+1..9)"
                                        onExited: root.hoveredActionLabel = ""
                                        onClicked: root.moveTagClientId = winRow.moveTagOpen ? 0 : winRow.cid
                                    }
                                }

                                // Sticky / Global Toggle
                                Rectangle {
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: Theme.r(globMouse.pressed ? 8 : 13)
                                    scale: globMouse.pressed ? 0.90 : 1.0
                                    color: winRow.modelData.is_global
                                        ? Theme.m3Primary
                                        : (globMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰐃"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(11)
                                        color: winRow.modelData.is_global ? Theme.m3OnPrimary : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: globMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: root.hoveredActionLabel = "Toggle Sticky / All Tags (Ctrl+G)"
                                        onExited: root.hoveredActionLabel = ""
                                        onClicked: root.toggleClientState(winRow.modelData, "toggleglobal")
                                    }
                                }

                                // Always on Top / Overlay Toggle
                                Rectangle {
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: Theme.r(ovlMouse.pressed ? 8 : 13)
                                    scale: ovlMouse.pressed ? 0.90 : 1.0
                                    color: winRow.modelData.is_overlay
                                        ? Theme.m3Primary
                                        : (ovlMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰁝"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(11)
                                        color: winRow.modelData.is_overlay ? Theme.m3OnPrimary : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: ovlMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: root.hoveredActionLabel = "Toggle Always-on-Top (Ctrl+O)"
                                        onExited: root.hoveredActionLabel = ""
                                        onClicked: root.toggleClientState(winRow.modelData, "toggleoverlay")
                                    }
                                }

                                // Inline Float Toggle
                                Rectangle {
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: Theme.r(floatMouse.pressed ? 8 : 13)
                                    scale: floatMouse.pressed ? 0.90 : 1.0
                                    color: winRow.modelData.is_floating
                                        ? Theme.m3Primary
                                        : (floatMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰒄"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(11)
                                        color: winRow.modelData.is_floating ? Theme.m3OnPrimary : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: floatMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: root.hoveredActionLabel = "Toggle Floating (Ctrl+F)"
                                        onExited: root.hoveredActionLabel = ""
                                        onClicked: root.toggleClientState(winRow.modelData, "togglefloating")
                                    }
                                }

                                // Inline Fullscreen Toggle
                                Rectangle {
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: Theme.r(fullMouse.pressed ? 8 : 13)
                                    scale: fullMouse.pressed ? 0.90 : 1.0
                                    color: winRow.modelData.is_fullscreen
                                        ? Theme.m3Primary
                                        : (fullMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰊓"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(11)
                                        color: winRow.modelData.is_fullscreen ? Theme.m3OnPrimary : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: fullMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: root.hoveredActionLabel = "Toggle Fullscreen (Ctrl+M)"
                                        onExited: root.hoveredActionLabel = ""
                                        onClicked: root.toggleClientState(winRow.modelData, "togglefullscreen")
                                    }
                                }

                                Rectangle {
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: Theme.r(killMouse.pressed ? 8 : 13)
                                    scale: killMouse.pressed ? 0.90 : 1.0
                                    color: killMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceHigh
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰅖"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(11)
                                        color: killMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: killMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: root.hoveredActionLabel = "Close Window (Ctrl+W / Shift+Del)"
                                        onExited: root.hoveredActionLabel = ""
                                        onClicked: root.closeClient(winRow.modelData)
                                    }
                                }
                            }

                            // Inline Move-to-Tag Picker Bar
                            RowLayout {
                                visible: winRow.moveTagOpen
                                Layout.fillWidth: true
                                spacing: 4

                                Text {
                                    text: "Move to:"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Bold
                                    color: winRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                }

                                Repeater {
                                    model: [1, 2, 3, 4, 5, 6, 7, 8, 9]
                                    delegate: Rectangle {
                                        id: mvTagNum
                                        required property int modelData
                                        readonly property bool curTag: Array.isArray(winRow.modelData.tags) && winRow.modelData.tags.indexOf(mvTagNum.modelData) >= 0
                                        implicitWidth: 26
                                        implicitHeight: 22
                                        radius: Theme.r(11)
                                        color: mvTagNum.curTag ? Theme.m3Primary : (mvNumMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                        Text {
                                            anchors.centerIn: parent
                                            text: String(mvTagNum.modelData)
                                            font.family: Theme.monoFont
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Bold
                                            color: mvTagNum.curTag ? Theme.m3OnPrimary : Theme.m3Ink
                                        }
                                        MouseArea {
                                            id: mvNumMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.moveClientToTag(winRow.modelData, mvTagNum.modelData)
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: root.filteredClients.length === 0
                    text: "No open windows found"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    color: Theme.m3InkDim
                }
            }

            // Compact Footer Hints + Action Tooltip
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: root.hoveredActionLabel.length > 0
                        ? root.hoveredActionLabel
                        : "Enter Focus · Ctrl+F Float · Ctrl+M Full · Ctrl+G Sticky · Ctrl+O Top · Ctrl+1..9 Move · Ctrl+W Close"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    color: root.hoveredActionLabel.length > 0 ? Theme.m3Primary : Theme.m3InkDim
                }

                Text {
                    text: root.filteredClients.length + (root.filteredClients.length === 1 ? " window" : " windows")
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    color: Theme.m3InkDim
                }
            }
        }
    }
}
