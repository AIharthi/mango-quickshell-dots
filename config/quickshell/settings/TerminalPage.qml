pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."

ColumnLayout {
    id: root
    spacing: 12

    property string activeTab: "zsh"

    property var foot: ({ exists: false, alpha: 1.0, pad: 10, cursorStyle: "block", cursorBlink: false, scrollback: 1000 })
    property var kitty: ({ exists: false, opacity: 1.0, padding: 10, cursorShape: "block", cursorBlink: 0.5, scrollback: 2000, confirmClose: 0 })
    property var zshState: ({
        ok: false,
        zshInstalled: false,
        zshPath: "",
        zshShellPath: "",
        bashPath: "",
        configInstalled: false,
        zshenvLinked: false,
        currentShell: "",
        isDefaultShell: false,
        terminalShellZsh: false,
        canChangeLoginShell: true,
        hasPkexec: true,
        distroFamily: "linux",
        installHint: "",
        prefs: {
            promptStyle: "aurora",
            greeting: "none",
            asyncGit: true,
            cmdTimer: true,
            rprompt: true,
            viMode: false,
            liveTheme: true,
            plugins: true
        },
        plugins: {
            autosuggestions: false,
            syntaxHighlighting: false,
            historySubstring: false,
            fzfTab: false
        },
        tools: {
            starship: false,
            fzf: false,
            zoxide: false,
            eza: false,
            bat: false,
            fd: false,
            rg: false,
            yazi: false,
            fastfetch: false
        },
        actionMsg: ""
    })
    property bool zshBusy: false
    property string zshBusyKind: ""
    property string zshBannerMsg: ""
    property bool zshBannerOk: true
    property bool copiedHint: false

    Timer {
        id: bannerClearTimer
        interval: 3800
        repeat: false
        onTriggered: root.zshBannerMsg = ""
    }

    Timer {
        id: copyResetTimer
        interval: 1800
        repeat: false
        onTriggered: root.copiedHint = false
    }

    function applyPayload(raw: string): void {
        const txt = (raw || "").trim();
        if (txt.length === 0)
            return;
        try {
            const d = JSON.parse(txt);
            if (d.foot) root.foot = d.foot;
            if (d.kitty) root.kitty = d.kitty;
        } catch (err) {}
    }

    function applyZshPayload(raw: string): void {
        const txt = (raw || "").trim();
        if (txt.length === 0)
            return;
        try {
            const d = JSON.parse(txt);
            if (d && d.prefs) {
                root.zshState = d;
                if (d.actionMsg && String(d.actionMsg).length > 0) {
                    root.zshBannerOk = (d.ok !== false);
                    root.zshBannerMsg = String(d.actionMsg);
                    bannerClearTimer.restart();
                }
            }
        } catch (err) {}
    }

    function setTerm(term: string, key: string, val: var): void {
        if (mutProc.running)
            return;
        mutProc.command = [Quickshell.shellPath("scripts/manage-system.sh"), "terminal-set", term, key, String(val)];
        mutProc.running = true;
    }

    function setZshPref(key: string, val: var): void {
        if (zshMutProc.running)
            return;
        zshMutProc.command = [Quickshell.shellPath("scripts/manage-system.sh"), "zsh-set", key, String(val)];
        zshMutProc.running = true;
    }

    function runZshAction(act: string, arg: string): void {
        if (root.zshBusy || zshActProc.running)
            return;
        root.zshBusy = true;
        root.zshBusyKind = act;
        const cmd = [Quickshell.shellPath("scripts/manage-system.sh"), "zsh-action", act];
        if (arg && arg.length > 0)
            cmd.push(arg);
        zshActProc.command = cmd;
        zshActProc.running = true;
    }

    Component.onCompleted: {
        queryProc.running = true;
        zshQueryProc.running = true;
    }

    Process {
        id: queryProc
        command: [Quickshell.shellPath("scripts/manage-system.sh"), "terminal-get"]
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }
    }

    Process {
        id: mutProc
        stdout: StdioCollector {
            onStreamFinished: root.applyPayload(text)
        }
    }

    Process {
        id: zshQueryProc
        command: [Quickshell.shellPath("scripts/manage-system.sh"), "zsh-get"]
        stdout: StdioCollector {
            onStreamFinished: root.applyZshPayload(text)
        }
    }

    Process {
        id: zshMutProc
        stdout: StdioCollector {
            onStreamFinished: root.applyZshPayload(text)
        }
    }

    Process {
        id: zshActProc
        stdout: StdioCollector {
            onStreamFinished: root.applyZshPayload(text)
        }
        onExited: {
            root.zshBusy = false;
            root.zshBusyKind = "";
        }
    }

    SettingsTabBar {
        tabs: [
            { id: "zsh",   label: "Aurora Zsh", icon: "󰆍" },
            { id: "foot",  label: "Foot",       icon: "󰞷" },
            { id: "kitty", label: "Kitty",      icon: "󰄛" }
        ]
        currentTab: root.activeTab
        onTabSelected: tabId => root.activeTab = tabId
    }

    // ==================== 1. AURORA ZSH STUDIO ====================
    ColumnLayout {
        Layout.fillWidth: true
        visible: root.activeTab === "zsh"
        spacing: 12

        // Status & Quick Actions Card
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: zshHdrCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            ColumnLayout {
                id: zshHdrCol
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
                            text: "󰆍"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(18)
                            color: Theme.m3Primary
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        RowLayout {
                            spacing: 6

                            Text {
                                text: "Aurora Zsh Suite"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                                color: Theme.m3Ink
                            }

                            Rectangle {
                                implicitHeight: 18
                                implicitWidth: zBadgeTxt.implicitWidth + 10
                                radius: Theme.r(9)
                                color: root.zshState.zshInstalled
                                    ? (root.zshState.isDefaultShell ? Theme.m3PrimaryContainer : Theme.withAlpha(Theme.success, 0.18))
                                    : Theme.withAlpha(Theme.warning, 0.18)

                                Text {
                                    id: zBadgeTxt
                                    anchors.centerIn: parent
                                    text: !root.zshState.zshInstalled
                                        ? "Zsh Not Installed"
                                        : (root.zshState.isDefaultShell ? "Default Login Shell" : "Ready in Config")
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(8)
                                    font.weight: Font.Bold
                                    color: !root.zshState.zshInstalled
                                        ? Theme.warning
                                        : (root.zshState.isDefaultShell ? Theme.m3OnPrimaryContainer : Theme.success)
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            text: root.zshBannerMsg.length > 0
                                ? root.zshBannerMsg
                                : "Modular XDG config (~/.config/zsh) with async Git prompt, OSC 7/133 shell integration & live wallpaper color sync."
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: root.zshBannerMsg.length > 0 ? Font.DemiBold : Font.Normal
                            color: root.zshBannerMsg.length > 0 ? (root.zshBannerOk ? Theme.success : Theme.warning) : Theme.m3InkDim
                        }
                    }
                }

                // Action Buttons Row
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 30
                        radius: Theme.r(10)
                        color: root.zshBusy ? Theme.m3SurfaceHigh : (plSyncMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary)
                        scale: plSyncMouse.pressed ? 0.96 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                        Text {
                            anchors.centerIn: parent
                            text: (root.zshBusy && root.zshBusyKind === "install-plugins") ? "Syncing Plugins..." : "󰏖 Install / Update Plugins"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: root.zshBusy ? Theme.m3InkDim : Theme.m3OnPrimary
                        }

                        MouseArea {
                            id: plSyncMouse
                            anchors.fill: parent
                            enabled: !root.zshBusy
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.runZshAction("install-plugins", "")
                        }
                    }

                    Rectangle {
                        implicitHeight: 30
                        implicitWidth: thSyncTxt.implicitWidth + 20
                        radius: Theme.r(10)
                        color: thSyncMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.subCardBg
                        border.width: 1
                        border.color: Theme.m3Line
                        scale: thSyncMouse.pressed ? 0.96 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                        Text {
                            id: thSyncTxt
                            anchors.centerIn: parent
                            text: "󰏘 Sync Theme"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                            color: Theme.m3Ink
                        }

                        MouseArea {
                            id: thSyncMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.runZshAction("reload-theme", "")
                        }
                    }

                    Rectangle {
                        visible: root.zshState.zshInstalled
                        implicitHeight: 30
                        implicitWidth: launchZTxt.implicitWidth + 20
                        radius: Theme.r(10)
                        color: launchZMouse.containsMouse ? Theme.m3SecondaryContainer : Theme.subCardBg
                        border.width: 1
                        border.color: Theme.m3Line
                        scale: launchZMouse.pressed ? 0.96 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                        Text {
                            id: launchZTxt
                            anchors.centerIn: parent
                            text: "󰐊 Try Zsh"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                            color: launchZMouse.containsMouse ? Theme.m3OnSecondaryContainer : Theme.m3Primary
                        }

                        MouseArea {
                            id: launchZMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Quickshell.execDetached([
                                "sh", "-c",
                                "ZDOTDIR=\"${XDG_CONFIG_HOME:-$HOME/.config}/zsh\"; export ZDOTDIR; if command -v foot >/dev/null 2>&1; then exec foot -e zsh; elif command -v kitty >/dev/null 2>&1; then exec kitty zsh; fi"
                            ])
                        }
                    }
                }

                // Helpful Copyable Distro Install Hint if Zsh binary isn't installed yet
                Rectangle {
                    visible: !root.zshState.zshInstalled && String(root.zshState.installHint || "").length > 0
                    Layout.fillWidth: true
                    implicitHeight: hintCol.implicitHeight + 16
                    radius: Theme.r(12)
                    color: Theme.withAlpha(Theme.warning, 0.12)
                    border.width: 1
                    border.color: Theme.withAlpha(Theme.warning, 0.35)

                    ColumnLayout {
                        id: hintCol
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Text {
                                Layout.fillWidth: true
                                text: "Install zsh & companion tools on " + String(root.zshState.distroFamily || "Linux") + " (click to copy):"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: Theme.warning
                            }

                            Text {
                                text: root.copiedHint ? "Copied!" : "󰆏 Copy"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                font.weight: Font.Bold
                                color: root.copiedHint ? Theme.success : Theme.m3Primary
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WrapAnywhere
                            text: String(root.zshState.installHint || "")
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(9)
                            color: Theme.m3Ink
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Quickshell.execDetached(["wl-copy", "--", String(root.zshState.installHint || "")]);
                            root.copiedHint = true;
                            copyResetTimer.restart();
                        }
                    }
                }
            }
        }

        // Default Shell Card (System Login Shell + Instant Terminal Override)
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: defShellCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            ColumnLayout {
                id: defShellCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "Default Shell (Bash / Zsh)"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.DemiBold
                        color: Theme.fgSurface
                    }

                    Rectangle {
                        visible: root.zshBusy && root.zshBusyKind === "set-default-shell"
                        implicitHeight: 18
                        implicitWidth: authTxt.implicitWidth + 10
                        radius: Theme.r(9)
                        color: Theme.withAlpha(Theme.m3Primary, 0.16)

                        Text {
                            id: authTxt
                            anchors.centerIn: parent
                            text: "Authorizing..."
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(8)
                            font.weight: Font.Bold
                            color: Theme.m3Primary
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                // Row 1: System Login Shell (chsh via Polkit)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: "Default Login Shell"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.fgSurface
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            text: {
                                const cur = String(root.zshState.currentShell || "").trim();
                                const curPart = cur.length > 0 ? ("Current: " + cur + " · ") : "";
                                if (!root.zshState.zshInstalled)
                                    return curPart + "Install Zsh first to switch from Bash";
                                if (!root.zshState.canChangeLoginShell)
                                    return curPart + "chsh / usermod not found on system";
                                if (!root.zshState.hasPkexec)
                                    return curPart + "pkexec not found - use aurora-zsh default in terminal";
                                return curPart + "uses Polkit auth, applies on next login";
                            }
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: Theme.fgSurfaceVariant
                        }
                    }

                    RowLayout {
                        spacing: 5

                        Repeater {
                            model: [
                                { id: "bash", label: "Bash" },
                                { id: "zsh",  label: "Zsh" }
                            ]

                            delegate: Rectangle {
                                id: defPill
                                required property var modelData
                                readonly property bool sel: defPill.modelData.id === "zsh"
                                    ? !!root.zshState.isDefaultShell
                                    : (!root.zshState.isDefaultShell && String(root.zshState.currentShell || "").toLowerCase().indexOf("bash") !== -1)
                                readonly property bool avail: defPill.modelData.id === "bash"
                                    ? String(root.zshState.bashPath || "").length > 0
                                    : !!root.zshState.zshInstalled
                                readonly property bool canClick: !root.zshBusy && !!root.zshState.canChangeLoginShell && defPill.avail && !defPill.sel
                                implicitHeight: 28
                                implicitWidth: defPillTxt.implicitWidth + 18
                                radius: Theme.r(defPill.sel ? 10 : 8)
                                opacity: defPill.avail ? 1.0 : 0.45
                                scale: (defPillMouse.pressed && defPill.canClick) ? 0.95 : 1.0
                                color: defPill.sel
                                    ? Theme.m3Primary
                                    : ((defPillMouse.containsMouse && defPill.canClick) ? Theme.controlFillHover : Theme.subCardBg)
                                border.width: defPill.sel ? 0 : 1
                                border.color: Theme.m3Line
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                                Text {
                                    id: defPillTxt
                                    anchors.centerIn: parent
                                    text: defPill.modelData.label
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: defPill.sel ? Font.Bold : Font.Medium
                                    color: defPill.sel ? Theme.m3OnPrimary : Theme.fgSurface
                                }

                                MouseArea {
                                    id: defPillMouse
                                    anchors.fill: parent
                                    enabled: defPill.canClick
                                    hoverEnabled: true
                                    cursorShape: defPill.canClick ? Qt.PointingHandCursor : Qt.ArrowCursor
                                    onClicked: root.runZshAction("set-default-shell", defPill.modelData.id)
                                }
                            }
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.outlineVariant }

                // Row 2: Immediate Foot & Kitty terminal shell override
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: "Launch Zsh in Foot & Kitty Immediately"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.fgSurface
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            text: !root.zshState.zshInstalled && !root.zshState.terminalShellZsh
                                ? "Install Zsh first to enable immediate Foot & Kitty launch override."
                                : "Sets shell=zsh in Foot & Kitty configs so new terminals open Zsh without logging out."
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: Theme.fgSurfaceVariant
                        }
                    }

                    ToggleSwitch {
                        id: termShellSwitch
                        readonly property bool allowToggle: !root.zshBusy && (!!root.zshState.zshInstalled || !!root.zshState.terminalShellZsh)
                        checked: !!root.zshState.terminalShellZsh
                        enabled: termShellSwitch.allowToggle
                        opacity: termShellSwitch.allowToggle ? 1.0 : 0.45
                        onToggled: root.runZshAction("set-terminal-shell", root.zshState.terminalShellZsh ? "default" : "zsh")
                    }
                }
            }
        }

        // Prompt & Behavior Card
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: zshPrefCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            ColumnLayout {
                id: zshPrefCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10

                Text {
                    text: "Prompt, Theme Sync & Keymap"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                    color: Theme.fgSurface
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: "Prompt Style"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Theme.fgSurface
                    }

                    RowLayout {
                        spacing: 5

                        Repeater {
                            model: [
                                { id: "aurora",   label: "Aurora Async" },
                                { id: "minimal",  label: "Minimal" },
                                { id: "starship", label: "Starship" }
                            ]

                            delegate: Rectangle {
                                id: zpBtn
                                required property var modelData
                                readonly property bool sel: String(root.zshState.prefs.promptStyle || "aurora") === zpBtn.modelData.id
                                implicitHeight: 26
                                implicitWidth: zpTxt.implicitWidth + 14
                                radius: Theme.r(zpBtn.sel ? 10 : 8)
                                scale: zpMouse.pressed ? 0.95 : 1.0
                                color: zpBtn.sel ? Theme.primary : (zpMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                                border.width: zpBtn.sel ? Theme.activeControlBorderWidth : 0
                                border.color: Theme.primary
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                                Text {
                                    id: zpTxt
                                    anchors.centerIn: parent
                                    text: zpBtn.modelData.label
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: zpBtn.sel ? Font.Bold : Font.Medium
                                    color: zpBtn.sel ? Theme.fgPrimary : Theme.fgSurface
                                }

                                MouseArea {
                                    id: zpMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.setZshPref("promptStyle", zpBtn.modelData.id)
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: "Startup Greeting"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Theme.fgSurface
                    }

                    RowLayout {
                        spacing: 5

                        Repeater {
                            model: [
                                { id: "none",      label: "Clean (None)" },
                                { id: "compact",   label: "Compact" },
                                { id: "fastfetch", label: "Fastfetch" }
                            ]

                            delegate: Rectangle {
                                id: zgBtn
                                required property var modelData
                                readonly property bool sel: String(root.zshState.prefs.greeting || "none") === zgBtn.modelData.id
                                implicitHeight: 26
                                implicitWidth: zgTxt.implicitWidth + 14
                                radius: Theme.r(zgBtn.sel ? 10 : 8)
                                scale: zgMouse.pressed ? 0.95 : 1.0
                                color: zgBtn.sel ? Theme.primary : (zgMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                                border.width: zgBtn.sel ? Theme.activeControlBorderWidth : 0
                                border.color: Theme.primary
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                                Text {
                                    id: zgTxt
                                    anchors.centerIn: parent
                                    text: zgBtn.modelData.label
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: zgBtn.sel ? Font.Bold : Font.Medium
                                    color: zgBtn.sel ? Theme.fgPrimary : Theme.fgSurface
                                }

                                MouseArea {
                                    id: zgMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.setZshPref("greeting", zgBtn.modelData.id)
                                }
                            }
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.outlineVariant }

                Repeater {
                    model: [
                        { key: "asyncGit",  label: "Async Background Git Status Worker",       sub: "Non-blocking branch, dirty, ahead/behind & stash status" },
                        { key: "rprompt",   label: "Right Prompt Status & Exit Badges",         sub: "Shows non-zero exit codes, background jobs, timer & clock" },
                        { key: "cmdTimer",  label: "Command Execution Timer (>= 2s)",           sub: "Displays elapsed runtime on slow builds and updates" },
                        { key: "liveTheme", label: "Live Wallpaper / Matugen Theme Hot-Reload", sub: "Automatically refreshes Zsh & FZF accent palette on theme change" },
                        { key: "plugins",   label: "Auto-Load Discovered Zsh Plugins",          sub: "Loads fzf-tab, autosuggestions, syntax-highlighting & substring search" },
                        { key: "viMode",    label: "Vi Editing Keymap (Beam / Block Cursor)",   sub: "Switches from default Emacs keybinds to Vi insert/normal modes" }
                    ]

                    delegate: RowLayout {
                        id: zshSwRow
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Text {
                                text: zshSwRow.modelData.label
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Theme.fgSurface
                            }

                            Text {
                                text: zshSwRow.modelData.sub
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgSurfaceVariant
                            }
                        }

                        ToggleSwitch {
                            checked: !!root.zshState.prefs[zshSwRow.modelData.key]
                            onToggled: root.setZshPref(zshSwRow.modelData.key, !root.zshState.prefs[zshSwRow.modelData.key])
                        }
                    }
                }
            }
        }

        // Companion Plugins & CLI Ecosystem Card
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: ecoCol.implicitHeight + 24
            radius: Theme.r(22)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.m3Line

            ColumnLayout {
                id: ecoCol
                anchors.fill: parent
                anchors.margins: 12
                spacing: 10

                Text {
                    text: "Plugins & Companion CLI Ecosystem"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                    color: Theme.fgSurface
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: [
                            { label: "autosuggestions",     on: !!root.zshState.plugins.autosuggestions },
                            { label: "syntax-highlighting", on: !!root.zshState.plugins.syntaxHighlighting },
                            { label: "history-substring",   on: !!root.zshState.plugins.historySubstring },
                            { label: "fzf-tab",             on: !!root.zshState.plugins.fzfTab },
                            { label: "starship",            on: !!root.zshState.tools.starship },
                            { label: "fzf",                 on: !!root.zshState.tools.fzf },
                            { label: "zoxide",              on: !!root.zshState.tools.zoxide },
                            { label: "eza",                 on: !!root.zshState.tools.eza },
                            { label: "bat",                 on: !!root.zshState.tools.bat },
                            { label: "fd",                  on: !!root.zshState.tools.fd },
                            { label: "ripgrep",             on: !!root.zshState.tools.rg },
                            { label: "yazi",                on: !!root.zshState.tools.yazi },
                            { label: "fastfetch",           on: !!root.zshState.tools.fastfetch }
                        ]

                        delegate: Rectangle {
                            id: ecoBadge
                            required property var modelData
                            implicitHeight: 24
                            implicitWidth: ecoRow.implicitWidth + 14
                            radius: Theme.r(12)
                            color: ecoBadge.modelData.on ? Theme.withAlpha(Theme.success, 0.16) : Theme.subCardBg
                            border.width: 1
                            border.color: ecoBadge.modelData.on ? Theme.withAlpha(Theme.success, 0.42) : Theme.m3Line

                            RowLayout {
                                id: ecoRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: ecoBadge.modelData.on ? "󰄬" : "󰅖"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(10)
                                    color: ecoBadge.modelData.on ? Theme.success : Theme.m3InkDim
                                }

                                Text {
                                    text: ecoBadge.modelData.label
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: ecoBadge.modelData.on ? Font.Bold : Font.Normal
                                    color: ecoBadge.modelData.on ? Theme.m3Ink : Theme.m3InkDim
                                }
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "Built-in ZLE shortcuts: Esc Esc (sudo toggle), Ctrl+Z (fg resume), Ctrl+O (Wayland copy line), Up/Down (prefix search), plus aurora-zsh status | plugins | bench in terminal."
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(9)
                    color: Theme.m3InkDim
                }
            }
        }
    }

    // ==================== 2. FOOT TERMINAL ====================
    Rectangle {
        visible: root.activeTab === "foot" && DeviceCaps.hasFoot && !!root.foot.exists
        Layout.fillWidth: true
        implicitHeight: footCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: footCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            Text {
                text: "Foot Terminal"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(12)
                font.weight: Font.DemiBold
                color: Theme.fgSurface
            }

            StepControl {
                label: "Background Opacity"
                displayValue: Math.round(Number(root.foot.alpha || 1.0) * 100) + "%"
                onDecremented: root.setTerm("foot", "alpha", Math.max(0.50, Number(root.foot.alpha || 1.0) - 0.05).toFixed(2))
                onIncremented: root.setTerm("foot", "alpha", Math.min(1.00, Number(root.foot.alpha || 1.0) + 0.05).toFixed(2))
            }

            StepControl {
                label: "Window Inner Padding"
                displayValue: Number(root.foot.pad || 0) + " px"
                onDecremented: root.setTerm("foot", "pad", Math.max(0, Number(root.foot.pad || 0) - 2))
                onIncremented: root.setTerm("foot", "pad", Math.min(32, Number(root.foot.pad || 0) + 2))
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: "Cursor Shape"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                RowLayout {
                    spacing: 5

                    Repeater {
                        model: ["block", "beam", "underline"]

                        delegate: Rectangle {
                            id: fCurPill
                            required property string modelData
                            readonly property bool selected: root.foot.cursorStyle === fCurPill.modelData

                            implicitHeight: 24
                            implicitWidth: fCurTxt.implicitWidth + 14
                            radius: Theme.r(7)
                            color: fCurPill.selected
                                ? Theme.primary
                                : (fCurMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                            border.width: fCurPill.selected ? Theme.activeControlBorderWidth : 0
                            border.color: Theme.primary
                            scale: fCurMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: fCurTxt
                                anchors.centerIn: parent
                                text: fCurPill.modelData
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: fCurPill.selected ? Font.Bold : Font.Medium
                                color: fCurPill.selected ? Theme.fgPrimary : Theme.fgSurface
                            }

                            MouseArea {
                                id: fCurMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.setTerm("foot", "cursorStyle", fCurPill.modelData)
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    text: "Blinking Cursor"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                ToggleSwitch {
                    checked: !!root.foot.cursorBlink
                    onToggled: root.setTerm("foot", "cursorBlink", !root.foot.cursorBlink)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: "Scrollback Lines"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                RowLayout {
                    spacing: 5

                    Repeater {
                        model: [1000, 5000, 10000, 50000]

                        delegate: Rectangle {
                            id: fScrPill
                            required property int modelData
                            readonly property bool selected: Number(root.foot.scrollback || 0) === fScrPill.modelData

                            implicitHeight: 24
                            implicitWidth: fScrTxt.implicitWidth + 12
                            radius: Theme.r(7)
                            color: fScrPill.selected
                                ? Theme.primary
                                : (fScrMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                            border.width: fScrPill.selected ? Theme.activeControlBorderWidth : 0
                            border.color: Theme.primary
                            scale: fScrMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: fScrTxt
                                anchors.centerIn: parent
                                text: fScrPill.modelData >= 1000 ? ((fScrPill.modelData / 1000) + "k") : String(fScrPill.modelData)
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                font.weight: fScrPill.selected ? Font.Bold : Font.Medium
                                color: fScrPill.selected ? Theme.fgPrimary : Theme.fgSurface
                            }

                            MouseArea {
                                id: fScrMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.setTerm("foot", "scrollback", fScrPill.modelData)
                            }
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        visible: root.activeTab === "foot" && (!DeviceCaps.hasFoot || !root.foot.exists)
        Layout.fillWidth: true
        implicitHeight: 72
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        Text {
            anchors.centerIn: parent
            text: "Foot terminal or ~/.config/foot/foot.ini was not detected on this system."
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(11)
            color: Theme.m3InkDim
        }
    }

    // ==================== 3. KITTY TERMINAL ====================
    Rectangle {
        visible: root.activeTab === "kitty" && DeviceCaps.hasKitty && !!root.kitty.exists
        Layout.fillWidth: true
        implicitHeight: kittyCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: kittyCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            Text {
                text: "Kitty Terminal"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(12)
                font.weight: Font.DemiBold
                color: Theme.fgSurface
            }

            StepControl {
                label: "Background Opacity"
                displayValue: Math.round(Number(root.kitty.opacity || 1.0) * 100) + "%"
                accentColor: Theme.secondary
                onDecremented: root.setTerm("kitty", "opacity", Math.max(0.50, Number(root.kitty.opacity || 1.0) - 0.05).toFixed(2))
                onIncremented: root.setTerm("kitty", "opacity", Math.min(1.00, Number(root.kitty.opacity || 1.0) + 0.05).toFixed(2))
            }

            StepControl {
                label: "Window Padding Width"
                displayValue: Number(root.kitty.padding || 0) + " px"
                accentColor: Theme.secondary
                onDecremented: root.setTerm("kitty", "padding", Math.max(0, Number(root.kitty.padding || 0) - 2))
                onIncremented: root.setTerm("kitty", "padding", Math.min(32, Number(root.kitty.padding || 0) + 2))
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: "Cursor Shape"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                RowLayout {
                    spacing: 5

                    Repeater {
                        model: ["block", "beam", "underline"]

                        delegate: Rectangle {
                            id: kCurPill
                            required property string modelData
                            readonly property bool selected: root.kitty.cursorShape === kCurPill.modelData

                            implicitHeight: 24
                            implicitWidth: kCurTxt.implicitWidth + 14
                            radius: Theme.r(7)
                            color: kCurPill.selected
                                ? Theme.primary
                                : (kCurMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                            border.width: kCurPill.selected ? Theme.activeControlBorderWidth : 0
                            border.color: Theme.primary
                            scale: kCurMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: kCurTxt
                                anchors.centerIn: parent
                                text: kCurPill.modelData
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: kCurPill.selected ? Font.Bold : Font.Medium
                                color: kCurPill.selected ? Theme.fgPrimary : Theme.fgSurface
                            }

                            MouseArea {
                                id: kCurMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.setTerm("kitty", "cursorShape", kCurPill.modelData)
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    text: "Blinking Cursor"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                ToggleSwitch {
                    checked: Number(root.kitty.cursorBlink || 0) > 0
                    activeColor: Theme.secondary
                    onToggled: root.setTerm("kitty", "cursorBlink", Number(root.kitty.cursorBlink || 0) > 0 ? 0.0 : 0.5)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    text: "Confirm Before Closing OS Window"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                ToggleSwitch {
                    checked: Number(root.kitty.confirmClose || 0) !== 0
                    activeColor: Theme.secondary
                    onToggled: root.setTerm("kitty", "confirmClose", Number(root.kitty.confirmClose || 0) !== 0 ? 0 : 1)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: "Scrollback History"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                RowLayout {
                    spacing: 5

                    Repeater {
                        model: [2000, 10000, 25000, 50000]

                        delegate: Rectangle {
                            id: kScrPill
                            required property int modelData
                            readonly property bool selected: Number(root.kitty.scrollback || 0) === kScrPill.modelData

                            implicitHeight: 24
                            implicitWidth: kScrTxt.implicitWidth + 12
                            radius: Theme.r(7)
                            color: kScrPill.selected
                                ? Theme.primary
                                : (kScrMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                            border.width: kScrPill.selected ? Theme.activeControlBorderWidth : 0
                            border.color: Theme.primary
                            scale: kScrMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: kScrTxt
                                anchors.centerIn: parent
                                text: (kScrPill.modelData / 1000) + "k"
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                font.weight: kScrPill.selected ? Font.Bold : Font.Medium
                                color: kScrPill.selected ? Theme.fgPrimary : Theme.fgSurface
                            }

                            MouseArea {
                                id: kScrMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.setTerm("kitty", "scrollback", kScrPill.modelData)
                            }
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        visible: root.activeTab === "kitty" && (!DeviceCaps.hasKitty || !root.kitty.exists)
        Layout.fillWidth: true
        implicitHeight: 72
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        Text {
            anchors.centerIn: parent
            text: "Kitty terminal or ~/.config/kitty/kitty.conf was not detected on this system."
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(11)
            color: Theme.m3InkDim
        }
    }
}
