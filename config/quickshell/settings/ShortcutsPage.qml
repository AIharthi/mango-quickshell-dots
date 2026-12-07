pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."

ColumnLayout {
    id: root
    spacing: 12

    property var categories: []
    property var allBinds: []
    property var customBinds: []
    property string activeCategory: "All"
    property bool onlyCustom: false
    property string searchQuery: ""

    property bool showAddForm: false
    property string editingOldRaw: ""
    property string draftKeyText: ""
    property var newMods: ["SUPER"]
    property string newAction: "spawn"
    property string bindStatus: ""
    property bool bindError: false
    property string confirmDeleteRaw: ""

    Timer {
        id: delConfirmTimer
        interval: 4000
        repeat: false
        onTriggered: root.confirmDeleteRaw = ""
    }

    function normalizeCombo(modsList: var, keyName: string): string {
        const k = String(keyName || "").trim().toLowerCase();
        if (k.length === 0)
            return "";
        const arr = Array.isArray(modsList)
            ? modsList.map(m => String(m || "").trim().toUpperCase()).filter(m => m.length > 0 && m !== "NONE")
            : [];
        arr.sort();
        return arr.join("+") + ":" + k;
    }

    readonly property var conflictingBind: {
        if (!root.showAddForm || root.draftKeyText.trim().length === 0)
            return null;
        const targetCombo = root.normalizeCombo(root.newMods, root.draftKeyText);
        if (targetCombo.length === 0)
            return null;
        for (let i = 0; i < root.allBinds.length; i++) {
            const b = root.allBinds[i];
            if (!b)
                continue;
            if (root.editingOldRaw.length > 0 && String(b.raw || "") === root.editingOldRaw)
                continue;
            if (root.normalizeCombo(b.mods, b.key) === targetCombo)
                return b;
        }
        return null;
    }

    readonly property var filteredBinds: {
        const q = (root.searchQuery || "").trim().toLowerCase();
        const cat = root.activeCategory;
        const out = [];
        for (let i = 0; i < root.allBinds.length; i++) {
            const b = root.allBinds[i];
            if (root.onlyCustom && b.source !== "local")
                continue;
            if (cat !== "All" && b.category !== cat)
                continue;
            if (q.length > 0) {
                const hay = (b.category + " " + b.modsRaw + " " + b.key + " " + b.action + " " + b.arg).toLowerCase();
                if (hay.indexOf(q) === -1)
                    continue;
            }
            out.push(b);
        }
        return out;
    }

    function refresh(): void {
        if (!bindsProc.running)
            bindsProc.running = true;
        if (!customBindsProc.running)
            customBindsProc.running = true;
    }

    function toggleMod(modName: string): void {
        if (modName === "NONE") {
            root.newMods = ["NONE"];
            return;
        }
        let next = root.newMods.filter(m => m !== "NONE");
        if (next.indexOf(modName) !== -1) {
            next = next.filter(m => m !== modName);
            if (next.length === 0)
                next = ["SUPER"];
        } else {
            next.push(modName);
        }
        root.newMods = next;
    }

    function startEditBind(b: var): void {
        if (!b)
            return;
        root.editingOldRaw = b.raw || "";
        root.newMods = (Array.isArray(b.mods) && b.mods.length > 0) ? b.mods.slice() : ["NONE"];
        root.newAction = b.action || "spawn";
        root.draftKeyText = b.key || "";
        keyIn.text = root.draftKeyText;
        argIn.text = (b.rawArg !== undefined ? b.rawArg : (b.arg || ""));
        root.showAddForm = true;
        root.bindError = false;
        root.bindStatus = "Editing shortcut: " + (b.modsRaw || "NONE") + " + " + (b.key || "");
    }

    function cancelEditBind(): void {
        root.editingOldRaw = "";
        root.draftKeyText = "";
        keyIn.text = "";
        argIn.text = "";
        root.bindStatus = "";
    }

    function addCustomBind(keyStr: string, argStr: string): void {
        const k = (keyStr || "").trim();
        if (k.length === 0 || bindMutProc.running)
            return;
        const mods = root.newMods.join("+");
        let cmd = [];
        if (root.editingOldRaw.length > 0) {
            cmd = [Quickshell.shellPath("scripts/apply-local-setting.sh"), "bind-update", root.editingOldRaw, mods, k, root.newAction];
        } else {
            cmd = [Quickshell.shellPath("scripts/apply-local-setting.sh"), "bind-add", mods, k, root.newAction];
        }
        if ((argStr || "").trim().length > 0)
            cmd.push(argStr.trim());
        root.bindError = false;
        root.bindStatus = "Validating with MangoWC...";
        bindMutProc.command = cmd;
        bindMutProc.running = true;
    }

    function removeCustomBind(rawLine: string): void {
        if (bindMutProc.running)
            return;
        root.confirmDeleteRaw = "";
        delConfirmTimer.stop();
        if (root.editingOldRaw === rawLine) {
            root.editingOldRaw = "";
            root.draftKeyText = "";
        }
        root.bindError = false;
        bindMutProc.command = [Quickshell.shellPath("scripts/apply-local-setting.sh"), "bind-remove", rawLine];
        bindMutProc.running = true;
    }

    Component.onCompleted: refresh()

    Process {
        id: bindsProc
        command: [Quickshell.shellPath("scripts/manage-settings.sh"), "keybinds-list"]
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                if (raw.length === 0)
                    return;
                try {
                    const d = JSON.parse(raw);
                    root.categories = Array.isArray(d.categories) ? d.categories : [];
                    root.allBinds = Array.isArray(d.binds) ? d.binds : [];
                } catch (err) {}
            }
        }
    }

    Process {
        id: customBindsProc
        command: [Quickshell.shellPath("scripts/apply-local-setting.sh"), "bind-list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse((text || "").trim());
                    root.customBinds = Array.isArray(d.customBinds) ? d.customBinds : [];
                } catch (err) {}
            }
        }
    }

    Process {
        id: bindMutProc
        stdout: StdioCollector {
            id: mutOut
            onStreamFinished: {
                try {
                    const d = JSON.parse((text || "").trim());
                    root.customBinds = Array.isArray(d.customBinds) ? d.customBinds : [];
                } catch (err) {}
            }
        }
        stderr: StdioCollector {
            id: mutErr
        }
        onExited: exitCode => {
            if (exitCode !== 0) {
                root.bindError = true;
                root.bindStatus = (mutErr.text || "").trim().split("\n")[0] || "Conflict or invalid keybinding (rolled back)";
            } else {
                root.bindError = false;
                root.bindStatus = root.editingOldRaw.length > 0 ? "Shortcut updated & active!" : "Shortcut saved & active!";
                root.editingOldRaw = "";
                bindsProc.running = true;
            }
        }
    }

    // --- 1. Search & Category Filter ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: filterCol.implicitHeight + 22
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: filterCol
            anchors.fill: parent
            anchors.margins: 11
            spacing: 9

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 30
                    radius: Theme.r(8)
                    color: Theme.subCardBg
                    border.width: bindSearch.activeFocus ? 1 : Theme.subBorderWidth
                    border.color: bindSearch.activeFocus ? Theme.primary : Theme.cardBorder

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 9
                        spacing: 6

                        Text {
                            text: "󰍉"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(12)
                            color: bindSearch.activeFocus ? Theme.primary : Theme.fgSurfaceVariant
                        }

                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 18

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Filter shortcuts by key, action, or app..."
                                visible: bindSearch.text.length === 0
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgSurfaceVariant
                            }

                            TextInput {
                                id: bindSearch
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                text: root.searchQuery
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Theme.fgSurface
                                clip: true
                                onTextEdited: root.searchQuery = text
                            }
                        }

                        Rectangle {
                            visible: root.searchQuery.length > 0
                            implicitWidth: 18
                            implicitHeight: 18
                            radius: Theme.r(9)
                            color: clrSearchMouse.containsMouse ? Theme.hoverBg : "transparent"
                            scale: clrSearchMouse.pressed ? 0.90 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgSurfaceVariant
                            }

                            MouseArea {
                                id: clrSearchMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.searchQuery = "";
                                    bindSearch.text = "";
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    implicitHeight: 30
                    implicitWidth: countBadge.implicitWidth + 16
                    radius: Theme.r(8)
                    color: Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder

                    Text {
                        id: countBadge
                        anchors.centerIn: parent
                        text: root.filteredBinds.length + " binds"
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                        color: Theme.primary
                    }
                }

                Rectangle {
                    implicitHeight: 30
                    implicitWidth: addToggleLbl.implicitWidth + 16
                    radius: Theme.r(8)
                    color: root.showAddForm ? Theme.primary : (addToggleMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                    border.width: root.showAddForm ? Theme.activeControlBorderWidth : 0
                    border.color: Theme.primary
                    scale: addToggleMouse.pressed ? 0.95 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: addToggleLbl
                        anchors.centerIn: parent
                        text: root.showAddForm ? "Close Form" : "+ Add Custom"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: root.showAddForm ? Theme.fgPrimary : Theme.primary
                    }

                    MouseArea {
                        id: addToggleMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.showAddForm = !root.showAddForm;
                            if (!root.showAddForm)
                                root.editingOldRaw = "";
                        }
                    }
                }
            }

            // Custom Shortcut Builder Form
            ColumnLayout {
                visible: root.showAddForm
                Layout.fillWidth: true
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    Text { text: "Mods:"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }

                    Repeater {
                        model: ["SUPER", "SHIFT", "CTRL", "ALT", "NONE"]
                        delegate: Rectangle {
                            id: modPick
                            required property string modelData
                            readonly property bool selected: root.newMods.indexOf(modPick.modelData) !== -1
                            implicitHeight: 22; implicitWidth: modPickTxt.implicitWidth + 10; radius: Theme.r(6)
                            color: modPick.selected ? Theme.primary : (modPickMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                            border.width: modPick.selected ? Theme.activeControlBorderWidth : 0
                            border.color: Theme.primary
                            scale: modPickMouse.pressed ? 0.94 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { id: modPickTxt; anchors.centerIn: parent; text: modPick.modelData; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: modPick.selected ? Font.Bold : Font.Normal; color: modPick.selected ? Theme.fgPrimary : Theme.fgSurface }
                            MouseArea { id: modPickMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleMod(modPick.modelData) }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Repeater {
                        model: ["spawn", "spawn_shell", "toggleoverview", "switch_layout", "killclient", "togglefloating", "togglefullscreen"]
                        delegate: Rectangle {
                            id: actPick
                            required property string modelData
                            readonly property bool selected: root.newAction === actPick.modelData
                            implicitHeight: 22; implicitWidth: actPickTxt.implicitWidth + 10; radius: Theme.r(6)
                            color: actPick.selected ? Theme.secondary : (actPickMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                            border.width: actPick.selected ? Theme.activeControlBorderWidth : 0
                            border.color: Theme.secondary
                            scale: actPickMouse.pressed ? 0.94 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { id: actPickTxt; anchors.centerIn: parent; text: actPick.modelData; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: actPick.selected ? Font.Bold : Font.Normal; color: actPick.selected ? Theme.contrastInk(Theme.secondary) : Theme.fgSurface }
                            MouseArea { id: actPickMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.newAction = actPick.modelData }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Rectangle {
                        Layout.preferredWidth: 110; implicitHeight: 28; radius: Theme.r(8); color: Theme.subCardBg
                        border.width: keyIn.activeFocus ? 1 : Theme.subBorderWidth; border.color: keyIn.activeFocus ? Theme.primary : Theme.cardBorder
                        Item {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Key (e.g. e, F5)"; visible: keyIn.text.length === 0; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                            TextInput {
                                id: keyIn
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgSurface
                                clip: true
                                onTextChanged: root.draftKeyText = text
                                Keys.onReturnPressed: root.addCustomBind(keyIn.text, argIn.text)
                                Keys.onEnterPressed: root.addCustomBind(keyIn.text, argIn.text)
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 110; implicitHeight: 28; radius: Theme.r(8); color: Theme.subCardBg
                        border.width: actIn.activeFocus ? 1 : Theme.subBorderWidth; border.color: actIn.activeFocus ? Theme.secondary : Theme.cardBorder
                        Item {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                            TextInput {
                                id: actIn
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                text: root.newAction
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                color: Theme.secondary
                                clip: true
                                onTextEdited: root.newAction = text.trim()
                                Keys.onReturnPressed: root.addCustomBind(keyIn.text, argIn.text)
                                Keys.onEnterPressed: root.addCustomBind(keyIn.text, argIn.text)
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true; implicitHeight: 28; radius: Theme.r(8); color: Theme.subCardBg
                        border.width: argIn.activeFocus ? 1 : Theme.subBorderWidth; border.color: argIn.activeFocus ? Theme.primary : Theme.cardBorder
                        Item {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 8
                            Text { anchors.verticalCenter: parent.verticalCenter; text: "Command or argument"; visible: argIn.text.length === 0; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                            TextInput {
                                id: argIn
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgSurface
                                clip: true
                                Keys.onReturnPressed: root.addCustomBind(keyIn.text, argIn.text)
                                Keys.onEnterPressed: root.addCustomBind(keyIn.text, argIn.text)
                            }
                        }
                    }

                    Rectangle {
                        visible: root.editingOldRaw.length > 0
                        implicitHeight: 28; implicitWidth: cancelEditLbl.implicitWidth + 12; radius: Theme.r(8)
                        color: cancelEditMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                        border.width: Theme.subBorderWidth; border.color: Theme.cardBorder
                        scale: cancelEditMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { id: cancelEditLbl; anchors.centerIn: parent; text: "Cancel"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                        MouseArea { id: cancelEditMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.cancelEditBind() }
                    }

                    Rectangle {
                        implicitHeight: 28; implicitWidth: saveBindLbl.implicitWidth + 14; radius: Theme.r(8)
                        color: saveBindMouse.containsMouse ? Qt.lighter(Theme.primary, 1.08) : Theme.primary
                        scale: saveBindMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { id: saveBindLbl; anchors.centerIn: parent; text: root.editingOldRaw.length > 0 ? "Save Rebind" : "Save Bind"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgPrimary }
                        MouseArea {
                            id: saveBindMouse
                            anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: root.addCustomBind(keyIn.text, argIn.text)
                        }
                    }
                }

                Text {
                    visible: root.conflictingBind !== null
                    text: root.conflictingBind
                        ? ("⚠ Conflicts with: " + (root.conflictingBind.modsRaw || "NONE") + " + " + root.conflictingBind.key + " (" + root.conflictingBind.action + (root.conflictingBind.arg ? (" · " + root.conflictingBind.arg) : "") + ")")
                        : ""
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.DemiBold
                    color: Theme.warning
                }

                Text {
                    visible: root.bindStatus.length > 0
                    text: root.bindStatus
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    color: root.bindError ? Theme.error : Theme.success
                }
            }

            Flow {
                Layout.fillWidth: true
                spacing: 5

                Rectangle {
                    implicitHeight: 24
                    implicitWidth: onlyCustTxt.implicitWidth + 14
                    radius: Theme.r(7)
                    color: root.onlyCustom
                        ? Theme.secondary
                        : (onlyCustMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                    border.width: root.onlyCustom ? Theme.activeControlBorderWidth : 0
                    border.color: Theme.secondary
                    scale: onlyCustMouse.pressed ? 0.94 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: onlyCustTxt
                        anchors.centerIn: parent
                        text: "Only Custom"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: root.onlyCustom ? Font.Bold : Font.Medium
                        color: root.onlyCustom ? Theme.contrastInk(Theme.secondary) : Theme.fgSurface
                    }

                    MouseArea {
                        id: onlyCustMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.onlyCustom = !root.onlyCustom
                    }
                }

                Repeater {
                    model: ["All"].concat(root.categories)

                    delegate: Rectangle {
                        id: catPill
                        required property string modelData
                        readonly property bool selected: root.activeCategory === catPill.modelData

                        implicitHeight: 24
                        implicitWidth: catTxt.implicitWidth + 12
                        radius: Theme.r(7)
                        color: catPill.selected
                            ? Theme.primary
                            : (catMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                        border.width: catPill.selected ? Theme.activeControlBorderWidth : 0
                        border.color: Theme.primary
                        scale: catMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: catTxt
                            anchors.centerIn: parent
                            text: catPill.modelData
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: catPill.selected ? Font.Bold : Font.Medium
                            color: catPill.selected ? Theme.fgPrimary : Theme.fgSurface
                        }

                        MouseArea {
                            id: catMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.activeCategory = catPill.modelData
                        }
                    }
                }
            }
        }
    }

    // --- 2. Custom local.conf Shortcuts (removable) ---
    Rectangle {
        visible: root.customBinds.length > 0
        Layout.fillWidth: true
        implicitHeight: custCol.implicitHeight + 20
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: custCol
            anchors.fill: parent
            anchors.margins: 10
            spacing: 6

            Text { text: "Custom Shortcuts"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(12); font.weight: Font.DemiBold; color: Theme.fgSurface }

            Repeater {
                model: root.customBinds
                delegate: Rectangle {
                    id: cbRow
                    required property var modelData
                    readonly property bool confirmingDel: root.confirmDeleteRaw === String(cbRow.modelData.raw || "")
                    Layout.fillWidth: true; implicitHeight: 30; radius: Theme.r(8); color: Theme.subCardBg
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 6; spacing: 8
                        Text { text: cbRow.modelData.raw; Layout.fillWidth: true; elide: Text.ElideRight; font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); color: Theme.primary }
                        Rectangle {
                            implicitWidth: cbRow.confirmingDel ? cbDelConfTxt.implicitWidth + 12 : 20
                            implicitHeight: 20
                            radius: Theme.r(5)
                            color: cbRow.confirmingDel ? Theme.error : (delCbMouse.containsMouse ? Theme.withAlpha(Theme.error, 0.22) : "transparent")
                            scale: delCbMouse.pressed ? 0.92 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text {
                                id: cbDelConfTxt
                                anchors.centerIn: parent
                                text: cbRow.confirmingDel ? "Confirm?" : "󰆴"
                                font.family: cbRow.confirmingDel ? Theme.fontFamily : Theme.iconFont
                                font.pixelSize: Theme.fs(cbRow.confirmingDel ? 9 : 11)
                                font.weight: cbRow.confirmingDel ? Font.Bold : Font.Normal
                                color: cbRow.confirmingDel ? Theme.fgError : (delCbMouse.containsMouse ? Theme.error : Theme.fgSurfaceVariant)
                            }
                            MouseArea {
                                id: delCbMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const rawStr = String(cbRow.modelData.raw || "");
                                    if (root.confirmDeleteRaw !== rawStr) {
                                        root.confirmDeleteRaw = rawStr;
                                        delConfirmTimer.restart();
                                    } else {
                                        root.removeCustomBind(rawStr);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // --- 3. All Keybinding Rows ---
    ColumnLayout {
        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: root.filteredBinds

            delegate: Rectangle {
                id: bindRow
                required property var modelData
                readonly property bool isLocal: bindRow.modelData.source === "local"
                readonly property bool confirmingDel: root.confirmDeleteRaw === String(bindRow.modelData.raw || "")

                Layout.fillWidth: true
                implicitHeight: Math.max(38, bindRowLayout.implicitHeight + 12)
                radius: Theme.r(11)
                color: Theme.cardBg
                border.width: Theme.cardBorderWidth
                border.color: Theme.cardBorder

                RowLayout {
                    id: bindRowLayout
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    anchors.topMargin: 6
                    anchors.bottomMargin: 6
                    spacing: 10

                    RowLayout {
                        Layout.preferredWidth: 230
                        spacing: 4

                        Repeater {
                            model: bindRow.modelData.mods

                            delegate: Rectangle {
                                id: modCap
                                required property string modelData
                                implicitHeight: 22
                                implicitWidth: modTxt.implicitWidth + 10
                                radius: Theme.r(6)
                                color: Theme.withAlpha(Theme.primary, 0.16)
                                border.width: Theme.activeControlBorderWidth
                                border.color: Theme.withAlpha(Theme.primary, 0.35)

                                Text {
                                    id: modTxt
                                    anchors.centerIn: parent
                                    text: modCap.modelData
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.DemiBold
                                    color: Theme.primary
                                }
                            }
                        }

                        Rectangle {
                            implicitHeight: 22
                            implicitWidth: keyTxt.implicitWidth + 12
                            radius: Theme.r(6)
                            color: Theme.subCardBg
                            border.width: 1
                            border.color: Theme.hairlineBorder

                            Text {
                                id: keyTxt
                                anchors.centerIn: parent
                                text: (bindRow.modelData.kind === "mouse" ? "󰍽 " : "") + bindRow.modelData.key
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.DemiBold
                                color: Theme.fgSurface
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: bindRow.modelData.arg && bindRow.modelData.arg.length > 0
                                ? (bindRow.modelData.action + "  ·  " + bindRow.modelData.arg)
                                : bindRow.modelData.action
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.DemiBold
                            color: Theme.fgSurface
                        }

                        Text {
                            text: bindRow.modelData.category + (bindRow.isLocal ? "  ·  local.conf" : "")
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            color: bindRow.isLocal ? Theme.primary : Theme.fgSurfaceVariant
                        }
                    }

                    Rectangle {
                        implicitHeight: 24
                        implicitWidth: editBindLbl.implicitWidth + 12
                        radius: Theme.r(6)
                        color: editBindMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                        border.width: Theme.activeControlBorderWidth
                        border.color: editBindMouse.containsMouse ? Theme.primary : Theme.cardBorder
                        scale: editBindMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: editBindLbl
                            anchors.centerIn: parent
                            text: bindRow.isLocal ? "󰏫 Edit" : "󰏫 Override"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.weight: Font.Bold
                            color: editBindMouse.containsMouse ? Theme.primary : Theme.fgSurface
                        }

                        MouseArea {
                            id: editBindMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.startEditBind(bindRow.modelData)
                        }
                    }

                    Rectangle {
                        visible: bindRow.isLocal
                        implicitWidth: bindRow.confirmingDel ? delBindConfTxt.implicitWidth + 12 : 24
                        implicitHeight: 24
                        radius: Theme.r(6)
                        color: bindRow.confirmingDel ? Theme.error : (delBindMouse.containsMouse ? Theme.withAlpha(Theme.error, 0.18) : Theme.subCardBg)
                        border.width: Theme.activeControlBorderWidth
                        border.color: (bindRow.confirmingDel || delBindMouse.containsMouse) ? Theme.error : Theme.cardBorder
                        scale: delBindMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: delBindConfTxt
                            anchors.centerIn: parent
                            text: bindRow.confirmingDel ? "Confirm?" : "󰆴"
                            font.family: bindRow.confirmingDel ? Theme.fontFamily : Theme.iconFont
                            font.pixelSize: Theme.fs(bindRow.confirmingDel ? 9 : 11)
                            font.weight: bindRow.confirmingDel ? Font.Bold : Font.Normal
                            color: bindRow.confirmingDel ? Theme.fgError : (delBindMouse.containsMouse ? Theme.error : Theme.fgSurfaceVariant)
                        }

                        MouseArea {
                            id: delBindMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const rawStr = String(bindRow.modelData.raw || "");
                                if (root.confirmDeleteRaw !== rawStr) {
                                    root.confirmDeleteRaw = rawStr;
                                    delConfirmTimer.restart();
                                } else {
                                    root.removeCustomBind(rawStr);
                                }
                            }
                        }
                    }
                }
            }
        }

        Text {
            visible: root.filteredBinds.length === 0
            text: "No shortcuts match that filter"
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(11)
            color: Theme.fgSurfaceVariant
        }
    }
}
