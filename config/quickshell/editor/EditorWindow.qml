pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: root

    property bool isOpen: false
    property string initialPath: ""
    property bool _entered: false
    property bool _closing: false
    readonly property bool shown: root.isOpen && root._entered

    signal closeRequested()

    visible: root.isOpen || root._closing
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-editor"
    WlrLayershell.keyboardFocus: root.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // --- Workspace State ---
    property var tabs: []
    property int activeTab: -1
    property int _nextTabId: 1
    property string viewMode: "split"     // "write" | "split" | "preview" | "focus"
    property bool sidebarOpen: true
    property string sidebarTab: "templates" // "templates" | "outline" | "files"
    property bool findOpen: false
    property string findQuery: ""
    property string replaceQuery: ""
    property bool findCaseSensitive: false
    property var findResult: ({ count: 0, matches: [] })
    property bool citeOpen: false
    property bool exportOpen: false
    property bool spellOpen: false
    property string exportPreset: "academic"
    property int wordGoal: 500
    property string statusMsg: ""

    property var templates: []
    property var recentFiles: []
    property var autosaveDrafts: []
    property var dirEntries: []
    property string browseDir: "~"
    property string browseDisplayDir: "~"
    property string browseParentDir: ""
    property var analytics: ({
        words: 0, chars: 0, charsNoSpaces: 0, lines: 1, paragraphs: 0, sentences: 0,
        readingTimeSec: 0, speakingTimeSec: 0, pagesSingle: 0.0, pagesDouble: 0.0,
        fleschEase: 0.0, gradeLevel: 0.0, tasksDone: 0, tasksTotal: 0, outline: []
    })
    property string previewHtml: ""
    property var spellResult: ({ available: false, misspelled: [] })
    property string citedReference: ""
    property string citedInText: ""
    property bool _syncingEditorText: false

    readonly property var currentTab: (root.activeTab >= 0 && root.activeTab < root.tabs.length) ? root.tabs[root.activeTab] : null

    function currentContent(): string {
        return editorArea.text;
    }

    function openInitialOrBlank(): void {
        const reqPath = (root.initialPath || "").trim();
        if (reqPath.length > 0) {
            root.openDocumentPath(reqPath);
            root.initialPath = "";
            return;
        }
        if (root.tabs.length === 0)
            root.newTab("Untitled Notes", "", "# Class Notes\n\n- [ ] Review key concepts\n\n## Summary\n\n", "");
    }

    onIsOpenChanged: {
        if (root.isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            if (Theme.reducedMotion)
                root._entered = true;
            else if (!root._entered)
                Qt.callLater(() => { if (root.isOpen) root._entered = true; });
            backend.getTemplates((ok, data) => { if (ok && data && Array.isArray(data.templates)) root.templates = data.templates; });
            backend.getRecent((ok, data) => { if (ok && data && Array.isArray(data.recent)) root.recentFiles = data.recent; });
            backend.listAutosaves((ok, data) => { if (ok && data && Array.isArray(data.drafts)) root.autosaveDrafts = data.drafts; });
            root.browseFolder(root.browseDir);
            Qt.callLater(() => {
                root.openInitialOrBlank();
                editorArea.forceActiveFocus();
            });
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

    onInitialPathChanged: {
        if (root.isOpen && (root.initialPath || "").trim().length > 0)
            root.openInitialOrBlank();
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

    EditorBackend {
        id: backend
        active: root.isOpen || root._closing
    }

    Timer {
        id: analyzeDebounce
        interval: 160
        repeat: false
        onTriggered: root.refreshAnalysisAndPreview()
    }

    Timer {
        id: autosaveTimer
        interval: 2500
        repeat: false
        onTriggered: {
            const tab = root.currentTab;
            if (!tab || !tab.dirty)
                return;
            backend.autosave(tab.id, tab.title, tab.path, editorArea.text, null);
        }
    }

    Timer {
        id: statusClearTimer
        interval: 3500
        repeat: false
        onTriggered: root.statusMsg = ""
    }

    function showToast(msg: string): void {
        root.statusMsg = msg;
        statusClearTimer.restart();
    }

    function _syncTabTextFromArea(): void {
        if (root.activeTab < 0 || root.activeTab >= root.tabs.length)
            return;
        const next = root.tabs.slice();
        const cur = Object.assign({}, next[root.activeTab], { content: editorArea.text });
        next[root.activeTab] = cur;
        root.tabs = next;
    }

    function selectTab(idx: int): void {
        if (idx < 0 || idx >= root.tabs.length)
            return;
        root._syncTabTextFromArea();
        root.activeTab = idx;
        root._syncingEditorText = true;
        editorArea.text = String(root.tabs[idx].content || "");
        root._syncingEditorText = false;
        refreshAnalysisAndPreview();
        editorArea.forceActiveFocus();
    }

    function newTab(title: string, path: string, content: string, exportPreset: string): void {
        root._syncTabTextFromArea();
        const id = "doc_" + (root._nextTabId++);
        const next = root.tabs.concat([{
            id: id,
            title: title || "Untitled",
            path: path || "",
            content: content || "",
            dirty: false,
            exportPreset: exportPreset || root.exportPreset
        }]);
        root.tabs = next;
        root.activeTab = next.length - 1;
        if (exportPreset)
            root.exportPreset = exportPreset;
        root._syncingEditorText = true;
        editorArea.text = content || "";
        root._syncingEditorText = false;
        refreshAnalysisAndPreview();
        editorArea.forceActiveFocus();
    }

    function closeTab(idx: int): void {
        if (idx < 0 || idx >= root.tabs.length)
            return;
        if (root.tabs.length === 1) {
            root.tabs = [];
            root.activeTab = -1;
            root.newTab("Untitled Notes", "", "", "notes");
            return;
        }
        const next = root.tabs.slice();
        next.splice(idx, 1);
        root.tabs = next;
        const target = Math.min(idx, next.length - 1);
        root.activeTab = -1;
        selectTab(target);
    }

    function openDocumentPath(path: string): void {
        for (let i = 0; i < root.tabs.length; i++) {
            if (root.tabs[i].path === path) {
                selectTab(i);
                return;
            }
        }
        backend.openFile(path, (ok, data, err) => {
            if (!ok || !data) {
                root.showToast("Open failed: " + err);
                return;
            }
            root.newTab(String(data.name || "Document"), String(data.path || path), String(data.content || ""), "");
            backend.getRecent((ok2, d2) => { if (ok2 && d2 && Array.isArray(d2.recent)) root.recentFiles = d2.recent; });
            root.showToast("Opened " + String(data.displayPath || data.name || path));
        });
    }

    function saveCurrentTab(): void {
        const tab = root.currentTab;
        if (!tab)
            return;
        let savePath = String(tab.path || "").trim();
        if (savePath.length === 0) {
            const safeTitle = String(tab.title || "document").toLowerCase().replace(/[^a-z0-9._-]+/g, "-");
            savePath = "~/Documents/" + (safeTitle || "document") + ".md";
        }
        const txt = editorArea.text;
        backend.saveFile(savePath, txt, (ok, data, err) => {
            if (!ok || !data) {
                root.showToast("Save error: " + err);
                return;
            }
            const next = root.tabs.slice();
            if (root.activeTab >= 0 && root.activeTab < next.length) {
                next[root.activeTab] = Object.assign({}, next[root.activeTab], {
                    path: String(data.path || savePath),
                    title: String(data.name || tab.title),
                    content: txt,
                    dirty: false
                });
                root.tabs = next;
            }
            savePathInput.text = String(data.displayPath || savePath);
            root.showToast("Saved " + String(data.displayPath || data.name));
        });
    }

    function applyTemplate(tplId: string): void {
        backend.getTemplate(tplId, (ok, data, err) => {
            if (!ok || !data) {
                root.showToast("Template error: " + err);
                return;
            }
            root.wordGoal = Number(data.wordGoal || 500);
            root.newTab(String(data.name || "Document"), "", String(data.content || ""), String(data.exportPreset || "academic"));
            root.showToast("Loaded template: " + String(data.name));
        });
    }

    function browseFolder(dirPath: string): void {
        backend.listDir(dirPath, (ok, data) => {
            if (!ok || !data)
                return;
            root.browseDir = String(data.path || dirPath);
            root.browseDisplayDir = String(data.displayPath || dirPath);
            root.browseParentDir = String(data.parent || "");
            root.dirEntries = Array.isArray(data.entries) ? data.entries : [];
        });
    }

    function refreshAnalysisAndPreview(): void {
        const txt = editorArea.text;
        backend.analyze(txt, (ok, data) => {
            if (ok && data)
                root.analytics = data;
        });
        if (root.viewMode === "split" || root.viewMode === "preview") {
            backend.preview(txt, String(Theme.primary), String(Theme.fgSurface), String(Theme.fgSurfaceVariant), String(Theme.m3SurfaceHigh), (ok, data) => {
                if (ok && data && data.html !== undefined)
                    root.previewHtml = String(data.html);
            });
        }
    }

    function wrapSelection(prefix: string, suffix: string, fallbackText: string): void {
        const start = editorArea.selectionStart;
        const end = editorArea.selectionEnd;
        const selected = editorArea.selectedText;
        const body = selected.length > 0 ? selected : fallbackText;
        editorArea.remove(start, end);
        editorArea.insert(start, prefix + body + suffix);
        editorArea.select(start + prefix.length, start + prefix.length + body.length);
        editorArea.forceActiveFocus();
    }

    function insertLinePrefix(prefix: string): void {
        const txt = editorArea.text;
        const pos = Math.max(0, Math.min(editorArea.cursorPosition, txt.length));
        const lineStart = txt.lastIndexOf("\n", Math.max(0, pos - 1)) + 1;
        editorArea.insert(lineStart, prefix);
        editorArea.cursorPosition = pos + prefix.length;
        editorArea.forceActiveFocus();
    }

    function runFind(): void {
        if (root.findQuery.length === 0) {
            root.findResult = { count: 0, matches: [] };
            return;
        }
        backend.findMatches(editorArea.text, root.findQuery, root.findCaseSensitive, (ok, data) => {
            if (ok && data)
                root.findResult = data;
        });
    }

    function jumpToLine(lineOneBased: int): void {
        const lines = editorArea.text.split("\n");
        let offset = 0;
        const target = Math.max(1, Math.min(lineOneBased, lines.length));
        for (let i = 0; i < target - 1; i++)
            offset += lines[i].length + 1;
        editorArea.cursorPosition = offset;
        editorArea.forceActiveFocus();
    }

    // Backdrop Scrim
    Rectangle {
        anchors.fill: parent
        color: Theme.withAlpha("#050509", 0.56)
        opacity: root.shown ? 1.0 : 0.0
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        MouseArea { anchors.fill: parent; onClicked: root.closeRequested() }
    }

    // Main Aurora Writer Surface
    Rectangle {
        id: writerCard
        anchors.centerIn: parent
        width: root.viewMode === "focus" ? Math.min(980, parent.width - 64) : Math.min(1320, parent.width - 36)
        height: Math.min(860, parent.height - 36)
        radius: Theme.isSimple ? 0 : Theme.r(24)
        color: Theme.m3PanelBg
        border.width: Theme.islandBorderWidth > 0 ? Theme.islandBorderWidth : 1
        border.color: Theme.cardBorder
        clip: true

        opacity: root.shown ? 1.0 : 0.0
        scale: Theme.reducedMotion ? 1.0 : (root.shown ? 1.0 : 0.96)
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animSlow; easing.type: Theme.m3Springy } }

        MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => mouse.accepted = true }

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) {
                if (root.citeOpen) { root.citeOpen = false; event.accepted = true; }
                else if (root.exportOpen) { root.exportOpen = false; event.accepted = true; }
                else if (root.spellOpen) { root.spellOpen = false; event.accepted = true; }
                else if (root.findOpen) { root.findOpen = false; editorArea.forceActiveFocus(); event.accepted = true; }
                else { root.closeRequested(); event.accepted = true; }
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) {
                root.saveCurrentTab();
                event.accepted = true;
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_N) {
                root.newTab("Untitled Notes", "", "", root.exportPreset);
                event.accepted = true;
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
                root.findOpen = !root.findOpen;
                if (root.findOpen) findInput.forceActiveFocus();
                event.accepted = true;
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_E) {
                root.exportOpen = true;
                event.accepted = true;
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_B) {
                root.wrapSelection("**", "**", "bold text");
                event.accepted = true;
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_I) {
                root.wrapSelection("*", "*", "italic text");
                event.accepted = true;
            }
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // --- Header & Tab Strip ---
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 46
                color: Theme.m3SurfaceLow

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 12
                    spacing: 8

                    Text { text: "󰈙"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(16); color: Theme.primary }
                    Text { text: "Aurora Writer"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(13); font.weight: Font.Bold; color: Theme.fgSurface }

                    // Document Tabs
                    Flickable {
                        Layout.fillWidth: true
                        implicitHeight: 32
                        contentWidth: tabRow.implicitWidth
                        clip: true
                        flickableDirection: Flickable.HorizontalFlick

                        RowLayout {
                            id: tabRow
                            height: parent.height
                            spacing: 6

                            Repeater {
                                model: root.tabs
                                delegate: Rectangle {
                                    id: tChip
                                    required property var modelData
                                    required property int index
                                    readonly property bool sel: root.activeTab === tChip.index
                                    implicitHeight: 28
                                    implicitWidth: tInner.implicitWidth + 16
                                    radius: Theme.r(8)
                                    color: tChip.sel ? Theme.m3PrimaryContainer : Theme.subCardBg
                                    border.width: tChip.sel ? 1 : 0
                                    border.color: Theme.primary

                                    RowLayout {
                                        id: tInner
                                        anchors.centerIn: parent
                                        spacing: 6
                                        Text {
                                            text: String(tChip.modelData.title || "Untitled") + (tChip.modelData.dirty ? " *" : "")
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(10)
                                            font.weight: tChip.sel ? Font.Bold : Font.Medium
                                            color: tChip.sel ? Theme.m3OnPrimaryContainer : Theme.fgSurfaceVariant
                                        }
                                        Text {
                                            text: "󰅖"
                                            font.family: Theme.iconFont
                                            font.pixelSize: Theme.fs(10)
                                            color: Theme.fgSurfaceVariant
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.closeTab(tChip.index)
                                            }
                                        }
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        z: -1
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.selectTab(tChip.index)
                                    }
                                }
                            }

                            Rectangle {
                                implicitHeight: 28
                                implicitWidth: 28
                                radius: Theme.r(8)
                                color: newTabMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                                Text { anchors.centerIn: parent; text: "󰐕"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.primary }
                                MouseArea {
                                    id: newTabMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.newTab("Untitled Notes", "", "", root.exportPreset)
                                }
                            }
                        }
                    }

                    // View Mode Pills
                    Repeater {
                        model: [
                            { id: "write", label: "Write" },
                            { id: "split", label: "Split" },
                            { id: "preview", label: "Preview" },
                            { id: "focus", label: "Focus" }
                        ]
                        delegate: Rectangle {
                            id: vmChip
                            required property var modelData
                            readonly property bool sel: root.viewMode === vmChip.modelData.id
                            implicitHeight: 26
                            implicitWidth: vmLbl.implicitWidth + 14
                            radius: Theme.r(8)
                            color: vmChip.sel ? Theme.primary : Theme.subCardBg
                            Text { id: vmLbl; anchors.centerIn: parent; text: vmChip.modelData.label; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: vmChip.sel ? Font.Bold : Font.Medium; color: vmChip.sel ? Theme.fgPrimary : Theme.fgSurface }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.viewMode = vmChip.modelData.id;
                                    if (vmChip.modelData.id === "focus")
                                        root.sidebarOpen = false;
                                    root.refreshAnalysisAndPreview();
                                }
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Theme.r(8)
                        color: clsEdMouse.containsMouse ? Theme.error : Theme.subCardBg
                        Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: clsEdMouse.containsMouse ? Theme.fgError : Theme.fgSurface }
                        MouseArea { id: clsEdMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.closeRequested() }
                    }
                }
            }

            // --- School & Career Formatting Toolbar ---
            Rectangle {
                visible: root.viewMode !== "focus"
                Layout.fillWidth: true
                implicitHeight: 38
                color: Theme.m3SurfaceC

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 6

                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: sbBtnLbl.implicitWidth + 12
                        radius: Theme.r(7)
                        color: root.sidebarOpen ? Theme.m3SecondaryContainer : Theme.subCardBg
                        Text { id: sbBtnLbl; anchors.centerIn: parent; text: "Sidebar"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: root.sidebarOpen ? Theme.m3OnSecondaryContainer : Theme.fgSurface }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sidebarOpen = !root.sidebarOpen }
                    }

                    Repeater {
                        model: [
                            { label: "H1", act: "h1" },
                            { label: "H2", act: "h2" },
                            { label: "B",  act: "bold" },
                            { label: "I",  act: "italic" },
                            { label: "Code", act: "code" },
                            { label: "List", act: "bullet" },
                            { label: "Task", act: "task" },
                            { label: "Table", act: "table" }
                        ]
                        delegate: Rectangle {
                            id: fmtBtn
                            required property var modelData
                            implicitHeight: 26
                            implicitWidth: Math.max(28, fmtTxt.implicitWidth + 12)
                            radius: Theme.r(7)
                            color: fmtMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                            border.width: Theme.subBorderWidth
                            border.color: Theme.cardBorder
                            Text { id: fmtTxt; anchors.centerIn: parent; text: fmtBtn.modelData.label; font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgSurface }
                            MouseArea {
                                id: fmtMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const a = fmtBtn.modelData.act;
                                    if (a === "h1") root.insertLinePrefix("# ");
                                    else if (a === "h2") root.insertLinePrefix("## ");
                                    else if (a === "bold") root.wrapSelection("**", "**", "bold text");
                                    else if (a === "italic") root.wrapSelection("*", "*", "italic text");
                                    else if (a === "code") root.wrapSelection("`", "`", "code");
                                    else if (a === "bullet") root.insertLinePrefix("- ");
                                    else if (a === "task") root.insertLinePrefix("- [ ] ");
                                    else if (a === "table") root.wrapSelection("\n| Column 1 | Column 2 |\n| --- | --- |\n| ", " | Value |\n", "Item");
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Find, Cite, Spell, Save, Export
                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: fndLbl.implicitWidth + 12
                        radius: Theme.r(7)
                        color: root.findOpen ? Theme.m3PrimaryContainer : Theme.subCardBg
                        Text { id: fndLbl; anchors.centerIn: parent; text: "Find"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: root.findOpen ? Theme.m3OnPrimaryContainer : Theme.fgSurface }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.findOpen = !root.findOpen; if (root.findOpen) findInput.forceActiveFocus(); } }
                    }
                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: citLbl.implicitWidth + 14
                        radius: Theme.r(7)
                        color: root.citeOpen ? Theme.m3PrimaryContainer : Theme.subCardBg
                        Text { id: citLbl; anchors.centerIn: parent; text: "Cite (APA/MLA)"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: root.citeOpen ? Theme.m3OnPrimaryContainer : Theme.primary }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.citeOpen = !root.citeOpen }
                    }
                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: splLbl.implicitWidth + 12
                        radius: Theme.r(7)
                        color: root.spellOpen ? Theme.m3PrimaryContainer : Theme.subCardBg
                        Text { id: splLbl; anchors.centerIn: parent; text: "Spellcheck"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.spellOpen = !root.spellOpen;
                                if (root.spellOpen)
                                    backend.spellcheck(editorArea.text, (ok, data) => { if (ok && data) root.spellResult = data; });
                            }
                        }
                    }
                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: savLbl.implicitWidth + 14
                        radius: Theme.r(7)
                        color: savMouse.containsMouse ? Theme.secondary : Theme.m3SecondaryContainer
                        Text { id: savLbl; anchors.centerIn: parent; text: "Save"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: savMouse.containsMouse ? Theme.contrastInk(Theme.secondary) : Theme.m3OnSecondaryContainer }
                        MouseArea { id: savMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.saveCurrentTab() }
                    }
                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: expLbl.implicitWidth + 16
                        radius: Theme.r(7)
                        color: Theme.primary
                        Text { id: expLbl; anchors.centerIn: parent; text: "Export PDF/DOC"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgPrimary }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.exportOpen = true }
                    }
                }
            }

            // --- Find & Replace Strip ---
            Rectangle {
                visible: root.findOpen
                Layout.fillWidth: true
                implicitHeight: 38
                color: Theme.m3SurfaceHigh
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 8
                    Rectangle {
                        Layout.preferredWidth: 210
                        implicitHeight: 26
                        radius: Theme.r(6)
                        color: Theme.m3SurfaceC
                        border.width: 1
                        border.color: findInput.activeFocus ? Theme.primary : Theme.m3Line
                        Text { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 6; visible: findInput.text.length === 0; text: "Find..."; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                        TextInput {
                            id: findInput
                            anchors.fill: parent
                            anchors.margins: 6
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.fgSurface
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(10)
                            clip: true
                            onTextChanged: { root.findQuery = text; root.runFind(); }
                        }
                    }
                    Rectangle {
                        Layout.preferredWidth: 190
                        implicitHeight: 26
                        radius: Theme.r(6)
                        color: Theme.m3SurfaceC
                        border.width: 1
                        border.color: replInput.activeFocus ? Theme.primary : Theme.m3Line
                        Text { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 6; visible: replInput.text.length === 0; text: "Replace with..."; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                        TextInput {
                            id: replInput
                            anchors.fill: parent
                            anchors.margins: 6
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.fgSurface
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(10)
                            clip: true
                            onTextChanged: root.replaceQuery = text
                        }
                    }
                    Text {
                        text: (root.findResult.count || 0) + " matches"
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgSurfaceVariant
                    }
                    Rectangle {
                        implicitHeight: 24
                        implicitWidth: rAllLbl.implicitWidth + 12
                        radius: Theme.r(6)
                        color: Theme.primary
                        Text { id: rAllLbl; anchors.centerIn: parent; text: "Replace All"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgPrimary }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.findQuery.length === 0) return;
                                editorArea.text = editorArea.text.split(root.findQuery).join(root.replaceQuery);
                                root.runFind();
                            }
                        }
                    }
                    Item { Layout.fillWidth: true }
                }
            }

            // --- Save Path Bar (for quick rename / Save As) ---
            Rectangle {
                visible: root.viewMode !== "focus"
                Layout.fillWidth: true
                implicitHeight: 30
                color: Theme.m3SurfaceLow
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 8
                    Text { text: "File Path:"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                    TextInput {
                        id: savePathInput
                        Layout.fillWidth: true
                        text: root.currentTab ? (root.currentTab.path || "") : ""
                        color: Theme.fgSurface
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        clip: true
                        onEditingFinished: {
                            if (root.activeTab >= 0 && root.activeTab < root.tabs.length) {
                                const next = root.tabs.slice();
                                next[root.activeTab] = Object.assign({}, next[root.activeTab], { path: text.trim() });
                                root.tabs = next;
                            }
                        }
                    }
                    Text {
                        text: "Preset: " + root.exportPreset.toUpperCase()
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(9)
                        color: Theme.secondary
                    }
                }
            }

            // --- Main Split Workspace ---
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                // Left Sidebar (Templates / Outline / Files)
                Rectangle {
                    visible: root.sidebarOpen && root.viewMode !== "focus"
                    Layout.preferredWidth: 270
                    Layout.fillHeight: true
                    color: Theme.m3SurfaceLow

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Repeater {
                                model: [
                                    { id: "templates", label: "Templates" },
                                    { id: "outline",   label: "Outline" },
                                    { id: "files",     label: "Files" }
                                ]
                                delegate: Rectangle {
                                    id: sbTab
                                    required property var modelData
                                    readonly property bool sel: root.sidebarTab === sbTab.modelData.id
                                    Layout.fillWidth: true
                                    implicitHeight: 26
                                    radius: Theme.r(7)
                                    color: sbTab.sel ? Theme.primary : Theme.subCardBg
                                    Text { anchors.centerIn: parent; text: sbTab.modelData.label; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: sbTab.sel ? Font.Bold : Font.Medium; color: sbTab.sel ? Theme.fgPrimary : Theme.fgSurface }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sidebarTab = sbTab.modelData.id }
                                }
                            }
                        }

                        // Templates List
                        ListView {
                            visible: root.sidebarTab === "templates"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 6
                            model: root.templates
                            delegate: Rectangle {
                                id: tplRow
                                required property var modelData
                                width: ListView.view.width
                                implicitHeight: tplCol.implicitHeight + 14
                                radius: Theme.r(10)
                                color: tplMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                                border.width: Theme.subBorderWidth
                                border.color: Theme.cardBorder
                                ColumnLayout {
                                    id: tplCol
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 2
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text { Layout.fillWidth: true; text: String(tplRow.modelData.name || ""); font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); font.weight: Font.Bold; color: Theme.fgSurface; elide: Text.ElideRight }
                                        Text { text: String(tplRow.modelData.category || ""); font.family: Theme.monoFont; font.pixelSize: Theme.fs(8); color: Theme.primary }
                                    }
                                    Text { Layout.fillWidth: true; text: String(tplRow.modelData.summary || ""); wrapMode: Text.WordWrap; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                                }
                                MouseArea { id: tplMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.applyTemplate(String(tplRow.modelData.id)) }
                            }
                        }

                        // Outline & Tasks List
                        ListView {
                            visible: root.sidebarTab === "outline"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 4
                            model: root.analytics.outline || []
                            delegate: Rectangle {
                                id: outRow
                                required property var modelData
                                width: ListView.view.width
                                implicitHeight: 28
                                radius: Theme.r(7)
                                color: outMouse.containsMouse ? Theme.hoverBg : "transparent"
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6 + (Number(outRow.modelData.level || 1) - 1) * 10
                                    anchors.rightMargin: 6
                                    spacing: 6
                                    Text { text: "H" + Number(outRow.modelData.level || 1); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.primary }
                                    Text { Layout.fillWidth: true; text: String(outRow.modelData.text || ""); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                }
                                MouseArea { id: outMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.jumpToLine(Number(outRow.modelData.line || 1)) }
                            }
                        }

                        // Files & Recent Browser
                        ColumnLayout {
                            visible: root.sidebarTab === "files"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Rectangle {
                                    visible: root.browseParentDir.length > 0
                                    implicitWidth: 24
                                    implicitHeight: 24
                                    radius: Theme.r(6)
                                    color: Theme.subCardBg
                                    Text { anchors.centerIn: parent; text: "󰁝"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.primary }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.browseFolder(root.browseParentDir) }
                                }
                                Text { Layout.fillWidth: true; text: root.browseDisplayDir; elide: Text.ElideMiddle; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                spacing: 3
                                model: root.dirEntries
                                delegate: Rectangle {
                                    id: fRow
                                    required property var modelData
                                    width: ListView.view.width
                                    implicitHeight: 26
                                    radius: Theme.r(6)
                                    color: fMouse.containsMouse ? Theme.hoverBg : "transparent"
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 6
                                        spacing: 6
                                        Text { text: fRow.modelData.isDir ? "󰉋" : "󰈙"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: fRow.modelData.isDir ? Theme.secondary : Theme.fgSurfaceVariant }
                                        Text { Layout.fillWidth: true; text: String(fRow.modelData.name || ""); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                    }
                                    MouseArea {
                                        id: fMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (fRow.modelData.isDir) root.browseFolder(String(fRow.modelData.path));
                                            else root.openDocumentPath(String(fRow.modelData.path));
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Editor Text Area
                Rectangle {
                    visible: root.viewMode !== "preview"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: Theme.m3Surface

                    Flickable {
                        id: editorFlick
                        anchors.fill: parent
                        anchors.margins: root.viewMode === "focus" ? 36 : 16
                        contentWidth: width
                        contentHeight: Math.max(height, editorArea.contentHeight + 48)
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        TextEdit {
                            id: editorArea
                            width: editorFlick.width
                            height: Math.max(editorFlick.height, contentHeight)
                            wrapMode: TextEdit.Wrap
                            selectByMouse: true
                            color: Theme.fgSurface
                            selectionColor: Theme.withAlpha(Theme.primary, 0.35)
                            selectedTextColor: Theme.fgSurface
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(13)
                            onTextChanged: {
                                if (root._syncingEditorText)
                                    return;
                                if (root.activeTab >= 0 && root.activeTab < root.tabs.length) {
                                    const next = root.tabs.slice();
                                    next[root.activeTab] = Object.assign({}, next[root.activeTab], { dirty: true, content: text });
                                    root.tabs = next;
                                }
                                analyzeDebounce.restart();
                                autosaveTimer.restart();
                            }
                            onCursorRectangleChanged: {
                                const r = cursorRectangle;
                                if (r.y < editorFlick.contentY)
                                    editorFlick.contentY = r.y;
                                else if (r.y + r.height > editorFlick.contentY + editorFlick.height)
                                    editorFlick.contentY = r.y + r.height - editorFlick.height;
                            }
                        }
                    }
                }

                // Live Markdown Preview Pane
                Rectangle {
                    visible: root.viewMode === "split" || root.viewMode === "preview"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: Theme.m3SurfaceLow

                    Flickable {
                        anchors.fill: parent
                        anchors.margins: 18
                        contentWidth: width
                        contentHeight: previewText.implicitHeight + 24
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                        Text {
                            id: previewText
                            width: parent.width
                            textFormat: Text.RichText
                            wrapMode: Text.WordWrap
                            text: root.previewHtml
                            color: Theme.fgSurface
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                        }
                    }
                }
            }

            // --- Status & Readability Analytics Bar ---
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                color: Theme.m3SurfaceLow

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 12

                    Text {
                        text: (root.analytics.words || 0) + " words / Goal " + root.wordGoal
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: Number(root.analytics.words || 0) >= root.wordGoal ? Theme.success : Theme.primary
                    }
                    Text {
                        text: Math.max(1, Math.round(Number(root.analytics.readingTimeSec || 0) / 60)) + "m read · "
                            + Number(root.analytics.pagesDouble || 0).toFixed(1) + " pp (double) · Grade "
                            + Number(root.analytics.gradeLevel || 0).toFixed(1)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgSurfaceVariant
                    }
                    Text {
                        visible: Number(root.analytics.tasksTotal || 0) > 0
                        text: "Tasks " + Number(root.analytics.tasksDone || 0) + "/" + Number(root.analytics.tasksTotal || 0)
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(10)
                        color: Theme.secondary
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        visible: root.statusMsg.length > 0
                        text: root.statusMsg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        color: Theme.success
                    }
                }
            }
        }

        // --- Citation Builder Overlay ---
        Rectangle {
            visible: root.citeOpen
            anchors.centerIn: parent
            width: Math.min(540, parent.width - 48)
            implicitHeight: citeCol.implicitHeight + 28
            radius: Theme.r(18)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.primary

            property string style: "apa"

            ColumnLayout {
                id: citeCol
                anchors.fill: parent
                anchors.margins: 14
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Text { Layout.fillWidth: true; text: "Academic Citation Builder"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(13); font.weight: Font.Bold; color: Theme.fgSurface }
                    Repeater {
                        model: ["apa", "mla", "chicago", "ieee"]
                        delegate: Rectangle {
                            id: csChip
                            required property string modelData
                            readonly property bool sel: citeBox.style === csChip.modelData
                            implicitHeight: 24
                            implicitWidth: csLbl.implicitWidth + 12
                            radius: Theme.r(6)
                            color: csChip.sel ? Theme.primary : Theme.subCardBg
                            Text { id: csLbl; anchors.centerIn: parent; text: csChip.modelData.toUpperCase(); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: csChip.sel ? Theme.fgPrimary : Theme.fgSurface }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: citeBox.style = csChip.modelData }
                        }
                    }
                }

                Rectangle { Layout.fillWidth: true; implicitHeight: 30; radius: Theme.r(7); color: Theme.m3SurfaceHigh; TextInput { id: cAuthors; anchors.fill: parent; anchors.margins: 6; color: Theme.fgSurface; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); Text { visible: parent.text.length === 0; text: "Authors (e.g., Doe, Jane & Smith, John)"; color: Theme.fgSurfaceVariant; font.pixelSize: Theme.fs(10) } } }
                Rectangle { Layout.fillWidth: true; implicitHeight: 30; radius: Theme.r(7); color: Theme.m3SurfaceHigh; TextInput { id: cTitle; anchors.fill: parent; anchors.margins: 6; color: Theme.fgSurface; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); Text { visible: parent.text.length === 0; text: "Work / Article Title"; color: Theme.fgSurfaceVariant; font.pixelSize: Theme.fs(10) } } }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Rectangle { Layout.preferredWidth: 90; implicitHeight: 30; radius: Theme.r(7); color: Theme.m3SurfaceHigh; TextInput { id: cYear; anchors.fill: parent; anchors.margins: 6; color: Theme.fgSurface; font.family: Theme.monoFont; font.pixelSize: Theme.fs(11); Text { visible: parent.text.length === 0; text: "Year"; color: Theme.fgSurfaceVariant; font.pixelSize: Theme.fs(10) } } }
                    Rectangle { Layout.fillWidth: true; implicitHeight: 30; radius: Theme.r(7); color: Theme.m3SurfaceHigh; TextInput { id: cSource; anchors.fill: parent; anchors.margins: 6; color: Theme.fgSurface; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); Text { visible: parent.text.length === 0; text: "Journal / Publisher / Website"; color: Theme.fgSurfaceVariant; font.pixelSize: Theme.fs(10) } } }
                }
                Rectangle { Layout.fillWidth: true; implicitHeight: 30; radius: Theme.r(7); color: Theme.m3SurfaceHigh; TextInput { id: cUrl; anchors.fill: parent; anchors.margins: 6; color: Theme.fgSurface; font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); Text { visible: parent.text.length === 0; text: "URL or DOI (optional)"; color: Theme.fgSurfaceVariant; font.pixelSize: Theme.fs(10) } } }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: genCitLbl.implicitWidth + 16
                        radius: Theme.r(8)
                        color: Theme.primary
                        Text { id: genCitLbl; anchors.centerIn: parent; text: "Generate & Insert"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgPrimary }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                backend.cite(citeBox.style, cAuthors.text, cTitle.text, cYear.text, cSource.text, "", "", cUrl.text, (ok, data) => {
                                    if (!ok || !data) return;
                                    root.citedInText = String(data.inText || "");
                                    root.citedReference = String(data.reference || "");
                                    editorArea.insert(editorArea.cursorPosition, root.citedInText);
                                    editorArea.text = editorArea.text + "\n\n## References\n\n- " + root.citedReference + "\n";
                                    root.citeOpen = false;
                                    root.showToast("Inserted " + citeBox.style.toUpperCase() + " citation");
                                });
                            }
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: clsCitLbl.implicitWidth + 14
                        radius: Theme.r(8)
                        color: Theme.subCardBg
                        Text { id: clsCitLbl; anchors.centerIn: parent; text: "Close"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.citeOpen = false }
                    }
                }
            }
            id: citeBox
        }

        // --- Export Modal (PDF / Word RTF / HTML / TXT) ---
        Rectangle {
            visible: root.exportOpen
            anchors.centerIn: parent
            width: Math.min(480, parent.width - 48)
            implicitHeight: expCol.implicitHeight + 28
            radius: Theme.r(18)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.primary

            ColumnLayout {
                id: expCol
                anchors.fill: parent
                anchors.margins: 14
                spacing: 10

                Text { text: "Export Document"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(13); font.weight: Font.Bold; color: Theme.fgSurface }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    Text { text: "Preset:"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                    Repeater {
                        model: ["academic", "resume", "notes"]
                        delegate: Rectangle {
                            id: prChip
                            required property string modelData
                            readonly property bool sel: root.exportPreset === prChip.modelData
                            implicitHeight: 26
                            implicitWidth: prLbl.implicitWidth + 14
                            radius: Theme.r(7)
                            color: prChip.sel ? Theme.secondary : Theme.subCardBg
                            Text { id: prLbl; anchors.centerIn: parent; text: prChip.modelData.toUpperCase(); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: prChip.sel ? Theme.contrastInk(Theme.secondary) : Theme.fgSurface }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.exportPreset = prChip.modelData }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: [
                            { fmt: "pdf",  label: "PDF Document" },
                            { fmt: "rtf",  label: "Word (.rtf)" },
                            { fmt: "html", label: "Print HTML" },
                            { fmt: "txt",  label: "Plain Text" }
                        ]
                        delegate: Rectangle {
                            id: exBtn
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 32
                            radius: Theme.r(8)
                            color: Theme.m3PrimaryContainer
                            Text { anchors.centerIn: parent; text: exBtn.modelData.label; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.m3OnPrimaryContainer }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const tab = root.currentTab;
                                    const title = tab ? String(tab.title || "document") : "document";
                                    const safeBase = title.toLowerCase().replace(/[^a-z0-9._-]+/g, "-");
                                    const outPath = "~/Documents/" + (safeBase || "document") + "." + exBtn.modelData.fmt;
                                    backend.exportDoc(exBtn.modelData.fmt, editorArea.text, title, outPath, root.exportPreset, (ok, data, err) => {
                                        root.exportOpen = false;
                                        if (ok && data)
                                            root.showToast("Exported " + String(data.displayPath || outPath));
                                        else
                                            root.showToast("Export error: " + err);
                                    });
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.alignment: Qt.AlignRight
                    implicitHeight: 26
                    implicitWidth: 64
                    radius: Theme.r(7)
                    color: Theme.subCardBg
                    Text { anchors.centerIn: parent; text: "Cancel"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.exportOpen = false }
                }
            }
        }

        // --- Spellcheck Results Overlay ---
        Rectangle {
            visible: root.spellOpen
            anchors.centerIn: parent
            width: Math.min(440, parent.width - 48)
            implicitHeight: Math.min(360, splCol.implicitHeight + 28)
            radius: Theme.r(18)
            color: Theme.m3SurfaceC
            border.width: 1
            border.color: Theme.primary

            ColumnLayout {
                id: splCol
                anchors.fill: parent
                anchors.margins: 14
                spacing: 8

                Text { text: "Spellcheck (" + (root.spellResult.available ? "hunspell" : "hunspell not installed") + ")"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(13); font.weight: Font.Bold; color: Theme.fgSurface }
                Text {
                    visible: root.spellResult.available && (!root.spellResult.misspelled || root.spellResult.misspelled.length === 0)
                    text: "No spelling issues detected."
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.success
                }
                ListView {
                    visible: !!root.spellResult.misspelled && root.spellResult.misspelled.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 190
                    clip: true
                    spacing: 4
                    model: root.spellResult.misspelled || []
                    delegate: Rectangle {
                        id: spRow
                        required property var modelData
                        width: ListView.view.width
                        implicitHeight: 28
                        radius: Theme.r(6)
                        color: Theme.subCardBg
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 6
                            spacing: 6
                            Text { text: String(spRow.modelData.word || ""); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.warning }
                            Text { Layout.fillWidth: true; text: (spRow.modelData.suggestions || []).join(", "); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                        }
                    }
                }
                Rectangle {
                    Layout.alignment: Qt.AlignRight
                    implicitHeight: 26
                    implicitWidth: 64
                    radius: Theme.r(7)
                    color: Theme.subCardBg
                    Text { anchors.centerIn: parent; text: "Close"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.spellOpen = false }
                }
            }
        }
    }
}
