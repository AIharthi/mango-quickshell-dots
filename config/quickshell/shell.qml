pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Notifications
import Quickshell.Services.Mpris
import "components"
import "settings"
import "files"
import "editor"
import "player"

ShellRoot {
    id: root

    Component.onCompleted: {
        if (ShellState.dockEnabled || ShellState.warmPanelCache)
            LauncherIndex.scheduleWarmup();
    }

    // --- Modal Lazy States ---
    property bool _lockLoaded: false
    property bool _sessionLocked: false
    property bool _simpleIslandLoaded: false

    property bool settingsOpen: false
    property bool _settingsLoaded: false
    property string settingsPage: "appearance"

    property bool storeOpen: false
    property bool _storeLoaded: false

    property bool filesOpen: false
    property bool _filesLoaded: false
    property string filesStartPath: ""

    property bool editorOpen: false
    property bool _editorLoaded: false
    property string editorStartPath: ""

    property bool playerOpen: false
    property bool _playerLoaded: false
    property string playerStartPath: ""

    property bool keybindsOpen: false
    property bool _keybindsLoaded: false

    property bool windowSwitcherOpen: false
    property bool _windowSwitcherLoaded: false

    property bool powerOverlayOpen: false
    property bool _powerOverlayLoaded: false

    property bool captureHubOpen: false
    property bool _captureHubLoaded: false

    property bool snipOpen: false
    property bool _snipLoaded: false
    property string snipKind: "photo"
    property string snipMode: "area"
    property bool snipFromModal: false

    // --- Sequoia Dedicated Hub State (active only when barUiStyle === "menubar") ---
    readonly property bool isSequoiaActive: !Theme.isSimple && ShellState.barUiStyle === "menubar"
    property bool sequoiaHubOpen: false
    property bool _sequoiaHubLoaded: false
    property string sequoiaHubMode: "controls"      // "controls" | "notifications" | "launcher" | "osd" | "notification"
    property string sequoiaLauncherMode: "apps"
    property string sequoiaControlsTab: "controls"  // "controls" | "themes" | "files"
    property bool sequoiaPowerMenuOpen: false
    property string sequoiaScreenName: ""
    property string sequoiaOsdType: "volume"
    property int sequoiaOsdSeq: 0
    property var sequoiaPendingNotif: null
    property int sequoiaNotifSeq: 0

    // --- Split Islands Dedicated Hub State (active only when barUiStyle === "split") ---
    readonly property bool isSplitActive: !Theme.isSimple && ShellState.barUiStyle === "split"
    property bool splitHubOpen: false
    property bool _splitHubLoaded: false
    property string splitHubMode: "controls"        // "left" | "center" | "controls" | "notifications" | "launcher" | "osd" | "notification"
    property string splitLauncherMode: "apps"
    property string splitControlsTab: "controls"    // "controls" | "themes" | "files"
    property bool splitPowerMenuOpen: false
    property string splitScreenName: ""
    property string splitOsdType: "volume"
    property int splitOsdSeq: 0
    property var splitPendingNotif: null
    property int splitNotifSeq: 0

    readonly property var activePlayer: root._resolveActivePlayer()

    onIsSequoiaActiveChanged: {
        if (!root.isSequoiaActive) {
            root.sequoiaHubOpen = false;
            root.sequoiaPowerMenuOpen = false;
            root._sequoiaHubLoaded = false;
            sequoiaUnloadTimer.stop();
        }
    }

    onIsSplitActiveChanged: {
        if (!root.isSplitActive) {
            root.splitHubOpen = false;
            root.splitPowerMenuOpen = false;
            root._splitHubLoaded = false;
            splitUnloadTimer.stop();
        }
    }

    function _resolveActivePlayer(): var {
        const players = Mpris.players.values;
        if (!players || players.length === 0)
            return null;

        let preferred = null;
        let playingSpotify = null;
        let idleSpotify = null;
        let playingFallback = null;
        let idleFallback = null;

        for (let i = 0; i < players.length; i++) {
            const p = players[i];
            if (!p)
                continue;
            const hasTrack = (p.trackTitle && p.trackTitle.length > 0);
            if (ShellState.preferredPlayerId.length > 0
                && ShellState.playerKey(p) === ShellState.preferredPlayerId
                && (p.isPlaying || hasTrack)) {
                preferred = p;
            }
            const idStr = ((p.identity || "") + " " + (p.dbusName || "") + " " + (p.desktopEntry || "")).toLowerCase();
            const isSpotify = idStr.includes("spotify");
            if (isSpotify) {
                if (p.isPlaying && !playingSpotify) playingSpotify = p;
                else if (hasTrack && !idleSpotify) idleSpotify = p;
            } else {
                if (p.isPlaying && !playingFallback) playingFallback = p;
                else if (hasTrack && !idleFallback) idleFallback = p;
            }
        }
        return preferred || playingSpotify || playingFallback || idleSpotify || idleFallback || null;
    }

    function primaryScreenName(): string {
        if (Quickshell.screens && Quickshell.screens.length > 0 && Quickshell.screens[0])
            return Quickshell.screens[0].name || "";
        return "";
    }

    function primaryIsland(): var {
        const list = screenVariants.instances;
        if (!list || list.length === 0)
            return null;
        return list[0].island || null;
    }

    function forEachIsland(fn: var): void {
        const list = screenVariants.instances;
        if (!list)
            return;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].island)
                fn(list[i].island);
        }
    }

    function collapseAll(): void {
        forEachIsland(isl => isl.collapse());
    }

    function _closeOtherModals(keep: string): void {
        if (keep !== "settings") root.closeSettings();
        if (keep !== "store") root.closeStore();
        if (keep !== "files") root.closeFiles();
        if (keep !== "editor") root.closeEditor();
        if (keep !== "player") root.closePlayer();
        if (keep !== "keybinds") root.closeKeybinds();
        if (keep !== "switcher") root.closeWindowSwitcher();
        if (keep !== "power") root.closePowerOverlay();
        if (keep !== "capture") root.closeCaptureHub();
        if (keep !== "snip") root.closeSnip();
        if (keep !== "sequoia") root.closeSequoiaHub();
        if (keep !== "split") root.closeSplitHub();
        if (keep !== "island") root.collapseAll();
    }

    function openSettings(page: string): void {
        root._closeOtherModals("settings");
        root.settingsPage = (page && page.length > 0)
            ? page
            : (root.isSequoiaActive ? "sequoia" : (root.isSplitActive ? "split" : "appearance"));
        settingsUnloadTimer.stop();
        root._settingsLoaded = true;
        root.settingsOpen = true;
    }

    function openPhoneLink(subTab: string): void {
        if (subTab === "quickshare" || subTab === "audio")
            ShellState.pendingPhoneLinkSubTab = subTab;
        root.openSettings("phonelink");
    }

    function quickShareSend(pathsJsonOrSingle: string): void {
        const raw = String(pathsJsonOrSingle || "").trim();
        let list = [];
        if (raw.startsWith("[")) {
            try {
                const parsed = JSON.parse(raw);
                if (Array.isArray(parsed))
                    list = parsed.map(x => String(x || "").trim()).filter(x => x.length > 0);
            } catch (err) {}
        } else if (raw.length > 0) {
            list = [raw];
        }
        ShellState.pendingQuickShareFiles = list;
        ShellState.pendingPhoneLinkSubTab = "quickshare";
        root.openSettings("phonelink");
    }

    function closeSettings(): void {
        root.settingsOpen = false;
        if (root._settingsLoaded)
            settingsUnloadTimer.restart();
    }

    function toggleSettings(): void {
        if (root.settingsOpen)
            root.closeSettings();
        else
            root.openSettings(root.isSequoiaActive ? "sequoia" : (root.isSplitActive ? "split" : "appearance"));
    }

    function openStore(): void {
        root._closeOtherModals("store");
        storeUnloadTimer.stop();
        root._storeLoaded = true;
        root.storeOpen = true;
    }

    function closeStore(): void {
        root.storeOpen = false;
        if (root._storeLoaded)
            storeUnloadTimer.restart();
    }

    function toggleStore(): void {
        if (root.storeOpen)
            root.closeStore();
        else
            root.openStore();
    }

    function openFiles(startPath: string): void {
        root._closeOtherModals("files");
        root.filesStartPath = (startPath && startPath.length > 0) ? startPath : "";
        filesUnloadTimer.stop();
        root._filesLoaded = true;
        root.filesOpen = true;
    }

    function closeFiles(): void {
        root.filesOpen = false;
        if (root._filesLoaded)
            filesUnloadTimer.restart();
    }

    function toggleFiles(): void {
        if (root.filesOpen)
            root.closeFiles();
        else
            root.openFiles("");
    }

    function openEditor(startPath: string): void {
        root._closeOtherModals("editor");
        root.editorStartPath = (startPath && startPath.length > 0) ? startPath : "";
        editorUnloadTimer.stop();
        root._editorLoaded = true;
        root.editorOpen = true;
    }

    function closeEditor(): void {
        root.editorOpen = false;
        if (root._editorLoaded)
            editorUnloadTimer.restart();
    }

    function toggleEditor(): void {
        if (root.editorOpen)
            root.closeEditor();
        else
            root.openEditor("");
    }

    function openPlayer(startPath: string): void {
        root._closeOtherModals("player");
        root.playerStartPath = (startPath && startPath.length > 0) ? startPath : "";
        playerUnloadTimer.stop();
        root._playerLoaded = true;
        root.playerOpen = true;
    }

    function closePlayer(): void {
        root.playerOpen = false;
        if (root._playerLoaded)
            playerUnloadTimer.restart();
    }

    function togglePlayer(): void {
        if (root.playerOpen)
            root.closePlayer();
        else
            root.openPlayer("");
    }

    function openKeybinds(): void {
        root._closeOtherModals("keybinds");
        keybindsUnloadTimer.stop();
        root._keybindsLoaded = true;
        root.keybindsOpen = true;
    }

    function closeKeybinds(): void {
        root.keybindsOpen = false;
        if (root._keybindsLoaded)
            keybindsUnloadTimer.restart();
    }

    function toggleKeybindSheet(): void {
        if (root.keybindsOpen)
            root.closeKeybinds();
        else
            root.openKeybinds();
    }

    function openWindowSwitcher(): void {
        root._closeOtherModals("switcher");
        switcherUnloadTimer.stop();
        root._windowSwitcherLoaded = true;
        root.windowSwitcherOpen = true;
    }

    function closeWindowSwitcher(): void {
        root.windowSwitcherOpen = false;
        if (root._windowSwitcherLoaded)
            switcherUnloadTimer.restart();
    }

    function toggleWindowSwitcher(): void {
        if (root.windowSwitcherOpen)
            root.closeWindowSwitcher();
        else
            root.openWindowSwitcher();
    }

    function openPowerOverlay(): void {
        root._closeOtherModals("power");
        powerUnloadTimer.stop();
        root._powerOverlayLoaded = true;
        root.powerOverlayOpen = true;
    }

    function closePowerOverlay(): void {
        root.powerOverlayOpen = false;
        if (root._powerOverlayLoaded)
            powerUnloadTimer.restart();
    }

    function togglePowerOverlay(): void {
        if (root.powerOverlayOpen)
            root.closePowerOverlay();
        else
            root.openPowerOverlay();
    }

    function openCaptureHub(): void {
        root._closeOtherModals("capture");
        captureHubUnloadTimer.stop();
        root._captureHubLoaded = true;
        root.captureHubOpen = true;
    }

    function closeCaptureHub(): void {
        root.captureHubOpen = false;
        if (root._captureHubLoaded)
            captureHubUnloadTimer.restart();
    }

    function toggleCaptureHub(): void {
        if (root.captureHubOpen)
            root.closeCaptureHub();
        else
            root.openCaptureHub();
    }

    function openSnip(kind: string, mode: string): void {
        let anyIsl = false;
        root.forEachIsland(isl => {
            if (isl.islandState && isl.islandState !== "collapsed")
                anyIsl = true;
        });
        const hadOpenUi = root.captureHubOpen || root.settingsOpen || root.storeOpen
            || root.filesOpen || root.keybindsOpen || root.windowSwitcherOpen
            || root.powerOverlayOpen || root.sequoiaHubOpen || root.splitHubOpen || anyIsl;
        root._closeOtherModals("snip");
        snipUnloadTimer.stop();
        root.snipKind = (kind === "video") ? "video" : "photo";
        root.snipMode = (mode === "window" || mode === "screen") ? mode : "area";
        root.snipFromModal = hadOpenUi;
        root._snipLoaded = true;
        root.snipOpen = true;
    }

    function closeSnip(): void {
        root.snipOpen = false;
        if (root._snipLoaded)
            snipUnloadTimer.restart();
    }

    function toggleSnip(): void {
        if (root.snipOpen)
            root.closeSnip();
        else
            root.openSnip("photo", "area");
    }

    function toggleRecordSnip(): void {
        if (ShellState.recordingActive)
            Quickshell.execDetached([Quickshell.shellPath("scripts/record-screen.sh"), "stop"]);
        else
            root.openSnip("video", "area");
    }

    // --- Sequoia Hub Control ---
    function closeSequoiaHub(): void {
        root.sequoiaHubOpen = false;
        root.sequoiaPowerMenuOpen = false;
        if (root._sequoiaHubLoaded)
            sequoiaUnloadTimer.restart();
    }

    function openSequoiaControls(tab: string, screenName: string): void {
        if (!root.isSequoiaActive)
            return;
        root._closeOtherModals("sequoia");
        sequoiaUnloadTimer.stop();
        root.sequoiaScreenName = (screenName && screenName.length > 0) ? screenName : root.primaryScreenName();
        root.sequoiaControlsTab = (tab && tab.length > 0) ? tab : "controls";
        root.sequoiaPowerMenuOpen = false;
        root.sequoiaHubMode = "controls";
        root._sequoiaHubLoaded = true;
        root.sequoiaHubOpen = true;
    }

    function toggleSequoiaControls(tab: string, screenName: string): void {
        const wantTab = (tab && tab.length > 0) ? tab : "controls";
        if (root.sequoiaHubOpen && root.sequoiaHubMode === "controls" && root.sequoiaControlsTab === wantTab)
            root.closeSequoiaHub();
        else
            root.openSequoiaControls(wantTab, screenName);
    }

    function openSequoiaNotifications(screenName: string): void {
        if (!root.isSequoiaActive)
            return;
        root._closeOtherModals("sequoia");
        sequoiaUnloadTimer.stop();
        root.sequoiaScreenName = (screenName && screenName.length > 0) ? screenName : root.primaryScreenName();
        root.sequoiaPowerMenuOpen = false;
        root.sequoiaHubMode = "notifications";
        ShellState.clearUnread();
        root._sequoiaHubLoaded = true;
        root.sequoiaHubOpen = true;
    }

    function toggleSequoiaNotifications(screenName: string): void {
        if (root.sequoiaHubOpen && root.sequoiaHubMode === "notifications")
            root.closeSequoiaHub();
        else
            root.openSequoiaNotifications(screenName);
    }

    function openSequoiaLauncher(mode: string, screenName: string): void {
        if (!root.isSequoiaActive)
            return;
        root._closeOtherModals("sequoia");
        sequoiaUnloadTimer.stop();
        root.sequoiaScreenName = (screenName && screenName.length > 0) ? screenName : root.primaryScreenName();
        root.sequoiaLauncherMode = (mode && mode.length > 0) ? mode : "apps";
        root.sequoiaPowerMenuOpen = false;
        root.sequoiaHubMode = "launcher";
        root._sequoiaHubLoaded = true;
        root.sequoiaHubOpen = true;
    }

    function toggleSequoiaLauncher(mode: string, screenName: string): void {
        const wantMode = (mode && mode.length > 0) ? mode : "apps";
        if (root.sequoiaHubOpen && root.sequoiaHubMode === "launcher" && root.sequoiaLauncherMode === wantMode)
            root.closeSequoiaHub();
        else
            root.openSequoiaLauncher(wantMode, screenName);
    }

    function showSequoiaOsd(osdType: string): void {
        if (!root.isSequoiaActive || !ShellState.osdEnabled)
            return;
        if (root.sequoiaHubOpen && (root.sequoiaHubMode === "controls" || root.sequoiaHubMode === "notifications" || root.sequoiaHubMode === "launcher"))
            return;
        sequoiaUnloadTimer.stop();
        root.sequoiaHubMode = "osd";
        root.sequoiaOsdType = (osdType && osdType.length > 0) ? osdType : "volume";
        root.sequoiaOsdSeq += 1;
        root._sequoiaHubLoaded = true;
        root.sequoiaHubOpen = true;
    }

    function showSequoiaNotification(notif: var): void {
        if (!root.isSequoiaActive || !notif)
            return;
        if (root.sequoiaHubOpen && (root.sequoiaHubMode === "controls" || root.sequoiaHubMode === "notifications" || root.sequoiaHubMode === "launcher"))
            return;
        sequoiaUnloadTimer.stop();
        root.sequoiaHubMode = "notification";
        root.sequoiaPendingNotif = notif;
        root.sequoiaNotifSeq += 1;
        root._sequoiaHubLoaded = true;
        root.sequoiaHubOpen = true;
    }

    // --- Split Islands Hub Control ---
    function closeSplitHub(): void {
        root.splitHubOpen = false;
        root.splitPowerMenuOpen = false;
        if (root._splitHubLoaded)
            splitUnloadTimer.restart();
    }

    function _openSplitMode(mode: string, tab: string, lmode: string, screenName: string): void {
        if (!root.isSplitActive)
            return;
        root._closeOtherModals("split");
        splitUnloadTimer.stop();
        root.splitScreenName = (screenName && screenName.length > 0) ? screenName : root.primaryScreenName();
        if (tab && tab.length > 0)
            root.splitControlsTab = tab;
        if (lmode && lmode.length > 0)
            root.splitLauncherMode = lmode;
        root.splitPowerMenuOpen = false;
        root.splitHubMode = mode;
        if (mode === "notifications")
            ShellState.clearUnread();
        root._splitHubLoaded = true;
        root.splitHubOpen = true;
    }

    function toggleSplitLeft(screenName: string): void {
        if (root.splitHubOpen && root.splitHubMode === "left")
            root.closeSplitHub();
        else
            root._openSplitMode("left", "", "", screenName);
    }

    function toggleSplitCenter(screenName: string): void {
        if (root.splitHubOpen && root.splitHubMode === "center")
            root.closeSplitHub();
        else
            root._openSplitMode("center", "", "", screenName);
    }

    function toggleSplitControls(tab: string, screenName: string): void {
        const wantTab = (tab && tab.length > 0) ? tab : "controls";
        if (root.splitHubOpen && root.splitHubMode === "controls" && root.splitControlsTab === wantTab)
            root.closeSplitHub();
        else
            root._openSplitMode("controls", wantTab, "", screenName);
    }

    function toggleSplitNotifications(screenName: string): void {
        if (root.splitHubOpen && root.splitHubMode === "notifications")
            root.closeSplitHub();
        else
            root._openSplitMode("notifications", "", "", screenName);
    }

    function toggleSplitLauncher(mode: string, screenName: string): void {
        const wantMode = (mode && mode.length > 0) ? mode : "apps";
        if (root.splitHubOpen && root.splitHubMode === "launcher" && root.splitLauncherMode === wantMode)
            root.closeSplitHub();
        else
            root._openSplitMode("launcher", "", wantMode, screenName);
    }

    function showSplitOsd(osdType: string): void {
        if (!root.isSplitActive || !ShellState.osdEnabled)
            return;
        if (root.splitHubOpen && (root.splitHubMode === "left" || root.splitHubMode === "center" || root.splitHubMode === "controls" || root.splitHubMode === "notifications" || root.splitHubMode === "launcher"))
            return;
        splitUnloadTimer.stop();
        root.splitHubMode = "osd";
        root.splitOsdType = (osdType && osdType.length > 0) ? osdType : "volume";
        root.splitOsdSeq += 1;
        root._splitHubLoaded = true;
        root.splitHubOpen = true;
    }

    function showSplitNotification(notif: var): void {
        if (!root.isSplitActive || !notif)
            return;
        if (root.splitHubOpen && (root.splitHubMode === "left" || root.splitHubMode === "center" || root.splitHubMode === "controls" || root.splitHubMode === "notifications" || root.splitHubMode === "launcher"))
            return;
        splitUnloadTimer.stop();
        root.splitHubMode = "notification";
        root.splitPendingNotif = notif;
        root.splitNotifSeq += 1;
        root._splitHubLoaded = true;
        root.splitHubOpen = true;
    }

    function _anyIslandActive(): bool {
        const list = screenVariants.instances;
        if (!list)
            return false;
        for (let i = 0; i < list.length; i++) {
            const isl = list[i] ? list[i].island : null;
            if (isl && isl.islandState && isl.islandState !== "collapsed")
                return true;
        }
        return false;
    }

    function _ensureSimpleIsland(): void {
        if (!Theme.isSimple)
            return;
        simpleIslandUnloadTimer.stop();
        if (!root._simpleIslandLoaded)
            root._simpleIslandLoaded = true;
    }

    function lockSession(): void {
        if (root._sessionLocked)
            return;
        root._closeOtherModals("");
        lockUnloadTimer.stop();
        root._sessionLocked = true;
        root._lockLoaded = true;
        if (lockScreenLoader.item)
            lockScreenLoader.item.lock();
    }

    function _scheduleGc(): void {
        gcTimer.restart();
    }

    // --- Shared IPC Dispatchers (Sequoia Hub vs Split Hub vs Dynamic Island) ---
    function dispatchDashboard(): void {
        if (root.isSequoiaActive) {
            root.toggleSequoiaControls("controls", "");
            return;
        }
        if (root.isSplitActive) {
            root.toggleSplitControls("controls", "");
            return;
        }
        root._closeOtherModals("island");
        root._ensureSimpleIsland();
        const isl = root.primaryIsland();
        if (isl) isl.toggleDashboard();
    }

    function dispatchLauncher(mode: string): void {
        const norm = (mode === "clipboard") ? "clip" : (mode || "apps");
        if (root.isSequoiaActive) {
            root.toggleSequoiaLauncher(norm, "");
            return;
        }
        if (root.isSplitActive) {
            root.toggleSplitLauncher(norm, "");
            return;
        }
        root._closeOtherModals("island");
        root._ensureSimpleIsland();
        const isl = root.primaryIsland();
        if (!isl) return;
        if (norm === "clip") isl.toggleClipboard();
        else if (norm === "snippets") isl.toggleSnippets();
        else if (norm === "emoji" || norm === "calc" || norm === "cmds" || norm === "windows") isl.toggleLauncherMode(norm);
        else isl.toggleLauncher();
    }

    function dispatchNotifications(): void {
        if (root.isSequoiaActive) {
            root.toggleSequoiaNotifications("");
            return;
        }
        if (root.isSplitActive) {
            root.toggleSplitNotifications("");
            return;
        }
        root._closeOtherModals("island");
        root._ensureSimpleIsland();
        const isl = root.primaryIsland();
        if (isl) isl.toggleNotifications();
    }

    function dispatchThemeTab(): void {
        if (root.isSequoiaActive) {
            root.toggleSequoiaControls("themes", "");
            return;
        }
        if (root.isSplitActive) {
            root.toggleSplitControls("themes", "");
            return;
        }
        root._closeOtherModals("island");
        root._ensureSimpleIsland();
        const isl = root.primaryIsland();
        if (isl) isl.toggleThemeTab();
    }

    function dispatchFilesTab(): void {
        if (root.isSequoiaActive) {
            root.toggleSequoiaControls("files", "");
            return;
        }
        if (root.isSplitActive) {
            root.toggleSplitControls("files", "");
            return;
        }
        root._closeOtherModals("island");
        root._ensureSimpleIsland();
        const isl = root.primaryIsland();
        if (isl) isl.toggleFilesTab();
    }

    function dispatchOsd(osdType: string): void {
        if (root.isSequoiaActive) {
            root.showSequoiaOsd(osdType);
            return;
        }
        if (root.isSplitActive) {
            root.showSplitOsd(osdType);
            return;
        }
        root._ensureSimpleIsland();
        root.forEachIsland(isl => isl.triggerOsd(osdType));
    }

    function dispatchCollapse(): void {
        root._closeOtherModals("");
    }

    // --- Unload Timers (honors ShellState.warmPanelCache for 0ms reopens) ---
    Timer {
        id: gcTimer
        interval: 1500
        repeat: false
        onTriggered: {
            if (!root.settingsOpen && !root.storeOpen && !root.filesOpen
                && !root.editorOpen && !root.playerOpen && !root.keybindsOpen
                && !root.windowSwitcherOpen && !root.powerOverlayOpen
                && !root.captureHubOpen && !root.snipOpen
                && !root.sequoiaHubOpen && !root.splitHubOpen && !root._sessionLocked) {
                gc();
            }
        }
    }

    Timer {
        id: lockUnloadTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (!root._sessionLocked) {
                root._lockLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: simpleIslandUnloadTimer
        interval: Theme.reducedMotion ? 20 : (Theme.animSlow + 80)
        repeat: false
        onTriggered: {
            if (Theme.isSimple && !root._anyIslandActive()) {
                root._simpleIslandLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: settingsUnloadTimer
        interval: ShellState.warmPanelCache ? 180000 : (Theme.reducedMotion ? 10 : (Theme.animNormal + 30))
        repeat: false
        onTriggered: {
            if (!root.settingsOpen) {
                root._settingsLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: storeUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.storeOpen) {
                root._storeLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: filesUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.filesOpen) {
                root._filesLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: editorUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.editorOpen) {
                root._editorLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: playerUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.playerOpen) {
                root._playerLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: keybindsUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.keybindsOpen) {
                root._keybindsLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: switcherUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.windowSwitcherOpen) {
                root._windowSwitcherLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: powerUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.powerOverlayOpen) {
                root._powerOverlayLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: captureHubUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.captureHubOpen) {
                root._captureHubLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: snipUnloadTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 40)
        repeat: false
        onTriggered: {
            if (!root.snipOpen) {
                root._snipLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: sequoiaUnloadTimer
        interval: ShellState.warmPanelCache ? 300000 : (Theme.reducedMotion ? 10 : (Theme.animNormal + 30))
        repeat: false
        onTriggered: {
            if (!root.sequoiaHubOpen) {
                root._sequoiaHubLoaded = false;
                root._scheduleGc();
            }
        }
    }

    Timer {
        id: splitUnloadTimer
        interval: ShellState.warmPanelCache ? 300000 : (Theme.reducedMotion ? 10 : (Theme.animNormal + 30))
        repeat: false
        onTriggered: {
            if (!root.splitHubOpen) {
                root._splitHubLoaded = false;
                root._scheduleGc();
            }
        }
    }

    // Wayland ext-idle-notify-v1 Idle Power Manager (keeps LockScreen QML unloaded until locked)
    IdleMonitor {
        id: idleLockMonitor
        enabled: ShellState.idleLockEnabled && !ShellState.keepAwake && !root._sessionLocked
        timeout: Math.max(30, ShellState.idleLockSeconds)
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle && enabled)
                root.lockSession();
        }
    }

    IdleMonitor {
        id: idleSuspendMonitor
        enabled: ShellState.idleSuspendEnabled && !ShellState.keepAwake
        timeout: Math.max(60, ShellState.idleSuspendSeconds)
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle && enabled) {
                if (ShellState.idleLockEnabled && !root._sessionLocked)
                    root.lockSession();
                Quickshell.execDetached(["loginctl", "suspend"]);
            }
        }
    }

    // Event-driven Picture-in-Picture window watcher (Rust aurora-backend, zero idle CPU)
    Process {
        id: pipWatcher
        command: [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "pip", "watch"]
        running: ShellState.pipAutoManage
        onExited: {
            if (ShellState.pipAutoManage)
                pipRestartTimer.restart();
        }
    }

    Timer {
        id: pipRestartTimer
        interval: 3000
        repeat: false
        onTriggered: {
            if (ShellState.pipAutoManage && !pipWatcher.running)
                pipWatcher.running = true;
        }
    }

    NotificationServer {
        id: notifServer
        keepOnReload: true
        bodySupported: true
        bodyMarkupSupported: false
        actionsSupported: true
        actionIconsSupported: true
        imageSupported: true
        persistenceSupported: false

        onNotification: notification => {
            notification.tracked = true;
            ShellState.recordNotification(notification);
            const allowBanner = !ShellState.dnd || (ShellState.dndAllowCritical && Number(notification.urgency || 0) === 2);
            if (allowBanner) {
                if (root.isSequoiaActive) {
                    root.showSequoiaNotification(notification);
                } else if (root.isSplitActive) {
                    root.showSplitNotification(notification);
                } else {
                    root._ensureSimpleIsland();
                    root.forEachIsland(isl => isl.showNotification(notification));
                }
                if (ShellState.notifSoundEnabled && !ShellState.dnd) {
                    Quickshell.execDetached([
                        "sh", "-c",
                        "for s in /usr/share/sounds/freedesktop/stereo/message-new-instant.oga /usr/share/sounds/freedesktop/stereo/message.oga /usr/share/sounds/freedesktop/stereo/bell.oga; do [ -f \"$s\" ] || continue; if command -v paplay >/dev/null 2>&1; then paplay \"$s\"; elif command -v pw-play >/dev/null 2>&1; then pw-play \"$s\"; fi; break; done"
                    ]);
                }
            }
        }
    }

    // Per-monitor exclusive top shell architecture (Mode A Simple / Mode B Sequoia / Mode C Split / Mode D Dynamic Island)
    Variants {
        id: screenVariants
        model: Quickshell.screens

        delegate: Scope {
            id: screenScope
            required property var modelData
            readonly property var island: islandLoader.item ? islandLoader.item.island : null

            // Mode A: Minimal Flat Edge Bar
            LazyLoader {
                id: simpleBarLoader
                active: Theme.isSimple

                PanelWindow {
                    id: simpleBarWin
                    screen: screenScope.modelData

                    anchors {
                        top: ShellState.simpleBarPosition !== "bottom"
                        bottom: ShellState.simpleBarPosition === "bottom"
                        left: true
                        right: true
                    }

                    exclusiveZone: ShellState.simpleBarHeight
                    exclusionMode: ExclusionMode.Normal
                    implicitHeight: ShellState.simpleBarHeight
                    color: "transparent"

                    WlrLayershell.layer: WlrLayer.Top
                    WlrLayershell.namespace: "quickshell-simple-bar"
                    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

                    IdleInhibitor {
                        enabled: ShellState.keepAwake && (Quickshell.screens.length === 0 || screenScope.modelData === Quickshell.screens[0])
                        window: simpleBarWin
                    }

                    Loader {
                        id: simpleBarContent
                        anchors.fill: parent
                        asynchronous: false
                        source: Qt.resolvedUrl("components/SimpleBar.qml")
                        onLoaded: {
                            if (!item)
                                return;
                            item.active = Qt.binding(() => Theme.isSimple);
                            item.screenName = Qt.binding(() => screenScope.modelData ? screenScope.modelData.name : "");
                            item.player = Qt.binding(() => root.activePlayer);
                        }
                    }

                    Connections {
                        target: simpleBarContent.item
                        ignoreUnknownSignals: true
                        function onToggleDashboardRequested(): void {
                            root._closeOtherModals("island");
                            root._ensureSimpleIsland();
                            if (screenScope.island) screenScope.island.toggleDashboard();
                        }
                        function onToggleLauncherRequested(): void {
                            root._closeOtherModals("island");
                            root._ensureSimpleIsland();
                            if (screenScope.island) screenScope.island.toggleLauncher();
                        }
                        function onToggleSettingsRequested(): void { root.toggleSettings(); }
                        function onOpenSettingsRequested(page): void { root.openSettings(page); }
                        function onToggleFilesRequested(): void { root.toggleFiles(); }
                        function onOpenStoreRequested(): void { root.openStore(); }
                        function onToggleNotificationsRequested(): void {
                            root._closeOtherModals("island");
                            root._ensureSimpleIsland();
                            if (screenScope.island) screenScope.island.toggleNotifications();
                        }
                    }
                }
            }

            // Mode B: Stationary macOS Sequoia Top Menu Bar
            LazyLoader {
                id: sequoiaBarLoader
                active: root.isSequoiaActive

                PanelWindow {
                    id: sequoiaBarWin
                    screen: screenScope.modelData

                    anchors {
                        top: true
                        left: true
                        right: true
                    }

                    exclusiveZone: ShellState.sequoiaBarHeight + (ShellState.sequoiaBarFloating ? 6 : 0)
                    exclusionMode: ExclusionMode.Normal
                    implicitHeight: ShellState.sequoiaBarHeight + (ShellState.sequoiaBarFloating ? 8 : 0)
                    color: "transparent"

                    WlrLayershell.layer: WlrLayer.Top
                    WlrLayershell.namespace: "quickshell-sequoia-bar"
                    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

                    IdleInhibitor {
                        enabled: ShellState.keepAwake && (Quickshell.screens.length === 0 || screenScope.modelData === Quickshell.screens[0])
                        window: sequoiaBarWin
                    }

                    Loader {
                        id: sequoiaBarContent
                        anchors.fill: parent
                        asynchronous: false
                        source: Qt.resolvedUrl("components/SequoiaBar.qml")
                        onLoaded: {
                            if (!item)
                                return;
                            item.screenName = Qt.binding(() => screenScope.modelData ? screenScope.modelData.name : "");
                            item.player = Qt.binding(() => root.activePlayer);
                            item.openPanelMode = Qt.binding(() => root.sequoiaHubOpen ? root.sequoiaHubMode : "");
                        }
                    }

                    Connections {
                        target: sequoiaBarContent.item
                        ignoreUnknownSignals: true
                        function onToggleControlCenterRequested(): void {
                            root.toggleSequoiaControls("controls", screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onToggleNotificationsRequested(): void {
                            root.toggleSequoiaNotifications(screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onToggleSpotlightRequested(): void {
                            root.toggleSequoiaLauncher("apps", screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onOpenSettingsRequested(page): void { root.openSettings(page); }
                        function onOpenFilesRequested(path): void { root.openFiles(path); }
                        function onOpenStoreRequested(): void { root.openStore(); }
                    }
                }
            }

            // Mode C: Stationary Split Islands (3 Glass Pods with click-through gaps)
            LazyLoader {
                id: splitBarLoader
                active: root.isSplitActive

                PanelWindow {
                    id: splitBarWin
                    screen: screenScope.modelData

                    anchors {
                        top: true
                        left: true
                        right: true
                    }

                    exclusiveZone: ShellState.splitBarHeight + ShellState.splitTopMargin + 2
                    exclusionMode: ExclusionMode.Normal
                    implicitHeight: ShellState.splitBarHeight + ShellState.splitTopMargin + 4
                    color: "transparent"

                    Item { id: splitEmptyMask; width: 0; height: 0 }

                    mask: Region {
                        Region { item: (splitBarContent.item && splitBarContent.item.leftMask) ? splitBarContent.item.leftMask : splitEmptyMask }
                        Region { item: (splitBarContent.item && splitBarContent.item.centerMask) ? splitBarContent.item.centerMask : splitEmptyMask }
                        Region { item: (splitBarContent.item && splitBarContent.item.rightMask) ? splitBarContent.item.rightMask : splitEmptyMask }
                    }

                    WlrLayershell.layer: WlrLayer.Top
                    WlrLayershell.namespace: "quickshell-split-bar"
                    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

                    IdleInhibitor {
                        enabled: ShellState.keepAwake && (Quickshell.screens.length === 0 || screenScope.modelData === Quickshell.screens[0])
                        window: splitBarWin
                    }

                    Loader {
                        id: splitBarContent
                        anchors.fill: parent
                        asynchronous: false
                        source: Qt.resolvedUrl("components/SplitBar.qml")
                        onLoaded: {
                            if (!item)
                                return;
                            item.screenName = Qt.binding(() => screenScope.modelData ? screenScope.modelData.name : "");
                            item.player = Qt.binding(() => root.activePlayer);
                            item.openPanelMode = Qt.binding(() => root.splitHubOpen ? root.splitHubMode : "");
                        }
                    }

                    Connections {
                        target: splitBarContent.item
                        ignoreUnknownSignals: true
                        function onToggleLeftRequested(): void {
                            root.toggleSplitLeft(screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onToggleCenterRequested(): void {
                            root.toggleSplitCenter(screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onToggleControlCenterRequested(): void {
                            root.toggleSplitControls("controls", screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onToggleNotificationsRequested(): void {
                            root.toggleSplitNotifications(screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onToggleSpotlightRequested(): void {
                            root.toggleSplitLauncher("apps", screenScope.modelData ? screenScope.modelData.name : "");
                        }
                        function onOpenSettingsRequested(page): void { root.openSettings(page); }
                        function onOpenFilesRequested(path): void { root.openFiles(path); }
                        function onOpenStoreRequested(): void { root.openStore(); }
                    }
                }
            }

            // Mode D (or Simple Mode on-demand popup layer): Morphing Dynamic Island / Modular Pill
            LazyLoader {
                id: islandLoader
                active: Theme.isSimple ? root._simpleIslandLoaded : (ShellState.barUiStyle !== "menubar" && ShellState.barUiStyle !== "split")

                PanelWindow {
                    id: islandWindow
                    readonly property var island: islandContent.item
                    readonly property string _islState: islandContent.item ? islandContent.item.islandState : "collapsed"
                    property int _surfaceHeightMode: 0
                    readonly property int _collapsedSurfaceHeight: Math.max(48, ShellState.pillHeight + ShellState.islandTopMargin + 16)
                    readonly property int _compactOverlayHeight: Math.max(200, ShellState.islandTopMargin + 184)

                    screen: screenScope.modelData
                    visible: !Theme.isSimple || islandWindow._islState !== "collapsed"

                    Timer {
                        id: surfaceShrinkTimer
                        interval: Theme.reducedMotion ? 10 : (Theme.animSlow + 60)
                        repeat: false
                        onTriggered: {
                            if (islandWindow._islState === "collapsed")
                                islandWindow._surfaceHeightMode = 0;
                        }
                    }

                    on_IslStateChanged: {
                        if (islandWindow._islState === "expanded") {
                            surfaceShrinkTimer.stop();
                            simpleIslandUnloadTimer.stop();
                            islandWindow._surfaceHeightMode = 2;
                        } else if (islandWindow._islState === "osd" || islandWindow._islState === "notification") {
                            surfaceShrinkTimer.stop();
                            simpleIslandUnloadTimer.stop();
                            if (islandWindow._surfaceHeightMode < 1)
                                islandWindow._surfaceHeightMode = 1;
                        } else {
                            if (Theme.reducedMotion)
                                islandWindow._surfaceHeightMode = 0;
                            else
                                surfaceShrinkTimer.restart();
                            if (Theme.isSimple)
                                simpleIslandUnloadTimer.restart();
                        }
                    }

                    anchors {
                        top: true
                        bottom: Theme.isSimple
                        left: true
                        right: true
                    }

                    exclusiveZone: Theme.isSimple ? 0 : (
                        ShellState.pillHeight + (
                            (ShellState.barUiStyle === "classic" && (ShellState.islandStyle === "notch" || ShellState.islandStyle === "bar"))
                                ? 2
                                : ShellState.islandTopMargin + 2
                        )
                    )
                    exclusionMode: Theme.isSimple ? ExclusionMode.Ignore : ExclusionMode.Normal
                    implicitHeight: Theme.isSimple
                        ? (screenScope.modelData ? screenScope.modelData.height : 1080)
                        : (islandWindow._surfaceHeightMode === 2
                            ? 660
                            : (islandWindow._surfaceHeightMode === 1
                                ? islandWindow._compactOverlayHeight
                                : islandWindow._collapsedSurfaceHeight))
                    color: "transparent"

                    Item { id: islandEmptyMask; width: 0; height: 0 }

                    mask: Region {
                        item: (islandContent.item && islandContent.item.maskTarget) ? islandContent.item.maskTarget : islandEmptyMask
                    }

                    WlrLayershell.layer: WlrLayer.Top
                    WlrLayershell.namespace: "quickshell-island"
                    WlrLayershell.keyboardFocus: (islandContent.item && islandContent.item.needsKeyboardFocus)
                        ? WlrKeyboardFocus.Exclusive
                        : (islandWindow._islState === "expanded" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

                    IdleInhibitor {
                        enabled: !Theme.isSimple && ShellState.keepAwake && (Quickshell.screens.length === 0 || screenScope.modelData === Quickshell.screens[0])
                        window: islandWindow
                    }

                    Loader {
                        id: islandContent
                        anchors.fill: parent
                        asynchronous: false
                        source: Qt.resolvedUrl("components/DynamicIsland.qml")
                        onLoaded: {
                            if (!item)
                                return;
                            item.screenName = Qt.binding(() => screenScope.modelData ? screenScope.modelData.name : "");
                            item.screenHeight = Qt.binding(() => screenScope.modelData ? screenScope.modelData.height : 1080);
                            item.externalPlayer = Qt.binding(() => root.activePlayer);
                        }
                    }

                    Connections {
                        target: islandContent.item
                        ignoreUnknownSignals: true
                        function onOpenSettingsRequested(page): void { root.openSettings(page); }
                        function onOpenMonitorRequested(): void { root.openSettings("monitor"); }
                        function onOpenFilesRequested(path): void { root.openFiles(path); }
                        function onOpenKeybindsRequested(): void { root.openKeybinds(); }
                        function onOpenCaptureHubRequested(): void { root.openCaptureHub(); }
                        function onOpenStoreRequested(): void { root.openStore(); }
                        function onExpandedUnloaded(): void { root._scheduleGc(); }
                    }
                }
            }

            // Optional Floating Auto-Hiding / Intellihide App Dock
            LazyLoader {
                id: floatingDockLoader
                active: ShellState.dockEnabled && !Theme.isSimple
                    && (ShellState.dockAllMonitors || Quickshell.screens.length === 0 || screenScope.modelData === Quickshell.screens[0])
                source: Qt.resolvedUrl("components/FloatingDock.qml")
                onItemChanged: {
                    if (!item)
                        return;
                    item.screenObj = Qt.binding(() => screenScope.modelData);
                    item.screenName = Qt.binding(() => screenScope.modelData ? screenScope.modelData.name : "");
                }
            }

            Connections {
                target: floatingDockLoader.item
                ignoreUnknownSignals: true
                function onOpenLauncherRequested(): void { root.dispatchLauncher("apps"); }
                function onOpenFilesRequested(path): void { root.openFiles(path); }
                function onOpenStoreRequested(): void { root.openStore(); }
                function onOpenCaptureHubRequested(): void { root.openCaptureHub(); }
                function onOpenSettingsRequested(page): void { root.openSettings(page); }
            }

            // Optional Interactive Desktop Widgets Layer (WlrLayer.Bottom)
            LazyLoader {
                id: desktopWidgetsLoader
                active: ShellState.desktopWidgetsEnabled && !Theme.isSimple
                    && (ShellState.widgetsAllMonitors || Quickshell.screens.length === 0 || screenScope.modelData === Quickshell.screens[0])
                source: Qt.resolvedUrl("components/DesktopWidgetsLayer.qml")
                onItemChanged: {
                    if (!item)
                        return;
                    item.screenObj = Qt.binding(() => screenScope.modelData);
                    item.screenName = Qt.binding(() => screenScope.modelData ? screenScope.modelData.name : "");
                    item.player = Qt.binding(() => root.activePlayer);
                }
            }

            Connections {
                target: desktopWidgetsLoader.item
                ignoreUnknownSignals: true
                function onOpenSettingsRequested(page): void { root.openSettings(page); }
                function onOpenNotificationsRequested(): void { root.dispatchNotifications(); }
            }
        }
    }

    // Dedicated Sequoia Control Center / Notifications / Spotlight / OSD Hub (on demand)
    LazyLoader {
        id: sequoiaHubLoader
        active: root._sequoiaHubLoaded && root.isSequoiaActive
        source: Qt.resolvedUrl("components/SequoiaHub.qml")
        onItemChanged: {
            if (!item)
                return;
            item.panelMode = Qt.binding(() => root.sequoiaHubMode);
            item.launcherMode = Qt.binding(() => root.sequoiaLauncherMode);
            item.controlsTab = Qt.binding(() => root.sequoiaControlsTab);
            item.powerMenuOpen = Qt.binding(() => root.sequoiaPowerMenuOpen);
            item.screenName = Qt.binding(() => root.sequoiaScreenName);
            item.player = Qt.binding(() => root.activePlayer);
            item.osdType = Qt.binding(() => root.sequoiaOsdType);
            item.pendingNotif = Qt.binding(() => root.sequoiaPendingNotif);
            item.osdTriggerSeq = Qt.binding(() => root.sequoiaOsdSeq);
            item.notifTriggerSeq = Qt.binding(() => root.sequoiaNotifSeq);
            item.isOpen = Qt.binding(() => root.sequoiaHubOpen);
        }
    }

    Connections {
        target: sequoiaHubLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeSequoiaHub(); }
        function onOpenSettingsRequested(page): void {
            root.closeSequoiaHub();
            root.openSettings(page);
        }
        function onOpenFilesRequested(path): void {
            root.closeSequoiaHub();
            root.openFiles(path);
        }
        function onOpenKeybindsRequested(): void {
            root.closeSequoiaHub();
            root.openKeybinds();
        }
        function onOpenCaptureHubRequested(): void {
            root.closeSequoiaHub();
            root.openCaptureHub();
        }
        function onOpenStoreRequested(): void {
            root.closeSequoiaHub();
            root.openStore();
        }
        function onSwitchControlsTab(tab): void {
            root.sequoiaPowerMenuOpen = false;
            root.sequoiaControlsTab = tab;
        }
        function onTogglePowerMenuRequested(): void {
            root.sequoiaPowerMenuOpen = !root.sequoiaPowerMenuOpen;
        }
    }

    // Dedicated Split Islands Per-Pod Hub (Left Spaces, Center Media/Focus, Right Control Center/Notifications, Spotlight, OSD)
    LazyLoader {
        id: splitHubLoader
        active: root._splitHubLoaded && root.isSplitActive
        source: Qt.resolvedUrl("components/SplitHub.qml")
        onItemChanged: {
            if (!item)
                return;
            item.panelMode = Qt.binding(() => root.splitHubMode);
            item.launcherMode = Qt.binding(() => root.splitLauncherMode);
            item.controlsTab = Qt.binding(() => root.splitControlsTab);
            item.powerMenuOpen = Qt.binding(() => root.splitPowerMenuOpen);
            item.screenName = Qt.binding(() => root.splitScreenName);
            item.player = Qt.binding(() => root.activePlayer);
            item.osdType = Qt.binding(() => root.splitOsdType);
            item.pendingNotif = Qt.binding(() => root.splitPendingNotif);
            item.osdTriggerSeq = Qt.binding(() => root.splitOsdSeq);
            item.notifTriggerSeq = Qt.binding(() => root.splitNotifSeq);
            item.isOpen = Qt.binding(() => root.splitHubOpen);
        }
    }

    Connections {
        target: splitHubLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeSplitHub(); }
        function onOpenSettingsRequested(page): void {
            root.closeSplitHub();
            root.openSettings(page);
        }
        function onOpenFilesRequested(path): void {
            root.closeSplitHub();
            root.openFiles(path);
        }
        function onOpenKeybindsRequested(): void {
            root.closeSplitHub();
            root.openKeybinds();
        }
        function onOpenCaptureHubRequested(): void {
            root.closeSplitHub();
            root.openCaptureHub();
        }
        function onOpenStoreRequested(): void {
            root.closeSplitHub();
            root.openStore();
        }
        function onOpenNotificationsRequested(): void {
            root.toggleSplitNotifications(root.splitScreenName);
        }
        function onSwitchControlsTab(tab): void {
            root.splitPowerMenuOpen = false;
            root.splitControlsTab = tab;
        }
        function onTogglePowerMenuRequested(): void {
            root.splitPowerMenuOpen = !root.splitPowerMenuOpen;
        }
    }

    // Hardware-Aware Settings Window (compiled only when opened)
    LazyLoader {
        id: settingsLoader
        active: root._settingsLoaded
        source: Qt.resolvedUrl("settings/SettingsWindow.qml")
        onItemChanged: {
            if (!item)
                return;
            item.activePage = Qt.binding(() => root.settingsPage);
            item.isOpen = Qt.binding(() => root.settingsOpen);
        }
    }

    Connections {
        target: settingsLoader.item
        ignoreUnknownSignals: true
        function onPageSelected(page): void { root.settingsPage = page; }
        function onCloseRequested(): void { root.closeSettings(); }
        function onOpenStoreRequested(): void { root.openStore(); }
    }

    // Native Aurora App Store Window
    LazyLoader {
        id: storeLoader
        active: root._storeLoaded
        source: Qt.resolvedUrl("components/StoreWindow.qml")
        onItemChanged: {
            if (!item)
                return;
            item.isOpen = Qt.binding(() => root.storeOpen);
        }
    }

    Connections {
        target: storeLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeStore(); }
        function onOpenSettingsRequested(page): void { root.openSettings(page); }
    }

    // Rust-Backed Dynamic File Manager Window
    LazyLoader {
        id: filesLoader
        active: root._filesLoaded
        source: Qt.resolvedUrl("files/FileManagerWindow.qml")
        onItemChanged: {
            if (!item)
                return;
            item.initialPath = Qt.binding(() => root.filesStartPath);
            item.isOpen = Qt.binding(() => root.filesOpen);
        }
    }

    Connections {
        target: filesLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeFiles(); }
        function onOpenSettingsRequested(page): void { root.openSettings(page); }
    }

    // Rust-Backed School & Jobs Text/Document Editor (Aurora Writer)
    LazyLoader {
        id: editorLoader
        active: root._editorLoaded
        source: Qt.resolvedUrl("editor/EditorWindow.qml")
        onItemChanged: {
            if (!item)
                return;
            item.initialPath = Qt.binding(() => root.editorStartPath);
            item.isOpen = Qt.binding(() => root.editorOpen);
        }
    }

    Connections {
        target: editorLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeEditor(); }
    }

    // Rust-Backed Video Player (Aurora Video Player)
    LazyLoader {
        id: playerLoader
        active: root._playerLoaded
        source: Qt.resolvedUrl("player/PlayerWindow.qml")
        onItemChanged: {
            if (!item)
                return;
            item.initialPath = Qt.binding(() => root.playerStartPath);
            item.isOpen = Qt.binding(() => root.playerOpen);
        }
    }

    Connections {
        target: playerLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closePlayer(); }
    }

    // Keybind Cheat Sheet Modal
    LazyLoader {
        id: keybindsLoader
        active: root._keybindsLoaded
        source: Qt.resolvedUrl("components/KeybindSheet.qml")
        onItemChanged: {
            if (!item)
                return;
            item.isOpen = Qt.binding(() => root.keybindsOpen);
        }
    }

    Connections {
        target: keybindsLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeKeybinds(); }
        function onOpenShortcutsRequested(): void {
            root.closeKeybinds();
            root.openSettings("shortcuts");
        }
    }

    // Window Switcher Modal
    LazyLoader {
        id: switcherLoader
        active: root._windowSwitcherLoaded
        source: Qt.resolvedUrl("components/WindowSwitcher.qml")
        onItemChanged: {
            if (!item)
                return;
            item.isOpen = Qt.binding(() => root.windowSwitcherOpen);
        }
    }

    Connections {
        target: switcherLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeWindowSwitcher(); }
    }

    // Full-Screen Power & Session Overlay
    LazyLoader {
        id: powerOverlayLoader
        active: root._powerOverlayLoaded
        source: Qt.resolvedUrl("components/PowerOverlay.qml")
        onItemChanged: {
            if (!item)
                return;
            item.isOpen = Qt.binding(() => root.powerOverlayOpen);
        }
    }

    Connections {
        target: powerOverlayLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closePowerOverlay(); }
        function onLockRequested(): void { root.lockSession(); }
    }

    // Rust-Backed Capture Studio Modal
    LazyLoader {
        id: captureHubLoader
        active: root._captureHubLoaded
        source: Qt.resolvedUrl("components/CaptureHubModal.qml")
        onItemChanged: {
            if (!item)
                return;
            item.isOpen = Qt.binding(() => root.captureHubOpen);
        }
    }

    Connections {
        target: captureHubLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeCaptureHub(); }
        function onOpenFilesRequested(path): void { root.openFiles(path); }
        function onOpenSnipRequested(kind, mode): void { root.openSnip(kind, mode); }
        function onOpenStoreRequested(): void { root.openStore(); }
    }

    // Laptop-First Interactive Photo & Video Snip Overlay
    LazyLoader {
        id: snipLoader
        active: root._snipLoaded
        source: Qt.resolvedUrl("components/SnipOverlay.qml")
        onItemChanged: {
            if (!item)
                return;
            item.initialKind = Qt.binding(() => root.snipKind);
            item.initialMode = Qt.binding(() => root.snipMode);
            item.waitForModalClose = Qt.binding(() => root.snipFromModal);
            item.isOpen = Qt.binding(() => root.snipOpen);
        }
    }

    Connections {
        target: snipLoader.item
        ignoreUnknownSignals: true
        function onCloseRequested(): void { root.closeSnip(); }
        function onOpenCaptureHubRequested(): void { root.openCaptureHub(); }
        function onOpenStoreRequested(): void { root.openStore(); }
    }

    // Native Polkit Authentication Agent Modal
    PolkitModal {}

    // Native Wayland Lock Screen (lazy-loaded only while locked)
    LazyLoader {
        id: lockScreenLoader
        active: root._lockLoaded
        source: Qt.resolvedUrl("components/LockScreen.qml")
        onItemChanged: {
            if (item && root._sessionLocked)
                item.lock();
        }
    }

    Connections {
        target: lockScreenLoader.item
        ignoreUnknownSignals: true
        function onUnlocked(): void {
            root._sessionLocked = false;
            lockUnloadTimer.restart();
        }
    }

    IpcHandler {
        target: "island"

        function reload(): void { Quickshell.reload(true); }

        function lockSession(): void {
            root.lockSession();
        }

        function toggleCaptureHub(): void { root.toggleCaptureHub(); }
        function closeCaptureHub(): void { root.closeCaptureHub(); }
        function openSnip(kind: string, mode: string): void { root.openSnip(kind, mode); }
        function toggleSnip(): void { root.toggleSnip(); }
        function toggleRecordSnip(): void { root.toggleRecordSnip(); }
        function toggleSnippets(): void { root.dispatchLauncher("snippets"); }
        function toggleEmoji(): void { root.dispatchLauncher("emoji"); }
        function toggleCalc(): void { root.dispatchLauncher("calc"); }
        function toggleCommands(): void { root.dispatchLauncher("cmds"); }
        function toggleWindows(): void { root.dispatchLauncher("windows"); }
        function cycleMediaPlayer(): void { ShellState.cycleMprisPlayer(); }
        function toggleNightLight(): void { ShellState.setNightLight(!ShellState.nightLightEnabled, ShellState.nightLightTemp); }
        function toggleWindowSwitcher(): void { root.toggleWindowSwitcher(); }
        function togglePowerOverlay(): void { root.togglePowerOverlay(); }
        function toggleGameMode(): void { ShellState.toggleGameMode(); }
        function refreshWeather(): void { ShellState.refreshWeather(true); }
        function syncSddmTheme(): void { Quickshell.execDetached([Quickshell.shellPath("scripts/sync-sddm-theme.sh")]); }
        function toggleLauncher(): void { root.dispatchLauncher("apps"); }
        function toggleClipboard(): void { root.dispatchLauncher("clipboard"); }
        function toggleNotifications(): void { root.dispatchNotifications(); }
        function toggleKeybindSheet(): void { root.toggleKeybindSheet(); }
        function syncRecordingState(): void { ShellState.syncRecordingState(); }
        function toggleEthShare(): void { ShellState.toggleEthShare(); }
        function openNetwork(): void { root.openSettings("network"); }
        function toggleThemeTab(): void { root.dispatchThemeTab(); }
        function showOsd(osdType: string): void { root.dispatchOsd(osdType); }
        function toggle(): void { root.dispatchDashboard(); }
        function toggleDashboard(): void { root.dispatchDashboard(); }
        function collapse(): void { root.dispatchCollapse(); }
        function setShellMode(mode: string): void { Theme.setShellMode(mode); }
        function toggleShellMode(mode: string): void { Theme.toggleShellMode(mode); }
        function cycleShellMode(): void { Theme.cycleShellMode(); }
        function setHubUiStyle(style: string): void { ShellState.setHubUiStyle(style); }
        function cycleHubUiStyle(): void { ShellState.cycleHubUiStyle(); }
        function toggleSplitLeft(): void { root.toggleSplitLeft(""); }
        function toggleSplitCenter(): void { root.toggleSplitCenter(""); }
        function setSequoiaHubStyle(style: string): void { ShellState.setSequoiaHubStyle(style); }
        function cycleSequoiaHubStyle(): void { ShellState.cycleSequoiaHubStyle(); }
        function setSplitHubStyle(style: string): void { ShellState.setSplitHubStyle(style); }
        function cycleSplitHubStyle(): void { ShellState.cycleSplitHubStyle(); }
        function setBarUiStyle(style: string): void { ShellState.setBarUiStyle(style); }
        function cycleBarUiStyle(): void { ShellState.cycleBarUiStyle(); }
        function toggleSettings(): void { root.toggleSettings(); }
        function openSettings(page: string): void { root.openSettings(page); }
        function openPhoneLink(): void { root.openPhoneLink(""); }
        function openPhoneLinkTab(tab: string): void { root.openPhoneLink(tab); }
        function quickShareSend(path: string): void { root.quickShareSend(path); }
        function openDoctor(): void { root.openSettings("system"); }
        function closeSettings(): void { root.closeSettings(); }
        function toggleStore(): void { root.toggleStore(); }
        function openStore(): void { root.openStore(); }
        function closeStore(): void { root.closeStore(); }
        function toggleFiles(): void { root.toggleFiles(); }
        function openFiles(path: string): void { root.openFiles(path); }
        function closeFiles(): void { root.closeFiles(); }
        function toggleFilesTab(): void { root.dispatchFilesTab(); }
        function resetFiles(): void { ShellState.resetFiles(); }
        function openEditor(path: string): void { root.openEditor(path); }
        function toggleEditor(): void { root.toggleEditor(); }
        function closeEditor(): void { root.closeEditor(); }
        function openPlayer(path: string): void { root.openPlayer(path); }
        function togglePlayer(): void { root.togglePlayer(); }
        function closePlayer(): void { root.closePlayer(); }
        function setSleepTimer(minutes: int, action: string): void { ShellState.startSleepTimer(minutes, action, true); }
        function extendSleepTimer(deltaMin: int): void { ShellState.extendSleepTimer(deltaMin); }
        function cancelSleepTimer(): void { ShellState.cancelSleepTimer(); }
        function toggleDnd(): void { ShellState.toggleDnd(); }
        function toggleKeepAwake(): void { ShellState.toggleKeepAwake(); }
        function clearClipboard(): void { Quickshell.execDetached([Quickshell.shellPath("scripts/manage-system.sh"), "clear-clipboard"]); }
        function randomWallpaper(): void { Theme.randomWallpaper(); }
        function applyVibe(vibeId: string): void { Theme.applyVibe(vibeId); }
        function applyAccent(hex: string): void { Theme.applyAccentColor(hex); }
        function applyPreset(presetId: string): void { Theme.applyPreset(presetId); }
        function toggleDarkLight(): void { Theme.toggleScheme(); }
        function resetAppearance(): void { ShellState.resetAppearance(); }
        function resetBar(): void { ShellState.resetBar(); }
        function resetIsland(): void { ShellState.resetIsland(); }
        function resetSequoia(): void { ShellState.resetSequoia(); }
        function resetSplit(): void { ShellState.resetSplit(); }
        function resetAllSettings(): void { ShellState.resetAllSettings(); }
        function togglePip(): void { ShellState.togglePip(); }
        function cyclePipCorner(): void { ShellState.cyclePipCorner(); }
        function snapPip(): void { ShellState.snapPip(); }
        function toggleDock(): void { ShellState.toggleDock(); }
        function toggleWidgets(): void { ShellState.toggleDesktopWidgets(); }
        function toggleWidgetsLock(): void { ShellState.toggleWidgetsLocked(); }
        function toggleSpectrum(): void { ShellState.toggleAudioSpectrum(); }
        function toggleLyrics(): void { ShellState.toggleLyrics(); }
        function resetShowcase(): void { ShellState.resetShowcase(); }
    }

    IpcHandler {
        target: "aurora"

        function reload(): void { Quickshell.reload(true); }

        function lockSession(): void {
            root.lockSession();
        }

        function toggleCaptureHub(): void { root.toggleCaptureHub(); }
        function closeCaptureHub(): void { root.closeCaptureHub(); }
        function openSnip(kind: string, mode: string): void { root.openSnip(kind, mode); }
        function toggleSnip(): void { root.toggleSnip(); }
        function toggleRecordSnip(): void { root.toggleRecordSnip(); }
        function toggleSnippets(): void { root.dispatchLauncher("snippets"); }
        function toggleEmoji(): void { root.dispatchLauncher("emoji"); }
        function toggleCalc(): void { root.dispatchLauncher("calc"); }
        function toggleCommands(): void { root.dispatchLauncher("cmds"); }
        function toggleWindows(): void { root.dispatchLauncher("windows"); }
        function cycleMediaPlayer(): void { ShellState.cycleMprisPlayer(); }
        function toggleNightLight(): void { ShellState.setNightLight(!ShellState.nightLightEnabled, ShellState.nightLightTemp); }
        function toggleWindowSwitcher(): void { root.toggleWindowSwitcher(); }
        function togglePowerOverlay(): void { root.togglePowerOverlay(); }
        function toggleGameMode(): void { ShellState.toggleGameMode(); }
        function refreshWeather(): void { ShellState.refreshWeather(true); }
        function syncSddmTheme(): void { Quickshell.execDetached([Quickshell.shellPath("scripts/sync-sddm-theme.sh")]); }
        function toggleLauncher(): void { root.dispatchLauncher("apps"); }
        function toggleClipboard(): void { root.dispatchLauncher("clipboard"); }
        function toggleNotifications(): void { root.dispatchNotifications(); }
        function toggleKeybindSheet(): void { root.toggleKeybindSheet(); }
        function syncRecordingState(): void { ShellState.syncRecordingState(); }
        function toggleEthShare(): void { ShellState.toggleEthShare(); }
        function openNetwork(): void { root.openSettings("network"); }
        function toggleThemeTab(): void { root.dispatchThemeTab(); }
        function showOsd(osdType: string): void { root.dispatchOsd(osdType); }
        function toggle(): void { root.dispatchDashboard(); }
        function toggleDashboard(): void { root.dispatchDashboard(); }
        function collapse(): void { root.dispatchCollapse(); }
        function setShellMode(mode: string): void { Theme.setShellMode(mode); }
        function toggleShellMode(mode: string): void { Theme.toggleShellMode(mode); }
        function cycleShellMode(): void { Theme.cycleShellMode(); }
        function setHubUiStyle(style: string): void { ShellState.setHubUiStyle(style); }
        function cycleHubUiStyle(): void { ShellState.cycleHubUiStyle(); }
        function toggleSplitLeft(): void { root.toggleSplitLeft(""); }
        function toggleSplitCenter(): void { root.toggleSplitCenter(""); }
        function setSequoiaHubStyle(style: string): void { ShellState.setSequoiaHubStyle(style); }
        function cycleSequoiaHubStyle(): void { ShellState.cycleSequoiaHubStyle(); }
        function setSplitHubStyle(style: string): void { ShellState.setSplitHubStyle(style); }
        function cycleSplitHubStyle(): void { ShellState.cycleSplitHubStyle(); }
        function setBarUiStyle(style: string): void { ShellState.setBarUiStyle(style); }
        function cycleBarUiStyle(): void { ShellState.cycleBarUiStyle(); }
        function toggleSettings(): void { root.toggleSettings(); }
        function openSettings(page: string): void { root.openSettings(page); }
        function openPhoneLink(): void { root.openPhoneLink(""); }
        function openPhoneLinkTab(tab: string): void { root.openPhoneLink(tab); }
        function quickShareSend(path: string): void { root.quickShareSend(path); }
        function openDoctor(): void { root.openSettings("system"); }
        function closeSettings(): void { root.closeSettings(); }
        function toggleStore(): void { root.toggleStore(); }
        function openStore(): void { root.openStore(); }
        function closeStore(): void { root.closeStore(); }
        function toggleFiles(): void { root.toggleFiles(); }
        function openFiles(path: string): void { root.openFiles(path); }
        function closeFiles(): void { root.closeFiles(); }
        function toggleFilesTab(): void { root.dispatchFilesTab(); }
        function resetFiles(): void { ShellState.resetFiles(); }
        function openEditor(path: string): void { root.openEditor(path); }
        function toggleEditor(): void { root.toggleEditor(); }
        function closeEditor(): void { root.closeEditor(); }
        function openPlayer(path: string): void { root.openPlayer(path); }
        function togglePlayer(): void { root.togglePlayer(); }
        function closePlayer(): void { root.closePlayer(); }
        function setSleepTimer(minutes: int, action: string): void { ShellState.startSleepTimer(minutes, action, true); }
        function extendSleepTimer(deltaMin: int): void { ShellState.extendSleepTimer(deltaMin); }
        function cancelSleepTimer(): void { ShellState.cancelSleepTimer(); }
        function toggleDnd(): void { ShellState.toggleDnd(); }
        function toggleKeepAwake(): void { ShellState.toggleKeepAwake(); }
        function clearClipboard(): void { Quickshell.execDetached([Quickshell.shellPath("scripts/manage-system.sh"), "clear-clipboard"]); }
        function randomWallpaper(): void { Theme.randomWallpaper(); }
        function applyVibe(vibeId: string): void { Theme.applyVibe(vibeId); }
        function applyAccent(hex: string): void { Theme.applyAccentColor(hex); }
        function applyPreset(presetId: string): void { Theme.applyPreset(presetId); }
        function toggleDarkLight(): void { Theme.toggleScheme(); }
        function resetAppearance(): void { ShellState.resetAppearance(); }
        function resetBar(): void { ShellState.resetBar(); }
        function resetIsland(): void { ShellState.resetIsland(); }
        function resetSequoia(): void { ShellState.resetSequoia(); }
        function resetSplit(): void { ShellState.resetSplit(); }
        function resetAllSettings(): void { ShellState.resetAllSettings(); }
        function togglePip(): void { ShellState.togglePip(); }
        function cyclePipCorner(): void { ShellState.cyclePipCorner(); }
        function snapPip(): void { ShellState.snapPip(); }
        function toggleDock(): void { ShellState.toggleDock(); }
        function toggleWidgets(): void { ShellState.toggleDesktopWidgets(); }
        function toggleWidgetsLock(): void { ShellState.toggleWidgetsLocked(); }
        function toggleSpectrum(): void { ShellState.toggleAudioSpectrum(); }
        function toggleLyrics(): void { ShellState.toggleLyrics(); }
        function resetShowcase(): void { ShellState.resetShowcase(); }
    }
}
