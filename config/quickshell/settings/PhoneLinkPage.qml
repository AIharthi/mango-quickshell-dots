pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."
import "../m3"

ColumnLayout {
    id: root
    spacing: 12

    property string activeTab: "quickshare" // "quickshare" | "audio"
    property var linkStatus: ({})
    property bool busy: false
    property string statusMsg: ""
    property bool statusIsError: false
    property string selectedPeerId: ""
    property string manualTarget: ""
    property string manualFilePath: ""
    property var stagedFiles: []

    readonly property bool daemonRunning: !!(linkStatus && linkStatus.daemonRunning)
    readonly property bool qsEnabled: !!(linkStatus && linkStatus.quickShareEnabled)
    readonly property string qsVisibility: (linkStatus && linkStatus.quickShareVisibility) ? String(linkStatus.quickShareVisibility) : "visible"
    readonly property bool qsAutoAccept: !!(linkStatus && linkStatus.quickShareAutoAccept)
    readonly property string receiveDir: (linkStatus && linkStatus.receiveDir) ? String(linkStatus.receiveDir) : "~/Downloads"
    readonly property var peersList: (linkStatus && Array.isArray(linkStatus.peers)) ? linkStatus.peers : []
    readonly property var transfersList: (linkStatus && Array.isArray(linkStatus.transfers)) ? linkStatus.transfers : []
    readonly property var pendingConsent: {
        for (let i = 0; i < root.transfersList.length; i++) {
            if (root.transfersList[i] && root.transfersList[i].state === "waiting_consent" && root.transfersList[i].direction === "inbound")
                return root.transfersList[i];
        }
        return null;
    }

    readonly property var localIps: (linkStatus && Array.isArray(linkStatus.localIps)) ? linkStatus.localIps : []
    readonly property int qsPort: (linkStatus && linkStatus.quickSharePort) ? Number(linkStatus.quickSharePort) : 48721
    readonly property int audioCtrlPort: (linkStatus && linkStatus.audioCtrlPort) ? Number(linkStatus.audioCtrlPort) : 48722
    readonly property int audioUdpPort: (linkStatus && linkStatus.audioUdpPort) ? Number(linkStatus.audioUdpPort) : 48723
    readonly property string firewallBackend: (linkStatus && linkStatus.firewallBackend) ? String(linkStatus.firewallBackend) : "none"
    readonly property bool firewallActive: !!(linkStatus && linkStatus.firewallActive)
    readonly property bool firewallOpen: (linkStatus && typeof linkStatus.firewallOpen === "boolean") ? linkStatus.firewallOpen : true
    readonly property var firewallMissingPorts: (linkStatus && Array.isArray(linkStatus.firewallMissingPorts)) ? linkStatus.firewallMissingPorts : []
    readonly property string audioPin: (linkStatus && linkStatus.audioPin) ? String(linkStatus.audioPin) : "------"
    readonly property bool audioRequirePin: !!(linkStatus && linkStatus.audioRequirePin)
    readonly property bool audioPcToPhone: !!(linkStatus && linkStatus.audioPcToPhone)
    readonly property string audioPcToPhoneMode: (linkStatus && linkStatus.audioPcToPhoneMode) ? String(linkStatus.audioPcToPhoneMode) : "virtual_sink"
    readonly property bool audioAutoSwitchSink: !!(linkStatus && linkStatus.audioAutoSwitchSink)
    readonly property bool audioPhoneMicToPc: !!(linkStatus && linkStatus.audioPhoneMicToPc)
    readonly property bool audioAutoSwitchSource: !!(linkStatus && linkStatus.audioAutoSwitchSource)
    readonly property bool audioPhoneMediaToPc: !!(linkStatus && linkStatus.audioPhoneMediaToPc)
    readonly property int audioJitterMs: (linkStatus && linkStatus.audioJitterMs) ? Number(linkStatus.audioJitterMs) : 25
    readonly property var audioSession: (linkStatus && linkStatus.audioSession) ? linkStatus.audioSession : ({})
    readonly property bool audioConnected: !!(audioSession && audioSession.connected)
    readonly property var trustedDevices: (linkStatus && Array.isArray(linkStatus.trustedAudioDevices)) ? linkStatus.trustedAudioDevices : []

    readonly property bool hasActiveTransfer: {
        for (let i = 0; i < root.transfersList.length; i++) {
            const st = root.transfersList[i] ? String(root.transfersList[i].state || "") : "";
            if (st === "handshaking" || st === "waiting_consent" || st === "transferring")
                return true;
        }
        return false;
    }

    function applyStatusJson(raw: string): void {
        const clean = (raw || "").trim();
        if (clean.length === 0)
            return;
        try {
            const d = JSON.parse(clean);
            if (!d || typeof d !== "object")
                return;
            if (d.ok === false && d.error) {
                root.statusMsg = String(d.error);
                root.statusIsError = true;
                return;
            }
            if (d.message && d.ok === true && !("daemonRunning" in d)) {
                root.statusMsg = String(d.message);
                root.statusIsError = false;
                root.refresh();
                return;
            }
            root.linkStatus = d;
            if (root.selectedPeerId.length === 0 && Array.isArray(d.peers) && d.peers.length > 0)
                root.selectedPeerId = String(d.peers[0].id || "");
        } catch (err) {}
    }

    function refresh(): void {
        if (!statusProc.running)
            statusProc.running = true;
    }

    function runAction(argsList, label: string): void {
        if (actionProc.running)
            return;
        root.busy = true;
        if (label && label.length > 0) {
            root.statusMsg = label;
            root.statusIsError = false;
        }
        actionProc.command = [Quickshell.shellPath("scripts/manage-link.sh")].concat(argsList);
        actionProc.running = true;
    }

    function pullPendingFromShellState(): void {
        if (ShellState.pendingPhoneLinkSubTab === "quickshare" || ShellState.pendingPhoneLinkSubTab === "audio") {
            root.activeTab = ShellState.pendingPhoneLinkSubTab;
            ShellState.pendingPhoneLinkSubTab = "";
        }
        if (Array.isArray(ShellState.pendingQuickShareFiles) && ShellState.pendingQuickShareFiles.length > 0) {
            const merged = root.stagedFiles.slice();
            for (let i = 0; i < ShellState.pendingQuickShareFiles.length; i++) {
                const p = String(ShellState.pendingQuickShareFiles[i] || "").trim();
                if (p.length > 0 && merged.indexOf(p) === -1)
                    merged.push(p);
            }
            root.stagedFiles = merged;
            ShellState.pendingQuickShareFiles = [];
            root.activeTab = "quickshare";
        }
    }

    function selectedTarget(): string {
        if (root.manualTarget.trim().length > 0)
            return root.manualTarget.trim();
        return root.selectedPeerId;
    }

    function formatBytes(n: real): string {
        const v = Number(n || 0);
        if (v < 1024) return Math.round(v) + " B";
        if (v < 1024 * 1024) return (v / 1024).toFixed(1) + " KB";
        if (v < 1024 * 1024 * 1024) return (v / (1024 * 1024)).toFixed(1) + " MB";
        return (v / (1024 * 1024 * 1024)).toFixed(2) + " GB";
    }

    function baseName(p: string): string {
        const parts = String(p || "").split("/");
        return parts.length > 0 ? parts[parts.length - 1] : p;
    }

    property bool _didInitialScan: false

    Component.onCompleted: {
        root.pullPendingFromShellState();
        root.runAction(["ensure"], "");
        initialScanTimer.restart();
    }

    Connections {
        target: ShellState
        function onPendingQuickShareFilesChanged() {
            root.pullPendingFromShellState();
        }
        function onPendingPhoneLinkSubTabChanged() {
            root.pullPendingFromShellState();
        }
    }

    Timer {
        id: initialScanTimer
        interval: 600
        repeat: false
        onTriggered: {
            if (!root._didInitialScan && !actionProc.running
                && root.activeTab === "quickshare" && root.daemonRunning && root.qsEnabled) {
                root._didInitialScan = true;
                root.runAction(["scan"], "");
            }
        }
    }

    Timer {
        id: pollTimer
        interval: (root.audioConnected || root.hasActiveTransfer) ? 750 : 2200
        running: true
        repeat: true
        onTriggered: root.refresh()
    }

    Process {
        id: statusProc
        command: [Quickshell.shellPath("scripts/manage-link.sh"), "status"]
        stdout: StdioCollector {
            onStreamFinished: root.applyStatusJson(text)
        }
    }

    Process {
        id: actionProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.busy = false;
                root.applyStatusJson(text);
            }
        }
        onExited: (code) => {
            root.busy = false;
            if (code !== 0 && root.statusMsg.length === 0) {
                root.statusMsg = "Action failed";
                root.statusIsError = true;
            }
        }
    }

    // --- Header + Segmented Mode Bar ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: hdrCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: hdrCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    implicitWidth: 40
                    implicitHeight: 40
                    radius: Theme.isSimple ? 0 : Theme.r(12)
                    color: root.daemonRunning ? Theme.m3PrimaryContainer : Theme.m3SurfaceHighest

                    Text {
                        anchors.centerIn: parent
                        text: "󰄜"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(18)
                        color: root.daemonRunning ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        text: "Phone & Link (Android)"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(14)
                        font.weight: Font.Bold
                        color: Theme.m3Ink
                    }

                    Text {
                        text: root.daemonRunning
                            ? ("Online on " + (root.localIps.length > 0 ? root.localIps[0] : "LAN") + " | Quick Share :" + ((root.linkStatus && root.linkStatus.quickSharePort) ? root.linkStatus.quickSharePort : 48721) + " | Audio :" + root.audioCtrlPort)
                            : "Link daemon stopped (click Start Daemon to enable Quick Share and Wi-Fi Audio)"
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Theme.m3InkDim
                    }
                }

                M3Btn {
                    compact: true
                    variant: root.daemonRunning ? "tonal" : "filled"
                    icon: root.daemonRunning ? "󰓛" : "󰐊"
                    text: root.daemonRunning ? "Stop" : "Start Daemon"
                    onClicked: root.runAction([root.daemonRunning ? "stop" : "ensure"], root.daemonRunning ? "Stopping daemon..." : "Starting daemon...")
                }
            }

            M3Seg {
                Layout.fillWidth: true
                current: root.activeTab
                options: [
                    { value: "quickshare", label: "Quick Share (Files)", icon: "󰒢" },
                    { value: "audio",      label: "Wi-Fi Audio Bridge",  icon: "󰋋" }
                ]
                onChosen: v => { root.activeTab = v; }
            }

            Text {
                visible: root.statusMsg.length > 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.statusMsg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                color: root.statusIsError ? Theme.m3Error : Theme.m3Primary
            }
        }
    }

    // --- Firewall Warning Banner ---
    Rectangle {
        Layout.fillWidth: true
        visible: root.firewallActive && !root.firewallOpen
        implicitHeight: fwRow.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3ErrorContainer
        border.width: 1
        border.color: Theme.m3Error

        RowLayout {
            id: fwRow
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            Text {
                text: "󰒃"
                font.family: Theme.iconFont
                font.pixelSize: Theme.fs(18)
                color: Theme.m3OnErrorContainer
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    text: "Firewall (" + root.firewallBackend + ") is blocking Aurora Link"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.m3OnErrorContainer
                }

                Text {
                    text: "Blocked ports: " + (root.firewallMissingPorts.length > 0 ? root.firewallMissingPorts.join(", ") : (root.qsPort + "/tcp, " + root.audioCtrlPort + "/tcp, " + root.audioUdpPort + "/udp"))
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    color: Theme.m3OnErrorContainer
                }
            }

            M3Btn {
                compact: true
                variant: "danger"
                icon: "󰒃"
                text: "Allow in Firewall"
                onClicked: root.runAction(["open-firewall", String(root.qsPort), String(root.audioCtrlPort), String(root.audioUdpPort)], "Requesting permission to open firewall ports...")
            }
        }
    }

    // =========================================================================
    // TAB 1: ANDROID QUICK SHARE (FILES & TEXT)
    // =========================================================================
    ColumnLayout {
        Layout.fillWidth: true
        visible: root.activeTab === "quickshare"
        spacing: 10

        // Highlighted Incoming Transfer Consent Banner
        Rectangle {
            Layout.fillWidth: true
            visible: root.pendingConsent !== null
            implicitHeight: consentCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3PrimaryContainer
            border.width: 1
            border.color: Theme.m3Primary

            ColumnLayout {
                id: consentCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: "󰇚"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(18)
                        color: Theme.m3OnPrimaryContainer
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: root.pendingConsent ? ("Incoming Quick Share from " + root.pendingConsent.peerName) : ""
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.Bold
                            color: Theme.m3OnPrimaryContainer
                        }

                        Text {
                            text: {
                                if (!root.pendingConsent) return "";
                                const fs = Array.isArray(root.pendingConsent.files) ? root.pendingConsent.files : [];
                                const summary = fs.length > 0 ? (fs.join(", ") + " (" + root.formatBytes(root.pendingConsent.totalBytes) + ")") : String(root.pendingConsent.textPreview || "Text");
                                return summary + " | PIN: " + String(root.pendingConsent.pinCode || "----");
                            }
                            wrapMode: Text.WordWrap
                            Layout.fillWidth: true
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.m3OnPrimaryContainer
                        }
                    }

                    M3Btn {
                        compact: true
                        variant: "danger"
                        text: "Decline"
                        onClicked: {
                            if (root.pendingConsent)
                                root.runAction(["reject", root.pendingConsent.id], "Declining transfer...");
                        }
                    }

                    M3Btn {
                        compact: true
                        variant: "filled"
                        text: "Accept"
                        onClicked: {
                            if (root.pendingConsent)
                                root.runAction(["accept", root.pendingConsent.id], "Accepting transfer...");
                        }
                    }
                }
            }
        }

        // Quick Share Settings
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4

            M3SettingRow {
                icon: "󰒢"
                label: "Enable Android Quick Share"
                desc: "Advertise this PC over local Wi-Fi mDNS (_FC9F5ED42C8A._tcp) so Android phones can send files directly"
                lit: root.qsEnabled
                joinNext: true

                ToggleSwitch {
                    checked: root.qsEnabled
                    onToggled: root.runAction(["config", "quickShareEnabled", root.qsEnabled ? "false" : "true"], "")
                }
            }

            M3SettingRow {
                icon: "󰈈"
                label: "Visibility"
                desc: "Control whether nearby Android devices can discover this PC"
                joinPrev: true
                joinNext: true

                M3Seg {
                    compact: true
                    current: root.qsVisibility
                    options: [
                        { value: "visible",   label: "Everyone" },
                        { value: "temporary", label: "Temp" },
                        { value: "invisible", label: "Hidden" }
                    ]
                    onChosen: v => root.runAction(["config", "quickShareVisibility", v], "")
                }
            }

            M3SettingRow {
                icon: "󰄬"
                label: "Auto-accept incoming files"
                desc: "Skip consent prompt and save directly to " + root.receiveDir
                lit: root.qsAutoAccept
                joinPrev: true
                joinNext: true

                ToggleSwitch {
                    checked: root.qsAutoAccept
                    onToggled: root.runAction(["config", "quickShareAutoAccept", root.qsAutoAccept ? "false" : "true"], "")
                }
            }

            M3SettingRow {
                icon: "󰉋"
                label: "Downloads Folder"
                desc: root.receiveDir
                joinPrev: true

                M3Btn {
                    compact: true
                    variant: "tonal"
                    icon: "󰏌"
                    text: "Open"
                    onClicked: Quickshell.execDetached(["qs", "ipc", "call", "aurora", "openFiles", root.receiveDir])
                }
            }
        }

        // Send to Android Card
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: sendCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            ColumnLayout {
                id: sendCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: "Send to Android (Quick Share)"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                        color: Theme.m3Ink
                    }

                    M3Btn {
                        compact: true
                        variant: "tonal"
                        icon: "󰑐"
                        text: "Scan Nearby"
                        onClicked: root.runAction(["scan"], "Scanning local Wi-Fi for Android Quick Share...")
                    }
                }

                // Discovered Peers
                Repeater {
                    model: root.peersList

                    delegate: Rectangle {
                        id: peerRow
                        required property var modelData
                        readonly property bool isSel: root.selectedPeerId === String(peerRow.modelData.id || "")
                        Layout.fillWidth: true
                        implicitHeight: 42
                        radius: Theme.r(12)
                        color: isSel ? Theme.m3SecondaryContainer : Theme.m3SurfaceLow
                        border.width: 1
                        border.color: isSel ? Theme.m3Primary : Theme.m3Line

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 10

                            Text {
                                text: Number(peerRow.modelData.deviceType || 1) === 2 ? "󰓷" : "󰄜"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(16)
                                color: peerRow.isSel ? Theme.m3Primary : Theme.m3InkDim
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    text: String(peerRow.modelData.name || "Android")
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.Medium
                                    color: Theme.m3Ink
                                }

                                Text {
                                    text: String(peerRow.modelData.ip || "") + ":" + String(peerRow.modelData.port || "")
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(10)
                                    color: Theme.m3InkDim
                                }
                            }

                            Text {
                                visible: peerRow.isSel
                                text: "Selected"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: Theme.m3Primary
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.selectedPeerId = String(peerRow.modelData.id || "");
                                root.manualTarget = "";
                            }
                        }
                    }
                }

                Text {
                    visible: root.peersList.length === 0
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "No Android Quick Share devices visible yet. Open Quick Share on your phone (set visibility to Everyone) and tap Scan Nearby, or enter ip:port below."
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.m3InkDim
                }

                // Manual ip:port input
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 36
                    radius: Theme.r(10)
                    color: Theme.m3SurfaceLow
                    border.width: 1
                    border.color: Theme.m3Line

                    TextInput {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        verticalAlignment: TextInput.AlignVCenter
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(11)
                        color: Theme.m3Ink
                        text: root.manualTarget
                        onTextChanged: root.manualTarget = text

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            visible: parent.text.length === 0
                            text: "Optional manual target (e.g. 192.168.1.42:12345)"
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(11)
                            color: Theme.m3InkDim
                        }
                    }
                }

                // Staged Files List
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 34
                            radius: Theme.r(10)
                            color: Theme.m3SurfaceLow
                            border.width: 1
                            border.color: Theme.m3Line

                            TextInput {
                                id: filePathInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(11)
                                color: Theme.m3Ink
                                text: root.manualFilePath
                                onTextChanged: root.manualFilePath = text

                                Text {
                                    anchors.fill: parent
                                    verticalAlignment: Text.AlignVCenter
                                    visible: parent.text.length === 0
                                    text: "Add file path (or right-click files in Aurora Files -> Quick Share)"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.m3InkDim
                                }
                            }
                        }

                        M3Btn {
                            compact: true
                            variant: "tonal"
                            text: "Stage"
                            buttonEnabled: root.manualFilePath.trim().length > 0
                            onClicked: {
                                const p = root.manualFilePath.trim();
                                if (p.length > 0 && root.stagedFiles.indexOf(p) === -1) {
                                    const next = root.stagedFiles.slice();
                                    next.push(p);
                                    root.stagedFiles = next;
                                }
                                root.manualFilePath = "";
                            }
                        }

                        M3Btn {
                            compact: true
                            variant: "tonal"
                            icon: "󰉋"
                            text: "Browse"
                            onClicked: Quickshell.execDetached(["qs", "ipc", "call", "aurora", "openFiles", ""])
                        }
                    }

                    Flow {
                        Layout.fillWidth: true
                        visible: root.stagedFiles.length > 0
                        spacing: 6

                        Repeater {
                            model: root.stagedFiles

                            delegate: Rectangle {
                                id: chip
                                required property string modelData
                                implicitHeight: 26
                                implicitWidth: chipRow.implicitWidth + 16
                                radius: Theme.r(13)
                                color: Theme.m3SecondaryContainer

                                RowLayout {
                                    id: chipRow
                                    anchors.centerIn: parent
                                    spacing: 6

                                    Text {
                                        text: root.baseName(chip.modelData)
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        color: Theme.m3OnSecondaryContainer
                                    }

                                    Text {
                                        text: "󰅖"
                                        font.family: Theme.iconFont
                                        font.pixelSize: Theme.fs(11)
                                        color: Theme.m3OnSecondaryContainer

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                root.stagedFiles = root.stagedFiles.filter(f => f !== chip.modelData);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        M3Btn {
                            compact: true
                            variant: "filled"
                            icon: "󰒢"
                            text: "Send Files (" + root.stagedFiles.length + ")"
                            buttonEnabled: root.stagedFiles.length > 0 && root.selectedTarget().length > 0
                            onClicked: {
                                const target = root.selectedTarget();
                                const args = ["send", target].concat(root.stagedFiles);
                                root.runAction(args, "Sending " + root.stagedFiles.length + " file(s)...");
                                root.stagedFiles = [];
                            }
                        }

                        M3Btn {
                            compact: true
                            variant: "tonal"
                            icon: "󰆒"
                            text: "Send Clipboard"
                            buttonEnabled: root.selectedTarget().length > 0
                            onClicked: {
                                const target = root.selectedTarget();
                                Quickshell.execDetached([
                                    "sh", "-c",
                                    "txt=\"$(wl-paste --no-newline 2>/dev/null || true)\"; if [ -n \"$txt\" ]; then exec \"$1\" send-text \"$2\" \"$txt\"; fi",
                                    "_", Quickshell.shellPath("scripts/manage-link.sh"), target
                                ]);
                                root.statusMsg = "Sent clipboard text to " + target;
                                root.statusIsError = false;
                            }
                        }

                        M3Btn {
                            compact: true
                            variant: "tonal"
                            icon: "󰆏"
                            text: "Clear Staged"
                            visible: root.stagedFiles.length > 0
                            onClicked: { root.stagedFiles = []; }
                        }
                    }
                }
            }
        }

        // Transfers History
        Rectangle {
            Layout.fillWidth: true
            visible: root.transfersList.length > 0
            implicitHeight: txCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            ColumnLayout {
                id: txCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        Layout.fillWidth: true
                        text: "Transfers"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                        color: Theme.m3Ink
                    }

                    M3Btn {
                        compact: true
                        variant: "text"
                        text: "Clear"
                        onClicked: root.runAction(["clear-history"], "")
                    }
                }

                Repeater {
                    model: root.transfersList

                    delegate: Rectangle {
                        id: txRow
                        required property var modelData
                        readonly property string st: String(txRow.modelData.state || "")
                        readonly property real totalB: Math.max(1, Number(txRow.modelData.totalBytes || 1))
                        readonly property real doneB: Number(txRow.modelData.transferredBytes || 0)
                        readonly property real pct: Math.max(0.0, Math.min(1.0, doneB / totalB))
                        Layout.fillWidth: true
                        implicitHeight: txItemCol.implicitHeight + 16
                        radius: Theme.r(12)
                        color: Theme.m3SurfaceLow
                        border.width: 1
                        border.color: Theme.m3Line

                        ColumnLayout {
                            id: txItemCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Text {
                                    text: txRow.modelData.direction === "inbound" ? "󰇚" : "󰕒"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(14)
                                    color: Theme.m3Primary
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: {
                                        const fs = Array.isArray(txRow.modelData.files) ? txRow.modelData.files : [];
                                        const what = fs.length > 0 ? fs.join(", ") : String(txRow.modelData.textPreview || "Payload");
                                        return String(txRow.modelData.peerName || "Android") + " | " + what;
                                    }
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Medium
                                    color: Theme.m3Ink
                                }

                                Text {
                                    visible: String(txRow.modelData.pinCode || "").length > 0
                                    text: "PIN " + String(txRow.modelData.pinCode || "")
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(10)
                                    color: Theme.m3Primary
                                }

                                Text {
                                    text: txRow.st
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Bold
                                    color: txRow.st === "finished" ? Theme.success : (txRow.st === "failed" || txRow.st === "rejected" ? Theme.m3Error : Theme.m3InkDim)
                                }

                                M3Btn {
                                    visible: txRow.st === "waiting_consent" || txRow.st === "transferring"
                                    compact: true
                                    variant: "danger"
                                    text: "Cancel"
                                    onClicked: root.runAction(["cancel", String(txRow.modelData.id || "")], "Cancelling...")
                                }
                            }

                            Rectangle {
                                visible: txRow.st === "transferring"
                                Layout.fillWidth: true
                                implicitHeight: 4
                                radius: 2
                                color: Theme.m3Track

                                Rectangle {
                                    width: parent.width * txRow.pct
                                    height: parent.height
                                    radius: 2
                                    color: Theme.m3Primary
                                }
                            }

                            Text {
                                visible: String(txRow.modelData.error || "").length > 0
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: String(txRow.modelData.error || "")
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Theme.m3Error
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // TAB 2: BIDIRECTIONAL WI-FI AUDIO BRIDGE
    // =========================================================================
    ColumnLayout {
        Layout.fillWidth: true
        visible: root.activeTab === "audio"
        spacing: 10

        // Connection & PIN Card
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: audioConnCol.implicitHeight + 24
            radius: Theme.r(22)
            color: root.audioConnected ? Theme.m3PrimaryContainer : Theme.m3SurfaceC
            border.width: 1
            border.color: root.audioConnected ? Theme.m3Primary : Theme.m3Line

            ColumnLayout {
                id: audioConnCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: root.audioConnected ? "󰋋" : "󰤨"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(18)
                        color: root.audioConnected ? Theme.m3OnPrimaryContainer : Theme.m3Primary
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: root.audioConnected
                                ? ("Connected: " + String(root.audioSession.deviceName || "Android") + " (" + String(root.audioSession.peerIp || "") + ")")
                                : "Ready for Aurora Link Android App"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.Bold
                            color: root.audioConnected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                        }

                        Text {
                            text: root.audioConnected
                                ? ("RTT " + String(root.audioSession.rttMs || 0) + " ms | Dropped " + String(root.audioSession.droppedPackets || 0) + " pkts")
                                : ("IP: " + (root.localIps.length > 0 ? root.localIps.join(", ") : "detecting...") + " | TCP " + root.audioCtrlPort + " / UDP " + root.audioUdpPort)
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(10)
                            color: root.audioConnected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                        }
                    }

                    M3Btn {
                        visible: root.audioConnected
                        compact: true
                        variant: "danger"
                        text: "Disconnect"
                        onClicked: root.runAction(["disconnect-audio"], "Disconnecting audio...")
                    }
                }

                // Live Audio Level Bars when connected
                ColumnLayout {
                    visible: root.audioConnected
                    Layout.fillWidth: true
                    spacing: 4

                    Repeater {
                        model: [
                            { label: "PC -> Phone",    lvl: Number(root.audioSession.levelPcToPhone || 0) },
                            { label: "Phone Mic -> PC",lvl: Number(root.audioSession.levelPhoneMic || 0) },
                            { label: "Phone Media -> PC",lvl: Number(root.audioSession.levelPhoneMedia || 0) }
                        ]

                        delegate: RowLayout {
                            id: vuRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                Layout.preferredWidth: 120
                                text: vuRow.modelData.label
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Theme.m3OnPrimaryContainer
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 6
                                radius: 3
                                color: Theme.m3Track

                                Rectangle {
                                    width: parent.width * Math.max(0.0, Math.min(1.0, vuRow.modelData.lvl))
                                    height: parent.height
                                    radius: 3
                                    color: Theme.m3Primary
                                }
                            }
                        }
                    }
                }

                // Pairing PIN Row
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "Pairing PIN:"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: root.audioConnected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                    }

                    Text {
                        text: root.audioPin
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(15)
                        font.weight: Font.Bold
                        color: root.audioConnected ? Theme.m3OnPrimaryContainer : Theme.m3Primary
                    }

                    Item { Layout.fillWidth: true }

                    M3Btn {
                        compact: true
                        variant: "tonal"
                        icon: "󰑐"
                        text: "New PIN"
                        onClicked: root.runAction(["regen-pin"], "Generated new pairing PIN")
                    }

                    M3Btn {
                        compact: true
                        variant: "tonal"
                        icon: "󰆏"
                        text: "Copy APK Link"
                        onClicked: {
                            Quickshell.execDetached(["wl-copy", "https://github.com/AIharthi/aurora-link-android/releases"]);
                            root.statusMsg = "Copied Android APK Releases URL to clipboard";
                            root.statusIsError = false;
                        }
                    }
                }
            }
        }

        // Bidirectional Audio Mode Controls
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 4

            M3SettingRow {
                icon: "󰕾"
                label: "PC Output -> Android Speaker"
                desc: "Stream PC audio to your Android phone over local Wi-Fi"
                lit: root.audioPcToPhone
                joinNext: true

                ToggleSwitch {
                    checked: root.audioPcToPhone
                    onToggled: root.runAction(["config", "audioPcToPhone", root.audioPcToPhone ? "false" : "true"], "")
                }
            }

            M3SettingRow {
                icon: "󰓃"
                label: "PC Output Capture Mode"
                desc: "Virtual Sink creates 'Aurora Wi-Fi Speaker' output; Mirror Default captures your active speakers"
                joinPrev: true
                joinNext: true

                M3Seg {
                    compact: true
                    current: root.audioPcToPhoneMode
                    options: [
                        { value: "virtual_sink",    label: "Virtual Sink" },
                        { value: "default_monitor", label: "Mirror" }
                    ]
                    onChosen: v => root.runAction(["config", "audioPcToPhoneMode", v], "")
                }
            }

            M3SettingRow {
                icon: "󰓃"
                label: "Auto-switch PC default output"
                desc: "Route PC audio to Aurora Wi-Fi Speaker automatically while connected"
                lit: root.audioAutoSwitchSink
                joinPrev: true
                joinNext: true

                ToggleSwitch {
                    checked: root.audioAutoSwitchSink
                    onToggled: root.runAction(["config", "audioAutoSwitchSink", root.audioAutoSwitchSink ? "false" : "true"], "")
                }
            }

            M3SettingRow {
                icon: "󰍬"
                label: "Android Mic -> PC Virtual Microphone"
                desc: "Create 'Aurora Android Mic' PipeWire source usable in Discord, OBS, and browsers"
                lit: root.audioPhoneMicToPc
                joinPrev: true
                joinNext: true

                ToggleSwitch {
                    checked: root.audioPhoneMicToPc
                    onToggled: root.runAction(["config", "audioPhoneMicToPc", root.audioPhoneMicToPc ? "false" : "true"], "")
                }
            }

            M3SettingRow {
                icon: "󰍬"
                label: "Auto-switch PC default mic"
                desc: "Use Aurora Android Mic as the default PC input while connected"
                lit: root.audioAutoSwitchSource
                joinPrev: true
                joinNext: true

                ToggleSwitch {
                    checked: root.audioAutoSwitchSource
                    onToggled: root.runAction(["config", "audioAutoSwitchSource", root.audioAutoSwitchSource ? "false" : "true"], "")
                }
            }

            M3SettingRow {
                icon: "󰝚"
                label: "Android Media Audio -> PC Speakers"
                desc: "Play audio captured on your Android phone through your PC speakers"
                lit: root.audioPhoneMediaToPc
                joinPrev: true
                joinNext: true

                ToggleSwitch {
                    checked: root.audioPhoneMediaToPc
                    onToggled: root.runAction(["config", "audioPhoneMediaToPc", root.audioPhoneMediaToPc ? "false" : "true"], "")
                }
            }

            M3SettingRow {
                icon: "󰅐"
                label: "Jitter Buffer Latency"
                desc: "Lower = less delay, higher = smoother playback on busy Wi-Fi"
                joinPrev: true
                joinNext: true

                StepControl {
                    Layout.fillWidth: false
                    Layout.preferredWidth: 160
                    label: ""
                    displayValue: root.audioJitterMs + " ms"
                    onDecremented: root.runAction(["config", "audioJitterMs", String(Math.max(10, root.audioJitterMs - 5))], "")
                    onIncremented: root.runAction(["config", "audioJitterMs", String(Math.min(80, root.audioJitterMs + 5))], "")
                }
            }

            M3SettingRow {
                icon: "󰌾"
                label: "Require 6-Digit Pairing PIN"
                desc: "Protect Wi-Fi audio bridge; trusted phones reconnect automatically"
                lit: root.audioRequirePin
                joinPrev: true

                ToggleSwitch {
                    checked: root.audioRequirePin
                    onToggled: root.runAction(["config", "audioRequirePin", root.audioRequirePin ? "false" : "true"], "")
                }
            }
        }

        // Trusted Devices
        Rectangle {
            Layout.fillWidth: true
            visible: root.trustedDevices.length > 0
            implicitHeight: trCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            ColumnLayout {
                id: trCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 6

                Text {
                    text: "Trusted Android Devices"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Repeater {
                    model: root.trustedDevices

                    delegate: RowLayout {
                        id: trRow
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: "󰄜"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(14)
                            color: Theme.m3Primary
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String(trRow.modelData.name || trRow.modelData.id || "Android")
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.m3Ink
                        }

                        M3Btn {
                            compact: true
                            variant: "danger"
                            text: "Unpair"
                            onClicked: root.runAction(["unpair", String(trRow.modelData.id || "")], "Unpairing device...")
                        }
                    }
                }
            }
        }
    }
}
