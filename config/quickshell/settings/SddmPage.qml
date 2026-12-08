pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."

ColumnLayout {
    id: root
    spacing: 12

    property var sddmData: ({
        sddmInstalled: false,
        serviceEnabled: false,
        serviceActive: false,
        initSystem: "systemd",
        nixos: false,
        hasPkexec: false,
        canPreview: false,
        canInstallSddm: false,
        canInstallTheme: false,
        pkgManager: "",
        greeterBin: "",
        installed: false,
        writable: false,
        active: false,
        theme: "aurora-island",
        currentTheme: "",
        displayServer: "wayland",
        numlock: "none",
        cursorTheme: "",
        cursorSize: "",
        autologinUser: "",
        autologinSession: "",
        snippet: "",
        auroraConfig: ({
            layout: "island",
            bgMode: "wallpaper",
            scrimOpacity: 0.68,
            cardOpacity: 0.84,
            showClock: true,
            showDate: true,
            showGreeting: true,
            customGreeting: "",
            clock24h: true,
            radius: 28,
            background: ""
        }),
        themes: [],
        sessions: []
    })
    property bool busy: false
    property string busyLabel: ""
    property string statusMsg: ""
    property string errorMsg: ""

    function refresh(): void {
        if (sddmProc.running)
            return;
        sddmProc.command = [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "sddm", "status"];
        sddmProc.running = true;
    }

    function runSddmCmd(args, label): void {
        root.busy = true;
        root.busyLabel = label ? String(label) : "Applying SDDM changes...";
        root.errorMsg = "";
        root.statusMsg = "";
        sddmProc.running = false;
        sddmProc.command = [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "sddm"].concat(args);
        sddmProc.running = true;
    }

    function setAuroraPrefAndSync(key: string, val): void {
        ShellState.setPref(key, val);
        syncTimer.restart();
    }

    function applySddmPayload(raw: string): void {
        const txt = (raw || "").trim();
        if (txt.length === 0)
            return;
        try {
            const d = JSON.parse(txt);
            if (!d || typeof d !== "object")
                return;
            if (d.ok === false) {
                root.errorMsg = String(d.error || "SDDM operation failed");
                if (d.snippet)
                    root.sddmData = Object.assign({}, root.sddmData, { nixos: true, snippet: String(d.snippet) });
                return;
            }
            root.sddmData = d;
            if (d.actionMsg && String(d.actionMsg).length > 0)
                root.statusMsg = String(d.actionMsg);
            root.errorMsg = "";
            if (d.currentTheme && cursorInput.text.length === 0 && d.cursorTheme)
                cursorInput.text = String(d.cursorTheme);
            if (d.autologinUser !== undefined && !autologinUserInput.activeFocus)
                autologinUserInput.text = String(d.autologinUser || "");
            if (d.auroraConfig && !customGreetInput.activeFocus && d.auroraConfig.customGreeting !== undefined)
                customGreetInput.text = String(d.auroraConfig.customGreeting || "");
        } catch (err) {
            root.errorMsg = "Failed to parse SDDM backend output";
        }
    }

    Timer {
        id: syncTimer
        interval: 220
        repeat: false
        onTriggered: root.runSddmCmd(["sync", "--force"], "Syncing SDDM theme & wallpaper...")
    }

    Process {
        id: sddmProc
        onExited: {
            root.busy = false;
            root.busyLabel = "";
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.busy = false;
                root.busyLabel = "";
                root.applySddmPayload(text);
            }
        }
    }

    Component.onCompleted: {
        customGreetInput.text = ShellState.sddmCustomGreeting;
        refresh();
    }

    // --- 1. SDDM Status & Display Manager Service ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: statusCol.implicitHeight + 28
        radius: Theme.r(20)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: statusCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    implicitWidth: 36
                    implicitHeight: 36
                    radius: Theme.r(10)
                    color: Theme.withAlpha(Theme.m3Primary, 0.16)
                    Text {
                        anchors.centerIn: parent
                        text: "󰍂"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(18)
                        color: Theme.m3Primary
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Text {
                        text: "SDDM Login Screen & Theme Manager"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(14)
                        font.weight: Font.Bold
                        color: Theme.fgSurface
                    }
                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: {
                            const cur = root.sddmData.currentTheme || "(distro default)";
                            const srv = root.sddmData.serviceEnabled ? "Service enabled" : (root.sddmData.sddmInstalled ? "Service disabled" : "SDDM binary not found");
                            return "Active theme: " + cur + " · " + srv + " (" + (root.sddmData.initSystem || "systemd") + ")";
                        }
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgSurfaceVariant
                    }
                }

                // Refresh Button
                Rectangle {
                    implicitHeight: 30
                    implicitWidth: refRow.implicitWidth + 16
                    radius: Theme.r(9)
                    opacity: root.busy ? 0.55 : 1.0
                    color: refMouse.containsMouse && !root.busy ? Theme.hoverBg : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    RowLayout {
                        id: refRow
                        anchors.centerIn: parent
                        spacing: 5
                        Text { text: "󰑐"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.m3Primary }
                        Text { text: root.busy ? "Working..." : "Refresh"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgSurface }
                    }
                    MouseArea {
                        id: refMouse
                        anchors.fill: parent
                        enabled: !root.busy
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.refresh()
                    }
                }
            }

            // One-Click Setup / Repair Banner
            Rectangle {
                visible: !root.sddmData.nixos && (!root.sddmData.sddmInstalled || !root.sddmData.installed || !root.sddmData.writable)
                Layout.fillWidth: true
                implicitHeight: setupBannerCol.implicitHeight + 20
                radius: Theme.r(12)
                color: Theme.withAlpha(Theme.m3Primary, 0.10)
                border.width: 1
                border.color: Theme.withAlpha(Theme.m3Primary, 0.35)

                ColumnLayout {
                    id: setupBannerCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: {
                            if (!root.sddmData.sddmInstalled) {
                                const pm = root.sddmData.pkgManager ? (" using " + root.sddmData.pkgManager) : "";
                                return "SDDM is not installed yet. Install SDDM + Qt6 greeter packages" + pm + ", copy the Aurora Island theme, configure /etc/sddm.conf.d, and enable SDDM right here.";
                            }
                            if (!root.sddmData.installed)
                                return "SDDM is installed, but the Aurora Island theme is not installed in /usr/share/sddm/themes yet.";
                            return "Aurora Island is installed, but theme.conf / background.img live sync permissions need repair.";
                        }
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgSurface
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            visible: (!root.sddmData.sddmInstalled && !!root.sddmData.canInstallSddm) || (!!root.sddmData.sddmInstalled && (!root.sddmData.installed || !root.sddmData.serviceEnabled))
                            implicitHeight: 30
                            implicitWidth: fullInstLbl.implicitWidth + 18
                            radius: Theme.r(9)
                            opacity: root.busy ? 0.55 : 1.0
                            color: fullInstMouse.containsMouse && !root.busy ? Theme.primary : Theme.m3PrimaryContainer
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Text {
                                id: fullInstLbl
                                anchors.centerIn: parent
                                text: "Install SDDM & Aurora Theme"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: fullInstMouse.containsMouse && !root.busy ? Theme.fgPrimary : Theme.fgSurface
                            }
                            MouseArea {
                                id: fullInstMouse
                                anchors.fill: parent
                                enabled: !root.busy
                                hoverEnabled: true
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.runSddmCmd(["install"], "Installing SDDM & Aurora Island theme (check Polkit prompt)...")
                            }
                        }

                        Rectangle {
                            visible: !!root.sddmData.sddmInstalled && (!root.sddmData.installed || !root.sddmData.writable) && !!root.sddmData.canInstallTheme
                            implicitHeight: 30
                            implicitWidth: thOnlyLbl.implicitWidth + 18
                            radius: Theme.r(9)
                            opacity: root.busy ? 0.55 : 1.0
                            color: thOnlyMouse.containsMouse && !root.busy ? Theme.hoverBg : Theme.subCardBg
                            border.width: Theme.subBorderWidth
                            border.color: Theme.cardBorder
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Text {
                                id: thOnlyLbl
                                anchors.centerIn: parent
                                text: "Install / Repair Theme Only"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                                color: Theme.fgSurface
                            }
                            MouseArea {
                                id: thOnlyMouse
                                anchors.fill: parent
                                enabled: !root.busy
                                hoverEnabled: true
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.runSddmCmd(["install-theme"], "Installing Aurora Island theme & permissions (check Polkit prompt)...")
                            }
                        }
                    }
                }
            }

            // Action Badges Row
            Flow {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    visible: !!root.sddmData.installed && !root.sddmData.nixos
                    implicitHeight: 30
                    implicitWidth: syncNowLbl.implicitWidth + 18
                    radius: Theme.r(9)
                    opacity: root.busy ? 0.55 : 1.0
                    color: syncNowMouse.containsMouse && !root.busy ? Theme.hoverBg : Theme.m3SecondaryContainer
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Text {
                        id: syncNowLbl
                        anchors.centerIn: parent
                        text: "Sync Palette & Wallpaper Now"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: Theme.m3OnSecondaryContainer
                    }
                    MouseArea {
                        id: syncNowMouse
                        anchors.fill: parent
                        enabled: !root.busy
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.runSddmCmd(["sync", "--force"], "Syncing Aurora Island palette & wallpaper...")
                    }
                }

                Rectangle {
                    visible: !!root.sddmData.canPreview
                    implicitHeight: 30
                    implicitWidth: prevNowLbl.implicitWidth + 18
                    radius: Theme.r(9)
                    opacity: root.busy ? 0.55 : 1.0
                    color: prevNowMouse.containsMouse && !root.busy ? Theme.hoverBg : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Text {
                        id: prevNowLbl
                        anchors.centerIn: parent
                        text: "Preview Active Greeter"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Medium
                        color: Theme.fgSurface
                    }
                    MouseArea {
                        id: prevNowMouse
                        anchors.fill: parent
                        enabled: !root.busy
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.runSddmCmd(["preview"], "Launching greeter test preview...")
                    }
                }

                Rectangle {
                    visible: !!root.sddmData.installed && !!root.sddmData.writable && !!root.sddmData.canInstallTheme && !root.sddmData.nixos
                    implicitHeight: 30
                    implicitWidth: updThLbl.implicitWidth + 18
                    radius: Theme.r(9)
                    opacity: root.busy ? 0.55 : 1.0
                    color: updThMouse.containsMouse && !root.busy ? Theme.hoverBg : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Text {
                        id: updThLbl
                        anchors.centerIn: parent
                        text: "Reinstall / Update Theme"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Medium
                        color: Theme.fgSurface
                    }
                    MouseArea {
                        id: updThMouse
                        anchors.fill: parent
                        enabled: !root.busy
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.runSddmCmd(["install-theme"], "Updating Aurora Island theme & fonts (check Polkit prompt)...")
                    }
                }

                Rectangle {
                    visible: !root.sddmData.serviceEnabled && !!root.sddmData.sddmInstalled && !root.sddmData.nixos
                    implicitHeight: 30
                    implicitWidth: enSrvLbl.implicitWidth + 18
                    radius: Theme.r(9)
                    opacity: root.busy ? 0.55 : 1.0
                    color: enSrvMouse.containsMouse && !root.busy ? Theme.primary : Theme.m3PrimaryContainer
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Text {
                        id: enSrvLbl
                        anchors.centerIn: parent
                        text: "Enable SDDM Boot Service"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: enSrvMouse.containsMouse && !root.busy ? Theme.fgPrimary : Theme.fgSurface
                    }
                    MouseArea {
                        id: enSrvMouse
                        anchors.fill: parent
                        enabled: !root.busy
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.runSddmCmd(["enable-service"], "Enabling SDDM display manager service...")
                    }
                }
            }

            Text {
                visible: root.busy && root.busyLabel.length > 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.busyLabel
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                font.weight: Font.Medium
                color: Theme.m3Primary
            }

            // NixOS Declarative Hint
            Rectangle {
                visible: !!root.sddmData.nixos
                Layout.fillWidth: true
                implicitHeight: nixCol.implicitHeight + 16
                radius: Theme.r(12)
                color: Theme.withAlpha(Theme.secondary, 0.12)
                border.width: 1
                border.color: Theme.withAlpha(Theme.secondary, 0.35)

                ColumnLayout {
                    id: nixCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            text: "NixOS Declarative SDDM Config (/etc/nixos/configuration.nix)"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.secondary
                        }
                        Rectangle {
                            implicitHeight: 24
                            implicitWidth: cpNixLbl.implicitWidth + 14
                            radius: Theme.r(6)
                            color: cpNixMouse.containsMouse ? Theme.secondary : Theme.subCardBg
                            Text {
                                id: cpNixLbl
                                anchors.centerIn: parent
                                text: "Copy Nix Snippet"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                font.weight: Font.Bold
                                color: cpNixMouse.containsMouse ? Theme.contrastInk(Theme.secondary) : Theme.fgSurface
                            }
                            MouseArea {
                                id: cpNixMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const snip = root.sddmData.snippet || 'services.displayManager.sddm = {\n  enable = true;\n  wayland.enable = true;\n  theme = "aurora-island";\n};';
                                    Quickshell.execDetached(["wl-copy", snip]);
                                    root.statusMsg = "Copied NixOS SDDM snippet to clipboard";
                                }
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WrapAnywhere
                        text: root.sddmData.snippet || 'services.displayManager.sddm = {\n  enable = true;\n  wayland.enable = true;\n  theme = "aurora-island";\n};'
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgSurfaceVariant
                    }
                }
            }

            Text {
                visible: root.statusMsg.length > 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.statusMsg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                color: Theme.success
            }

            Text {
                visible: root.errorMsg.length > 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.errorMsg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                color: Theme.error
            }
        }
    }

    // --- 2. Installed SDDM Themes Switcher ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: themesCol.implicitHeight + 28
        radius: Theme.r(20)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: themesCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            Text {
                text: "Installed SDDM Themes (" + (root.sddmData.themes ? root.sddmData.themes.length : 0) + ")"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(13)
                font.weight: Font.Bold
                color: Theme.fgSurface
            }

            Repeater {
                model: root.sddmData.themes || []

                delegate: Rectangle {
                    id: thCard
                    required property var modelData
                    readonly property bool isCurrent: !!thCard.modelData.isCurrent
                    Layout.fillWidth: true
                    implicitHeight: thInner.implicitHeight + 16
                    radius: Theme.r(12)
                    color: thCard.isCurrent ? Theme.withAlpha(Theme.primary, 0.14) : Theme.subCardBg
                    border.width: 1
                    border.color: thCard.isCurrent ? Theme.primary : Theme.cardBorder

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                    RowLayout {
                        id: thInner
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            RowLayout {
                                spacing: 6
                                Text {
                                    text: String(thCard.modelData.name || thCard.modelData.id)
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.Bold
                                    color: Theme.fgSurface
                                }
                                Rectangle {
                                    visible: thCard.isCurrent
                                    implicitHeight: 18
                                    implicitWidth: curTagLbl.implicitWidth + 10
                                    radius: Theme.r(6)
                                    color: Theme.primary
                                    Text {
                                        id: curTagLbl
                                        anchors.centerIn: parent
                                        text: "Active"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(9)
                                        font.weight: Font.Bold
                                        color: Theme.fgPrimary
                                    }
                                }
                                Rectangle {
                                    visible: !!thCard.modelData.isAurora
                                    implicitHeight: 18
                                    implicitWidth: synTagLbl.implicitWidth + 10
                                    radius: Theme.r(6)
                                    color: Theme.m3SecondaryContainer
                                    Text {
                                        id: synTagLbl
                                        anchors.centerIn: parent
                                        text: "Palette Sync"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(9)
                                        font.weight: Font.Medium
                                        color: Theme.m3OnSecondaryContainer
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: {
                                    const desc = String(thCard.modelData.description || "");
                                    const auth = String(thCard.modelData.author || "");
                                    const ver = String(thCard.modelData.version || "");
                                    return (desc.length > 0 ? desc : String(thCard.modelData.dir || ""))
                                        + (auth.length > 0 ? (" · By " + auth) : "")
                                        + (ver.length > 0 ? (" v" + ver) : "");
                                }
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgSurfaceVariant
                            }
                        }

                        Rectangle {
                            visible: !!root.sddmData.canPreview
                            implicitHeight: 28
                            implicitWidth: pvLbl.implicitWidth + 14
                            radius: Theme.r(8)
                            color: pvMouse.containsMouse ? Theme.hoverBg : Theme.m3SurfaceHigh
                            border.width: Theme.subBorderWidth
                            border.color: Theme.cardBorder
                            Text {
                                id: pvLbl
                                anchors.centerIn: parent
                                text: "Preview"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgSurface
                            }
                            MouseArea {
                                id: pvMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.runSddmCmd(["preview", String(thCard.modelData.id)])
                            }
                        }

                        Rectangle {
                            visible: !thCard.isCurrent && !root.sddmData.nixos
                            implicitHeight: 28
                            implicitWidth: apLbl.implicitWidth + 16
                            radius: Theme.r(8)
                            opacity: root.busy ? 0.55 : 1.0
                            color: apMouse.containsMouse && !root.busy ? Theme.primary : Theme.m3PrimaryContainer
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Text {
                                id: apLbl
                                anchors.centerIn: parent
                                text: "Apply"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: apMouse.containsMouse && !root.busy ? Theme.fgPrimary : Theme.fgSurface
                            }
                            MouseArea {
                                id: apMouse
                                anchors.fill: parent
                                enabled: !root.busy
                                hoverEnabled: true
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.runSddmCmd(["set-theme", String(thCard.modelData.id)], "Switching active SDDM theme...")
                            }
                        }
                    }
                }
            }

            Text {
                visible: !root.sddmData.themes || root.sddmData.themes.length === 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: "No SDDM themes found in /usr/share/sddm/themes. Click 'Install SDDM & Aurora Theme' above to install SDDM and aurora-island."
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                color: Theme.fgSurfaceVariant
            }
        }
    }

    // --- 3. Aurora Island Appearance Customizer ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: customCol.implicitHeight + 28
        radius: Theme.r(20)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: customCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            Text {
                text: "Aurora Island Greeter Customization"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(13)
                font.weight: Font.Bold
                color: Theme.fgSurface
            }

            // Layout selector
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.preferredWidth: 110
                    text: "Card Layout"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }
                Repeater {
                    model: [
                        { id: "island", label: "Centered Island" },
                        { id: "split",  label: "Split Hero" },
                        { id: "minimal",label: "Minimal Compact" }
                    ]
                    delegate: Rectangle {
                        id: layPill
                        required property var modelData
                        readonly property bool sel: ShellState.sddmLayout === layPill.modelData.id
                        Layout.fillWidth: true
                        implicitHeight: 30
                        radius: Theme.r(9)
                        color: layPill.sel ? Theme.primary : Theme.subCardBg
                        border.width: layPill.sel ? 0 : Theme.subBorderWidth
                        border.color: Theme.cardBorder
                        Text {
                            anchors.centerIn: parent
                            text: layPill.modelData.label
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: layPill.sel ? Font.Bold : Font.Medium
                            color: layPill.sel ? Theme.fgPrimary : Theme.fgSurface
                        }
                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.setAuroraPrefAndSync("sddmLayout", layPill.modelData.id)
                        }
                    }
                }
            }

            // Background Mode selector
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.preferredWidth: 110
                    text: "Background Mode"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }
                Repeater {
                    model: [
                        { id: "wallpaper", label: "Sync Wallpaper" },
                        { id: "solid",     label: "Solid Gradient" },
                        { id: "custom",    label: "Custom Image" }
                    ]
                    delegate: Rectangle {
                        id: bgPill
                        required property var modelData
                        readonly property bool sel: ShellState.sddmBgMode === bgPill.modelData.id
                        Layout.fillWidth: true
                        implicitHeight: 30
                        radius: Theme.r(9)
                        color: bgPill.sel ? Theme.secondary : Theme.subCardBg
                        border.width: bgPill.sel ? 0 : Theme.subBorderWidth
                        border.color: Theme.cardBorder
                        Text {
                            anchors.centerIn: parent
                            text: bgPill.modelData.label
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: bgPill.sel ? Font.Bold : Font.Medium
                            color: bgPill.sel ? Theme.contrastInk(Theme.secondary) : Theme.fgSurface
                        }
                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.setAuroraPrefAndSync("sddmBgMode", bgPill.modelData.id)
                        }
                    }
                }
            }

            // Custom Background Path when bgMode === "custom"
            RowLayout {
                visible: ShellState.sddmBgMode === "custom"
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.preferredWidth: 110
                    text: "Image Path"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurfaceVariant
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 32
                    radius: Theme.r(8)
                    color: Theme.m3SurfaceHigh
                    border.width: 1
                    border.color: customBgInput.activeFocus ? Theme.primary : Theme.m3Line
                    TextInput {
                        id: customBgInput
                        anchors.fill: parent
                        anchors.margins: 8
                        verticalAlignment: TextInput.AlignVCenter
                        text: ShellState.sddmCustomBg
                        color: Theme.fgSurface
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        clip: true
                        onEditingFinished: root.setAuroraPrefAndSync("sddmCustomBg", text.trim())
                    }
                }
            }

            // Opacity Steppers
            StepControl {
                label: "Backdrop Scrim Dimming"
                displayValue: Math.round(ShellState.sddmScrimOpacity * 100) + "%"
                onDecremented: {
                    const nxt = Math.max(0.0, Math.round((ShellState.sddmScrimOpacity - 0.05) * 100) / 100);
                    root.setAuroraPrefAndSync("sddmScrimOpacity", nxt);
                }
                onIncremented: {
                    const nxt = Math.min(0.95, Math.round((ShellState.sddmScrimOpacity + 0.05) * 100) / 100);
                    root.setAuroraPrefAndSync("sddmScrimOpacity", nxt);
                }
            }

            StepControl {
                label: "Login Card Opacity"
                displayValue: Math.round(ShellState.sddmCardOpacity * 100) + "%"
                onDecremented: {
                    const nxt = Math.max(0.30, Math.round((ShellState.sddmCardOpacity - 0.04) * 100) / 100);
                    root.setAuroraPrefAndSync("sddmCardOpacity", nxt);
                }
                onIncremented: {
                    const nxt = Math.min(1.0, Math.round((ShellState.sddmCardOpacity + 0.04) * 100) / 100);
                    root.setAuroraPrefAndSync("sddmCardOpacity", nxt);
                }
            }

            // Display Toggles
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Text { Layout.fillWidth: true; text: "Auto-sync Wallpaper & Matugen Palette"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                ToggleSwitch { checked: ShellState.sddmAutoSync; onToggled: root.setAuroraPrefAndSync("sddmAutoSync", !ShellState.sddmAutoSync) }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Text { Layout.fillWidth: true; text: "Show Clock on Greeter"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                ToggleSwitch { checked: ShellState.sddmShowClock; onToggled: root.setAuroraPrefAndSync("sddmShowClock", !ShellState.sddmShowClock) }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Text { Layout.fillWidth: true; text: "Show Date Subheading"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                ToggleSwitch { checked: ShellState.sddmShowDate; onToggled: root.setAuroraPrefAndSync("sddmShowDate", !ShellState.sddmShowDate) }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Text { Layout.fillWidth: true; text: "Show Greeting Line"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                ToggleSwitch { checked: ShellState.sddmShowGreeting; onToggled: root.setAuroraPrefAndSync("sddmShowGreeting", !ShellState.sddmShowGreeting) }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.preferredWidth: 110
                    text: "Custom Greeting"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 32
                    radius: Theme.r(8)
                    color: Theme.m3SurfaceHigh
                    border.width: 1
                    border.color: customGreetInput.activeFocus ? Theme.primary : Theme.m3Line
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        visible: customGreetInput.text.length === 0
                        text: "Auto (Good Morning / Afternoon / Evening)"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgSurfaceVariant
                    }
                    TextInput {
                        id: customGreetInput
                        anchors.fill: parent
                        anchors.margins: 8
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.fgSurface
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        clip: true
                        onEditingFinished: root.setAuroraPrefAndSync("sddmCustomGreeting", text.trim())
                    }
                }
                Rectangle {
                    implicitHeight: 30
                    implicitWidth: applyGreetLbl.implicitWidth + 14
                    radius: Theme.r(8)
                    color: applyGreetMouse.containsMouse ? Theme.primary : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder
                    Text {
                        id: applyGreetLbl
                        anchors.centerIn: parent
                        text: "Save"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: applyGreetMouse.containsMouse ? Theme.fgPrimary : Theme.fgSurface
                    }
                    MouseArea {
                        id: applyGreetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setAuroraPrefAndSync("sddmCustomGreeting", customGreetInput.text.trim())
                    }
                }
            }
        }
    }

    // --- 4. System Greeter & Auto-Login Configuration ---
    Rectangle {
        visible: !root.sddmData.nixos
        Layout.fillWidth: true
        implicitHeight: sysCfgCol.implicitHeight + 28
        radius: Theme.r(20)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: sysCfgCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            Text {
                text: "System Greeter & Auto-Login (/etc/sddm.conf.d)"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(13)
                font.weight: Font.Bold
                color: Theme.fgSurface
            }

            // Display Server
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { Layout.preferredWidth: 110; text: "Display Server"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                Repeater {
                    model: ["wayland", "x11"]
                    delegate: Rectangle {
                        id: dsChip
                        required property string modelData
                        readonly property bool sel: (root.sddmData.displayServer || "wayland") === dsChip.modelData
                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: Theme.r(8)
                        color: dsChip.sel ? Theme.primary : Theme.subCardBg
                        border.width: dsChip.sel ? 0 : Theme.subBorderWidth
                        border.color: Theme.cardBorder
                        Text {
                            anchors.centerIn: parent
                            text: dsChip.modelData.toUpperCase()
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(10)
                            font.weight: dsChip.sel ? Font.Bold : Font.Medium
                            color: dsChip.sel ? Theme.fgPrimary : Theme.fgSurface
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: !root.busy
                            hoverEnabled: true
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.runSddmCmd(["set-config", "displayServer", dsChip.modelData], "Updating SDDM DisplayServer...")
                        }
                    }
                }
            }

            // NumLock
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { Layout.preferredWidth: 110; text: "Num Lock"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                Repeater {
                    model: ["on", "off", "none"]
                    delegate: Rectangle {
                        id: nlChip
                        required property string modelData
                        readonly property bool sel: (root.sddmData.numlock || "none") === nlChip.modelData
                        Layout.fillWidth: true
                        implicitHeight: 28
                        radius: Theme.r(8)
                        color: nlChip.sel ? Theme.primary : Theme.subCardBg
                        border.width: nlChip.sel ? 0 : Theme.subBorderWidth
                        border.color: Theme.cardBorder
                        Text {
                            anchors.centerIn: parent
                            text: nlChip.modelData
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: nlChip.sel ? Font.Bold : Font.Medium
                            color: nlChip.sel ? Theme.fgPrimary : Theme.fgSurface
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: !root.busy
                            hoverEnabled: true
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.runSddmCmd(["set-config", "numlock", nlChip.modelData], "Updating SDDM NumLock...")
                        }
                    }
                }
            }

            // Cursor Theme
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { Layout.preferredWidth: 110; text: "Cursor Theme"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: Theme.r(8)
                    color: Theme.m3SurfaceHigh
                    border.width: 1
                    border.color: cursorInput.activeFocus ? Theme.primary : Theme.m3Line
                    TextInput {
                        id: cursorInput
                        anchors.fill: parent
                        anchors.margins: 7
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.fgSurface
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        clip: true
                    }
                }
                Rectangle {
                    implicitHeight: 28
                    implicitWidth: curSetLbl.implicitWidth + 14
                    radius: Theme.r(8)
                    color: curSetMouse.containsMouse && !root.busy ? Theme.primary : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder
                    Text {
                        id: curSetLbl
                        anchors.centerIn: parent
                        text: "Set"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: curSetMouse.containsMouse && !root.busy ? Theme.fgPrimary : Theme.fgSurface
                    }
                    MouseArea {
                        id: curSetMouse
                        anchors.fill: parent
                        enabled: !root.busy
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.runSddmCmd(["set-config", "cursorTheme", cursorInput.text.trim()], "Updating SDDM cursor theme...")
                    }
                }
            }

            // Auto-Login User
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Text { Layout.preferredWidth: 110; text: "Auto-Login User"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.fgSurface }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: Theme.r(8)
                    color: Theme.m3SurfaceHigh
                    border.width: 1
                    border.color: autologinUserInput.activeFocus ? Theme.primary : Theme.m3Line
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 8
                        visible: autologinUserInput.text.length === 0
                        text: "Disabled (leave blank)"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgSurfaceVariant
                    }
                    TextInput {
                        id: autologinUserInput
                        anchors.fill: parent
                        anchors.margins: 7
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.fgSurface
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        clip: true
                    }
                }
                Rectangle {
                    implicitHeight: 28
                    implicitWidth: alSetLbl.implicitWidth + 14
                    radius: Theme.r(8)
                    color: alSetMouse.containsMouse && !root.busy ? Theme.primary : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder
                    Text {
                        id: alSetLbl
                        anchors.centerIn: parent
                        text: autologinUserInput.text.trim().length > 0 ? "Apply" : "Disable"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: alSetMouse.containsMouse && !root.busy ? Theme.fgPrimary : Theme.fgSurface
                    }
                    MouseArea {
                        id: alSetMouse
                        anchors.fill: parent
                        enabled: !root.busy
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: root.runSddmCmd(["set-config", "autologinUser", autologinUserInput.text.trim()], "Updating SDDM auto-login...")
                    }
                }
            }

            // Auto-Login Session Selector
            Flow {
                visible: !!root.sddmData.sessions && root.sddmData.sessions.length > 0
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: "Default Session:"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    color: Theme.fgSurfaceVariant
                }

                Repeater {
                    model: root.sddmData.sessions || []
                    delegate: Rectangle {
                        id: sessChip
                        required property var modelData
                        readonly property bool sel: (root.sddmData.autologinSession || "") === String(sessChip.modelData.id)
                        implicitHeight: 24
                        implicitWidth: sessLbl.implicitWidth + 14
                        radius: Theme.r(7)
                        color: sessChip.sel ? Theme.secondary : Theme.subCardBg
                        border.width: sessChip.sel ? 0 : Theme.subBorderWidth
                        border.color: Theme.cardBorder
                        Text {
                            id: sessLbl
                            anchors.centerIn: parent
                            text: String(sessChip.modelData.name || sessChip.modelData.id)
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.weight: sessChip.sel ? Font.Bold : Font.Medium
                            color: sessChip.sel ? Theme.contrastInk(Theme.secondary) : Theme.fgSurface
                        }
                        MouseArea {
                            anchors.fill: parent
                            enabled: !root.busy
                            hoverEnabled: true
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.runSddmCmd(["set-config", "autologinSession", String(sessChip.modelData.id)], "Updating default SDDM session...")
                        }
                    }
                }
            }
        }
    }
}
