pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import ".."
import "../m3"

Scope {
    id: root

    property bool isOpen: false
    property string initialKind: "photo"      // "photo" | "video"
    property string initialMode: "area"       // "area" | "window" | "screen"
    property bool waitForModalClose: false

    signal closeRequested()
    signal openCaptureHubRequested()
    signal openStoreRequested()

    // --- Session & Tool State ---
    property bool _readyToShow: false
    property bool _canceling: false
    property int _sessionSeq: 0
    property string captureKind: "photo"      // "photo" | "video"
    property string selectMode: "area"        // "area" | "window" | "screen"
    property bool freezeScreen: true
    property int delaySec: 0
    property string audioMode: "off"          // "off" | "system" | "mic"
    property int videoFps: 60                 // 30 | 60

    // --- Captured Scene Metadata ---
    property var windowsList: []
    property var monitorMeta: ({})
    property var freezePaths: ({})
    property var _allFreezeFiles: []
    property var _cleanupKeepPath: ""

    // --- Active Selection (monitor-local coordinates on activeScreenName) ---
    property string activeScreenName: ""
    property bool hasSelection: false
    property real selX: 0
    property real selY: 0
    property real selW: 0
    property real selH: 0
    property string selWindowTitle: ""
    property string selWindowApp: ""

    // --- Two-Tap Anchor (laptop touchpad friendly) ---
    property bool hasAnchor: false
    property string anchorScreenName: ""
    property real anchorX: 0
    property real anchorY: 0

    // --- Countdown & Inline Hint ---
    property bool countingDown: false
    property int countdownLeft: 0
    property string _pendingAction: "save"
    property string hintText: ""

    readonly property color activeAccent: root.captureKind === "video" ? Theme.m3Error : Theme.m3Primary
    readonly property color activeOnAccent: root.captureKind === "video" ? Theme.m3OnError : Theme.m3OnPrimary

    function fileUrl(path: string): string {
        if (!path || path.length === 0)
            return "";
        return "file://" + encodeURI(path).replace(/#/g, "%23").replace(/\?/g, "%3F");
    }

    function showHint(msg: string): void {
        root.hintText = msg;
        hintTimer.restart();
    }

    function screenObjByName(name: string): var {
        const list = Quickshell.screens;
        if (!list)
            return null;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].name === name)
                return list[i];
        }
        return list.length > 0 ? list[0] : null;
    }

    function monitorOriginX(monName: string): real {
        const meta = root.monitorMeta[monName];
        if (meta && meta.x !== undefined)
            return Number(meta.x);
        const sc = screenObjByName(monName);
        return sc ? Number(sc.x || 0) : 0;
    }

    function monitorOriginY(monName: string): real {
        const meta = root.monitorMeta[monName];
        if (meta && meta.y !== undefined)
            return Number(meta.y);
        const sc = screenObjByName(monName);
        return sc ? Number(sc.y || 0) : 0;
    }

    function selectScreenBounds(monName: string, w: real, h: real): void {
        root.activeScreenName = monName;
        root.hasAnchor = false;
        root.selX = 0;
        root.selY = 0;
        root.selW = Math.max(16, Math.round(w));
        root.selH = Math.max(16, Math.round(h));
        root.selWindowTitle = "";
        root.selWindowApp = "";
        root.hasSelection = true;
    }

    function lockWindowSelection(monName: string, win: var, panelW: real, panelH: real): void {
        if (!win)
            return;
        const ox = monitorOriginX(monName);
        const oy = monitorOriginY(monName);
        const x0 = Math.max(0, Math.round(Number(win.x) - ox));
        const y0 = Math.max(0, Math.round(Number(win.y) - oy));
        const x1 = Math.min(Math.round(panelW), Math.round(Number(win.x) + Number(win.width) - ox));
        const y1 = Math.min(Math.round(panelH), Math.round(Number(win.y) + Number(win.height) - oy));
        if (x1 - x0 < 8 || y1 - y0 < 8)
            return;
        root.activeScreenName = monName;
        root.hasAnchor = false;
        root.selX = x0;
        root.selY = y0;
        root.selW = x1 - x0;
        root.selH = y1 - y0;
        root.selWindowTitle = String(win.title || "");
        root.selWindowApp = String(win.appid || "");
        root.hasSelection = true;
    }

    function clearSelection(): void {
        root.hasAnchor = false;
        root.hasSelection = false;
        root.selWindowTitle = "";
        root.selWindowApp = "";
    }

    function setCaptureKind(kind: string): void {
        const k = (kind === "video") ? "video" : "photo";
        if (root.captureKind === k)
            return;
        root.captureKind = k;
        if (k === "video") {
            root.freezeScreen = false;
        } else if (Object.keys(root.freezePaths).length > 0) {
            root.freezeScreen = true;
        }
    }

    function setSelectMode(mode: string): void {
        const m = (mode === "window" || mode === "screen") ? mode : "area";
        root.selectMode = m;
        root.hasAnchor = false;
        if (m === "screen") {
            const sc = screenObjByName(root.activeScreenName);
            if (sc)
                selectScreenBounds(sc.name, sc.width, sc.height);
        }
    }

    function cycleDelay(): void {
        const cur = root.delaySec;
        root.delaySec = cur < 3 ? 3 : (cur < 5 ? 5 : (cur < 10 ? 10 : 0));
    }

    function cycleAudio(): void {
        root.audioMode = root.audioMode === "off"
            ? "system"
            : (root.audioMode === "system" ? "mic" : "off");
    }

    function toggleFps(): void {
        root.videoFps = (root.videoFps === 60) ? 30 : 60;
    }

    function cleanupTempFiles(keepPath: string): void {
        const list = root._allFreezeFiles || [];
        const toDelete = [];
        for (let i = 0; i < list.length; i++) {
            const p = String(list[i] || "");
            if (p.length > 0 && p !== keepPath)
                toDelete.push(p);
        }
        if (toDelete.length > 0)
            Quickshell.execDetached(["rm", "-f", "--"].concat(toDelete));
        root._allFreezeFiles = keepPath.length > 0 ? [keepPath] : [];
    }

    function cancelSnip(): void {
        prepDelayTimer.stop();
        countdownTickTimer.stop();
        postHideExecTimer.stop();
        delayedCleanupTimer.stop();
        cancelFadeTimer.stop();
        root.countingDown = false;
        root.hasAnchor = false;
        root.hasSelection = false;
        if (!Theme.reducedMotion && root._readyToShow) {
            root._canceling = true;
            root._readyToShow = false;
            cancelFadeTimer.restart();
            root.closeRequested();
        } else {
            root._canceling = false;
            root._readyToShow = false;
            cleanupTempFiles("");
            root.closeRequested();
        }
    }

    function nudgeSelection(dx: int, dy: int, resize: bool): void {
        if (!root.hasSelection || root.selectMode !== "area")
            return;
        const sc = screenObjByName(root.activeScreenName);
        if (!sc)
            return;
        const maxW = Math.max(16, sc.width);
        const maxH = Math.max(16, sc.height);
        if (resize) {
            const nw = Math.max(16, Math.min(maxW - root.selX, Math.round(root.selW + dx)));
            const nh = Math.max(16, Math.min(maxH - root.selY, Math.round(root.selH + dy)));
            root.selW = nw;
            root.selH = nh;
        } else {
            const nx = Math.max(0, Math.min(maxW - root.selW, Math.round(root.selX + dx)));
            const ny = Math.max(0, Math.min(maxH - root.selH, Math.round(root.selY + dy)));
            root.selX = nx;
            root.selY = ny;
        }
    }

    function beginExecute(action: string): void {
        if (root.captureKind === "video" && !DeviceCaps.hasRecorder) {
            root.showHint("Install wf-recorder, wl-screenrec, or gpu-screen-recorder first");
            return;
        }
        if (root.selectMode === "screen" && !root.hasSelection) {
            const sc = screenObjByName(root.activeScreenName);
            if (sc)
                selectScreenBounds(sc.name, sc.width, sc.height);
        }
        if (!root.hasSelection) {
            if (root.hasAnchor)
                root.showHint("Tap the opposite corner to complete the area");
            else if (root.selectMode === "window")
                root.showHint("Click a window to select it");
            else
                root.showHint("Drag or tap two corners to select an area");
            return;
        }

        root._pendingAction = action;
        cancelFadeTimer.stop();
        root._canceling = false;
        if (root.delaySec > 0) {
            root._readyToShow = false;
            root.countdownLeft = root.delaySec;
            root.countingDown = true;
            countdownTickTimer.restart();
            return;
        }

        root._readyToShow = false;
        const fastFreeze = (root.captureKind === "photo" && root.freezeScreen && !!root.freezePaths[root.activeScreenName]);
        postHideExecTimer.interval = fastFreeze ? 25 : 140;
        postHideExecTimer.restart();
    }

    function _runCaptureCommand(): void {
        const monName = root.activeScreenName;
        const sc = screenObjByName(monName);
        const panelW = sc ? Math.max(1, Math.round(sc.width)) : 1920;
        const panelH = sc ? Math.max(1, Math.round(sc.height)) : 1080;
        const ox = Math.round(monitorOriginX(monName));
        const oy = Math.round(monitorOriginY(monName));

        const sx = Math.max(0, Math.round(root.selX));
        const sy = Math.max(0, Math.round(root.selY));
        const sw = Math.max(16, Math.round(root.selW));
        const sh = Math.max(16, Math.round(root.selH));
        const geom = (ox + sx) + "," + (oy + sy) + " " + sw + "x" + sh;

        if (root.captureKind === "photo") {
            const args = [Quickshell.shellPath("scripts/screenshot.sh"), "--delay", "0"];
            if (root.selectMode === "screen")
                args.push("--full");
            else if (root.selectMode === "window")
                args.push("--window");
            else
                args.push("--area");

            if (root._pendingAction === "copy")
                args.push("--copy-only");
            else if (root._pendingAction === "edit")
                args.push("--edit");

            const freezeFile = String(root.freezePaths[monName] || "");
            if (root.freezeScreen && freezeFile.length > 0) {
                const norm = sx + ":" + sy + ":" + sw + ":" + sh + ":" + panelW + ":" + panelH;
                args.push("--freeze-file", freezeFile, "--freeze-norm", norm, "--cleanup-freeze", "--geom", geom);
                root._cleanupKeepPath = freezeFile;
                cleanupTempFiles(freezeFile);
                delayedCleanupTimer.restart();
            } else {
                cleanupTempFiles("");
                if (root.selectMode === "screen" && monName.length > 0)
                    args.push("--output", monName);
                else
                    args.push("--geom", geom);
            }
            Quickshell.execDetached(args);
        } else {
            cleanupTempFiles("");
            const args = [Quickshell.shellPath("scripts/record-screen.sh"), "start", "--delay", "0", "--fps", String(root.videoFps)];
            if (root.selectMode === "screen" && monName.length > 0) {
                args.push("--full", "--output", monName);
            } else {
                args.push(root.selectMode === "window" ? "--window" : "--area", "--geom", geom);
            }
            if (root.audioMode === "system")
                args.push("--audio");
            else if (root.audioMode === "mic")
                args.push("--mic");
            Quickshell.execDetached(args);
        }

        root.hasAnchor = false;
        root.hasSelection = false;
        root.closeRequested();
    }

    function _launchPrep(): void {
        if (!root.isOpen)
            return;
        const seq = root._sessionSeq;
        const names = [];
        const list = Quickshell.screens;
        if (list) {
            for (let i = 0; i < list.length; i++) {
                if (list[i] && list[i].name)
                    names.push(String(list[i].name));
            }
        }
        const backendBin = Quickshell.shellPath("scripts/run-bin.sh");
        const script = [
            "import json, os, re, subprocess, sys",
            "backend_bin = sys.argv[1]",
            "seq = sys.argv[2]",
            "fallback_mons = [m for m in sys.argv[3:] if m]",
            "runtime = os.environ.get('XDG_RUNTIME_DIR') or '/tmp'",
            "win_data = {'monitors': [], 'windows': []}",
            "if os.path.isfile(backend_bin) and os.access(backend_bin, os.X_OK):",
            "    try:",
            "        raw = subprocess.check_output([backend_bin, 'aurora-backend', 'captures', 'windows'], stderr=subprocess.DEVNULL, text=True, timeout=2.0)",
            "        d = json.loads(raw)",
            "        if isinstance(d, dict):",
            "            win_data['monitors'] = d.get('monitors', [])",
            "            win_data['windows'] = d.get('windows', [])",
            "    except Exception:",
            "        pass",
            "mon_names = []",
            "for m in win_data['monitors']:",
            "    n = str(m.get('name', '')).strip()",
            "    if n and n not in mon_names:",
            "        mon_names.append(n)",
            "for n in fallback_mons:",
            "    if n not in mon_names:",
            "        mon_names.append(n)",
            "procs = []",
            "for n in mon_names:",
            "    safe = re.sub(r'[^A-Za-z0-9_.-]+', '_', n)",
            "    out = os.path.join(runtime, f'aurora-snip-{safe}-{seq}.png')",
            "    try:",
            "        p = subprocess.Popen(['grim', '-l', '1', '-o', n, out], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)",
            "        procs.append((n, out, p))",
            "    except Exception:",
            "        pass",
            "freeze = {}",
            "for n, out, p in procs:",
            "    try:",
            "        rc = p.wait(timeout=2.5)",
            "        if rc == 0 and os.path.isfile(out) and os.path.getsize(out) > 0:",
            "            freeze[n] = out",
            "    except Exception:",
            "        pass",
            "print(json.dumps({'monitors': win_data['monitors'], 'windows': win_data['windows'], 'freezePaths': freeze}, separators=(',', ':')))"
        ].join("\n");

        prepProc.command = ["python3", "-c", script, backendBin, String(seq)].concat(names);
        prepProc.running = true;
    }

    onIsOpenChanged: {
        if (root.isOpen) {
            delayedCleanupTimer.stop();
            cancelFadeTimer.stop();
            root._canceling = false;
            cleanupTempFiles("");
            root._readyToShow = false;
            root._cleanupKeepPath = "";
            root.countingDown = false;
            root.countdownLeft = 0;
            root.captureKind = (root.initialKind === "video") ? "video" : "photo";
            root.selectMode = (root.initialMode === "window" || root.initialMode === "screen") ? root.initialMode : "area";
            root.freezeScreen = (root.captureKind === "photo");
            root.delaySec = Math.max(0, Math.min(10, ShellState.screenshotDelay));
            root.hasSelection = false;
            root.hasAnchor = false;
            root.selWindowTitle = "";
            root.selWindowApp = "";
            root.hintText = "";
            root.windowsList = [];
            root.monitorMeta = ({});
            root.freezePaths = ({});
            root._sessionSeq += 1;
            prepDelayTimer.interval = (root.waitForModalClose && !Theme.reducedMotion) ? 175 : 20;
            prepDelayTimer.restart();
        } else {
            prepDelayTimer.stop();
            countdownTickTimer.stop();
            postHideExecTimer.stop();
            root.countingDown = false;
            root._readyToShow = false;
            if (!root._canceling && root._cleanupKeepPath.length === 0)
                cleanupTempFiles("");
        }
    }

    Timer {
        id: cancelFadeTimer
        interval: Theme.reducedMotion ? 10 : Theme.animFast + 20
        repeat: false
        onTriggered: {
            root._canceling = false;
            if (!root.isOpen && root._cleanupKeepPath.length === 0)
                root.cleanupTempFiles("");
        }
    }

    Timer {
        id: prepDelayTimer
        interval: 20
        repeat: false
        onTriggered: root._launchPrep()
    }

    Timer {
        id: countdownTickTimer
        interval: 1000
        repeat: true
        onTriggered: {
            if (!root.isOpen || !root.countingDown) {
                stop();
                return;
            }
            if (root.countdownLeft > 1) {
                root.countdownLeft -= 1;
            } else {
                stop();
                root.countingDown = false;
                postHideExecTimer.interval = 140;
                postHideExecTimer.restart();
            }
        }
    }

    Timer {
        id: postHideExecTimer
        interval: 140
        repeat: false
        onTriggered: root._runCaptureCommand()
    }

    Timer {
        id: delayedCleanupTimer
        interval: 4000
        repeat: false
        onTriggered: {
            root._cleanupKeepPath = "";
            root.cleanupTempFiles("");
        }
    }

    Timer {
        id: hintTimer
        interval: 2600
        repeat: false
        onTriggered: root.hintText = ""
    }

    Process {
        id: prepProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.isOpen)
                    return;
                const raw = (text || "").trim();
                let parsed = null;
                try {
                    parsed = JSON.parse(raw);
                } catch (err) {
                    parsed = null;
                }

                const monMap = {};
                let firstActive = "";
                const mons = (parsed && Array.isArray(parsed.monitors)) ? parsed.monitors : [];
                for (let i = 0; i < mons.length; i++) {
                    const m = mons[i];
                    if (m && m.name) {
                        monMap[String(m.name)] = m;
                        if (m.active && firstActive.length === 0)
                            firstActive = String(m.name);
                    }
                }
                if (firstActive.length === 0 && Quickshell.screens && Quickshell.screens.length > 0 && Quickshell.screens[0])
                    firstActive = String(Quickshell.screens[0].name || "");

                const fpaths = (parsed && parsed.freezePaths && typeof parsed.freezePaths === "object")
                    ? parsed.freezePaths
                    : ({});
                const created = [];
                for (const k in fpaths) {
                    if (fpaths[k])
                        created.push(String(fpaths[k]));
                }

                root.monitorMeta = monMap;
                root.windowsList = (parsed && Array.isArray(parsed.windows)) ? parsed.windows : [];
                root.freezePaths = fpaths;
                root._allFreezeFiles = created;
                root.activeScreenName = firstActive;

                if (root.selectMode === "screen") {
                    const sc = root.screenObjByName(firstActive);
                    if (sc)
                        root.selectScreenBounds(sc.name, sc.width, sc.height);
                }
                root._readyToShow = true;
            }
        }
        onExited: (code) => {
            if (code !== 0 && root.isOpen && !root._readyToShow) {
                const sc = (Quickshell.screens && Quickshell.screens.length > 0) ? Quickshell.screens[0] : null;
                root.activeScreenName = sc ? String(sc.name || "") : "";
                root._readyToShow = true;
            }
        }
    }

    // --- Per-Monitor Interactive Snip Surface ---
    Variants {
        model: Quickshell.screens

        delegate: Scope {
            id: monScope
            required property var modelData

            readonly property string monName: monScope.modelData ? String(monScope.modelData.name || "") : ""
            readonly property string firstScreenName: (Quickshell.screens && Quickshell.screens.length > 0 && Quickshell.screens[0])
                ? String(Quickshell.screens[0].name || "")
                : ""
            readonly property bool isDockScreen: (root.activeScreenName.length > 0)
                ? (monName === root.activeScreenName)
                : (monName === firstScreenName)
            readonly property string freezeFile: String(root.freezePaths[monName] || "")
            readonly property bool showFreeze: root.freezeScreen && freezeFile.length > 0

            property string dragOp: ""
            property real pressX: 0
            property real pressY: 0
            property real origX: 0
            property real origY: 0
            property real origW: 0
            property real origH: 0
            property bool movedBeyond: false
            property bool pointerInside: false
            property real hoverX: 0
            property real hoverY: 0
            property var hoveredWin: null

            function findWindowAt(px: real, py: real): var {
                const wins = root.windowsList || [];
                const ox = root.monitorOriginX(monScope.monName);
                const oy = root.monitorOriginY(monScope.monName);
                const gx = ox + px;
                const gy = oy + py;
                for (let i = 0; i < wins.length; i++) {
                    const w = wins[i];
                    if (!w)
                        continue;
                    if (w.monitor && String(w.monitor) !== monScope.monName)
                        continue;
                    if (gx >= w.x && gx <= w.x + w.width && gy >= w.y && gy <= w.y + w.height)
                        return w;
                }
                return null;
            }

            function hitTestHandleOnly(px: real, py: real): string {
                if (!root.hasSelection || root.activeScreenName !== monScope.monName)
                    return "";
                const x0 = root.selX;
                const y0 = root.selY;
                const x1 = x0 + root.selW;
                const y1 = y0 + root.selH;
                const cx = (x0 + x1) * 0.5;
                const cy = (y0 + y1) * 0.5;
                const r = 14;

                if (Math.abs(px - x0) <= r && Math.abs(py - y0) <= r) return "nw";
                if (Math.abs(px - x1) <= r && Math.abs(py - y0) <= r) return "ne";
                if (Math.abs(px - x0) <= r && Math.abs(py - y1) <= r) return "sw";
                if (Math.abs(px - x1) <= r && Math.abs(py - y1) <= r) return "se";
                if (Math.abs(px - cx) <= r && Math.abs(py - y0) <= r) return "n";
                if (Math.abs(px - cx) <= r && Math.abs(py - y1) <= r) return "s";
                if (Math.abs(px - x0) <= r && Math.abs(py - cy) <= r) return "w";
                if (Math.abs(px - x1) <= r && Math.abs(py - cy) <= r) return "e";
                return "";
            }

            function hitTest(px: real, py: real): string {
                const h = hitTestHandleOnly(px, py);
                if (h.length > 0)
                    return h;
                if (root.hasSelection && root.activeScreenName === monScope.monName) {
                    if (px >= root.selX && px <= root.selX + root.selW && py >= root.selY && py <= root.selY + root.selH)
                        return "move";
                }
                return "new";
            }

            function cursorForOp(op: string): int {
                if (op === "nw" || op === "se") return Qt.SizeFDiagCursor;
                if (op === "ne" || op === "sw") return Qt.SizeBDiagCursor;
                if (op === "n" || op === "s") return Qt.SizeVerCursor;
                if (op === "w" || op === "e") return Qt.SizeHorCursor;
                if (op === "move") return Qt.SizeAllCursor;
                return (root.selectMode === "area") ? Qt.CrossCursor : Qt.PointingHandCursor;
            }

            PanelWindow {
                id: snipWin
                screen: monScope.modelData
                visible: (root.isOpen && root._readyToShow && !root.countingDown) || root._canceling
                color: "transparent"

                readonly property bool visualShown: root.isOpen && root._readyToShow && !root.countingDown
                property real visualOpacity: visualShown ? 1.0 : 0.0
                Behavior on visualOpacity {
                    enabled: !Theme.reducedMotion && (snipWin.visualShown || root._canceling)
                    NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
                }

                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }

                exclusiveZone: 0
                exclusionMode: ExclusionMode.Ignore
                WlrLayershell.layer: WlrLayer.Overlay
                WlrLayershell.namespace: "quickshell-snip"
                WlrLayershell.keyboardFocus: (root.isOpen && root._readyToShow && !root.countingDown && monScope.isDockScreen)
                    ? WlrKeyboardFocus.Exclusive
                    : WlrKeyboardFocus.None

                onVisibleChanged: {
                    if (visible && snipWin.visualShown && monScope.isDockScreen)
                        keyScope.forceActiveFocus();
                }

                // Determine active rectangle displayed on THIS monitor (locked, 2-tap preview, or window hover)
                readonly property bool showingLocked: root.hasSelection && root.activeScreenName === monScope.monName
                readonly property bool showingAnchorPreview: !showingLocked && root.hasAnchor
                    && root.anchorScreenName === monScope.monName && monScope.pointerInside
                readonly property bool showingWindowHover: !showingLocked && root.selectMode === "window"
                    && monScope.pointerInside && monScope.hoveredWin !== null
                readonly property bool hasDisplayRect: showingLocked || showingAnchorPreview || showingWindowHover

                readonly property real dispX: {
                    if (showingLocked) return root.selX;
                    if (showingAnchorPreview) return Math.min(root.anchorX, monScope.hoverX);
                    if (showingWindowHover) {
                        const ox = root.monitorOriginX(monScope.monName);
                        return Math.max(0, Number(monScope.hoveredWin.x) - ox);
                    }
                    return 0;
                }
                readonly property real dispY: {
                    if (showingLocked) return root.selY;
                    if (showingAnchorPreview) return Math.min(root.anchorY, monScope.hoverY);
                    if (showingWindowHover) {
                        const oy = root.monitorOriginY(monScope.monName);
                        return Math.max(0, Number(monScope.hoveredWin.y) - oy);
                    }
                    return 0;
                }
                readonly property real dispW: {
                    if (showingLocked) return root.selW;
                    if (showingAnchorPreview) return Math.abs(monScope.hoverX - root.anchorX);
                    if (showingWindowHover) {
                        const ox = root.monitorOriginX(monScope.monName);
                        const x0 = Math.max(0, Number(monScope.hoveredWin.x) - ox);
                        const x1 = Math.min(snipWin.width, Number(monScope.hoveredWin.x) + Number(monScope.hoveredWin.width) - ox);
                        return Math.max(0, x1 - x0);
                    }
                    return 0;
                }
                readonly property real dispH: {
                    if (showingLocked) return root.selH;
                    if (showingAnchorPreview) return Math.abs(monScope.hoverY - root.anchorY);
                    if (showingWindowHover) {
                        const oy = root.monitorOriginY(monScope.monName);
                        const y0 = Math.max(0, Number(monScope.hoveredWin.y) - oy);
                        const y1 = Math.min(snipWin.height, Number(monScope.hoveredWin.y) + Number(monScope.hoveredWin.height) - oy);
                        return Math.max(0, y1 - y0);
                    }
                    return 0;
                }

                readonly property bool dockHovering: dockPanel.visible && monScope.pointerInside
                    && monScope.hoverX >= dockPanel.x && monScope.hoverX <= dockPanel.x + dockPanel.width
                    && monScope.hoverY >= dockPanel.y && monScope.hoverY <= dockPanel.y + dockPanel.height
                readonly property bool microHovering: microBar.barShown && monScope.pointerInside
                    && monScope.hoverX >= microBar.x && monScope.hoverX <= microBar.x + microBar.width
                    && monScope.hoverY >= microBar.y && monScope.hoverY <= microBar.y + microBar.height
                readonly property bool guideHovering: guidePill.guideShown && monScope.pointerInside
                    && monScope.hoverX >= guidePill.x && monScope.hoverX <= guidePill.x + guidePill.width
                    && monScope.hoverY >= guidePill.y && monScope.hoverY <= guidePill.y + guidePill.height

                // Keyboard Handling
                FocusScope {
                    id: keyScope
                    anchors.fill: parent
                    focus: monScope.isDockScreen && snipWin.visualShown

                    Keys.onPressed: event => {
                        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
                        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
                        const step = shift ? 16 : 1;

                        if (event.key === Qt.Key_Escape) {
                            if (root.hasAnchor) {
                                root.hasAnchor = false;
                            } else {
                                root.cancelSnip();
                            }
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Backspace) {
                            root.clearSelection();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            root.beginExecute("save");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_1) {
                            root.setSelectMode("area");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_2) {
                            root.setSelectMode("window");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_3 || event.key === Qt.Key_A) {
                            root.setSelectMode("screen");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_P) {
                            root.setCaptureKind("photo");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_V) {
                            root.setCaptureKind("video");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_F || event.key === Qt.Key_Z) {
                            if (root.captureKind === "photo")
                                root.freezeScreen = !root.freezeScreen;
                            event.accepted = true;
                        } else if (event.key === Qt.Key_D) {
                            root.cycleDelay();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_R) {
                            if (root.captureKind === "video")
                                root.toggleFps();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_E) {
                            if (root.captureKind === "photo" && (DeviceCaps.hasSatty || DeviceCaps.hasSwappy))
                                root.beginExecute("edit");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_M) {
                            root.cycleAudio();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_C && root.captureKind === "photo") {
                            root.beginExecute("copy");
                            event.accepted = true;
                        } else if (event.key === Qt.Key_G) {
                            root.cancelSnip();
                            root.openCaptureHubRequested();
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Left) {
                            root.nudgeSelection(-step, 0, ctrl);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Right) {
                            root.nudgeSelection(step, 0, ctrl);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Up) {
                            root.nudgeSelection(0, -step, ctrl);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Down) {
                            root.nudgeSelection(0, step, ctrl);
                            event.accepted = true;
                        }
                    }
                }

                // 1. Frozen Desktop Image Layer
                Image {
                    id: freezeImg
                    anchors.fill: parent
                    visible: monScope.showFreeze && status === Image.Ready
                    opacity: snipWin.visualOpacity
                    source: monScope.freezeFile.length > 0 ? root.fileUrl(monScope.freezeFile) : ""
                    fillMode: Image.Stretch
                    asynchronous: false
                    cache: false
                    smooth: false
                }

                // 2. Dim Scrim (4 panels leaving selection cutout bright & untouched)
                Item {
                    anchors.fill: parent
                    opacity: snipWin.visualOpacity

                    Rectangle {
                        visible: !snipWin.hasDisplayRect
                        anchors.fill: parent
                        color: Qt.rgba(0, 0, 0, 0.48)
                    }

                    // Top bar
                    Rectangle {
                        visible: snipWin.hasDisplayRect && snipWin.dispY > 0
                        x: 0; y: 0
                        width: snipWin.width
                        height: Math.max(0, snipWin.dispY)
                        color: Qt.rgba(0, 0, 0, 0.48)
                    }
                    // Bottom bar
                    Rectangle {
                        visible: snipWin.hasDisplayRect && (snipWin.dispY + snipWin.dispH) < snipWin.height
                        x: 0; y: snipWin.dispY + snipWin.dispH
                        width: snipWin.width
                        height: Math.max(0, snipWin.height - (snipWin.dispY + snipWin.dispH))
                        color: Qt.rgba(0, 0, 0, 0.48)
                    }
                    // Left bar
                    Rectangle {
                        visible: snipWin.hasDisplayRect && snipWin.dispX > 0
                        x: 0; y: snipWin.dispY
                        width: Math.max(0, snipWin.dispX)
                        height: snipWin.dispH
                        color: Qt.rgba(0, 0, 0, 0.48)
                    }
                    // Right bar
                    Rectangle {
                        visible: snipWin.hasDisplayRect && (snipWin.dispX + snipWin.dispW) < snipWin.width
                        x: snipWin.dispX + snipWin.dispW
                        y: snipWin.dispY
                        width: Math.max(0, snipWin.width - (snipWin.dispX + snipWin.dispW))
                        height: snipWin.dispH
                        color: Qt.rgba(0, 0, 0, 0.48)
                    }
                }

                // 3. Unified Selection Canvas MouseArea (Drag OR Two-Tap Corners OR Window Hover)
                MouseArea {
                    id: canvasMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: {
                        if (monScope.dragOp.length > 0)
                            return monScope.cursorForOp(monScope.dragOp);
                        if (root.selectMode === "area" && snipWin.showingLocked)
                            return monScope.cursorForOp(monScope.hitTest(monScope.hoverX, monScope.hoverY));
                        return (root.selectMode === "area") ? Qt.CrossCursor : Qt.PointingHandCursor;
                    }

                    onEntered: {
                        monScope.pointerInside = true;
                        root.activeScreenName = monScope.monName;
                    }
                    onExited: {
                        if (!pressed)
                            monScope.pointerInside = false;
                    }

                    onPressed: mouse => {
                        root.activeScreenName = monScope.monName;
                        monScope.hoverX = mouse.x;
                        monScope.hoverY = mouse.y;

                        if (mouse.button === Qt.RightButton) {
                            if (root.hasAnchor)
                                root.hasAnchor = false;
                            else if (root.hasSelection)
                                root.clearSelection();
                            else
                                root.cancelSnip();
                            return;
                        }
                        if (mouse.button !== Qt.LeftButton)
                            return;

                        if (root.selectMode === "screen") {
                            root.selectScreenBounds(monScope.monName, snipWin.width, snipWin.height);
                            root.beginExecute("save");
                            return;
                        }

                        if (root.selectMode === "window") {
                            const hOnly = monScope.hitTestHandleOnly(mouse.x, mouse.y);
                            if (hOnly.length > 0) {
                                root.selectMode = "area";
                                monScope.dragOp = hOnly;
                                monScope.pressX = mouse.x;
                                monScope.pressY = mouse.y;
                                monScope.origX = root.selX;
                                monScope.origY = root.selY;
                                monScope.origW = root.selW;
                                monScope.origH = root.selH;
                                monScope.movedBeyond = false;
                                return;
                            }
                            const w = monScope.findWindowAt(mouse.x, mouse.y);
                            if (w)
                                root.lockWindowSelection(monScope.monName, w, snipWin.width, snipWin.height);
                            else
                                root.showHint("Hover and click a visible window, or switch to Area");
                            return;
                        }

                        // Area mode
                        if (root.hasAnchor && root.anchorScreenName === monScope.monName) {
                            monScope.dragOp = "anchor2";
                            monScope.pressX = mouse.x;
                            monScope.pressY = mouse.y;
                            monScope.movedBeyond = false;
                            return;
                        }

                        const op = monScope.hitTest(mouse.x, mouse.y);
                        monScope.dragOp = op;
                        monScope.pressX = mouse.x;
                        monScope.pressY = mouse.y;
                        monScope.origX = root.selX;
                        monScope.origY = root.selY;
                        monScope.origW = root.selW;
                        monScope.origH = root.selH;
                        monScope.movedBeyond = false;
                    }

                    onDoubleClicked: mouse => {
                        if (mouse.button !== Qt.LeftButton)
                            return;
                        if (root.selectMode === "window") {
                            const w = monScope.findWindowAt(mouse.x, mouse.y);
                            if (w) {
                                root.lockWindowSelection(monScope.monName, w, snipWin.width, snipWin.height);
                                root.beginExecute("save");
                            }
                        }
                    }

                    onPositionChanged: mouse => {
                        monScope.pointerInside = true;
                        monScope.hoverX = mouse.x;
                        monScope.hoverY = mouse.y;

                        if (!pressed) {
                            if (root.selectMode === "window")
                                monScope.hoveredWin = monScope.findWindowAt(mouse.x, mouse.y);
                            return;
                        }
                        if (monScope.dragOp.length === 0)
                            return;

                        const dist = Math.hypot(mouse.x - monScope.pressX, mouse.y - monScope.pressY);
                        if (!monScope.movedBeyond && dist >= 6)
                            monScope.movedBeyond = true;

                        const mx = Math.max(0, Math.min(snipWin.width, mouse.x));
                        const my = Math.max(0, Math.min(snipWin.height, mouse.y));

                        if (monScope.dragOp === "new") {
                            if (monScope.movedBeyond) {
                                root.hasAnchor = false;
                                root.hasSelection = true;
                                root.selWindowTitle = "";
                                root.selWindowApp = "";
                                const px = Math.max(0, Math.min(snipWin.width, monScope.pressX));
                                const py = Math.max(0, Math.min(snipWin.height, monScope.pressY));
                                root.selX = Math.round(Math.min(px, mx));
                                root.selY = Math.round(Math.min(py, my));
                                root.selW = Math.max(1, Math.round(Math.abs(mx - px)));
                                root.selH = Math.max(1, Math.round(Math.abs(my - py)));
                            }
                        } else if (monScope.dragOp === "move") {
                            const nx = Math.max(0, Math.min(snipWin.width - monScope.origW, monScope.origX + (mouse.x - monScope.pressX)));
                            const ny = Math.max(0, Math.min(snipWin.height - monScope.origH, monScope.origY + (mouse.y - monScope.pressY)));
                            root.selX = Math.round(nx);
                            root.selY = Math.round(ny);
                        } else if (monScope.dragOp !== "anchor2") {
                            let l = monScope.origX;
                            let t = monScope.origY;
                            let r = monScope.origX + monScope.origW;
                            let b = monScope.origY + monScope.origH;
                            const op = monScope.dragOp;
                            if (op.indexOf("w") !== -1) l = mx;
                            if (op.indexOf("e") !== -1) r = mx;
                            if (op.indexOf("n") !== -1) t = my;
                            if (op.indexOf("s") !== -1) b = my;

                            let nx0 = Math.round(Math.min(l, r));
                            let ny0 = Math.round(Math.min(t, b));
                            let nx1 = Math.round(Math.max(l, r));
                            let ny1 = Math.round(Math.max(t, b));
                            if (nx1 - nx0 < 16) {
                                if (op.indexOf("w") !== -1 && r >= 16) nx0 = Math.max(0, nx1 - 16);
                                else nx1 = Math.min(snipWin.width, nx0 + 16);
                            }
                            if (ny1 - ny0 < 16) {
                                if (op.indexOf("n") !== -1 && b >= 16) ny0 = Math.max(0, ny1 - 16);
                                else ny1 = Math.min(snipWin.height, ny0 + 16);
                            }
                            root.selX = nx0;
                            root.selY = ny0;
                            root.selW = Math.max(16, nx1 - nx0);
                            root.selH = Math.max(16, ny1 - ny0);
                        }
                    }

                    onReleased: mouse => {
                        if (mouse.button !== Qt.LeftButton) {
                            monScope.dragOp = "";
                            return;
                        }
                        const op = monScope.dragOp;
                        monScope.dragOp = "";

                        if (op === "anchor2") {
                            const mx = Math.max(0, Math.min(snipWin.width, mouse.x));
                            const my = Math.max(0, Math.min(snipWin.height, mouse.y));
                            const x0 = Math.round(Math.min(root.anchorX, mx));
                            const y0 = Math.round(Math.min(root.anchorY, my));
                            const w = Math.round(Math.abs(mx - root.anchorX));
                            const h = Math.round(Math.abs(my - root.anchorY));
                            if (w >= 16 && h >= 16) {
                                root.selX = x0;
                                root.selY = y0;
                                root.selW = w;
                                root.selH = h;
                                root.selWindowTitle = "";
                                root.selWindowApp = "";
                                root.hasAnchor = false;
                                root.hasSelection = true;
                            } else {
                                root.showHint("Move pointer to the opposite corner and tap again");
                            }
                            return;
                        }

                        if (op === "new") {
                            if (!monScope.movedBeyond) {
                                root.clearSelection();
                                root.hasAnchor = true;
                                root.anchorScreenName = monScope.monName;
                                root.anchorX = Math.max(0, Math.min(snipWin.width, Math.round(monScope.pressX)));
                                root.anchorY = Math.max(0, Math.min(snipWin.height, Math.round(monScope.pressY)));
                            } else {
                                root.selW = Math.max(16, root.selW);
                                root.selH = Math.max(16, root.selH);
                                if (root.selX + root.selW > snipWin.width)
                                    root.selX = Math.max(0, snipWin.width - root.selW);
                                if (root.selY + root.selH > snipWin.height)
                                    root.selY = Math.max(0, snipWin.height - root.selH);
                            }
                        }
                    }
                }

                // 4. Selection Frame + Rule-of-Thirds + 8 Visual Resize Handles
                Rectangle {
                    id: selFrame
                    visible: snipWin.hasDisplayRect && snipWin.dispW >= 2 && snipWin.dispH >= 2
                    opacity: snipWin.visualOpacity
                    x: snipWin.dispX
                    y: snipWin.dispY
                    width: snipWin.dispW
                    height: snipWin.dispH
                    color: snipWin.showingWindowHover ? Theme.withAlpha(root.activeAccent, 0.08) : "transparent"
                    border.width: 2
                    border.color: root.activeAccent

                    Behavior on x { enabled: snipWin.showingWindowHover && !Theme.reducedMotion && monScope.dragOp.length === 0; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on y { enabled: snipWin.showingWindowHover && !Theme.reducedMotion && monScope.dragOp.length === 0; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on width { enabled: snipWin.showingWindowHover && !Theme.reducedMotion && monScope.dragOp.length === 0; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on height { enabled: snipWin.showingWindowHover && !Theme.reducedMotion && monScope.dragOp.length === 0; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    // Subtle rule-of-thirds guides ONLY while actively dragging/resizing
                    readonly property bool showThirds: monScope.dragOp.length > 0 && monScope.dragOp !== "anchor2"
                    Rectangle { visible: selFrame.showThirds; x: Math.round(parent.width / 3); y: 2; width: 1; height: Math.max(0, parent.height - 4); color: Theme.withAlpha("#ffffff", 0.24) }
                    Rectangle { visible: selFrame.showThirds; x: Math.round(parent.width * 2 / 3); y: 2; width: 1; height: Math.max(0, parent.height - 4); color: Theme.withAlpha("#ffffff", 0.24) }
                    Rectangle { visible: selFrame.showThirds; x: 2; y: Math.round(parent.height / 3); width: Math.max(0, parent.width - 4); height: 1; color: Theme.withAlpha("#ffffff", 0.24) }
                    Rectangle { visible: selFrame.showThirds; x: 2; y: Math.round(parent.height * 2 / 3); width: Math.max(0, parent.width - 4); height: 1; color: Theme.withAlpha("#ffffff", 0.24) }

                    // 8 Corner & Edge Handles (shown when selection is locked in Area or Window mode)
                    Repeater {
                        model: snipWin.showingLocked ? [
                            { rx: 0.0, ry: 0.0, w: 12, h: 12 },
                            { rx: 0.5, ry: 0.0, w: 18, h: 7  },
                            { rx: 1.0, ry: 0.0, w: 12, h: 12 },
                            { rx: 0.0, ry: 0.5, w: 7,  h: 18 },
                            { rx: 1.0, ry: 0.5, w: 7,  h: 18 },
                            { rx: 0.0, ry: 1.0, w: 12, h: 12 },
                            { rx: 0.5, ry: 1.0, w: 18, h: 7  },
                            { rx: 1.0, ry: 1.0, w: 12, h: 12 }
                        ] : []

                        delegate: Rectangle {
                            required property var modelData
                            x: Math.round(selFrame.width * modelData.rx - modelData.w * 0.5)
                            y: Math.round(selFrame.height * modelData.ry - modelData.h * 0.5)
                            width: modelData.w
                            height: modelData.h
                            radius: Theme.r(6)
                            color: root.activeAccent
                            border.width: 1.5
                            border.color: Theme.m3SurfaceLowest
                        }
                    }
                }

                // 5. Two-Tap Anchor Pin
                Item {
                    id: anchorPin
                    visible: root.hasAnchor && root.anchorScreenName === monScope.monName
                    opacity: snipWin.visualOpacity
                    x: root.anchorX - 10
                    y: root.anchorY - 10
                    width: 20
                    height: 20

                    Rectangle {
                        id: anchorHalo
                        anchors.centerIn: parent
                        width: 16
                        height: 16
                        radius: 8
                        color: Theme.withAlpha(root.activeAccent, 0.25)
                        border.width: 2
                        border.color: root.activeAccent
                        scale: 1.0
                        opacity: 0.95

                        SequentialAnimation {
                            running: anchorPin.visible && !Theme.reducedMotion
                            loops: Animation.Infinite
                            ParallelAnimation {
                                NumberAnimation { target: anchorHalo; property: "scale"; from: 1.0; to: 1.25; duration: 750; easing.type: Easing.InOutQuad }
                                NumberAnimation { target: anchorHalo; property: "opacity"; from: 0.95; to: 0.55; duration: 750; easing.type: Easing.InOutQuad }
                            }
                            ParallelAnimation {
                                NumberAnimation { target: anchorHalo; property: "scale"; from: 1.25; to: 1.0; duration: 750; easing.type: Easing.InOutQuad }
                                NumberAnimation { target: anchorHalo; property: "opacity"; from: 0.55; to: 0.95; duration: 750; easing.type: Easing.InOutQuad }
                            }
                        }
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 5
                        height: 5
                        radius: 2.5
                        color: Theme.m3SurfaceLowest
                    }
                }

                // 6. Live Dimensions & Target Info Badge
                Rectangle {
                    id: dimBadge
                    visible: snipWin.hasDisplayRect && snipWin.dispW >= 4 && snipWin.dispH >= 4
                    opacity: snipWin.visualOpacity
                    readonly property int shownW: {
                        const raw = Math.round(snipWin.dispW);
                        if (root.captureKind === "video") {
                            const even = raw - (raw % 2);
                            return Math.max(16, even);
                        }
                        return raw;
                    }
                    readonly property int shownH: {
                        const raw = Math.round(snipWin.dispH);
                        if (root.captureKind === "video") {
                            const even = raw - (raw % 2);
                            return Math.max(16, even);
                        }
                        return raw;
                    }
                    readonly property string winTag: {
                        if (snipWin.showingWindowHover && monScope.hoveredWin)
                            return String(monScope.hoveredWin.appid || monScope.hoveredWin.title || "");
                        if (snipWin.showingLocked && root.selWindowApp.length > 0)
                            return root.selWindowApp;
                        return "";
                    }

                    function aspectLabel(w: int, h: int): string {
                        if (w < 16 || h < 16)
                            return "";
                        let a = w;
                        let b = h;
                        while (b !== 0) {
                            const t = a % b;
                            a = b;
                            b = t;
                        }
                        const rw = Math.round(w / Math.max(1, a));
                        const rh = Math.round(h / Math.max(1, a));
                        if (rw <= 32 && rh <= 32)
                            return " (" + rw + ":" + rh + ")";
                        return "";
                    }

                    x: Math.max(8, Math.min(snipWin.width - width - 8, snipWin.dispX))
                    y: snipWin.dispY >= 36 ? (snipWin.dispY - height - 8) : (snipWin.dispY + 8)
                    width: Math.min(snipWin.width - 16, dimRow.implicitWidth + 18)
                    height: 26
                    radius: Theme.r(13)
                    color: Theme.m3PanelBg
                    border.width: 1
                    border.color: Theme.m3Line

                    RowLayout {
                        id: dimRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            text: dimBadge.shownW + " × " + dimBadge.shownH
                                + dimBadge.aspectLabel(dimBadge.shownW, dimBadge.shownH)
                                + (root.captureKind === "video" ? (" · " + root.videoFps + "fps") : "")
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: root.activeAccent
                        }

                        Text {
                            visible: dimBadge.winTag.length > 0
                            Layout.maximumWidth: 200
                            elide: Text.ElideRight
                            text: "· " + dimBadge.winTag
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                            color: Theme.m3Ink
                        }
                    }
                }

                // 7. Inline Quick Action Bar (next to locked selection when space permits)
                Rectangle {
                    id: microBar
                    readonly property bool barShown: snipWin.showingLocked && !monScope.dragOp.length && snipWin.dispW >= 40 && snipWin.dispH >= 20
                    opacity: barShown ? snipWin.visualOpacity : 0.0
                    visible: opacity > 0.01
                    x: Math.max(10, Math.min(snipWin.width - width - 10, snipWin.dispX + snipWin.dispW - width))
                    y: {
                        const belowY = snipWin.dispY + snipWin.dispH + 8;
                        const dockTop = dockPanel.y;
                        const dockBot = dockPanel.y + dockPanel.height;
                        if (belowY + height + 6 <= snipWin.height && !(dockPanel.visible && belowY + height > dockTop - 6 && belowY < dockBot + 6))
                            return belowY;
                        const aboveY = snipWin.dispY - height - 8;
                        if (aboveY >= 8 && !(dockPanel.visible && aboveY + height > dockTop - 6 && aboveY < dockBot + 6))
                            return aboveY;
                        return Math.max(8, Math.min(snipWin.height - height - 8, snipWin.dispY + snipWin.dispH - height - 8));
                    }
                    width: microRow.implicitWidth + 12
                    height: 34
                    radius: Theme.r(17)
                    color: Theme.m3PanelBg
                    border.width: 1
                    border.color: Theme.m3Line

                    Behavior on opacity { enabled: !Theme.reducedMotion && (microBar.barShown || root._canceling); NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    // Absorb clicks so canvasMouse beneath does not get them
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                    }

                    RowLayout {
                        id: microRow
                        anchors.centerIn: parent
                        spacing: 4

                        Rectangle {
                            visible: root.captureKind === "photo"
                            implicitHeight: 24
                            implicitWidth: mcCpRow.implicitWidth + 12
                            radius: Theme.r(mcCpMouse.pressed ? 8 : 12)
                            color: mcCpMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                            scale: mcCpMouse.pressed ? 0.94 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            RowLayout {
                                id: mcCpRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text { text: "󰆏"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.m3Ink }
                                Text { text: "Copy"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.DemiBold; color: Theme.m3Ink }
                            }

                            MouseArea {
                                id: mcCpMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.beginExecute("copy")
                            }
                        }

                        Rectangle {
                            visible: root.captureKind === "photo" && (DeviceCaps.hasSatty || DeviceCaps.hasSwappy)
                            implicitHeight: 24
                            implicitWidth: mcEdRow.implicitWidth + 12
                            radius: Theme.r(mcEdMouse.pressed ? 8 : 12)
                            color: mcEdMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                            scale: mcEdMouse.pressed ? 0.94 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            RowLayout {
                                id: mcEdRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text { text: "󰏫"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.m3Ink }
                                Text { text: "Edit"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.DemiBold; color: Theme.m3Ink }
                            }

                            MouseArea {
                                id: mcEdMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.beginExecute("edit")
                            }
                        }

                        Rectangle {
                            visible: root.selectMode === "window"
                            implicitHeight: 24
                            implicitWidth: mcAdjRow.implicitWidth + 12
                            radius: Theme.r(mcAdjMouse.pressed ? 8 : 12)
                            color: mcAdjMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                            scale: mcAdjMouse.pressed ? 0.94 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            RowLayout {
                                id: mcAdjRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text { text: "󰩭"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.m3Ink }
                                Text { text: "Adjust"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.DemiBold; color: Theme.m3Ink }
                            }

                            MouseArea {
                                id: mcAdjMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectMode = "area"
                            }
                        }

                        Rectangle {
                            implicitHeight: 24
                            implicitWidth: mcGoRow.implicitWidth + 14
                            radius: Theme.r(mcGoMouse.pressed ? 8 : 12)
                            color: root.activeAccent
                            scale: mcGoMouse.pressed ? 0.94 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            RowLayout {
                                id: mcGoRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    text: root.captureKind === "video" ? "󰑊" : "󰄀"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(11)
                                    color: root.activeOnAccent
                                }
                                Text {
                                    text: root.captureKind === "video" ? "Record" : "Save"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Bold
                                    color: root.activeOnAccent
                                }
                            }

                            MouseArea {
                                id: mcGoMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.beginExecute("save")
                            }
                        }

                        Rectangle {
                            implicitWidth: 24
                            implicitHeight: 24
                            radius: Theme.r(mcClrMouse.pressed ? 8 : 12)
                            color: mcClrMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                            scale: mcClrMouse.pressed ? 0.92 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(11)
                                color: mcClrMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                            }

                            MouseArea {
                                id: mcClrMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.clearSelection()
                            }
                        }
                    }
                }

                // 8. 4x Live Pixel Magnifier Loupe (Area mode + Frozen screen)
                Item {
                    id: loupeBox
                    readonly property bool loupeShown: root.selectMode === "area"
                        && monScope.showFreeze
                        && freezeImg.status === Image.Ready
                        && monScope.pointerInside
                        && !snipWin.dockHovering
                        && !snipWin.microHovering
                        && !snipWin.guideHovering
                        && monScope.dragOp !== "move"
                    opacity: loupeShown ? snipWin.visualOpacity : 0.0
                    visible: opacity > 0.01

                    Behavior on opacity { enabled: !Theme.reducedMotion && (loupeBox.loupeShown || root._canceling); NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    width: 108
                    height: 126
                    x: (monScope.hoverX + 22 + width > snipWin.width - 10)
                        ? Math.max(10, monScope.hoverX - 22 - width)
                        : (monScope.hoverX + 22)
                    y: (monScope.hoverY + 22 + height > snipWin.height - 10)
                        ? Math.max(10, monScope.hoverY - 22 - height)
                        : (monScope.hoverY + 22)

                    Rectangle {
                        id: loupeFrame
                        width: 108
                        height: 108
                        radius: Theme.r(16)
                        color: Theme.m3SurfaceLowest
                        border.width: 2
                        border.color: root.activeAccent
                        clip: true

                        Image {
                            source: freezeImg.source
                            smooth: false
                            cache: false
                            width: snipWin.width * 4
                            height: snipWin.height * 4
                            x: 54 - monScope.hoverX * 4
                            y: 54 - monScope.hoverY * 4
                        }

                        Rectangle { x: 0; y: 54; width: 108; height: 1; color: Theme.withAlpha(root.activeAccent, 0.55) }
                        Rectangle { x: 54; y: 0; width: 1; height: 108; color: Theme.withAlpha(root.activeAccent, 0.55) }
                        Rectangle {
                            anchors.centerIn: parent
                            width: 6
                            height: 6
                            color: "transparent"
                            border.width: 1
                            border.color: "#ffffff"
                        }
                    }

                    Rectangle {
                        anchors.top: loupeFrame.bottom
                        anchors.topMargin: 3
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: coordTxt.implicitWidth + 12
                        height: 18
                        radius: Theme.r(9)
                        color: Theme.m3PanelBg
                        border.width: 1
                        border.color: Theme.m3Line

                        Text {
                            id: coordTxt
                            anchors.centerIn: parent
                            text: Math.round(monScope.hoverX) + ", " + Math.round(monScope.hoverY)
                            font.family: Theme.monoFont
                            font.pixelSize: Theme.fs(8)
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }
                    }
                }

                // 9. Guidance / Hint / Missing Recorder Pill above or below Dock
                readonly property bool dockAtTop: root.hasSelection
                    && root.activeScreenName === monScope.monName
                    && (root.selY + root.selH) > (snipWin.height - 104)
                    && root.selY > 96

                Rectangle {
                    id: guidePill
                    readonly property bool guideShown: monScope.isDockScreen && (
                        root.hintText.length > 0
                        || (root.captureKind === "video" && !DeviceCaps.hasRecorder)
                        || root.hasAnchor
                        || !root.hasSelection
                    )
                    opacity: guideShown ? snipWin.visualOpacity : 0.0
                    visible: opacity > 0.01
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: snipWin.dockAtTop ? (dockPanel.y + dockPanel.height + 10) : (dockPanel.y - height - 10)
                    width: Math.min(snipWin.width - 32, guideRow.implicitWidth + 24)
                    height: Math.max(32, guideRow.implicitHeight + 10)
                    radius: Theme.r(Math.round(height / 2))
                    color: (root.captureKind === "video" && !DeviceCaps.hasRecorder)
                        ? Theme.m3ErrorContainer
                        : Theme.m3PanelBg
                    border.width: 1
                    border.color: (root.captureKind === "video" && !DeviceCaps.hasRecorder)
                        ? Theme.withAlpha(Theme.m3Error, 0.45)
                        : Theme.m3Line

                    Behavior on opacity { enabled: !Theme.reducedMotion && (guidePill.guideShown || root._canceling); NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                    }

                    RowLayout {
                        id: guideRow
                        anchors.centerIn: parent
                        spacing: 8

                        Text {
                            readonly property string autoMsg: {
                                if (root.hintText.length > 0)
                                    return root.hintText;
                                if (root.captureKind === "video" && !DeviceCaps.hasRecorder)
                                    return "No recorder found (install wf-recorder, wl-screenrec, or gpu-screen-recorder)";
                                if (root.hasAnchor)
                                    return "Tap opposite corner to lock area · Right-click or Esc to clear";
                                if (root.selectMode === "window")
                                    return "Hover and click a window to select · Double-click to capture";
                                if (root.selectMode === "screen")
                                    return "Click monitor or press Enter to capture full screen";
                                return "Drag to select, or tap Corner 1 then Corner 2 · Right-click or Esc to cancel";
                            }
                            text: autoMsg
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                            color: (root.captureKind === "video" && !DeviceCaps.hasRecorder)
                                ? Theme.m3OnErrorContainer
                                : Theme.m3Ink
                        }

                        M3Btn {
                            visible: root.captureKind === "video" && !DeviceCaps.hasRecorder
                            text: "Open Store"
                            icon: "󰏗"
                            compact: true
                            primary: true
                            onClicked: {
                                root.cancelSnip();
                                root.openStoreRequested();
                            }
                        }
                    }
                }

                // 10. Floating Control Dock
                Rectangle {
                    id: dockPanel
                    visible: monScope.isDockScreen
                    opacity: snipWin.visualOpacity
                    readonly property real idealW: {
                        const gap = 6;
                        let total = kindPillBox.implicitWidth + gap + modePillBox.implicitWidth + gap + dlyBox.implicitWidth;
                        if (frzBox.visible) total += gap + frzBox.implicitWidth;
                        if (audBox.visible) total += gap + audBox.implicitWidth;
                        if (fpsBox.visible) total += gap + fpsBox.implicitWidth;
                        if (copyBtn.visible) total += gap + copyBtn.implicitWidth;
                        if (editBtn.visible) total += gap + editBtn.implicitWidth;
                        total += gap + goBtn.implicitWidth + gap + studioBtn.implicitWidth + gap + cancelBtn.implicitWidth;
                        return total;
                    }
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: snipWin.visualShown
                        ? (snipWin.dockAtTop ? 20 : (snipWin.height - height - 22))
                        : (snipWin.dockAtTop ? -height : snipWin.height)
                    width: Math.min(snipWin.width - 28, dockFlow.width + 22)
                    height: dockFlow.implicitHeight + 16
                    radius: Theme.r(24)
                    color: Theme.m3PanelBg
                    border.width: 1
                    border.color: Theme.m3Line

                    Behavior on y { enabled: !Theme.reducedMotion && (snipWin.visualShown || root._canceling); NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                    }

                    Flow {
                        id: dockFlow
                        anchors.centerIn: parent
                        width: Math.min(dockPanel.idealW, Math.max(280, snipWin.width - 50))
                        spacing: 6

                        // Photo | Video Switcher
                        Rectangle {
                            id: kindPillBox
                            height: 36
                            implicitWidth: kindRow.implicitWidth + 8
                            width: implicitWidth
                            radius: Theme.r(18)
                            color: Theme.m3SurfaceC

                            Row {
                                id: kindRow
                                anchors.centerIn: parent
                                spacing: 3

                                Repeater {
                                    model: [
                                        { id: "photo", icon: "󰹑", label: "Photo" },
                                        { id: "video", icon: "󰑊", label: "Video" }
                                    ]

                                    delegate: Rectangle {
                                        id: kindPill
                                        required property var modelData
                                        readonly property bool active: root.captureKind === modelData.id
                                        height: 28
                                        width: kRow.implicitWidth + 16
                                        radius: Theme.r(kindPill.active ? 10 : 14)
                                        color: active
                                            ? (modelData.id === "video" ? Theme.m3Error : Theme.m3Primary)
                                            : (kMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                                        scale: kMouse.pressed ? 0.95 : 1.0

                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                        Row {
                                            id: kRow
                                            anchors.centerIn: parent
                                            spacing: 5
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: kindPill.modelData.icon
                                                font.family: Theme.iconFont
                                                font.pixelSize: Theme.fs(12)
                                                color: kindPill.active
                                                    ? (kindPill.modelData.id === "video" ? Theme.m3OnError : Theme.m3OnPrimary)
                                                    : (kindPill.modelData.id === "video" ? Theme.m3Error : Theme.m3InkDim)
                                            }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: kindPill.modelData.label
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: kindPill.active ? Font.Bold : Font.Medium
                                                color: kindPill.active
                                                    ? (kindPill.modelData.id === "video" ? Theme.m3OnError : Theme.m3OnPrimary)
                                                    : Theme.m3Ink
                                            }
                                        }

                                        MouseArea {
                                            id: kMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.setCaptureKind(kindPill.modelData.id)
                                        }
                                    }
                                }
                            }
                        }

                        // Area | Window | Screen Target Switcher
                        Rectangle {
                            id: modePillBox
                            height: 36
                            implicitWidth: modeRow.implicitWidth + 8
                            width: implicitWidth
                            radius: Theme.r(18)
                            color: Theme.m3SurfaceC

                            Row {
                                id: modeRow
                                anchors.centerIn: parent
                                spacing: 3

                                Repeater {
                                    model: [
                                        { id: "area",   icon: "󰩭", label: "Area" },
                                        { id: "window", icon: "󰖯", label: "Window" },
                                        { id: "screen", icon: "󰍹", label: "Screen" }
                                    ]

                                    delegate: Rectangle {
                                        id: modePill
                                        required property var modelData
                                        readonly property bool active: root.selectMode === modelData.id
                                        height: 28
                                        width: mRow.implicitWidth + 14
                                        radius: Theme.r(modePill.active ? 10 : 14)
                                        color: active
                                            ? Theme.m3SecondaryContainer
                                            : (mMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                                        scale: mMouse.pressed ? 0.95 : 1.0

                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                        Row {
                                            id: mRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modePill.modelData.icon
                                                font.family: Theme.iconFont
                                                font.pixelSize: Theme.fs(12)
                                                color: modePill.active ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                                            }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: modePill.modelData.label
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: modePill.active ? Font.Bold : Font.Medium
                                                color: modePill.active ? Theme.m3OnSecondaryContainer : Theme.m3Ink
                                            }
                                        }

                                        MouseArea {
                                            id: mMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.setSelectMode(modePill.modelData.id)
                                        }
                                    }
                                }
                            }
                        }

                        // Photo Options: Freeze toggle
                        Rectangle {
                            id: frzBox
                            visible: root.captureKind === "photo" && Object.keys(root.freezePaths).length > 0
                            height: 36
                            implicitWidth: frzRow.implicitWidth + 18
                            width: implicitWidth
                            radius: Theme.r(frzMouse.pressed ? 11 : 18)
                            color: root.freezeScreen
                                ? Theme.m3PrimaryContainer
                                : (frzMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)
                            scale: frzMouse.pressed ? 0.95 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Row {
                                id: frzRow
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰋁"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(12)
                                    color: root.freezeScreen ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.freezeScreen ? "Frozen" : "Live"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                    color: root.freezeScreen ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                                }
                            }

                            MouseArea {
                                id: frzMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.freezeScreen = !root.freezeScreen
                            }
                        }

                        // Video Options: Audio + FPS
                        Rectangle {
                            id: audBox
                            visible: root.captureKind === "video"
                            height: 36
                            implicitWidth: audRow.implicitWidth + 18
                            width: implicitWidth
                            radius: Theme.r(audMouse.pressed ? 11 : 18)
                            color: root.audioMode !== "off"
                                ? Theme.m3PrimaryContainer
                                : (audMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)
                            scale: audMouse.pressed ? 0.95 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Row {
                                id: audRow
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.audioMode === "mic" ? "󰍬" : (root.audioMode === "system" ? "󰕾" : "󰖁")
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(12)
                                    color: root.audioMode !== "off" ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.audioMode === "mic" ? "Mic" : (root.audioMode === "system" ? "System" : "Muted")
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                    color: root.audioMode !== "off" ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                                }
                            }

                            MouseArea {
                                id: audMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.cycleAudio()
                            }
                        }

                        Rectangle {
                            id: fpsBox
                            visible: root.captureKind === "video"
                            height: 36
                            implicitWidth: fpsTxt.implicitWidth + 16
                            width: implicitWidth
                            radius: Theme.r(fpsMouse.pressed ? 11 : 18)
                            color: fpsMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                            scale: fpsMouse.pressed ? 0.95 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: fpsTxt
                                anchors.centerIn: parent
                                text: root.videoFps + "fps"
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: Theme.m3Ink
                            }

                            MouseArea {
                                id: fpsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleFps()
                            }
                        }

                        // Delay Chip
                        Rectangle {
                            id: dlyBox
                            height: 36
                            implicitWidth: dlyChipTxt.implicitWidth + 16
                            width: implicitWidth
                            radius: Theme.r(dlyChipMouse.pressed ? 11 : 18)
                            color: root.delaySec > 0
                                ? Theme.m3SecondaryContainer
                                : (dlyChipMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)
                            scale: dlyChipMouse.pressed ? 0.95 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: dlyChipTxt
                                anchors.centerIn: parent
                                text: root.delaySec + "s"
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: root.delaySec > 0 ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                            }

                            MouseArea {
                                id: dlyChipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.cycleDelay()
                            }
                        }

                        // Photo Copy-Only Button
                        M3Btn {
                            id: copyBtn
                            visible: root.captureKind === "photo"
                            implicitHeight: 36
                            compact: true
                            variant: "tonal"
                            icon: "󰆏"
                            text: "Copy"
                            onClicked: root.beginExecute("copy")
                        }

                        // Photo Edit Button (when satty/swappy available)
                        M3Btn {
                            id: editBtn
                            visible: root.captureKind === "photo" && (DeviceCaps.hasSatty || DeviceCaps.hasSwappy)
                            implicitHeight: 36
                            compact: true
                            variant: "tonal"
                            icon: "󰏫"
                            text: "Edit"
                            onClicked: root.beginExecute("edit")
                        }

                        // Primary Capture / Record Action
                        Rectangle {
                            id: goBtn
                            readonly property bool canExecute: root.captureKind === "photo" || DeviceCaps.hasRecorder
                            implicitHeight: 36
                            implicitWidth: goRow.implicitWidth + 24
                            radius: Theme.r(goMouse.pressed ? 11 : 18)
                            opacity: canExecute ? 1.0 : 0.45
                            scale: goMouse.pressed ? 0.95 : 1.0
                            color: root.captureKind === "video"
                                ? (goMouse.containsMouse ? Qt.lighter(Theme.m3Error, 1.06) : Theme.m3Error)
                                : (goMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary)

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Row {
                                id: goRow
                                anchors.centerIn: parent
                                spacing: 6
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.captureKind === "video" ? "󰑊" : "󰄀"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(13)
                                    color: root.activeOnAccent
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.captureKind === "video" ? "Record" : "Capture"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Bold
                                    color: root.activeOnAccent
                                }
                            }

                            MouseArea {
                                id: goMouse
                                anchors.fill: parent
                                enabled: goBtn.canExecute
                                hoverEnabled: true
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.beginExecute("save")
                            }
                        }

                        // Studio Jump Button
                        M3Btn {
                            id: studioBtn
                            implicitHeight: 36
                            compact: true
                            variant: "outlined"
                            icon: "󰋩"
                            text: "Studio"
                            onClicked: {
                                root.cancelSnip();
                                root.openCaptureHubRequested();
                            }
                        }

                        // Cancel Button (muted soft rose danger variant)
                        M3Btn {
                            id: cancelBtn
                            implicitHeight: 36
                            compact: true
                            variant: "danger"
                            icon: "󰅖"
                            text: "Cancel"
                            onClicked: root.cancelSnip()
                        }
                    }
                }
            }
        }
    }

    // --- Visual Countdown HUD (outside capture area, hides cleanly before capture) ---
    PanelWindow {
        id: countdownHud
        screen: root.screenObjByName(root.activeScreenName)
        visible: root.isOpen && root.countingDown
        color: "transparent"
        anchors {
            top: true
        }
        margins {
            top: 24
        }
        exclusiveZone: 0
        exclusionMode: ExclusionMode.Ignore
        implicitWidth: Math.max(220, cntRow.implicitWidth + 36)
        implicitHeight: 46
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-snip"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            radius: Theme.r(23)
            color: Theme.m3PanelBg
            border.width: 1
            border.color: root.activeAccent

            RowLayout {
                id: cntRow
                anchors.centerIn: parent
                spacing: 10

                Text {
                    text: root.captureKind === "video" ? "󰑊" : "󰄀"
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(15)
                    color: root.activeAccent
                }

                Text {
                    id: cntText
                    text: (root.captureKind === "video" ? "Recording in " : "Capturing in ") + root.countdownLeft + "s"
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Bold
                    color: Theme.m3Ink

                    SequentialAnimation {
                        id: cntPopAnim
                        NumberAnimation { target: cntText; property: "scale"; from: 1.0; to: 1.16; duration: Math.max(40, Math.round(Theme.animFast * 0.65)); easing.type: Easing.OutCubic }
                        NumberAnimation { target: cntText; property: "scale"; from: 1.16; to: 1.0; duration: Theme.animFast; easing.type: Theme.m3Springy; easing.overshoot: 1.3 }
                    }

                    Connections {
                        target: root
                        function onCountdownLeftChanged() {
                            if (root.countingDown && !Theme.reducedMotion)
                                cntPopAnim.restart();
                            else
                                cntText.scale = 1.0;
                        }
                    }
                }

                M3Btn {
                    text: "Cancel"
                    variant: "danger"
                    compact: true
                    onClicked: root.cancelSnip()
                }
            }
        }
    }
}
