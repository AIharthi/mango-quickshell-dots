pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import ".."

// Floating auto-hiding / intellihide macOS-style app dock with hover magnification & MangoWC integration.
PanelWindow {
    id: root

    property var screenObj: null
    property string screenName: ""

    signal openLauncherRequested()
    signal openFilesRequested(string path)
    signal openStoreRequested()
    signal openCaptureHubRequested()
    signal openSettingsRequested(string page)

    readonly property string pos: (ShellState.dockPosition === "left" || ShellState.dockPosition === "right")
        ? ShellState.dockPosition
        : "bottom"
    readonly property bool isVertical: root.pos === "left" || root.pos === "right"
    readonly property int iconSize: Math.max(34, Math.min(64, ShellState.dockIconSize))
    readonly property int dockThickness: root.iconSize + 20
    readonly property int windowMargin: 10
    readonly property int maxPopoverCross: 290

    property var clients: []
    property var dockItems: []
    property int hoveredIndex: -1
    property string hoveredTooltip: ""
    property real hoveredAnchorAxis: 0
    onHoveredTooltipChanged: {
        if (root.hoveredTooltip.length > 0)
            tooltipPill.displayTooltip = root.hoveredTooltip;
    }
    property bool _pointerInDock: false
    property bool _pointerInEdge: false
    property bool _hoverRevealed: false
    property string _bouncingKey: ""

    property bool contextMenuOpen: false
    property var contextItem: null
    property real contextAnchorAxis: 0

    readonly property bool activeTagEmpty: {
        const tags = MangoState.tagsForScreen(root.screenName);
        for (let i = 0; i < tags.length; i++) {
            if (tags[i].is_active)
                return (tags[i].client_count || 0) === 0;
        }
        return true;
    }

    readonly property bool dockVisible: {
        if (ShellState.dockHideMode === "always")
            return true;
        if (root._pointerInDock || root._pointerInEdge || root._hoverRevealed || root.contextMenuOpen)
            return true;
        if (ShellState.dockHideMode === "intellihide" && root.activeTagEmpty)
            return true;
        return false;
    }

    screen: root.screenObj
    visible: ShellState.dockEnabled && !Theme.isSimple
    color: "transparent"

    anchors {
        top: root.isVertical
        bottom: root.pos === "bottom" || root.isVertical
        left: root.pos === "left" || !root.isVertical
        right: root.pos === "right" || !root.isVertical
    }

    implicitWidth: root.isVertical ? (root.dockThickness + root.maxPopoverCross) : 640
    implicitHeight: root.isVertical ? 640 : (root.dockThickness + root.maxPopoverCross)

    exclusionMode: ShellState.dockHideMode === "always" ? ExclusionMode.Normal : ExclusionMode.Ignore
    exclusiveZone: ShellState.dockHideMode === "always" ? (root.dockThickness + root.windowMargin + 4) : 0

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-dock"
    WlrLayershell.keyboardFocus: root.contextMenuOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    Item {
        id: emptyMask
        width: 0
        height: 0
    }

    mask: Region {
        Region { item: root.dockVisible ? dockHitBox : edgeHotspot }
        Region { item: root.contextMenuOpen ? contextOverlayBackdrop : emptyMask }
    }

    // --- Helpers ---
    function _normId(raw: string): string {
        return String(raw || "").replace(/\.desktop$/i, "").trim().toLowerCase();
    }

    function _auroraMeta(vid: string): var {
        if (vid === "aurora:launcher")
            return { key: vid, itemType: "aurora", label: "Apps Launcher", glyph: "󰀻", iconName: "", accent: Theme.m3Primary };
        if (vid === "aurora:files")
            return { key: vid, itemType: "aurora", label: "Files", glyph: "󰉋", iconName: "", accent: Theme.secondary };
        if (vid === "aurora:store")
            return { key: vid, itemType: "aurora", label: "App Store", glyph: "󰏖", iconName: "", accent: Theme.tertiary };
        if (vid === "aurora:captures")
            return { key: vid, itemType: "aurora", label: "Capture Studio", glyph: "󰹑", iconName: "", accent: Theme.m3Primary };
        if (vid === "aurora:editor")
            return { key: vid, itemType: "aurora", label: "Aurora Writer", glyph: "󰈙", iconName: "", accent: Theme.primary };
        if (vid === "aurora:player")
            return { key: vid, itemType: "aurora", label: "Video Player", glyph: "󰕧", iconName: "", accent: Theme.secondary };
        if (vid === "aurora:settings")
            return { key: vid, itemType: "aurora", label: "Settings", glyph: "󰒓", iconName: "", accent: Theme.m3Ink };
        return null;
    }

    function _findDesktopApp(rawKey: string): var {
        const clean = root._normId(rawKey);
        if (clean.length === 0)
            return null;
        const baseTok = clean.split(/\s+/)[0];
        const apps = LauncherIndex.visibleApps || [];
        let fuzzy = null;
        for (let i = 0; i < apps.length; i++) {
            const a = apps[i];
            if (a.idL === baseTok || a.startupClassL === baseTok || a.nameL === baseTok)
                return a;
            if (!fuzzy && (a.idL.endsWith("." + baseTok) || a.idL.indexOf(baseTok) !== -1 || a.startupClassL.indexOf(baseTok) !== -1))
                fuzzy = a;
        }
        return fuzzy;
    }

    function _resolveItemKeyForClient(appid: string, pinKeys: var): string {
        const cLow = root._normId(appid);
        if (cLow.length === 0)
            return "";
        for (let i = 0; i < pinKeys.length; i++) {
            const p = pinKeys[i];
            if (p.startsWith("aurora:"))
                continue;
            const pLow = root._normId(p);
            if (cLow === pLow || cLow.endsWith("." + pLow) || pLow.endsWith("." + cLow))
                return pLow;
            const dApp = root._findDesktopApp(pLow);
            if (dApp && (dApp.idL === cLow || dApp.startupClassL === cLow || dApp.nameL === cLow))
                return pLow;
        }
        return cLow;
    }

    function _makeAppItem(rawKey: string, isPinned: bool, groupedWins: var): var {
        const aMeta = root._auroraMeta(rawKey);
        if (aMeta) {
            return {
                kind: "item",
                itemType: "aurora",
                key: aMeta.key,
                label: aMeta.label,
                glyph: aMeta.glyph,
                iconPath: "",
                entry: null,
                fallbackCmd: "",
                windows: [],
                hasFocused: false,
                isPinned: isPinned
            };
        }

        const key = root._normId(rawKey);
        const dApp = root._findDesktopApp(key);
        const iconPath = dApp
            ? LauncherIndex.resolveIcon(dApp.iconName)
            : LauncherIndex.resolveClientIcon(key);
        const label = dApp && dApp.entry && dApp.entry.name
            ? String(dApp.entry.name)
            : MangoState._prettifyAppId(key, "");
        const wins = groupedWins[key] || [];
        let focused = false;
        for (let i = 0; i < wins.length; i++) {
            if (wins[i].is_focused) {
                focused = true;
                break;
            }
        }
        return {
            kind: "item",
            itemType: "app",
            key: key,
            label: label,
            glyph: "󰣆",
            iconPath: iconPath,
            entry: dApp ? dApp.entry : null,
            fallbackCmd: key,
            windows: wins,
            hasFocused: focused,
            isPinned: isPinned
        };
    }

    function rebuildDockItems(): void {
        const rawPins = (Array.isArray(ShellState.dockPinnedApps) && ShellState.dockPinnedApps.length > 0)
            ? ShellState.dockPinnedApps
            : ShellState.defaultDockPins();

        const pinKeys = [];
        const pinSeen = {};
        for (let i = 0; i < rawPins.length; i++) {
            const pk = String(rawPins[i] || "").trim().toLowerCase();
            if (pk.length === 0)
                continue;
            const norm = pk.startsWith("aurora:") ? pk : root._normId(pk);
            if (!pinSeen[norm]) {
                pinSeen[norm] = true;
                pinKeys.push(norm);
            }
        }

        const grouped = {};
        const unpinnedOrder = [];
        const list = root.clients || [];
        for (let i = 0; i < list.length; i++) {
            const c = list[i];
            if (!c || !c.id)
                continue;
            const appid = String(c.appid || c.title || "");
            const matchedKey = root._resolveItemKeyForClient(appid, pinKeys);
            if (matchedKey.length === 0)
                continue;
            if (!grouped[matchedKey]) {
                grouped[matchedKey] = [];
                if (!pinSeen[matchedKey])
                    unpinnedOrder.push(matchedKey);
            }
            grouped[matchedKey].push(c);
        }

        const out = [];
        for (let i = 0; i < pinKeys.length; i++)
            out.push(root._makeAppItem(pinKeys[i], true, grouped));

        if (ShellState.dockShowRunning && unpinnedOrder.length > 0) {
            if (out.length > 0)
                out.push({ kind: "sep", key: "_sep_running" });
            for (let i = 0; i < unpinnedOrder.length; i++)
                out.push(root._makeAppItem(unpinnedOrder[i], false, grouped));
        }

        if (ShellState.dockShowUtilities) {
            const utilIds = ["aurora:launcher", "aurora:files", "aurora:editor", "aurora:player", "aurora:captures", "aurora:settings"];
            const extraUtils = utilIds.filter(u => !pinSeen[u]);
            if (extraUtils.length > 0) {
                if (out.length > 0)
                    out.push({ kind: "sep", key: "_sep_utils" });
                for (let i = 0; i < extraUtils.length; i++)
                    out.push(root._makeAppItem(extraUtils[i], false, grouped));
            }
        }

        root.dockItems = out;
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
    }

    function closeClient(c: var): void {
        if (!c)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        Quickshell.execDetached(["mmsg", "dispatch", "killclient", "client," + cid]);
        clientsRefreshDelay.restart();
    }

    function launchNewInstance(item: var): void {
        if (!item)
            return;
        if (!Theme.reducedMotion) {
            root._bouncingKey = item.key;
            bounceResetTimer.restart();
        }
        if (item.itemType === "aurora") {
            if (item.key === "aurora:launcher") root.openLauncherRequested();
            else if (item.key === "aurora:files") root.openFilesRequested("");
            else if (item.key === "aurora:store") root.openStoreRequested();
            else if (item.key === "aurora:captures") root.openCaptureHubRequested();
            else if (item.key === "aurora:editor") Quickshell.execDetached(["qs", "ipc", "call", "island", "toggleEditor"]);
            else if (item.key === "aurora:player") Quickshell.execDetached(["qs", "ipc", "call", "island", "togglePlayer"]);
            else if (item.key === "aurora:settings") root.openSettingsRequested("appearance");
            return;
        }
        if (item.entry && typeof item.entry.execute === "function") {
            item.entry.execute();
            ShellState.recordAppLaunch(item.entry.id || item.key);
            clientsRefreshDelay.restart();
            return;
        }
        const safeBin = String(item.fallbackCmd || item.key || "").replace(/[^A-Za-z0-9_.\-]/g, "");
        if (safeBin.length > 0) {
            if (safeBin === ShellState.defaultBrowser.toLowerCase())
                Quickshell.execDetached([Quickshell.shellPath("scripts/launch-app.sh"), "browser"]);
            else if (safeBin === ShellState.defaultTerminal.toLowerCase())
                Quickshell.execDetached([Quickshell.shellPath("scripts/launch-app.sh"), "terminal"]);
            else if (safeBin === ShellState.defaultEditor.toLowerCase())
                Quickshell.execDetached([Quickshell.shellPath("scripts/launch-app.sh"), "editor"]);
            else
                Quickshell.execDetached(["sh", "-c", "command -v \"$1\" >/dev/null 2>&1 && \"$1\" &", "_", safeBin]);
            ShellState.recordAppLaunch(safeBin);
            clientsRefreshDelay.restart();
        }
    }

    function activateDockItem(item: var): void {
        if (!item)
            return;
        root.contextMenuOpen = false;
        const wins = item.windows || [];
        if (item.itemType === "aurora" || wins.length === 0) {
            root.launchNewInstance(item);
            return;
        }
        if (wins.length === 1) {
            root.focusClient(wins[0]);
            return;
        }
        let targetIdx = 0;
        for (let i = 0; i < wins.length; i++) {
            if (wins[i].is_focused) {
                targetIdx = (i + 1) % wins.length;
                break;
            }
        }
        root.focusClient(wins[targetIdx]);
    }

    function refreshClients(): void {
        if (!clientsProc.running && ShellState.dockEnabled && !Theme.isSimple)
            clientsProc.running = true;
    }

    function _scheduleHideIfNeeded(): void {
        if (ShellState.dockHideMode !== "always"
            && !root._pointerInDock
            && !root._pointerInEdge
            && !root.contextMenuOpen) {
            hideDelayTimer.interval = ShellState.dockHideDelayMs;
            hideDelayTimer.restart();
        }
    }

    onDockVisibleChanged: {
        if (root.dockVisible)
            clientsRefreshDelay.restart();
    }

    Connections {
        target: ShellState
        function onDockPinnedAppsChanged(): void { root.rebuildDockItems(); }
        function onDockShowRunningChanged(): void { root.rebuildDockItems(); }
        function onDockShowUtilitiesChanged(): void { root.rebuildDockItems(); }
        function onDefaultBrowserChanged(): void { root.rebuildDockItems(); }
        function onDefaultTerminalChanged(): void { root.rebuildDockItems(); }
        function onDefaultEditorChanged(): void { root.rebuildDockItems(); }
        function onDockEnabledChanged(): void {
            if (ShellState.dockEnabled)
                root.refreshClients();
        }
    }

    Connections {
        target: MangoState
        function onMonitorMapChanged(): void { clientsRefreshDelay.restart(); }
        function onActiveWindowTitleChanged(): void { clientsRefreshDelay.restart(); }
    }

    Connections {
        target: LauncherIndex
        function onVisibleAppsChanged(): void { root.rebuildDockItems(); }
        function onIconCacheEpochChanged(): void { root.rebuildDockItems(); }
    }

    Component.onCompleted: {
        root.rebuildDockItems();
        root.refreshClients();
    }

    Timer {
        id: clientsRefreshDelay
        interval: 85
        repeat: false
        onTriggered: root.refreshClients()
    }

    Timer {
        id: periodicClientsTimer
        interval: 4000
        repeat: true
        running: root.visible && root.dockVisible
        onTriggered: root.refreshClients()
    }

    Timer {
        id: hideDelayTimer
        interval: ShellState.dockHideDelayMs
        repeat: false
        onTriggered: {
            if (!root._pointerInDock && !root._pointerInEdge && !root.contextMenuOpen)
                root._hoverRevealed = false;
        }
    }

    Timer {
        id: bounceResetTimer
        interval: 450
        repeat: false
        onTriggered: root._bouncingKey = ""
    }

    Process {
        id: clientsProc
        command: ["mmsg", "get", "all-clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root.clients = [];
                    root.rebuildDockItems();
                    return;
                }
                try {
                    const parsed = JSON.parse(raw);
                    root.clients = Array.isArray(parsed) ? parsed : (Array.isArray(parsed.clients) ? parsed.clients : []);
                } catch (err) {
                    root.clients = [];
                }
                root.rebuildDockItems();
            }
        }
    }

    // --- Subtle 6px Screen Edge Trigger Strip when Auto-Hidden ---
    Item {
        id: edgeHotspot
        x: root.pos === "right" ? (parent.width - 6) : (root.pos === "left" ? 0 : Math.round((parent.width - width) / 2))
        y: root.pos === "bottom" ? (parent.height - 6) : Math.round((parent.height - height) / 2)
        width: root.isVertical ? 6 : Math.max(240, dockCapsule.width)
        height: root.isVertical ? Math.max(240, dockCapsule.height) : 6

        HoverHandler {
            onHoveredChanged: {
                root._pointerInEdge = hovered;
                if (hovered) {
                    hideDelayTimer.stop();
                    root._hoverRevealed = true;
                } else {
                    root._scheduleHideIfNeeded();
                }
            }
        }
    }

    // --- Click-outside backdrop when Context Popover is open ---
    Item {
        id: contextOverlayBackdrop
        anchors.fill: parent
        visible: root.contextMenuOpen
        focus: root.contextMenuOpen

        Keys.onEscapePressed: root.contextMenuOpen = false

        MouseArea {
            anchors.fill: parent
            enabled: root.contextMenuOpen
            onClicked: root.contextMenuOpen = false
        }
    }

    // --- Interactive Hit Region around Dock Capsule (+ space for hovering lifted icons & tooltip) ---
    Item {
        id: dockHitBox
        x: root.isVertical
            ? (root.pos === "left" ? root.windowMargin : (parent.width - root.dockThickness - root.windowMargin - 18))
            : Math.max(12, dockCapsule.x - 16)
        y: root.isVertical
            ? Math.max(12, dockCapsule.y - 16)
            : (parent.height - root.dockThickness - root.windowMargin - 28)
        width: root.isVertical ? (root.dockThickness + 24) : Math.min(parent.width - 24, dockCapsule.width + 32)
        height: root.isVertical ? Math.min(parent.height - 24, dockCapsule.height + 32) : (root.dockThickness + 34)
    }

    // --- Tooltip Pill above / beside hovered icon ---
    Rectangle {
        id: tooltipPill
        property string displayTooltip: ""
        readonly property bool shown: root.dockVisible && !root.contextMenuOpen && root.hoveredIndex >= 0 && root.hoveredTooltip.length > 0
        opacity: tooltipPill.shown ? 1.0 : 0.0
        visible: opacity > 0.01
        scale: tooltipPill.shown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.90)
        radius: Theme.r(10)
        color: Theme.m3PanelBg
        border.width: Theme.islandBorderWidth
        border.color: Theme.islandBorder
        implicitWidth: ttTxt.implicitWidth + 18
        implicitHeight: 24
        z: 10

        x: {
            if (root.pos === "left")
                return dockCapsule.x + dockCapsule.width + 12;
            if (root.pos === "right")
                return dockCapsule.x - width - 12;
            const anchorX = root.hoveredAnchorAxis > 0 ? root.hoveredAnchorAxis : (dockCapsule.x + dockCapsule.width * 0.5);
            return Math.max(12, Math.min(root.width - width - 12, Math.round(anchorX - width * 0.5)));
        }
        y: {
            if (!root.isVertical)
                return Math.max(8, dockCapsule.y - height - 10);
            const anchorY = root.hoveredAnchorAxis > 0 ? root.hoveredAnchorAxis : (dockCapsule.y + dockCapsule.height * 0.5);
            return Math.max(12, Math.min(root.height - height - 12, Math.round(anchorY - height * 0.5)));
        }

        Behavior on x { enabled: !Theme.reducedMotion && tooltipPill.opacity > 0.05; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
        Behavior on y { enabled: !Theme.reducedMotion && tooltipPill.opacity > 0.05; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

        Text {
            id: ttTxt
            anchors.centerIn: parent
            text: tooltipPill.displayTooltip
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(11)
            font.weight: Font.DemiBold
            color: Theme.m3Ink
        }
    }

    // --- Main Floating Dock Capsule ---
    Rectangle {
        id: dockCapsule
        readonly property real slideDist: root.dockThickness + root.windowMargin + 22
        property real shownFactor: root.dockVisible ? 1.0 : 0.0

        Behavior on shownFactor {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic }
        }

        x: {
            if (root.pos === "left")
                return root.windowMargin - (1.0 - shownFactor) * slideDist;
            if (root.pos === "right")
                return parent.width - width - root.windowMargin + (1.0 - shownFactor) * slideDist;
            return Math.round((parent.width - width) * 0.5);
        }
        y: {
            if (root.pos === "bottom")
                return parent.height - height - root.windowMargin + (1.0 - shownFactor) * slideDist;
            return Math.round((parent.height - height) * 0.5);
        }

        width: root.isVertical ? root.dockThickness : Math.min(parent.width - 24, itemsGrid.implicitWidth + 20)
        height: root.isVertical ? Math.min(parent.height - 24, itemsGrid.implicitHeight + 20) : root.dockThickness
        opacity: shownFactor
        visible: shownFactor > 0.01

        radius: Theme.r(Math.round(root.dockThickness / 2))
        color: Theme.islandBg
        border.width: Theme.islandBorderWidth
        border.color: Theme.islandBorder
        clip: false

        // Aurora mode-specific accents
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            visible: Theme.showGlassSheen
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(1, 1, 1, 0.25) }
                GradientStop { position: 0.45; color: "transparent" }
            }
        }

        Rectangle {
            visible: Theme.showNeonAccentBar
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 2
            width: Math.max(36, parent.width * 0.48)
            height: 2
            radius: 1
            color: Theme.m3Primary
            opacity: 0.85
        }

        HoverHandler {
            onHoveredChanged: {
                root._pointerInDock = hovered;
                if (hovered) {
                    hideDelayTimer.stop();
                    root._hoverRevealed = true;
                } else {
                    root.hoveredIndex = -1;
                    root.hoveredTooltip = "";
                    root._scheduleHideIfNeeded();
                }
            }
        }

        GridLayout {
            id: itemsGrid
            anchors.centerIn: parent
            columns: root.isVertical ? 1 : (root.dockItems.length || 1)
            rows: root.isVertical ? (root.dockItems.length || 1) : 1
            columnSpacing: 6
            rowSpacing: 6

            Repeater {
                model: root.dockItems

                delegate: Item {
                    id: slotItem
                    required property var modelData
                    required property int index

                    readonly property bool isSep: slotItem.modelData.kind === "sep"
                    readonly property int itemDist: root.hoveredIndex < 0 ? 99 : Math.abs(slotItem.index - root.hoveredIndex)
                    readonly property real magScale: {
                        if (isSep || !ShellState.dockMagnify || Theme.reducedMotion || root.hoveredIndex < 0)
                            return 1.0;
                        if (itemDist === 0) return 1.30;
                        if (itemDist === 1) return 1.15;
                        if (itemDist === 2) return 1.05;
                        return 1.0;
                    }
                    readonly property bool isBouncing: !isSep && !Theme.reducedMotion && root._bouncingKey === slotItem.modelData.key
                    readonly property int winCount: isSep ? 0 : ((slotItem.modelData.windows || []).length)
                    readonly property bool hasFocus: !isSep && !!slotItem.modelData.hasFocused

                    implicitWidth: isSep ? (root.isVertical ? Math.max(20, root.iconSize - 10) : 10) : (root.iconSize + 4)
                    implicitHeight: isSep ? (root.isVertical ? 10 : Math.max(20, root.iconSize - 10)) : (root.iconSize + 4)

                    // Separator Hairline
                    Rectangle {
                        visible: slotItem.isSep
                        anchors.centerIn: parent
                        width: root.isVertical ? Math.max(20, root.iconSize - 12) : 1
                        height: root.isVertical ? 1 : Math.max(20, root.iconSize - 12)
                        color: Theme.m3Line
                    }

                    // Icon Tile (transformed visually so parent layout never jitters)
                    Item {
                        id: tileWrap
                        visible: !slotItem.isSep
                        anchors.fill: parent
                        scale: slotItem.magScale
                        transform: Translate {
                            property real liftAmount: slotItem.isBouncing
                                ? 10
                                : ((slotItem.magScale - 1.0) * 22)
                            x: root.pos === "left" ? liftAmount : (root.pos === "right" ? -liftAmount : 0)
                            y: root.pos === "bottom" ? -liftAmount : 0

                            Behavior on liftAmount {
                                enabled: !Theme.reducedMotion
                                NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
                            }
                        }

                        Behavior on scale {
                            enabled: !Theme.reducedMotion
                            NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
                        }

                        Rectangle {
                            id: tileBox
                            anchors.centerIn: parent
                            width: root.iconSize
                            height: root.iconSize
                            radius: Theme.r(Math.round(root.iconSize * 0.28))
                            scale: slotMouse.pressed ? 0.92 : 1.0
                            color: {
                                if (slotMouse.pressed)
                                    return Theme.m3PrimaryContainer;
                                if (slotItem.hasFocus)
                                    return Theme.withAlpha(Theme.m3Primary, 0.22);
                                if (slotMouse.containsMouse)
                                    return Theme.m3SurfaceHighest;
                                return Theme.m3SurfaceC;
                            }
                            border.width: slotItem.hasFocus ? 1.5 : 1
                            border.color: slotItem.hasFocus ? Theme.m3Primary : Theme.m3Line

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Rectangle {
                                anchors.fill: parent
                                radius: tileBox.radius
                                visible: Theme.showGlassSheen || slotItem.hasFocus || slotMouse.containsMouse
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(1, 1, 1, 0.26) }
                                    GradientStop { position: 0.50; color: "transparent" }
                                }
                            }

                            IconImage {
                                anchors.centerIn: parent
                                width: Math.round(root.iconSize * 0.66)
                                height: Math.round(root.iconSize * 0.66)
                                source: (!slotItem.isSep && slotItem.modelData.iconPath) ? slotItem.modelData.iconPath : ""
                                visible: !slotItem.isSep && String(slotItem.modelData.iconPath || "").length > 0
                                asynchronous: true
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: !slotItem.isSep && String(slotItem.modelData.iconPath || "").length === 0
                                text: slotItem.isSep ? "" : String(slotItem.modelData.glyph || "󰣆")
                                font.family: Theme.iconFont
                                font.pixelSize: Math.round(root.iconSize * 0.48)
                                color: slotItem.hasFocus ? Theme.m3Primary : Theme.m3Ink
                            }
                        }

                        // Running indicator dots (below for bottom dock, outer edge for vertical dock)
                        Row {
                            visible: !slotItem.isSep && slotItem.winCount > 0
                            spacing: 2
                            x: root.pos === "left" ? -4 : (root.pos === "right" ? parent.width : Math.round((parent.width - width) * 0.5))
                            y: root.pos === "bottom" ? parent.height : Math.round((parent.height - height) * 0.5)

                            Rectangle {
                                width: (!root.isVertical && slotItem.hasFocus) ? 10 : 4
                                height: (root.isVertical && slotItem.hasFocus) ? 10 : 4
                                radius: 2
                                color: slotItem.hasFocus ? Theme.m3Primary : Theme.m3InkDim
                                Behavior on width { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }
                                Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }
                            }

                            Rectangle {
                                visible: slotItem.winCount > 1
                                width: 4
                                height: 4
                                radius: 2
                                color: Theme.secondary
                            }
                        }
                    }

                    MouseArea {
                        id: slotMouse
                        anchors.fill: parent
                        enabled: !slotItem.isSep
                        hoverEnabled: !slotItem.isSep
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor

                        onEntered: {
                            root.hoveredIndex = slotItem.index;
                            const pt = slotItem.mapToItem(root.contentItem, slotItem.width * 0.5, slotItem.height * 0.5);
                            root.hoveredAnchorAxis = root.isVertical ? pt.y : pt.x;
                            const wc = slotItem.winCount;
                            root.hoveredTooltip = wc > 1
                                ? (slotItem.modelData.label + " (" + wc + ")")
                                : slotItem.modelData.label;
                        }
                        onExited: {
                            if (root.hoveredIndex === slotItem.index) {
                                root.hoveredIndex = -1;
                                root.hoveredTooltip = "";
                            }
                        }
                        onClicked: mouse => {
                            if (mouse.button === Qt.MiddleButton) {
                                root.launchNewInstance(slotItem.modelData);
                            } else if (mouse.button === Qt.RightButton) {
                                root.contextItem = slotItem.modelData;
                                const pt = slotItem.mapToItem(root.contentItem, slotItem.width * 0.5, slotItem.height * 0.5);
                                root.contextAnchorAxis = root.isVertical ? pt.y : pt.x;
                                root.contextMenuOpen = true;
                            } else {
                                root.activateDockItem(slotItem.modelData);
                            }
                        }
                    }
                }
            }
        }
    }

    // --- Anchored Context Popover (Right-click on any dock icon) ---
    Rectangle {
        id: contextPopover
        readonly property bool popShown: root.contextMenuOpen && root.contextItem !== null
        opacity: contextPopover.popShown ? 1.0 : 0.0
        visible: opacity > 0.01
        scale: contextPopover.popShown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)
        transformOrigin: root.pos === "left" ? Item.Left : (root.pos === "right" ? Item.Right : Item.Bottom)
        width: 248
        height: Math.min(root.maxPopoverCross - 24, ctxCol.implicitHeight + 20)
        radius: Theme.r(18)
        color: Theme.m3PanelBg
        border.width: 1
        border.color: Theme.islandBorder
        clip: true
        z: 20

        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: contextPopover.popShown ? Theme.animNormal : Theme.animFast; easing.type: contextPopover.popShown ? Theme.m3Springy : Easing.InCubic } }

        x: {
            if (root.pos === "left")
                return dockCapsule.x + dockCapsule.width + 12;
            if (root.pos === "right")
                return Math.max(8, dockCapsule.x - width - 12);
            return Math.max(12, Math.min(parent.width - width - 12, root.contextAnchorAxis - width * 0.5));
        }
        y: {
            if (!root.isVertical)
                return Math.max(8, dockCapsule.y - height - 12);
            return Math.max(12, Math.min(parent.height - height - 12, root.contextAnchorAxis - height * 0.5));
        }

        Rectangle {
            anchors.fill: parent
            radius: contextPopover.radius
            visible: Theme.showGlassSheen
            z: 0
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.22) }
                GradientStop { position: 0.45; color: "transparent" }
            }
        }

        ColumnLayout {
            id: ctxCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 10
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: root.contextItem ? String(root.contextItem.label || "App") : ""
                    elide: Text.ElideRight
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Rectangle {
                    visible: root.contextItem ? (root.contextItem.windows || []).length > 0 : false
                    implicitHeight: 18
                    implicitWidth: ctxCntTxt.implicitWidth + 10
                    radius: Theme.r(9)
                    color: Theme.m3PrimaryContainer

                    Text {
                        id: ctxCntTxt
                        anchors.centerIn: parent
                        text: root.contextItem ? ((root.contextItem.windows || []).length + " open") : ""
                        font.family: Theme.monoFont
                        font.pixelSize: Theme.fs(9)
                        font.weight: Font.Bold
                        color: Theme.m3OnPrimaryContainer
                    }
                }
            }

            // Open Windows list
            Repeater {
                model: root.contextItem ? (root.contextItem.windows || []).slice(0, 4) : []

                delegate: Rectangle {
                    id: ctxWinRow
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: 28
                    radius: Theme.r(10)
                    color: ctxWinMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                    scale: ctxWinMouse.pressed ? 0.97 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 6
                        spacing: 6

                        Rectangle {
                            implicitWidth: 6
                            implicitHeight: 6
                            radius: 3
                            color: ctxWinRow.modelData.is_focused ? Theme.m3Primary : Theme.m3InkDim
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String(ctxWinRow.modelData.title || ctxWinRow.modelData.appid || "Window")
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: Theme.m3Ink
                        }

                        Rectangle {
                            implicitWidth: 20
                            implicitHeight: 20
                            radius: Theme.r(6)
                            color: ctxCloseMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(10)
                                color: ctxCloseMouse.containsMouse ? Theme.m3Error : Theme.m3InkDim
                            }

                            MouseArea {
                                id: ctxCloseMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.closeClient(ctxWinRow.modelData);
                                    root.contextMenuOpen = false;
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: ctxWinMouse
                        anchors.fill: parent
                        anchors.rightMargin: 28
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.focusClient(ctxWinRow.modelData);
                            root.contextMenuOpen = false;
                        }
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.m3Line }

            // New Window
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 28
                radius: Theme.r(10)
                color: newWinMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent"
                scale: newWinMouse.pressed ? 0.97 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { text: "󰐕"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.m3Primary }
                    Text { Layout.fillWidth: true; text: root.contextItem && root.contextItem.itemType === "aurora" ? "Open" : "Launch New Window"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.m3Ink }
                }

                MouseArea {
                    id: newWinMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const it = root.contextItem;
                        root.contextMenuOpen = false;
                        root.launchNewInstance(it);
                    }
                }
            }

            // Pin / Unpin toggle
            Rectangle {
                id: pinBtn
                Layout.fillWidth: true
                implicitHeight: 28
                radius: Theme.r(10)
                color: pinMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent"
                scale: pinMouse.pressed ? 0.97 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                readonly property bool isPinnedNow: root.contextItem ? ShellState.isDockPinned(root.contextItem.key) : false

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { text: pinBtn.isPinnedNow ? "󰐄" : "󰐃"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.secondary }
                    Text { Layout.fillWidth: true; text: pinBtn.isPinnedNow ? "Unpin from Dock" : "Pin to Dock"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.m3Ink }
                }

                MouseArea {
                    id: pinMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.contextItem)
                            ShellState.toggleDockPinned(root.contextItem.key);
                        root.contextMenuOpen = false;
                    }
                }
            }

            // Close All (when open windows exist)
            Rectangle {
                visible: root.contextItem ? (root.contextItem.windows || []).length > 0 : false
                Layout.fillWidth: true
                implicitHeight: 28
                radius: Theme.r(10)
                color: closeAllMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                scale: closeAllMouse.pressed ? 0.97 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { text: "󰅚"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.m3Error }
                    Text { Layout.fillWidth: true; text: "Close All Windows"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.m3Error }
                }

                MouseArea {
                    id: closeAllMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const wins = root.contextItem ? (root.contextItem.windows || []) : [];
                        for (let i = 0; i < wins.length; i++)
                            root.closeClient(wins[i]);
                        root.contextMenuOpen = false;
                    }
                }
            }

            // Dock Settings link
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 28
                radius: Theme.r(10)
                color: dockSetMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent"
                scale: dockSetMouse.pressed ? 0.97 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8
                    Text { text: "󰒓"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.m3InkDim }
                    Text { Layout.fillWidth: true; text: "Dock & Widgets Settings"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); color: Theme.m3Ink }
                }

                MouseArea {
                    id: dockSetMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.contextMenuOpen = false;
                        root.openSettingsRequested("showcase");
                    }
                }
            }
        }
    }
}
