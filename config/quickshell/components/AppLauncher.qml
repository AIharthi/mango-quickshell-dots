pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import ".."
import "../m3"

ColumnLayout {
    id: root

    property bool active: false
    property string initialMode: "apps"
    property string activeMode: "apps"        // "apps" | "clip" | "snippets" | "calc" | "cmds" | "emoji" | "windows"
    property int selectedIndex: 0
    property string query: ""
    property var clipboardItems: []
    property bool clipboardLoading: false
    property var snippetItems: []
    property bool snippetsLoading: false
    property string snippetsError: ""
    property bool composerOpen: false
    property bool _composerClipboardMode: false
    property int editingSnippetId: 0
    property string composerTitle: ""
    property string composerTag: "shell"
    property string composerBody: ""
    property int composerSeq: 0
    property bool _pendingFocusComposer: false
    property string clipFilter: "all"        // "all" | "pinned" | "text" | "images"
    property int expandedClipId: 0
    property bool confirmClearClip: false
    property string snippetTagFilter: ""
    property string emojiCat: "all"          // "all" | "faces" | "hands" | "tech" | "objects" | "nerd"
    property var contextAppEntry: null
    property string hoveredEmojiName: ""
    property var calcHistory: []
    property var windowClients: []
    property bool windowsLoading: false
    property int moveTagWindowId: 0

    // Lazy view warm flags (secondary modes stay uncompiled until first used, then stay warm)
    property bool _loadedClip: false
    property bool _loadedSnippets: false
    property bool _loadedCalc: false
    property bool _loadedCmds: false
    property bool _loadedEmoji: false
    property bool _loadedWindows: false
    property bool _deferNextModeRefresh: false

    function _syncLoadedMode(m: string): void {
        if (m === "clip") root._loadedClip = true;
        else if (m === "snippets") root._loadedSnippets = true;
        else if (m === "calc") root._loadedCalc = true;
        else if (m === "cmds") root._loadedCmds = true;
        else if (m === "emoji") root._loadedEmoji = true;
        else if (m === "windows") root._loadedWindows = true;
    }

    signal searchFocusChanged(bool focused)
    signal closeRequested()
    signal openSettingsRequested(string page)
    signal openFilesRequested(string path)
    signal openKeybindsRequested()
    signal openCaptureHubRequested()
    signal openStoreRequested()

    spacing: 8

    readonly property string effectiveMode: {
        const raw = root.query || "";
        const trimmed = raw.replace(/^\s+/, "");
        if (trimmed.startsWith("="))
            return "calc";
        if (trimmed.startsWith(">"))
            return "cmds";
        if (trimmed.startsWith(":"))
            return "emoji";
        if (trimmed.startsWith(";"))
            return "snippets";
        if (trimmed.startsWith("@"))
            return "windows";
        if (trimmed.toLowerCase().startsWith("cb "))
            return "clip";
        if (root.activeMode === "apps" && isQuickCalcOrConvert(trimmed))
            return "calc";
        return root.activeMode;
    }

    readonly property string cleanQuery: {
        const trimmed = (root.query || "").replace(/^\s+/, "");
        if (trimmed.startsWith("=") || trimmed.startsWith(">") || trimmed.startsWith(":") || trimmed.startsWith(";") || trimmed.startsWith("@"))
            return trimmed.slice(1).trim();
        if (trimmed.toLowerCase().startsWith("cb "))
            return trimmed.slice(3).trim();
        return trimmed.trim();
    }

    function isQuickCalcOrConvert(s: string): bool {
        if (!s || s.length === 0 || s.length > 160)
            return false;
        if (/^(?:now|epoch|uuid|pass(?:word)?(?:\s+\d+)?|time(?:\s+\S.*)?|b64\s+.+|unb64\s+.+|url\s+.+|unurl\s+.+|\d{10}|\d{13}|\d{4}-\d{2}-\d{2}(?:\s+\d{1,2}:\d{2}(?::\d{2})?)?)$/i.test(s))
            return true;
        if (/^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(s))
            return true;
        if (/^rgb\s*\(\s*\d{1,3}\s*,\s*\d{1,3}\s*,\s*\d{1,3}\s*\)$/i.test(s))
            return true;
        if (/^hsl\s*\([^)]+\)$/i.test(s))
            return true;
        if (/^contrast\s+\S+\s+\S+$/i.test(s))
            return true;
        if (/^[+-]?(?:\d+(?:\.\d+)?|\.\d+)\s*[a-zA-Z°/2]+\s+(?:to|in)\s+[a-zA-Z°/2]+$/i.test(s))
            return true;
        if (/^\d+(?:\.\d+)?%\s+of\s+/i.test(s))
            return true;
        if (/^[\d.~+\-*/%^()_eE\s!&|<>]+%$/.test(s) && /[+\-]/.test(s))
            return true;
        if (/^[(\d\-~]/.test(s) && !/^[a-zA-Z]/.test(s) && /[+\-*/%^!&|<>()]|!\s*$|^0[xbo]/i.test(s)) {
            const v = parseSafeMath(s);
            if (typeof v === "number" && isFinite(v) && !isNaN(v))
                return true;
        }
        return false;
    }

    function openInMode(modeName: string): void {
        const valid = (modeName === "clip" || modeName === "snippets" || modeName === "calc" || modeName === "cmds" || modeName === "emoji" || modeName === "windows")
            ? modeName
            : "apps";
        root._syncLoadedMode(valid);
        root._deferNextModeRefresh = true;
        root.activeMode = valid;
        root._deferNextModeRefresh = false;
        root.composerOpen = false;
        root.editingSnippetId = 0;
        root.contextAppEntry = null;
        root.confirmClearClip = false;
        root.moveTagWindowId = 0;
        searchInput.text = "";
        root.query = "";
        root.selectedIndex = 0;
        if (valid === "clip" || valid === "snippets" || valid === "windows")
            modeLoadDelayTimer.schedule(valid);
        Qt.callLater(ensureActiveModeChipVisible);
        if (root.active)
            focusTimer.restart();
    }

    onInitialModeChanged: {
        if (root.active)
            openInMode(root.initialMode);
    }

    onEffectiveModeChanged: {
        root._syncLoadedMode(root.effectiveMode);
        root.selectedIndex = 0;
        if (root.effectiveMode !== "snippets")
            root.composerOpen = false;
        if (root.effectiveMode !== "windows")
            root.moveTagWindowId = 0;
        if (root._deferNextModeRefresh)
            return;
        if (root.effectiveMode === "clip")
            refreshClipboard();
        else if (root.effectiveMode === "snippets")
            refreshSnippets();
        else if (root.effectiveMode === "windows")
            refreshWindows();
    }

    onActiveChanged: {
        if (active) {
            openInMode(root.initialMode || "apps");
        } else {
            modeLoadDelayTimer.stop();
            root.composerOpen = false;
            root.moveTagWindowId = 0;
            searchInput.focus = false;
        }
    }

    Component.onCompleted: {
        root._syncLoadedMode(root.effectiveMode);
        if (active)
            openInMode(root.initialMode || "apps");
    }

    // Stagger subprocess spawns slightly on mode entry so the open animation stays locked at full compositor FPS
    Timer {
        id: modeLoadDelayTimer
        property string pendingMode: ""
        interval: Theme.reducedMotion ? 10 : 120
        repeat: false
        function schedule(m: string): void {
            pendingMode = m;
            restart();
        }
        onTriggered: {
            if (!root.active)
                return;
            if (pendingMode === "clip" && root.effectiveMode === "clip")
                root.refreshClipboard();
            else if (pendingMode === "snippets" && root.effectiveMode === "snippets")
                root.refreshSnippets();
            else if (pendingMode === "windows" && root.effectiveMode === "windows")
                root.refreshWindows();
        }
    }

    Timer {
        id: focusTimer
        interval: 30
        repeat: false
        onTriggered: {
            if (root.active)
                searchInput.forceActiveFocus();
        }
    }

    function copyPlainText(txt: string): void {
        if (!txt || txt.length === 0)
            return;
        Quickshell.clipboardText = txt;
        if (DeviceCaps.hasClipboard) {
            Quickshell.execDetached([
                "sh", "-c", "printf '%s' \"$1\" | wl-copy -n --type text/plain", "_", txt
            ]);
        }
    }

    function refreshClipboard(): void {
        if (clipProc.running)
            return;
        root.clipboardLoading = true;
        clipProc.command = [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "clipboard", "list"];
        clipProc.running = true;
    }

    Timer {
        id: clipClearResetTimer
        interval: 3000
        repeat: false
        onTriggered: root.confirmClearClip = false
    }

    function runClipboardAction(action: string, itemId: int, keepOpen: bool): void {
        if (action === "copy") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "clipboard", "copy", String(itemId)]);
            if (!keepOpen)
                root.closeRequested();
            return;
        }
        if (clipProc.running)
            return;
        if (action === "clear") {
            root.confirmClearClip = false;
            clipClearResetTimer.stop();
            clipProc.command = [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "clipboard", "clear"];
        } else {
            clipProc.command = [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "clipboard", action, String(itemId)];
        }
        clipProc.running = true;
    }

    Process {
        id: clipProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.clipboardLoading = false;
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root.clipboardItems = [];
                    return;
                }
                try {
                    const parsed = JSON.parse(raw);
                    root.clipboardItems = Array.isArray(parsed) ? parsed : [];
                } catch (err) {
                    root.clipboardItems = [];
                }
            }
        }
        onExited: root.clipboardLoading = false
    }

    function refreshSnippets(): void {
        if (snippetsProc.running)
            return;
        root.snippetsLoading = true;
        root.snippetsError = "";
        snippetsProc.command = [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "snippets", "list"];
        snippetsProc.running = true;
    }

    function runSnippetAction(action: string, itemId: int, keepOpen: bool): void {
        if (action === "copy") {
            const cmd = keepOpen
                ? [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "snippets", "copy", String(itemId), "--raw"]
                : [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "snippets", "copy", String(itemId)];
            Quickshell.execDetached(cmd);
            if (!keepOpen)
                root.closeRequested();
            else
                refreshSnippets();
            return;
        }
        if (snippetsProc.running)
            return;
        root.snippetsLoading = true;
        root.snippetsError = "";
        snippetsProc.command = [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-backend", "snippets", action, String(itemId)];
        snippetsProc.running = true;
    }

    function saveComposerSnippet(): void {
        const title = root.composerTitle.trim();
        const tag = root.composerTag.trim().length > 0 ? root.composerTag.trim() : "general";
        const body = root.composerBody;
        if (title.length === 0) {
            root.snippetsError = "Snippet title is required";
            return;
        }
        if (!root._composerClipboardMode && body.trim().length === 0) {
            root.snippetsError = "Snippet text is required";
            return;
        }
        if (snippetsProc.running)
            return;
        root.snippetsLoading = true;
        root.snippetsError = "";
        if (root.editingSnippetId > 0) {
            snippetsProc.command = [
                "sh", "-c",
                "printf '%s' \"$5\" | \"$1\" aurora-backend snippets update \"$2\" \"$3\" \"$4\" --stdin",
                "_", Quickshell.shellPath("scripts/run-bin.sh"), String(root.editingSnippetId), title, tag, body
            ];
        } else if (root._composerClipboardMode) {
            snippetsProc.command = [
                Quickshell.shellPath("scripts/run-bin.sh"),
                "aurora-backend", "snippets", "add", title, tag, "--from-clipboard"
            ];
        } else {
            snippetsProc.command = [
                "sh", "-c",
                "printf '%s' \"$4\" | \"$1\" aurora-backend snippets add \"$2\" \"$3\" --stdin",
                "_", Quickshell.shellPath("scripts/run-bin.sh"), title, tag, body
            ];
        }
        snippetsProc.running = true;
    }

    function openSnippetComposer(fromClipboard: bool, initialBody: string, editItem: var): void {
        root._syncLoadedMode("snippets");
        root._composerClipboardMode = fromClipboard;
        root.snippetsError = "";
        if (editItem && Number(editItem.id || 0) > 0) {
            root.editingSnippetId = Number(editItem.id);
            root.composerTitle = String(editItem.title || "");
            root.composerTag = String(editItem.tag || "general");
            root.composerBody = String(editItem.body || "");
        } else {
            root.editingSnippetId = 0;
            root.composerTitle = "";
            root.composerTag = root.snippetTagFilter.length > 0 ? root.snippetTagFilter : "shell";
            root.composerBody = initialBody ? String(initialBody) : "";
        }
        root.composerSeq += 1;
        root.composerOpen = true;
        if (snippetsLoader.item) {
            snippetsLoader.item.syncFromRoot();
            snippetsLoader.item.focusTitle();
        } else {
            root._pendingFocusComposer = true;
        }
    }

    Process {
        id: snippetsProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.snippetsLoading = false;
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root.snippetsError = "Snippets backend returned empty response";
                    return;
                }
                try {
                    const parsed = JSON.parse(raw);
                    if (Array.isArray(parsed)) {
                        root.snippetsError = "";
                        root.snippetItems = parsed;
                        if (root.composerOpen) {
                            root.composerOpen = false;
                            root.editingSnippetId = 0;
                            searchInput.forceActiveFocus();
                        }
                    } else if (parsed && parsed.ok === false) {
                        root.snippetsError = String(parsed.error || "Snippet command failed");
                    }
                } catch (err) {
                    root.snippetsError = "Unable to parse snippets store";
                }
            }
        }
        onExited: (code) => {
            root.snippetsLoading = false;
            if (code !== 0 && root.snippetsError.length === 0)
                root.snippetsError = "Snippets backend exited with code " + code;
        }
    }

    // --- Live Window Jump Process & Model ---
    Timer {
        id: winRefreshDelayTimer
        interval: 90
        repeat: false
        onTriggered: root.refreshWindows()
    }

    Process {
        id: windowsProc
        command: ["mmsg", "get", "all-clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.windowsLoading = false;
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root.windowClients = [];
                    return;
                }
                try {
                    const parsed = JSON.parse(raw);
                    const arr = Array.isArray(parsed) ? parsed : (Array.isArray(parsed.clients) ? parsed.clients : []);
                    root.windowClients = arr;
                } catch (err) {
                    root.windowClients = [];
                }
            }
        }
        onExited: root.windowsLoading = false
    }

    function refreshWindows(): void {
        if (windowsProc.running)
            return;
        root.windowsLoading = true;
        windowsProc.running = true;
    }

    function focusWindowClient(c: var): void {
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

    function toggleWindowFloat(c: var): void {
        if (!c)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        Quickshell.execDetached(["mmsg", "dispatch", "togglefloating", "client," + cid]);
        winRefreshDelayTimer.restart();
    }

    function moveWindowToTag(c: var, tagNum: int): void {
        if (!c || tagNum < 1 || tagNum > 9)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        Quickshell.execDetached(["mmsg", "dispatch", "tag," + tagNum + ",0", "client," + cid]);
        root.moveTagWindowId = 0;
        winRefreshDelayTimer.restart();
    }

    function closeWindowClient(c: var): void {
        if (!c)
            return;
        const cid = parseInt(c.id, 10);
        if (isNaN(cid) || cid <= 0)
            return;
        Quickshell.execDetached(["mmsg", "dispatch", "killclient", "client," + cid]);
        winRefreshDelayTimer.restart();
    }

    readonly property var filteredWindows: {
        if (root.effectiveMode !== "windows")
            return [];
        const base = (root.windowClients || []).slice().sort((a, b) => {
            if (!!a.is_focused !== !!b.is_focused)
                return a.is_focused ? -1 : 1;
            const at = (Array.isArray(a.tags) && a.tags.length > 0) ? Number(a.tags[0]) : 99;
            const bt = (Array.isArray(b.tags) && b.tags.length > 0) ? Number(b.tags[0]) : 99;
            if (at !== bt) return at - bt;
            return String(a.appid || "").localeCompare(String(b.appid || ""));
        });
        const q = root.cleanQuery.toLowerCase();
        if (q.length === 0)
            return base;
        const scored = [];
        for (let i = 0; i < base.length; i++) {
            const c = base[i];
            const title = String(c.title || "").toLowerCase();
            const appid = String(c.appid || "").toLowerCase();
            const mon = String(c.monitor || "").toLowerCase();
            const tagsArr = Array.isArray(c.tags) ? c.tags : [];
            const tagStr = tagsArr.map(t => ("tag " + t + " " + ShellState.workspaceNameFor(Number(t))).toLowerCase()).join(" ");
            const hay = title + " " + appid + " " + mon + " " + tagStr;
            const s = Math.max(fuzzyScore(title, q) * 2, fuzzyScore(appid, q) * 2, fuzzyScore(hay, q));
            if (s > 0)
                scored.push({ c: c, score: s + (c.is_focused ? 20 : 0) });
        }
        scored.sort((a, b) => b.score - a.score);
        return scored.map(x => x.c);
    }

    function fuzzyScore(hay: string, needle: string): int {
        if (!needle || needle.length === 0)
            return 1;
        if (!hay || hay.length === 0)
            return 0;

        if (hay === needle)
            return 1000;
        if (hay.startsWith(needle))
            return 800 - hay.length;

        const idx = hay.indexOf(needle);
        if (idx !== -1)
            return 500 - idx;

        let qi = 0;
        let gaps = 0;
        for (let hi = 0; hi < hay.length && qi < needle.length; hi++) {
            if (hay[hi] === needle[qi])
                qi++;
            else if (qi > 0)
                gaps++;
        }
        return (qi === needle.length) ? Math.max(10, 250 - gaps) : 0;
    }

    // --- Apps Model (Backed by Persistent Warm LauncherIndex Singleton) ---
    readonly property var visibleApps: LauncherIndex.visibleApps

    readonly property var quickLaunchApps: {
        const list = root.visibleApps || [];
        if (list.length === 0)
            return [];
        const picked = [];
        const usedIds = {};
        const seenQuickIds = {};
        const addQuickEntry = entry => {
            if (!entry || picked.length >= 6)
                return;
            const eid = String(entry.id || entry.name || "").replace(/\.desktop$/i, "").toLowerCase().trim();
            const nkey = String(entry.name || "").toLowerCase().replace(/\s+/g, " ").trim();
            const key = eid + "|" + nkey;
            if (eid.length === 0 || usedIds[key] || seenQuickIds[nkey])
                return;
            usedIds[key] = true;
            seenQuickIds[nkey] = true;
            picked.push(entry);
        };

        const findByToken = tok => {
            const clean = String(tok || "").replace(/\.desktop$/i, "").toLowerCase().trim();
            if (clean.length === 0)
                return null;
            for (let i = 0; i < list.length; i++) {
                const it = list[i];
                const eid = String(it.entry.id || "").replace(/\.desktop$/i, "").toLowerCase();
                if (eid === clean || it.nameL === clean)
                    return it.entry;
            }
            for (let i = 0; i < list.length; i++) {
                const it = list[i];
                const eid = String(it.entry.id || "").replace(/\.desktop$/i, "").toLowerCase();
                if (eid.indexOf(clean) !== -1 || it.nameL.indexOf(clean) !== -1)
                    return it.entry;
            }
            return null;
        };

        const pinned = Array.isArray(ShellState.pinnedAppIds) ? ShellState.pinnedAppIds : [];
        for (let pn = 0; pn < pinned.length && picked.length < 6; pn++)
            addQuickEntry(findByToken(pinned[pn]));

        const recents = Array.isArray(ShellState.recentAppIds) ? ShellState.recentAppIds : [];
        for (let r = 0; r < recents.length && picked.length < 6; r++)
            addQuickEntry(findByToken(recents[r]));

        const priorityTokens = [
            ShellState.defaultBrowser,
            ShellState.defaultTerminal,
            ShellState.defaultEditor,
            "spotify",
            ShellState.defaultFileManager,
            "pcmanfm",
            "steam",
            "discord",
            "firefox"
        ];
        for (let p = 0; p < priorityTokens.length && picked.length < 6; p++)
            addQuickEntry(findByToken(priorityTokens[p]));

        for (let k = 0; k < list.length && picked.length < 6; k++)
            addQuickEntry(list[k].entry);

        return picked;
    }

    readonly property var directActionInfo: {
        if (root.effectiveMode !== "apps")
            return null;
        const cq = root.cleanQuery;
        if (cq.length === 0)
            return null;
        const mSh = /^\$\s+(.+)$/.exec(cq);
        if (mSh) {
            const cmd = mSh[1].trim();
            return { kind: "shell", query: cmd, title: "Run command: " + cmd, engine: "Enter: terminal · Shift+Enter: background", url: cmd, icon: "󰆍" };
        }
        if (/^https?:\/\/\S+$/i.test(cq))
            return { kind: "url", query: cq, title: "Open URL: " + cq, engine: "Default Browser", url: cq, icon: "󰖟" };
        if (cq === "~" || /^~\//.test(cq) || /^\/\S*/.test(cq))
            return { kind: "path", query: cq, title: "Open in Aurora Files: " + cq, engine: "Dynamic File Manager", url: cq, icon: "󰉋" };
        const bangs = {
            "!g":      { engine: "Google",           tmpl: "https://www.google.com/search?q=" },
            "!gh":     { engine: "GitHub",           tmpl: "https://github.com/search?q=" },
            "!yt":     { engine: "YouTube",          tmpl: "https://www.youtube.com/results?search_query=" },
            "!aw":     { engine: "ArchWiki",         tmpl: "https://wiki.archlinux.org/index.php?search=" },
            "!aur":    { engine: "AUR",              tmpl: "https://aur.archlinux.org/packages?K=" },
            "!fed":    { engine: "Fedora Packages",  tmpl: "https://packages.fedoraproject.org/search?query=" },
            "!gw":     { engine: "Gentoo Wiki",      tmpl: "https://wiki.gentoo.org/index.php?search=" },
            "!rs":     { engine: "docs.rs",          tmpl: "https://docs.rs/releases/search?query=" },
            "!crates": { engine: "crates.io",        tmpl: "https://crates.io/search?q=" },
            "!npm":    { engine: "npm",              tmpl: "https://www.npmjs.com/search?q=" },
            "!py":     { engine: "PyPI",             tmpl: "https://pypi.org/search/?q=" },
            "!nix":    { engine: "NixOS Packages",   tmpl: "https://search.nixos.org/packages?query=" },
            "!nw":     { engine: "NixOS Wiki",       tmpl: "https://wiki.nixos.org/w/index.php?search=" },
            "!mdn":    { engine: "MDN Web Docs",     tmpl: "https://developer.mozilla.org/en-US/search?q=" },
            "!maps":   { engine: "OpenStreetMap",    tmpl: "https://www.openstreetmap.org/search?query=" },
            "!tr":     { engine: "Google Translate", tmpl: "https://translate.google.com/?sl=auto&tl=en&text=" },
            "!w":      { engine: "Wikipedia",        tmpl: "https://en.wikipedia.org/wiki/Special:Search?search=" }
        };
        const bm = /^(!\w+)\s+(.+)$/.exec(cq);
        if (bm && bangs[bm[1].toLowerCase()]) {
            const spec = bangs[bm[1].toLowerCase()];
            const term = bm[2].trim();
            return { kind: "web", query: term, title: "Search " + spec.engine + " for \"" + term + "\"", engine: spec.engine, url: spec.tmpl + encodeURIComponent(term), icon: "󰖟" };
        }
        const qm = /^\?\s+(.+)$/.exec(cq);
        if (qm) {
            const term = qm[1].trim();
            return { kind: "web", query: term, title: "Search web for \"" + term + "\"", engine: "DuckDuckGo", url: "https://duckduckgo.com/?q=" + encodeURIComponent(term), icon: "󰖟" };
        }
        return null;
    }

    readonly property string webSearchQuery: root.directActionInfo ? root.directActionInfo.query : ""

    function launchDirectAction(info: var, keepOpen: bool): void {
        const act = info || root.directActionInfo;
        if (!act)
            return;
        if (act.kind === "shell") {
            if (keepOpen) {
                Quickshell.execDetached(["sh", "-c", act.url]);
            } else {
                Quickshell.execDetached([
                    Quickshell.shellPath("scripts/launch-app.sh"),
                    "terminal-exec",
                    "sh", "-c",
                    act.url + "; printf '\\nPress Enter to close...'; read _"
                ]);
            }
            root.closeRequested();
            return;
        }
        if (act.kind === "path") {
            root.openFilesRequested(act.url);
            root.closeRequested();
            return;
        }
        Quickshell.execDetached([
            Quickshell.shellPath("scripts/launch-app.sh"),
            "browser",
            act.url
        ]);
        root.closeRequested();
    }

    function launchWebSearch(q: string): void {
        const clean = String(q || "").trim();
        if (clean.length === 0)
            return;
        Quickshell.execDetached([
            Quickshell.shellPath("scripts/launch-app.sh"),
            "browser",
            "https://duckduckgo.com/?q=" + encodeURIComponent(clean)
        ]);
        root.closeRequested();
    }

    function recordCalcHistory(exprText: string, valText: string): void {
        const e = String(exprText || "").trim();
        const r = String(valText || "").trim();
        if (e.length === 0 || r.length === 0)
            return;
        const filtered = (root.calcHistory || []).filter(it => !(it.expr === e && it.result === r));
        root.calcHistory = [{ expr: e, result: r }].concat(filtered).slice(0, 8);
    }

    readonly property bool inAppGrid: root.effectiveMode === "apps" && root.cleanQuery.length === 0

    readonly property var filteredApps: {
        if (root.effectiveMode !== "apps")
            return [];
        const list = root.visibleApps;
        const q = root.cleanQuery.toLowerCase();
        if (q.length === 0) {
            const plain = [];
            for (let k = 0; k < Math.min(240, list.length); k++)
                plain.push(list[k].entry);
            return plain;
        }
        if (root.directActionInfo !== null)
            return [];

        const scored = [];
        for (let i = 0; i < list.length; i++) {
            const item = list[i];
            const nameScore = fuzzyScore(item.nameL, q) * 3;
            const genericScore = fuzzyScore(item.genericL, q) * 2;
            const commentScore = fuzzyScore(item.commentL, q);
            const kwScore = fuzzyScore(item.kwL, q);
            const best = Math.max(nameScore, genericScore, commentScore, kwScore);
            if (best > 0) {
                const aid = item.entry.id || item.entry.name || "";
                const pinBoost = ShellState.isAppPinned(aid) ? 500 : 0;
                const rank = ShellState.recentAppRank(aid);
                const recencyBoost = rank < 16 ? (16 - rank) * 25 : 0;
                scored.push({ entry: item.entry, score: best + recencyBoost + pinBoost });
            }
        }

        scored.sort((a, b) => {
            if (b.score !== a.score)
                return b.score - a.score;
            return (a.entry.name || "").localeCompare(b.entry.name || "");
        });

        const out = [];
        for (let j = 0; j < Math.min(100, scored.length); j++)
            out.push(scored[j].entry);
        return out;
    }

    // --- Clipboard Model ---
    readonly property var filteredClipboard: {
        if (root.effectiveMode !== "clip")
            return [];
        const q = root.cleanQuery.toLowerCase();
        const items = root.clipboardItems || [];
        return items.filter(it => {
            const isImg = String(it.kind || "text") === "image" && String(it.imagePath || "").length > 0;
            if (root.clipFilter === "pinned" && !it.pinned)
                return false;
            if (root.clipFilter === "images" && !isImg)
                return false;
            if (root.clipFilter === "text" && isImg)
                return false;
            if (q.length === 0)
                return true;
            const hay = (String(it.text || "") + " " + String(it.preview || "") + " " + String(it.kind || "")).toLowerCase();
            return hay.indexOf(q) !== -1;
        });
    }

    // --- Snippets Model ---
    readonly property var snippetTags: {
        const seen = {};
        const out = [];
        const items = root.snippetItems || [];
        for (let i = 0; i < items.length; i++) {
            const t = String(items[i].tag || "general").trim();
            const tl = t.toLowerCase();
            if (t.length > 0 && !seen[tl]) {
                seen[tl] = true;
                out.push(t);
            }
        }
        out.sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()));
        return out;
    }

    readonly property var filteredSnippets: {
        if (root.effectiveMode !== "snippets")
            return [];
        const q = root.cleanQuery.toLowerCase();
        const tagF = root.snippetTagFilter.toLowerCase();
        const items = root.snippetItems || [];
        return items.filter(it => {
            if (tagF.length > 0 && String(it.tag || "").toLowerCase() !== tagF)
                return false;
            if (q.length === 0)
                return true;
            if (q.startsWith("#")) {
                const tq = q.slice(1).trim();
                return tq.length === 0 || String(it.tag || "").toLowerCase().indexOf(tq) !== -1;
            }
            return String(it.title || "").toLowerCase().indexOf(q) !== -1
                || String(it.tag || "").toLowerCase().indexOf(q) !== -1
                || String(it.body || "").toLowerCase().indexOf(q) !== -1;
        });
    }

    // --- Safe Calculator, Unit Converter & Color Inspector (zero eval) ---
    function parseColorToken(trimmed: string): var {
        const s = String(trimmed || "").trim();
        const mShort = /^#([0-9a-fA-F]{3})$/.exec(s);
        const mLong = /^#([0-9a-fA-F]{6})$/.exec(s);
        const mAlpha = /^#([0-9a-fA-F]{8})$/.exec(s);
        const mRgb = /^rgb\s*\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*\)$/i.exec(s);
        const mHsl = /^hsl\s*\(\s*(-?\d+(?:\.\d+)?)(?:deg)?\s*,\s*(\d+(?:\.\d+)?)%?\s*,\s*(\d+(?:\.\d+)?)%?\s*\)$/i.exec(s);
        if (mShort) {
            const h = mShort[1];
            return { r: parseInt(h[0] + h[0], 16), g: parseInt(h[1] + h[1], 16), b: parseInt(h[2] + h[2], 16), a: -1 };
        } else if (mLong) {
            const h = mLong[1];
            return { r: parseInt(h.slice(0, 2), 16), g: parseInt(h.slice(2, 4), 16), b: parseInt(h.slice(4, 6), 16), a: -1 };
        } else if (mAlpha) {
            const h = mAlpha[1];
            return { r: parseInt(h.slice(0, 2), 16), g: parseInt(h.slice(2, 4), 16), b: parseInt(h.slice(4, 6), 16), a: parseInt(h.slice(6, 8), 16) };
        } else if (mRgb) {
            const r = parseInt(mRgb[1], 10), g = parseInt(mRgb[2], 10), b = parseInt(mRgb[3], 10);
            if (r > 255 || g > 255 || b > 255) return null;
            return { r: r, g: g, b: b, a: -1 };
        } else if (mHsl) {
            let h = ((parseFloat(mHsl[1]) % 360) + 360) % 360;
            const sat = Math.max(0, Math.min(1, parseFloat(mHsl[2]) / 100.0));
            const lit = Math.max(0, Math.min(1, parseFloat(mHsl[3]) / 100.0));
            const c = (1.0 - Math.abs(2.0 * lit - 1.0)) * sat;
            const x = c * (1.0 - Math.abs(((h / 60.0) % 2.0) - 1.0));
            const m = lit - c / 2.0;
            let r1 = 0, g1 = 0, b1 = 0;
            const sector = Math.floor(h / 60.0);
            if (sector === 0) { r1 = c; g1 = x; }
            else if (sector === 1) { r1 = x; g1 = c; }
            else if (sector === 2) { g1 = c; b1 = x; }
            else if (sector === 3) { g1 = x; b1 = c; }
            else if (sector === 4) { r1 = x; b1 = c; }
            else { r1 = c; b1 = x; }
            return {
                r: Math.round(Math.max(0, Math.min(255, (r1 + m) * 255))),
                g: Math.round(Math.max(0, Math.min(255, (g1 + m) * 255))),
                b: Math.round(Math.max(0, Math.min(255, (b1 + m) * 255))),
                a: -1
            };
        }
        return null;
    }

    function wcagRelLum(r: int, g: int, b: int): real {
        const lin = c => {
            const x = c / 255.0;
            return x <= 0.03928 ? (x / 12.92) : Math.pow((x + 0.055) / 1.055, 2.4);
        };
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
    }

    function wcagRatio(c1: var, c2: var): real {
        const l1 = wcagRelLum(c1.r, c1.g, c1.b);
        const l2 = wcagRelLum(c2.r, c2.g, c2.b);
        return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
    }

    function inspectColorExpr(s: string): var {
        const mCon = /^contrast\s+(\S+)\s+(\S+)$/i.exec(s.trim());
        if (mCon) {
            const c1 = parseColorToken(mCon[1]);
            const c2 = parseColorToken(mCon[2]);
            if (c1 && c2) {
                const ratio = wcagRatio(c1, c2);
                const grade = ratio >= 7.0 ? "AAA" : (ratio >= 4.5 ? "AA" : (ratio >= 3.0 ? "AA Large" : "Fail"));
                return [{
                    title: ratio.toFixed(2) + ":1 · " + grade,
                    sub: "WCAG Contrast " + mCon[1] + " vs " + mCon[2] + " · Enter to copy",
                    copyVal: ratio.toFixed(2),
                    swatch: mCon[1],
                    icon: "󰏘"
                }];
            }
        }
        const tok = parseColorToken(s);
        if (!tok)
            return null;
        const r = tok.r, g = tok.g, b = tok.b, a = tok.a;

        const hex2 = n => (n < 16 ? "0" : "") + n.toString(16).toUpperCase();
        const swatchHex = "#" + hex2(r) + hex2(g) + hex2(b);
        const hexStr = a >= 0 ? (swatchHex + hex2(a)) : swatchHex;
        const rgbStr = a >= 0 ? ("rgba(" + r + ", " + g + ", " + b + ", " + (a / 255.0).toFixed(2) + ")") : ("rgb(" + r + ", " + g + ", " + b + ")");

        const rn = r / 255.0, gn = g / 255.0, bn = b / 255.0;
        const maxC = Math.max(rn, gn, bn), minC = Math.min(rn, gn, bn);
        const l = (maxC + minC) / 2.0;
        let h = 0.0, sat = 0.0;
        if (maxC !== minC) {
            const d = maxC - minC;
            sat = l > 0.5 ? d / (2.0 - maxC - minC) : d / (maxC + minC);
            if (maxC === rn) h = (gn - bn) / d + (gn < bn ? 6.0 : 0.0);
            else if (maxC === gn) h = (bn - rn) / d + 2.0;
            else h = (rn - gn) / d + 4.0;
            h /= 6.0;
        }
        const hslStr = "hsl(" + Math.round(h * 360) + ", " + Math.round(sat * 100) + "%, " + Math.round(l * 100) + "%)";
        const lumPct = Math.round(wcagRelLum(r, g, b) * 100);
        const cw = wcagRatio(tok, { r: 255, g: 255, b: 255 }).toFixed(1);
        const cb = wcagRatio(tok, { r: 0, g: 0, b: 0 }).toFixed(1);

        return [
            { title: hexStr + " · " + rgbStr, sub: "WCAG Lum " + lumPct + "% · vs White " + cw + ":1 · vs Black " + cb + ":1", copyVal: hexStr, swatch: swatchHex, icon: "󰏘" },
            { title: rgbStr, sub: "CSS RGB · Enter to copy", copyVal: rgbStr, swatch: swatchHex, icon: "󰏘" },
            { title: hslStr, sub: "CSS HSL · Enter to copy", copyVal: hslStr, swatch: swatchHex, icon: "󰏘" }
        ];
    }

    function convertUnitsExpr(s: string): var {
        const trimmed = s.trim();
        const fmtVal = v => {
            if (Math.abs(v - Math.round(v)) < 1e-9 && Math.abs(v) < 1e15)
                return String(Math.round(v));
            return Number(v.toPrecision(8)).toString();
        };

        // Percentage phrasing: "15% of 240", "200 + 15%", "200 - 15%"
        const mPctOf = /^(.+?)%\s+of\s+(.+)$/i.exec(trimmed);
        if (mPctOf) {
            const p = parseSafeMath(mPctOf[1]);
            const base = parseSafeMath(mPctOf[2]);
            if (isFinite(p) && isFinite(base)) {
                const res = fmtVal(base * p / 100.0);
                return [{ title: res, sub: fmtVal(p) + "% of " + fmtVal(base) + " · Enter to copy", copyVal: res, icon: "󰪚" }];
            }
        }
        const mPctAdd = /^(.+?)\s*([+\-])\s*(\d+(?:\.\d+)?)%$/i.exec(trimmed);
        if (mPctAdd) {
            const base = parseSafeMath(mPctAdd[1]);
            const pct = parseFloat(mPctAdd[3]);
            if (isFinite(base) && isFinite(pct)) {
                const sign = mPctAdd[2] === "+" ? 1 : -1;
                const res = fmtVal(base * (1.0 + sign * pct / 100.0));
                return [{ title: res, sub: fmtVal(base) + " " + mPctAdd[2] + " " + pct + "% · Enter to copy", copyVal: res, icon: "󰪚" }];
            }
        }

        // Base conversions: "255 to hex", "0xff to dec", "255 to oct"
        const mBase = /^(.+?)\s+(?:to|in)\s+(hex|bin|binary|oct|octal|dec|decimal)$/i.exec(trimmed);
        if (mBase) {
            const v = parseSafeMath(mBase[1]);
            if (isFinite(v) && Math.abs(v - Math.round(v)) < 1e-9 && Math.abs(v) <= 0x7FFFFFFF) {
                const iv = Math.round(v);
                const tgt = mBase[2].toLowerCase();
                let out = String(iv);
                if (tgt === "hex") out = (iv < 0 ? "-0x" : "0x") + Math.abs(iv).toString(16).toUpperCase();
                else if (tgt === "bin" || tgt === "binary") out = "0b" + (iv >>> 0).toString(2);
                else if (tgt === "oct" || tgt === "octal") out = (iv < 0 ? "-0o" : "0o") + Math.abs(iv).toString(8);
                return [{ title: out, sub: tgt.toUpperCase() + " conversion · Enter to copy", copyVal: out, icon: "󰅪" }];
            }
        }

        const m = /^([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*([a-zA-Z°/2]+)\s+(?:to|in)\s+([a-zA-Z°/2]+)$/i.exec(trimmed);
        if (!m)
            return null;
        const val = parseFloat(m[1]);
        if (!isFinite(val))
            return null;
        const srcRaw = m[2].replace("°", "").toLowerCase();
        const dstRaw = m[3].replace("°", "").toLowerCase();

        const tempNorm = u => (u === "c" || u === "celsius") ? "c" : ((u === "f" || u === "fahrenheit") ? "f" : ((u === "k" || u === "kelvin") ? "k" : ""));
        const tSrc = tempNorm(srcRaw);
        const tDst = tempNorm(dstRaw);
        if (tSrc.length > 0 && tDst.length > 0) {
            let celsius = val;
            if (tSrc === "f") celsius = (val - 32.0) * 5.0 / 9.0;
            else if (tSrc === "k") celsius = val - 273.15;
            let out = celsius;
            if (tDst === "f") out = celsius * 9.0 / 5.0 + 32.0;
            else if (tDst === "k") out = celsius + 273.15;
            const labelMap = { c: "°C", f: "°F", k: "K" };
            const formatted = fmtVal(out);
            return [{
                title: formatted + " " + labelMap[tDst],
                sub: m[1] + " " + labelMap[tSrc] + " converted · Enter to copy",
                copyVal: formatted,
                icon: "󰑭"
            }];
        }

        const groups = [
            { units: { mm: 0.001, cm: 0.01, m: 1.0, km: 1000.0, "in": 0.0254, inch: 0.0254, inches: 0.0254, ft: 0.3048, foot: 0.3048, feet: 0.3048, yd: 0.9144, yard: 0.9144, yards: 0.9144, mi: 1609.344, mile: 1609.344, miles: 1609.344 } },
            { units: { mg: 0.001, g: 1.0, gram: 1.0, grams: 1.0, kg: 1000.0, oz: 28.349523125, lb: 453.59237, lbs: 453.59237 } },
            { units: { b: 1.0, byte: 1.0, bytes: 1.0, kb: 1000.0, mb: 1e6, gb: 1e9, tb: 1e12, kib: 1024.0, mib: 1048576.0, gib: 1073741824.0, tib: 1099511627776.0 } },
            { units: { ms: 0.001, s: 1.0, sec: 1.0, secs: 1.0, second: 1.0, seconds: 1.0, min: 60.0, mins: 60.0, minute: 60.0, minutes: 60.0, h: 3600.0, hr: 3600.0, hrs: 3600.0, hour: 3600.0, hours: 3600.0, d: 86400.0, day: 86400.0, days: 86400.0 } },
            { units: { "m/s": 1.0, mps: 1.0, "km/h": 1.0 / 3.6, kmh: 1.0 / 3.6, kph: 1.0 / 3.6, mph: 0.44704, kn: 0.5144444444, knot: 0.5144444444, knots: 0.5144444444 } },
            { units: { ml: 1.0, l: 1000.0, liter: 1000.0, liters: 1000.0, litre: 1000.0, litres: 1000.0, floz: 29.5735295625, cup: 236.5882365, cups: 236.5882365, pint: 473.176473, quart: 946.352946, gal: 3785.411784, gallon: 3785.411784, gallons: 3785.411784 } },
            { units: { mm2: 1e-6, sqmm: 1e-6, cm2: 1e-4, sqcm: 1e-4, m2: 1.0, sqm: 1.0, km2: 1e6, sqkm: 1e6, in2: 0.00064516, ft2: 0.09290304, sqft: 0.09290304, acre: 4046.8564224, acres: 4046.8564224, ha: 10000.0 } },
            { units: { px: 1.0, rem: 16.0, em: 16.0, pt: 96.0 / 72.0 } },
            { units: { bps: 0.125, kbps: 125.0, mbps: 125000.0, gbps: 125000000.0, "b/s": 1.0, "kb/s": 1000.0, "mb/s": 1e6, "gb/s": 1e9 } }
        ];

        for (let gi = 0; gi < groups.length; gi++) {
            const tbl = groups[gi].units;
            if (tbl[srcRaw] !== undefined && tbl[dstRaw] !== undefined) {
                const out = (val * tbl[srcRaw]) / tbl[dstRaw];
                const formatted = fmtVal(out);
                return [{
                    title: formatted + " " + m[3],
                    sub: m[1] + " " + m[2] + " converted · Enter to copy",
                    copyVal: formatted,
                    icon: "󰑭"
                }];
            }
        }
        return null;
    }

    function parseSafeMath(src: string): var {
        const toks = [];
        let i = 0;
        const n = src.length;
        while (i < n) {
            const ch = src[i];
            if (ch === " " || ch === "\t") {
                i++;
                continue;
            }
            if ((ch >= "0" && ch <= "9") || (ch === "." && i + 1 < n && src[i + 1] >= "0" && src[i + 1] <= "9")) {
                if (ch === "0" && i + 1 < n && (src[i + 1] === "x" || src[i + 1] === "X" || src[i + 1] === "b" || src[i + 1] === "B" || src[i + 1] === "o" || src[i + 1] === "O")) {
                    const baseChar = src[i + 1].toLowerCase();
                    let j = i + 2;
                    while (j < n && /[0-9a-fA-F_]/.test(src[j]))
                        j++;
                    const digits = src.slice(i + 2, j).replace(/_/g, "");
                    if (digits.length === 0)
                        return NaN;
                    const radix = baseChar === "x" ? 16 : (baseChar === "b" ? 2 : 8);
                    const parsedInt = parseInt(digits, radix);
                    if (isNaN(parsedInt))
                        return NaN;
                    toks.push({ t: "num", v: parsedInt });
                    i = j;
                    continue;
                }
                let j = i;
                while (j < n && ((src[j] >= "0" && src[j] <= "9") || src[j] === "." || src[j] === "_"))
                    j++;
                if (j < n && (src[j] === "e" || src[j] === "E")) {
                    j++;
                    if (j < n && (src[j] === "+" || src[j] === "-"))
                        j++;
                    while (j < n && (src[j] >= "0" && src[j] <= "9" || src[j] === "_"))
                        j++;
                }
                const numVal = Number(src.slice(i, j).replace(/_/g, ""));
                if (!isFinite(numVal))
                    return NaN;
                toks.push({ t: "num", v: numVal });
                i = j;
                continue;
            }
            if ((ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || ch === "_") {
                let j = i + 1;
                while (j < n && (/[a-zA-Z0-9_]/.test(src[j])))
                    j++;
                toks.push({ t: "id", v: src.slice(i, j).toLowerCase() });
                i = j;
                continue;
            }
            if (i + 1 < n) {
                const two = src.slice(i, i + 2);
                if (two === "**" || two === "<<" || two === ">>") {
                    toks.push({ t: "op", v: two });
                    i += 2;
                    continue;
                }
            }
            if (ch === "(" || ch === ")" || ch === ",") {
                toks.push({ t: ch, v: ch });
                i++;
                continue;
            }
            if ("+-*/%^~&|!".indexOf(ch) !== -1) {
                toks.push({ t: "op", v: ch });
                i++;
                continue;
            }
            return NaN;
        }
        if (toks.length === 0)
            return NaN;

        let pos = 0;
        const peek = () => pos < toks.length ? toks[pos] : null;
        const consume = () => toks[pos++];

        let parseBitOr = null;
        let parseUnary = null;

        const callFn = (name, args) => {
            if (name === "sqrt" && args.length === 1) return Math.sqrt(args[0]);
            if (name === "cbrt" && args.length === 1) return Math.cbrt(args[0]);
            if (name === "sin" && args.length === 1) return Math.sin(args[0]);
            if (name === "cos" && args.length === 1) return Math.cos(args[0]);
            if (name === "tan" && args.length === 1) return Math.tan(args[0]);
            if (name === "asin" && args.length === 1) return Math.asin(args[0]);
            if (name === "acos" && args.length === 1) return Math.acos(args[0]);
            if (name === "atan" && args.length === 1) return Math.atan(args[0]);
            if (name === "atan2" && args.length === 2) return Math.atan2(args[0], args[1]);
            if (name === "deg" && args.length === 1) return args[0] * 180.0 / Math.PI;
            if (name === "rad" && args.length === 1) return args[0] * Math.PI / 180.0;
            if (name === "abs" && args.length === 1) return Math.abs(args[0]);
            if (name === "round" && args.length === 1) return Math.round(args[0]);
            if (name === "floor" && args.length === 1) return Math.floor(args[0]);
            if (name === "ceil" && args.length === 1) return Math.ceil(args[0]);
            if ((name === "log" || name === "ln") && args.length === 1) return Math.log(args[0]);
            if (name === "log2" && args.length === 1) return Math.log2(args[0]);
            if (name === "log10" && args.length === 1) return Math.log10(args[0]);
            if (name === "exp" && args.length === 1) return Math.exp(args[0]);
            if ((name === "xor" || name === "bxor") && args.length === 2) return ((args[0] | 0) ^ (args[1] | 0));
            if (name === "sum" && args.length >= 1) return args.reduce((acc, x) => acc + x, 0);
            if ((name === "avg" || name === "mean") && args.length >= 1) return args.reduce((acc, x) => acc + x, 0) / args.length;
            if (name === "min" && args.length >= 1) return Math.min.apply(null, args);
            if (name === "max" && args.length >= 1) return Math.max.apply(null, args);
            if (name === "pow" && args.length === 2) return Math.pow(args[0], args[1]);
            return NaN;
        };

        const parsePrimary = () => {
            const tk = peek();
            if (!tk)
                return NaN;
            if (tk.t === "num") {
                consume();
                return tk.v;
            }
            if (tk.t === "id") {
                consume();
                if (peek() && peek().t === "(") {
                    consume();
                    const args = [];
                    if (peek() && peek().t !== ")") {
                        while (true) {
                            args.push(parseBitOr());
                            if (peek() && peek().t === ",") {
                                consume();
                                continue;
                            }
                            break;
                        }
                    }
                    if (!peek() || peek().t !== ")")
                        return NaN;
                    consume();
                    return callFn(tk.v, args);
                }
                if (tk.v === "pi") return Math.PI;
                if (tk.v === "e") return Math.E;
                if (tk.v === "tau") return Math.PI * 2.0;
                if (tk.v === "ans") {
                    if (root.calcHistory && root.calcHistory.length > 0) {
                        const av = parseFloat(root.calcHistory[0].result);
                        return isNaN(av) ? NaN : av;
                    }
                    return 0;
                }
                return NaN;
            }
            if (tk.t === "(") {
                consume();
                const inner = parseBitOr();
                if (!peek() || peek().t !== ")")
                    return NaN;
                consume();
                return inner;
            }
            return NaN;
        };

        const parsePostfix = () => {
            let v = parsePrimary();
            while (peek() && peek().t === "op" && peek().v === "!") {
                consume();
                if (!isFinite(v) || v < 0 || v > 20 || Math.abs(v - Math.round(v)) > 1e-9)
                    return NaN;
                let acc = 1;
                const nInt = Math.round(v);
                for (let k = 2; k <= nInt; k++)
                    acc *= k;
                v = acc;
            }
            return v;
        };

        const parsePower = () => {
            const base = parsePostfix();
            if (peek() && peek().t === "op" && (peek().v === "^" || peek().v === "**")) {
                consume();
                const exp = parseUnary();
                return Math.pow(base, exp);
            }
            return base;
        };

        parseUnary = () => {
            if (peek() && peek().t === "op" && (peek().v === "+" || peek().v === "-" || peek().v === "~")) {
                const op = consume().v;
                const val = parseUnary();
                if (op === "+") return val;
                if (op === "-") return -val;
                return ~(val | 0);
            }
            return parsePower();
        };

        const parseMul = () => {
            let left = parseUnary();
            while (peek() && peek().t === "op" && (peek().v === "*" || peek().v === "/" || peek().v === "%")) {
                const op = consume().v;
                const right = parseUnary();
                if (op === "*") left *= right;
                else if (op === "/") left = right === 0 ? NaN : left / right;
                else left = right === 0 ? NaN : left % right;
            }
            return left;
        };

        const parseAdd = () => {
            let left = parseMul();
            while (peek() && peek().t === "op" && (peek().v === "+" || peek().v === "-")) {
                const op = consume().v;
                const right = parseMul();
                left = op === "+" ? left + right : left - right;
            }
            return left;
        };

        const parseShift = () => {
            let left = parseAdd();
            while (peek() && peek().t === "op" && (peek().v === "<<" || peek().v === ">>")) {
                const op = consume().v;
                const right = parseAdd();
                left = op === "<<" ? ((left | 0) << (right | 0)) : ((left | 0) >> (right | 0));
            }
            return left;
        };

        const parseBitAnd = () => {
            let left = parseShift();
            while (peek() && peek().t === "op" && peek().v === "&") {
                consume();
                const right = parseShift();
                left = (left | 0) & (right | 0);
            }
            return left;
        };

        parseBitOr = () => {
            let left = parseBitAnd();
            while (peek() && peek().t === "op" && peek().v === "|") {
                consume();
                const right = parseBitAnd();
                left = (left | 0) | (right | 0);
            }
            return left;
        };

        const result = parseBitOr();
        if (pos !== toks.length)
            return NaN;
        return result;
    }

    // --- Dev Utilities, World Clock, Epoch & Encoding (pure JS, zero eval/subprocesses) ---
    function b64EncodeUtf8(input: string): string {
        const enc = encodeURIComponent(input);
        const bytes = [];
        for (let i = 0; i < enc.length; i++) {
            if (enc[i] === "%" && i + 2 < enc.length) {
                bytes.push(parseInt(enc.slice(i + 1, i + 3), 16));
                i += 2;
            } else {
                bytes.push(enc.charCodeAt(i));
            }
        }
        const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let out = "";
        for (let i = 0; i < bytes.length; i += 3) {
            const b0 = bytes[i];
            const has1 = i + 1 < bytes.length;
            const has2 = i + 2 < bytes.length;
            const b1 = has1 ? bytes[i + 1] : 0;
            const b2 = has2 ? bytes[i + 2] : 0;
            const n = (b0 << 16) | (b1 << 8) | b2;
            out += chars[(n >> 18) & 63];
            out += chars[(n >> 12) & 63];
            out += has1 ? chars[(n >> 6) & 63] : "=";
            out += has2 ? chars[n & 63] : "=";
        }
        return out;
    }

    function b64DecodeUtf8(input: string): var {
        const clean = String(input || "").replace(/\s+/g, "");
        if (clean.length === 0 || clean.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(clean))
            return null;
        const chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        const bytes = [];
        for (let i = 0; i < clean.length; i += 4) {
            const c0 = chars.indexOf(clean[i]);
            const c1 = chars.indexOf(clean[i + 1]);
            const c2 = clean[i + 2] === "=" ? -1 : chars.indexOf(clean[i + 2]);
            const c3 = clean[i + 3] === "=" ? -1 : chars.indexOf(clean[i + 3]);
            if (c0 < 0 || c1 < 0) return null;
            bytes.push((c0 << 2) | (c1 >> 4));
            if (c2 >= 0) bytes.push(((c1 & 15) << 4) | (c2 >> 2));
            if (c3 >= 0) bytes.push(((c2 & 3) << 6) | c3);
        }
        let pct = "";
        for (let j = 0; j < bytes.length; j++)
            pct += "%" + (bytes[j] < 16 ? "0" : "") + bytes[j].toString(16);
        try {
            return decodeURIComponent(pct);
        } catch (err) {
            let ascii = "";
            for (let j = 0; j < bytes.length; j++)
                ascii += String.fromCharCode(bytes[j]);
            return ascii;
        }
    }

    function evalDevToolExpr(s: string): var {
        const trimmed = s.trim();
        const low = trimmed.toLowerCase();

        if (low === "now" || low === "epoch") {
            const ms = Date.now();
            const sec = Math.floor(ms / 1000);
            const d = new Date(ms);
            const iso = d.toISOString();
            const loc = Qt.formatDateTime(d, "ddd yyyy-MM-dd hh:mm:ss");
            return [
                { title: String(sec), sub: "Unix Epoch Seconds · " + loc + " · Enter to copy", copyVal: String(sec), icon: "󰥔" },
                { title: iso, sub: "UTC ISO 8601 · Enter to copy", copyVal: iso, icon: "󰥔" },
                { title: String(ms), sub: "Unix Epoch Milliseconds · Enter to copy", copyVal: String(ms), icon: "󰥔" }
            ];
        }

        if (/^(?:\d{10}|\d{13})$/.test(trimmed)) {
            const ms = trimmed.length === 13 ? Number(trimmed) : Number(trimmed) * 1000;
            const d = new Date(ms);
            if (!isNaN(d.getTime())) {
                const iso = d.toISOString();
                const loc = Qt.formatDateTime(d, "ddd yyyy-MM-dd hh:mm:ss");
                const diffSec = Math.round((ms - Date.now()) / 1000);
                const absS = Math.abs(diffSec);
                const relUnit = absS >= 86400 ? (Math.round(absS / 86400) + "d")
                    : (absS >= 3600 ? (Math.round(absS / 3600) + "h") : (Math.round(absS / 60) + "m"));
                const rel = diffSec === 0 ? "now" : (diffSec > 0 ? ("in " + relUnit) : (relUnit + " ago"));
                return [
                    { title: loc, sub: "Local Time (" + rel + ") · Enter to copy", copyVal: loc, icon: "󰥔" },
                    { title: iso, sub: "UTC ISO 8601 · Enter to copy", copyVal: iso, icon: "󰥔" }
                ];
            }
        }

        const mDate = /^(\d{4})-(\d{2})-(\d{2})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$/.exec(trimmed);
        if (mDate) {
            const yy = parseInt(mDate[1], 10);
            const mm = parseInt(mDate[2], 10) - 1;
            const dd = parseInt(mDate[3], 10);
            const hh = mDate[4] !== undefined ? parseInt(mDate[4], 10) : 0;
            const mi = mDate[5] !== undefined ? parseInt(mDate[5], 10) : 0;
            const ss = mDate[6] !== undefined ? parseInt(mDate[6], 10) : 0;
            const dLoc = new Date(yy, mm, dd, hh, mi, ss);
            const dUtc = new Date(Date.UTC(yy, mm, dd, hh, mi, ss));
            if (!isNaN(dLoc.getTime())) {
                const secLoc = Math.floor(dLoc.getTime() / 1000);
                const secUtc = Math.floor(dUtc.getTime() / 1000);
                return [
                    { title: String(secLoc), sub: Qt.formatDateTime(dLoc, "ddd yyyy-MM-dd hh:mm:ss") + " Local · Unix Seconds", copyVal: String(secLoc), icon: "󰃭" },
                    { title: String(secUtc), sub: dUtc.toISOString() + " · UTC Unix Seconds", copyVal: String(secUtc), icon: "󰃭" }
                ];
            }
        }

        const mTime = /^time(?:\s+(.+))?$/i.exec(trimmed);
        if (mTime) {
            const filter = (mTime[1] || "").trim().toLowerCase();
            const zones = [
                { city: "UTC",              code: "UTC",   offMin: 0,    def: true,  kw: "utc gmt greenwich zulu" },
                { city: "London",           code: "GMT",   offMin: 0,    def: true,  kw: "london uk england britain gmt" },
                { city: "Paris / Berlin",   code: "UTC+1", offMin: 60,   def: false, kw: "paris berlin madrid rome cet europe" },
                { city: "Riyadh / Baghdad", code: "AST",   offMin: 180,  def: true,  kw: "riyadh ksa saudi ast baghdad doha arabia" },
                { city: "Dubai",            code: "GST",   offMin: 240,  def: false, kw: "dubai uae gst abudhabi" },
                { city: "Mumbai / Delhi",   code: "IST",   offMin: 330,  def: false, kw: "mumbai delhi india bangalore ist" },
                { city: "Singapore",        code: "SGT",   offMin: 480,  def: false, kw: "singapore hong kong shanghai beijing sgt" },
                { city: "Tokyo / Seoul",    code: "JST",   offMin: 540,  def: true,  kw: "tokyo japan seoul korea jst kst" },
                { city: "Sydney",           code: "AEST",  offMin: 600,  def: false, kw: "sydney melbourne australia aest" },
                { city: "New York",         code: "EST",   offMin: -300, def: true,  kw: "new york nyc boston miami toronto est" },
                { city: "Chicago",          code: "CST",   offMin: -360, def: false, kw: "chicago dallas houston mexico cst" },
                { city: "Los Angeles / SF", code: "PST",   offMin: -480, def: true,  kw: "los angeles la sf san francisco seattle pst" },
                { city: "Sao Paulo",        code: "BRT",   offMin: -180, def: false, kw: "sao paulo brazil rio brt" }
            ];
            const wdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
            const nowMs = Date.now();
            const out = [];
            for (let zi = 0; zi < zones.length; zi++) {
                const z = zones[zi];
                if (filter.length === 0 ? !z.def : (z.city.toLowerCase().indexOf(filter) === -1 && z.kw.indexOf(filter) === -1 && z.code.toLowerCase().indexOf(filter) === -1))
                    continue;
                const zd = new Date(nowMs + z.offMin * 60000);
                const hh = (zd.getUTCHours() < 10 ? "0" : "") + zd.getUTCHours();
                const mi = (zd.getUTCMinutes() < 10 ? "0" : "") + zd.getUTCMinutes();
                const wd = wdays[zd.getUTCDay()];
                const tStr = hh + ":" + mi;
                out.push({
                    title: tStr + " · " + z.city,
                    sub: wd + " · Standard " + z.code + " · Enter to copy",
                    copyVal: tStr,
                    icon: "󰥔"
                });
            }
            if (out.length > 0)
                return out;
        }

        if (low === "uuid") {
            const hex = "0123456789abcdef";
            let u = "";
            for (let k = 0; k < 36; k++) {
                if (k === 8 || k === 13 || k === 18 || k === 23) u += "-";
                else if (k === 14) u += "4";
                else if (k === 19) u += hex[(Math.floor(Math.random() * 16) & 0x3) | 0x8];
                else u += hex[Math.floor(Math.random() * 16)];
            }
            return [
                { title: u, sub: "UUID v4 (lowercase) · Enter to copy", copyVal: u, icon: "󰌋" },
                { title: u.toUpperCase(), sub: "UUID v4 (UPPERCASE) · Enter to copy", copyVal: u.toUpperCase(), icon: "󰌋" }
            ];
        }

        const mPass = /^pass(?:word)?(?:\s+(\d+))?$/i.exec(trimmed);
        if (mPass) {
            const len = Math.max(8, Math.min(64, mPass[1] ? parseInt(mPass[1], 10) : 20));
            const symSet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%^&*-_+=";
            const alnumSet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
            let p1 = "";
            let p2 = "";
            for (let k = 0; k < len; k++) {
                p1 += symSet[Math.floor(Math.random() * symSet.length)];
                p2 += alnumSet[Math.floor(Math.random() * alnumSet.length)];
            }
            return [
                { title: p1, sub: len + "-char Strong Password (symbols) · Enter to copy", copyVal: p1, icon: "󰌾" },
                { title: p2, sub: len + "-char Alphanumeric Password · Enter to copy", copyVal: p2, icon: "󰌾" }
            ];
        }

        const mB64 = /^b64\s+(.+)$/i.exec(trimmed);
        if (mB64) {
            const enc = root.b64EncodeUtf8(mB64[1]);
            return [{ title: enc, sub: "Base64 Encoded (UTF-8) · Enter to copy", copyVal: enc, icon: "󰅪" }];
        }

        const mUnb64 = /^unb64\s+(.+)$/i.exec(trimmed);
        if (mUnb64) {
            const dec = root.b64DecodeUtf8(mUnb64[1]);
            if (dec !== null)
                return [{ title: dec, sub: "Base64 Decoded · Enter to copy", copyVal: dec, icon: "󰅪" }];
        }

        const mUrl = /^url\s+(.+)$/i.exec(trimmed);
        if (mUrl) {
            const enc = encodeURIComponent(mUrl[1]);
            return [{ title: enc, sub: "URL Percent-Encoded · Enter to copy", copyVal: enc, icon: "󰖟" }];
        }

        const mUnurl = /^unurl\s+(.+)$/i.exec(trimmed);
        if (mUnurl) {
            try {
                const dec = decodeURIComponent(mUnurl[1]);
                return [{ title: dec, sub: "URL Decoded · Enter to copy", copyVal: dec, icon: "󰖟" }];
            } catch (err) {}
        }

        return null;
    }

    function evalExpression(rawExpr: string): var {
        const s = (rawExpr || "").trim();
        if (s.length === 0 || s.length > 160)
            return [];

        const devCards = evalDevToolExpr(s);
        if (devCards !== null)
            return devCards;

        const colorCards = inspectColorExpr(s);
        if (colorCards !== null)
            return colorCards;

        const unitCards = convertUnitsExpr(s);
        if (unitCards !== null)
            return unitCards;

        const val = parseSafeMath(s);
        if (typeof val !== "number" || !isFinite(val) || isNaN(val))
            return [];

        const rounded = Math.abs(val - Math.round(val)) < 1e-12
            ? String(Math.round(val))
            : Number(val.toPrecision(12)).toString();
        const cards = [{
            title: rounded,
            sub: "Result · Enter to copy",
            copyVal: rounded,
            icon: "󰪚"
        }];
        if (Math.abs(val - Math.round(val)) < 1e-9 && Math.abs(val) <= 0x7FFFFFFF) {
            const iv = Math.round(val);
            const hexStr = (iv < 0 ? "-0x" + Math.abs(iv).toString(16) : "0x" + iv.toString(16)).toUpperCase().replace("0X", "0x");
            cards.push({
                title: hexStr,
                sub: "Hexadecimal",
                copyVal: hexStr,
                icon: "󰅪"
            });
            const binStr = "0b" + (iv >>> 0).toString(2);
            cards.push({
                title: binStr,
                sub: "Binary (32-bit)",
                copyVal: binStr,
                icon: "󰌋"
            });
            const octStr = (iv < 0 ? "-0o" : "0o") + Math.abs(iv).toString(8);
            cards.push({
                title: octStr,
                sub: "Octal",
                copyVal: octStr,
                icon: "󰅪"
            });
        }
        return cards;
    }

    readonly property var calcResults: {
        if (root.effectiveMode !== "calc")
            return [];
        if (root.cleanQuery.length > 0)
            return evalExpression(root.cleanQuery);
        return (root.calcHistory || []).map(h => ({
            title: h.result,
            sub: h.expr + " · History (Enter to copy, ans ready)",
            copyVal: h.result,
            exprText: h.expr,
            isHistory: true,
            icon: "󰋚"
        }));
    }

    // --- Quick Shell Commands Model ---
    readonly property var allCommands: [
        { id: "lock",        title: "Lock Screen",                  sub: "Lock current Wayland session",       icon: "󰌾", kw: "lock screen security" },
        { id: "dark-light",  title: "Toggle Dark / Light Scheme",   sub: "Switch Material theme polarity",     icon: "󰔎", kw: "theme dark light polarity" },
        { id: "rand-wp",     title: "Random Wallpaper & Theme",     sub: "Pick random wallpaper and re-theme", icon: "󰸉", kw: "wallpaper random matugen" },
        { id: "mode-cycle",  title: "Cycle Visual Mode",            sub: "Step through all 7 visual styles", icon: "󰚗", kw: "mode cycle switch visual style" },
        { id: "mode-default",title: "Visual Mode: Island (Default)",sub: "Balanced Dynamic Island & shadows", icon: "󰕮", kw: "mode default island" },
        { id: "mode-blur",   title: "Visual Mode: Frosted Glass",   sub: "visionOS frosted aero glass + blur", icon: "󰂵", kw: "mode blur glass frosted" },
        { id: "mode-neon",   title: "Visual Mode: Cyber Neon",      sub: "Obsidian HUD + glowing neon rim",    icon: "󱐋", kw: "mode cyber neon hud" },
        { id: "mode-minimal",title: "Visual Mode: Zen Matte",       sub: "Calm matte surfaces & wide gaps",    icon: "󰋑", kw: "mode minimal zen matte" },
        { id: "mode-retro",  title: "Visual Mode: Tactile Brutalist",sub: "Bold borders & 4px hardware chamfer",icon: "󰚗", kw: "mode retro tactile brutalist" },
        { id: "mode-oled",   title: "Visual Mode: Obsidian OLED",   sub: "True #000 pitch black + thin rim",   icon: "󰖔", kw: "mode oled pitch obsidian" },
        { id: "mode-simple", title: "Visual Mode: Simple Bar",      sub: "Crisp 28px square top bar",          icon: "󰘔", kw: "mode simple bar square" },
        { id: "vibe-aurora", title: "Vibe: Aurora Glass",           sub: "Blur + Catppuccin Mocha glass",      icon: "󰏘", kw: "vibe aurora glass" },
        { id: "vibe-oled",   title: "Vibe: OLED Stealth",           sub: "Pitch black notch layout",           icon: "󰽥", kw: "vibe oled stealth dark" },
        { id: "vibe-neon",   title: "Vibe: Neon Cyber",             sub: "Glowing cyberpunk blur theme",       icon: "󱐋", kw: "vibe neon cyberpunk" },
        { id: "dnd",         title: "Toggle Do Not Disturb",        sub: "Silence desktop banners & sounds",   icon: "󰂛", kw: "dnd notifications silence focus" },
        { id: "awake",       title: "Toggle Keep Awake",            sub: "Inhibit screen idle & auto-lock",    icon: "󰅶", kw: "caffeine awake idle inhibit" },
        { id: "shot-area",   title: "Screenshot: Area Selection",   sub: "Select region with slurp",           icon: "󰹑", kw: "screenshot capture area" },
        { id: "shot-win",    title: "Screenshot: Focused Window",   sub: "Capture active window geometry",     icon: "󰖯", kw: "screenshot window capture" },
        { id: "shot-full",   title: "Screenshot: Fullscreen",       sub: "Capture entire display",             icon: "󰍹", kw: "screenshot full screen" },
        { id: "captures",    title: "Open Capture Studio",          sub: "Gallery, copy, annotate & record",   icon: "󰹑", kw: "capture studio screenshots recordings gallery" },
        { id: "snippets",    title: "Open Snippets Vault",          sub: "Reusable commands and text templates", icon: "󰅍", kw: "snippets templates vault paste" },
        { id: "distro-stat", title: "Check Distro & Package Status",sub: "Inspect Portage, pacman, dnf, or Nix health", icon: "󰏗", kw: "distro packages updates arch fedora gentoo nixos nix doctor" },
        { id: "color-pick",  title: "Color Picker (Eyedropper)",    sub: "Pick pixel #RRGGBB to clipboard",    icon: "󰈊", kw: "color picker eyedropper hex" },
        { id: "record-area", title: "Toggle Screen Recording",      sub: "Start/stop wf-recorder capture",     icon: "󰑊", kw: "record screen video mp4" },
        { id: "keybinds",    title: "Keybind Cheat Sheet",          sub: "Show all MangoWC & shell shortcuts", icon: "󰌌", kw: "keybinds shortcuts help" },
        { id: "win-switch",  title: "Window Switcher",              sub: "Jump to or close any open window",   icon: "󰖯", kw: "windows switcher focus alt tab" },
        { id: "power-menu",  title: "Power & Session Overlay",      sub: "Lock, suspend, hibernate, reboot",   icon: "󰐥", kw: "power shutdown reboot suspend logout" },
        { id: "sleep-30",    title: "Sleep Timer: Power Off in 30m",sub: "Auto shutdown countdown with audio fade", icon: "󰔟", kw: "sleep timer shutdown poweroff 30 minutes off" },
        { id: "sleep-60",    title: "Sleep Timer: Power Off in 60m",sub: "Auto shutdown countdown with audio fade", icon: "󰔟", kw: "sleep timer shutdown poweroff 1 hour 60 minutes" },
        { id: "sleep-cancel",title: "Cancel Active Sleep Timer",    sub: "Stop scheduled shutdown countdown",  icon: "󰜺", kw: "sleep timer cancel stop abort shutdown" },
        { id: "game-mode",   title: "Toggle Game Mode",             sub: "Simple bar + DND + Keep Awake",      icon: "󰊴", kw: "game mode performance dnd" },
        { id: "sync-sddm",   title: "Sync SDDM Login Theme",        sub: "Push palette & wallpaper to SDDM",   icon: "󰍹", kw: "sddm login greeter sync theme" },
        { id: "open-sddm",   title: "Settings: SDDM Login Screen",  sub: "Switch SDDM theme, layout & auto-login", icon: "󰍂", kw: "sddm login greeter theme switch preview autologin" },
        { id: "writer",      title: "Open Aurora Writer (Editor)",  sub: "School/Jobs Markdown, Citations & PDF", icon: "󰈙", kw: "editor writer text markdown essay resume citation pdf apa mla" },
        { id: "player",      title: "Open Aurora Video Player",     sub: "Cinema player with subtitles & sleep timer", icon: "󰕧", kw: "video player movie mp4 mkv subtitle lecture mpv" },
        { id: "refresh-wx",  title: "Refresh Weather Forecast",     sub: "Fetch latest conditions (wttr.in)",  icon: "󰖐", kw: "weather forecast temp refresh" },
        { id: "store",       title: "Open Aurora App Store",        sub: "Install & update Arch, AUR, Fedora, Nix & Flatpak apps", icon: "󰏖", kw: "store app software install pacman aur paru yay dnf rpm nix nixos flatpak updates" },
        { id: "debloat",     title: "Open CachyOS & Fedora Debloater", sub: "Remove bloatware, disable services & clean caches", icon: "󰃢", kw: "debloat cachyos fedora arch remove bloat cleanup orphans dnf5" },
        { id: "split-set",   title: "Configure Split Islands",      sub: "Customize 3 pods, per-pod hubs & geometry", icon: "󰕰", kw: "split islands pods settings hub" },
        { id: "seq-set",     title: "Configure Sequoia Bar",        sub: "Customize macOS menu bar & Control Center", icon: "󰘔", kw: "sequoia menubar settings control center" },
        { id: "files",       title: "Open Dynamic File Manager",    sub: "Launch Rust-backed aurora-fm",        icon: "󰉋", kw: "files manager explorer" },
        { id: "settings",    title: "Open Aurora Settings",         sub: "Organized M3 configuration studio",  icon: "󰒓", kw: "settings preferences config" },
        { id: "open-showcase", title: "Settings: Dock, Widgets & Audio", sub: "Floating dock, desktop widgets, visualizer & lyrics", icon: "󱂬", kw: "dock widgets visualizer spectrum lyrics showcase" },
        { id: "toggle-dock", title: "Toggle Floating App Dock",     sub: "Show or hide bottom/side floating app dock", icon: "󰕰", kw: "dock app bar autohide intellihide toggle" },
        { id: "toggle-widgets", title: "Toggle Desktop Widgets",    sub: "Show or hide interactive wallpaper widgets", icon: "󱂬", kw: "desktop widgets clock vinyl tasks weather toggle" },
        { id: "toggle-widgets-lock", title: "Lock / Unlock Widget Layout", sub: "Toggle dragging handles on desktop widgets", icon: "󰌾", kw: "widgets lock unlock drag layout" },
        { id: "toggle-spectrum", title: "Toggle Live Audio Visualizer", sub: "Enable or disable cava / FFT spectrum bars", icon: "󰐰", kw: "audio spectrum visualizer cava fft equalizer" },
        { id: "toggle-lyrics", title: "Toggle Synced Lyrics",       sub: "Enable or disable LRC / LRCLIB track lyrics", icon: "󰝚", kw: "lyrics synced lrc lrclib media track" },
        { id: "open-display",   title: "Settings: Display & Night Light", sub: "Monitors, brightness & warmth",   icon: "󰍹", kw: "settings display brightness night light monitor" },
        { id: "open-audio",     title: "Settings: Audio & Mixer",         sub: "Outputs, volume & app streams",   icon: "󰕾", kw: "settings audio volume mixer output mic" },
        { id: "open-shortcuts", title: "Settings: Keyboard Shortcuts",    sub: "Edit MangoWC binds & gestures",   icon: "󰌌", kw: "settings shortcuts keybinds hotkeys" },
        { id: "open-monitor",   title: "Settings: System Monitor",        sub: "CPU, RAM, GPU & sensor telemetry",icon: "󰍛", kw: "settings monitor telemetry sensors cpu" },
        { id: "open-appearance",title: "Settings: Appearance & Theme",    sub: "Modes, Matugen, fonts & borders", icon: "󰏘", kw: "settings appearance theme matugen fonts" },
        { id: "open-windows",   title: "Settings: Workspaces & Windows",  sub: "Gaps, borders & workspace names", icon: "󰖯", kw: "settings windows workspaces tags names gaps" },
        { id: "doctor",      title: "Run Aurora Doctor Health Check",sub: "Inspect compositor, portals, audio & theme health", icon: "󰋼", kw: "doctor health check diagnostics system" },
        { id: "toggle-mute", title: "Toggle Audio Mute",            sub: "Mute or unmute default PipeWire output", icon: "󰝟", kw: "mute audio volume sound" },
        { id: "cycle-sink",  title: "Cycle Audio Output Device",    sub: "Switch speakers / headphones sink",  icon: "󰋋", kw: "audio sink headphones speakers output" },
        { id: "night-light", title: "Toggle Night Light Filter",    sub: "Warm screen color temperature",      icon: "󰌵", kw: "night light wlsunset redshift blue light" },
        { id: "net-speed",   title: "Toggle Network Speed in Bar",  sub: "Show or hide live ↓/↑ throughput in top bar", icon: "󰇚", kw: "network speed bandwidth bar" },
        { id: "eth-share",   title: "Toggle Ethernet Wi-Fi Share",  sub: "Share laptop Wi-Fi to PC over Ethernet or connect", icon: "󰈀", kw: "ethernet share wifi bridge tether pc laptop lan internet" },
        { id: "open-network",title: "Open Network & Ethernet Share",sub: "Configure Ethernet Wi-Fi sharing, IP, DNS & Wi-Fi", icon: "󰤨", kw: "network wifi ethernet share bridge tether dns ip settings" },
        { id: "pip-toggle",  title: "Toggle Picture-in-Picture",    sub: "Float and pin active video window",  icon: "󰹙", kw: "pip picture in picture video float" },
        { id: "pip-corner",  title: "Cycle PiP Corner",             sub: "Move floating video window corner",  icon: "󰹙", kw: "pip corner position move" },
        { id: "kb-layout",   title: "Switch Keyboard Layout",       sub: "Cycle active XKB keyboard layout",   icon: "󰌌", kw: "keyboard layout language input" },
        { id: "focus-timer", title: "Toggle Focus Timer",           sub: "Start or pause 25m countdown timer", icon: "󰔟", kw: "focus timer pomodoro start pause" },
        { id: "notifications",title: "Open Alerts & Agenda",        sub: "Calendar, Pomodoro, Weather & Alerts",icon: "󰂚", kw: "notifications alerts calendar agenda" },
        { id: "hub-cycle",   title: "Cycle Hub Layout Style",       sub: "Switch Cupertino, Stage, Cockpit, Bento", icon: "󰕰", kw: "hub layout cycle cupertino stage cockpit bento" },
        { id: "bar-cycle",   title: "Cycle Top Bar UI Style",       sub: "Switch Island, Split, Sequoia, Modular", icon: "󰘔", kw: "bar style cycle island split menubar" },
        { id: "anim-speed",  title: "Cycle UI Animation Speed",     sub: "Switch Snappy (0.65×), Balanced, Relaxed", icon: "󰓅", kw: "animation speed snappy balanced relaxed fps performance" },
        { id: "warm-cache",  title: "Toggle Warm Panel Cache",      sub: "Keep Launcher & Settings cached for 0ms reopen", icon: "󰍛", kw: "warm cache ram performance framerate instant reopen" },
        { id: "win-jump",    title: "Jump to Open Window (@)",      sub: "Search & switch directly to any live window", icon: "󰖯", kw: "window jump focus switch open windows" },
        { id: "clear-notifs",title: "Clear Notification History",   sub: "Dismiss all stored desktop notifications", icon: "󰂜", kw: "clear notifications alerts dismiss" },
        { id: "reload-wm",   title: "Reload MangoWC Config",        sub: "mmsg dispatch reload_config",        icon: "󰑐", kw: "reload mango config wm" },
        { id: "restart-qs",  title: "Restart Aurora Shell",         sub: "Reload Quickshell cleanly in place", icon: "󰑐", kw: "restart quickshell shell reload" }
    ]

    function cmdStatusInfo(cmdId: string): var {
        if (cmdId === "sleep-30" || cmdId === "sleep-60" || cmdId === "sleep-cancel")
            return { has: ShellState.sleepTimerActive, active: ShellState.sleepTimerActive, label: ShellState.sleepTimerActive ? ShellState.formatSleepTimer(ShellState.sleepTimerRemainingSec) : "" };
        if (cmdId === "dnd")
            return { has: true, active: ShellState.dnd, label: ShellState.dnd ? "ON" : "OFF" };
        if (cmdId === "awake")
            return { has: true, active: ShellState.keepAwake, label: ShellState.keepAwake ? "ON" : "OFF" };
        if (cmdId === "game-mode")
            return { has: true, active: ShellState.gameModeActive, label: ShellState.gameModeActive ? "ON" : "OFF" };
        if (cmdId === "night-light")
            return { has: true, active: ShellState.nightLightEnabled, label: ShellState.nightLightEnabled ? (ShellState.nightLightTemp + "K") : "OFF" };
        if (cmdId === "toggle-mute")
            return { has: true, active: MangoState.volMuted, label: MangoState.volMuted ? "Muted" : (MangoState.volPercent + "%") };
        if (cmdId === "net-speed")
            return { has: true, active: ShellState.barShowNetSpeed, label: ShellState.barShowNetSpeed ? "Shown" : "Hidden" };
        if (cmdId === "eth-share")
            return { has: true, active: ShellState.ethShareActive, label: ShellState.ethShareActive ? ShellState.ethShareRole.toUpperCase() : "OFF" };
        if (cmdId === "record-area")
            return { has: true, active: ShellState.recordingActive, label: ShellState.recordingActive ? "REC" : "Idle" };
        if (cmdId === "focus-timer")
            return { has: true, active: ShellState.timerActive, label: ShellState.timerActive ? ShellState.formatTimer(ShellState.timerRemainingSec) : "Ready" };
        if (cmdId === "kb-layout")
            return { has: true, active: false, label: MangoState.kbLayoutShort || "EN" };
        if (cmdId === "dark-light")
            return { has: true, active: Theme.colorScheme === "light", label: Theme.colorScheme === "light" ? "Light" : "Dark" };
        if (cmdId === "hub-cycle")
            return { has: true, active: false, label: ShellState.hubUiStyle };
        if (cmdId === "bar-cycle")
            return { has: true, active: false, label: ShellState.barUiStyle };
        if (cmdId === "anim-speed")
            return { has: true, active: ShellState.uiAnimSpeed === "snappy", label: ShellState.uiAnimSpeed };
        if (cmdId === "warm-cache")
            return { has: true, active: ShellState.warmPanelCache, label: ShellState.warmPanelCache ? "ON" : "OFF" };
        if (cmdId === "toggle-dock")
            return { has: true, active: ShellState.dockEnabled, label: ShellState.dockEnabled ? "ON" : "OFF" };
        if (cmdId === "toggle-widgets")
            return { has: true, active: ShellState.desktopWidgetsEnabled, label: ShellState.desktopWidgetsEnabled ? "ON" : "OFF" };
        if (cmdId === "toggle-widgets-lock")
            return { has: true, active: ShellState.widgetsLocked, label: ShellState.widgetsLocked ? "Locked" : "Unlocked" };
        if (cmdId === "toggle-spectrum")
            return { has: true, active: ShellState.audioSpectrumEnabled, label: ShellState.audioSpectrumEnabled ? "ON" : "OFF" };
        if (cmdId === "toggle-lyrics")
            return { has: true, active: ShellState.lyricsEnabled, label: ShellState.lyricsEnabled ? "ON" : "OFF" };
        return { has: false, active: false, label: "" };
    }

    readonly property var filteredCommands: {
        if (root.effectiveMode !== "cmds")
            return [];
        const q = root.cleanQuery.toLowerCase();
        if (q.length === 0)
            return root.allCommands;
        const scored = [];
        for (let i = 0; i < root.allCommands.length; i++) {
            const c = root.allCommands[i];
            const hay = (c.title + " " + c.sub + " " + c.kw).toLowerCase();
            const s = fuzzyScore(hay, q);
            if (s > 0)
                scored.push({ cmd: c, score: s });
        }
        scored.sort((a, b) => b.score - a.score);
        return scored.map(x => x.cmd);
    }

    // --- Emoji & Nerd Font Glyph Model ---
    readonly property var allEmojis: [
        { g: "🚀", cat: "objects", n: "rocket launch ship deploy" },
        { g: "🔥", cat: "objects", n: "fire flame hot lit" },
        { g: "✨", cat: "objects", n: "sparkles magic shine stars" },
        { g: "🎉", cat: "objects", n: "party tada celebrate" },
        { g: "❤️", cat: "faces",   n: "heart love red" },
        { g: "🧡", cat: "faces",   n: "orange heart warm" },
        { g: "💙", cat: "faces",   n: "blue heart cool" },
        { g: "👍", cat: "hands",   n: "thumbs up approve ok yes" },
        { g: "👎", cat: "hands",   n: "thumbs down dislike no" },
        { g: "👏", cat: "hands",   n: "clap applause bravo" },
        { g: "🙌", cat: "hands",   n: "raised hands hooray" },
        { g: "🤝", cat: "hands",   n: "handshake deal agree" },
        { g: "👋", cat: "hands",   n: "wave hello bye" },
        { g: "✌️", cat: "hands",   n: "peace victory two" },
        { g: "🤞", cat: "hands",   n: "crossed fingers luck" },
        { g: "👀", cat: "faces",   n: "eyes look watch see" },
        { g: "🤔", cat: "faces",   n: "thinking hmm ponder" },
        { g: "😄", cat: "faces",   n: "smile happy grin" },
        { g: "😂", cat: "faces",   n: "laugh joy tears funny" },
        { g: "🥹", cat: "faces",   n: "holding back tears proud" },
        { g: "🥳", cat: "faces",   n: "party celebrate hat" },
        { g: "😎", cat: "faces",   n: "cool sunglasses" },
        { g: "🤩", cat: "faces",   n: "star struck amazed" },
        { g: "🫠", cat: "faces",   n: "melting face awkward" },
        { g: "🤯", cat: "faces",   n: "mind blown exploding head" },
        { g: "😭", cat: "faces",   n: "cry sad sob" },
        { g: "🙏", cat: "hands",   n: "please thanks pray" },
        { g: "💯", cat: "objects", n: "100 percent perfect" },
        { g: "✅", cat: "objects", n: "check done pass green" },
        { g: "❌", cat: "objects", n: "cross fail error x" },
        { g: "⚠️", cat: "objects", n: "warning alert caution" },
        { g: "💡", cat: "objects", n: "idea bulb tip light" },
        { g: "📌", cat: "objects", n: "pin pushpin note" },
        { g: "📝", cat: "objects", n: "memo note edit write" },
        { g: "🔍", cat: "objects", n: "search inspect zoom" },
        { g: "🔒", cat: "tech",    n: "lock secure password" },
        { g: "🔑", cat: "tech",    n: "key auth access" },
        { g: "🛠️", cat: "tech",    n: "tools wrench hammer build" },
        { g: "⚙️", cat: "tech",    n: "gear settings config" },
        { g: "🐛", cat: "tech",    n: "bug issue debug" },
        { g: "🧪", cat: "tech",    n: "test experiment lab" },
        { g: "💻", cat: "tech",    n: "laptop computer dev code" },
        { g: "🖥️", cat: "tech",    n: "desktop monitor screen" },
        { g: "🐧", cat: "tech",    n: "linux penguin tux" },
        { g: "🦀", cat: "tech",    n: "rust crab ferris" },
        { g: "🐍", cat: "tech",    n: "python snake" },
        { g: "📁", cat: "tech",    n: "folder directory files" },
        { g: "📦", cat: "tech",    n: "package box archive" },
        { g: "🎨", cat: "objects", n: "palette art theme color" },
        { g: "🎵", cat: "objects", n: "music note audio song" },
        { g: "📷", cat: "objects", n: "camera photo screenshot" },
        { g: "🎥", cat: "objects", n: "video record movie" },
        { g: "📅", cat: "objects", n: "calendar date schedule" },
        { g: "⏰", cat: "objects", n: "alarm clock timer" },
        { g: "⚡", cat: "tech",    n: "lightning bolt fast power" },
        { g: "🌙", cat: "objects", n: "moon night dark" },
        { g: "☀️", cat: "objects", n: "sun light day" },
        { g: "🌊", cat: "objects", n: "wave ocean water" },
        { g: "☕", cat: "objects", n: "coffee tea awake" },
        { g: "🍕", cat: "objects", n: "pizza food" },
        { g: "🎯", cat: "objects", n: "target bullseye goal" },
        { g: "🧠", cat: "tech",    n: "brain smart ai think" },
        { g: "󰀻", cat: "nerd",    n: "nerd apps grid launcher" },
        { g: "󰌾", cat: "nerd",    n: "nerd lock padlock" },
        { g: "󰒓", cat: "nerd",    n: "nerd settings gear" },
        { g: "󰉋", cat: "nerd",    n: "nerd folder files" },
        { g: "󰏘", cat: "nerd",    n: "nerd palette theme" },
        { g: "󰂚", cat: "nerd",    n: "nerd bell notification" },
        { g: "󰍛", cat: "nerd",    n: "nerd cpu chip" },
        { g: "󰘚", cat: "nerd",    n: "nerd ram memory" },
        { g: "󰖩", cat: "nerd",    n: "nerd wifi network" },
        { g: "󰂯", cat: "nerd",    n: "nerd bluetooth" },
        { g: "󰎈", cat: "nerd",    n: "nerd music note" },
        { g: "󰹑", cat: "nerd",    n: "nerd screenshot camera" },
        { g: "󰑊", cat: "nerd",    n: "nerd record circle" },
        { g: "󰅌", cat: "nerd",    n: "nerd clipboard paste" },
        { g: "󰌌", cat: "nerd",    n: "nerd keyboard shortcut" },
        { g: "󰐥", cat: "nerd",    n: "nerd power shutdown" },
        { g: "󰊢", cat: "nerd",    n: "nerd git branch" },
        { g: "󰣇", cat: "nerd",    n: "nerd arch linux distro" },
        { g: "󰣨", cat: "nerd",    n: "nerd gentoo linux distro" },
        { g: "󰣛", cat: "nerd",    n: "nerd fedora linux distro" },
        { g: "󱄅", cat: "nerd",    n: "nerd nixos nix linux distro" }
    ]

    readonly property var filteredEmojis: {
        if (root.effectiveMode !== "emoji")
            return [];
        const q = root.cleanQuery.toLowerCase();
        return root.allEmojis.filter(e => {
            if (root.emojiCat !== "all" && e.cat !== root.emojiCat)
                return false;
            if (q.length === 0)
                return true;
            return e.n.indexOf(q) !== -1 || e.g === q;
        });
    }

    function pickEmoji(glyph: string, keepOpen: bool): void {
        if (!glyph || glyph.length === 0)
            return;
        root.copyPlainText(glyph);
        ShellState.recordRecentEmoji(glyph);
        if (!keepOpen)
            root.closeRequested();
    }

    readonly property int currentCount: {
        if (root.effectiveMode === "apps") return root.filteredApps.length;
        if (root.effectiveMode === "clip") return root.filteredClipboard.length;
        if (root.effectiveMode === "snippets") return root.filteredSnippets.length;
        if (root.effectiveMode === "calc") return root.calcResults.length;
        if (root.effectiveMode === "cmds") return root.filteredCommands.length;
        if (root.effectiveMode === "windows") return root.filteredWindows.length;
        return root.filteredEmojis.length;
    }

    onCurrentCountChanged: {
        if (root.selectedIndex >= root.currentCount)
            root.selectedIndex = Math.max(0, root.currentCount - 1);
    }

    function moveSelection(delta: int): void {
        const count = root.currentCount;
        if (count === 0)
            return;
        root.selectedIndex = (root.selectedIndex + delta + count) % count;
        if (root.inAppGrid) appGrid.positionViewAtIndex(root.selectedIndex, GridView.Contain);
        else if (root.effectiveMode === "apps") appList.positionViewAtIndex(root.selectedIndex, ListView.Contain);
        else if (root.effectiveMode === "clip" && clipLoader.item) clipLoader.item.scrollToIndex(root.selectedIndex);
        else if (root.effectiveMode === "snippets" && snippetsLoader.item) snippetsLoader.item.scrollToIndex(root.selectedIndex);
        else if (root.effectiveMode === "calc" && calcLoader.item) calcLoader.item.scrollToIndex(root.selectedIndex);
        else if (root.effectiveMode === "cmds" && cmdsLoader.item) cmdsLoader.item.scrollToIndex(root.selectedIndex);
        else if (root.effectiveMode === "emoji" && emojiLoader.item) emojiLoader.item.scrollToIndex(root.selectedIndex);
        else if (root.effectiveMode === "windows" && windowsLoader.item) windowsLoader.item.scrollToIndex(root.selectedIndex);
    }

    function launchEntry(entry: var, forceTerminal: bool): void {
        if (!entry)
            return;
        ShellState.recordAppLaunch(entry.id || entry.name || "");
        if ((forceTerminal || entry.runInTerminal) && entry.command && entry.command.length > 0) {
            Quickshell.execDetached([Quickshell.shellPath("scripts/launch-app.sh"), "terminal-exec"].concat(entry.command));
        } else {
            entry.execute();
        }
        root.closeRequested();
    }

    function cycleMode(delta: int): void {
        const order = ["apps", "clip", "snippets", "calc", "cmds", "emoji", "windows"];
        const idx = Math.max(0, order.indexOf(root.effectiveMode));
        const next = order[(idx + delta + order.length) % order.length];
        root.openInMode(next);
    }

    function runQuickCommand(cmdId: string): void {
        if (cmdId === "snippets") {
            root.openInMode("snippets");
            return;
        }
        if (cmdId === "win-jump") {
            root.openInMode("windows");
            return;
        }
        root.closeRequested();
        if (cmdId === "lock") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/lock.sh")]);
        } else if (cmdId === "dark-light") {
            Theme.toggleScheme();
        } else if (cmdId === "rand-wp") {
            Theme.randomWallpaper();
        } else if (cmdId === "mode-cycle") {
            Theme.cycleShellMode();
        } else if (cmdId === "mode-default") {
            Theme.setShellMode("default");
        } else if (cmdId === "mode-blur") {
            Theme.setShellMode("blur");
        } else if (cmdId === "mode-neon") {
            Theme.setShellMode("neon");
        } else if (cmdId === "mode-minimal") {
            Theme.setShellMode("minimal");
        } else if (cmdId === "mode-retro") {
            Theme.setShellMode("retro");
        } else if (cmdId === "mode-oled") {
            Theme.setShellMode("oled");
        } else if (cmdId === "mode-simple") {
            Theme.setShellMode("simple");
        } else if (cmdId === "vibe-aurora") {
            Theme.applyVibe("aurora-glass");
        } else if (cmdId === "vibe-oled") {
            Theme.applyVibe("oled-stealth");
        } else if (cmdId === "vibe-neon") {
            Theme.applyVibe("neon-cyber");
        } else if (cmdId === "dnd") {
            ShellState.toggleDnd();
        } else if (cmdId === "awake") {
            ShellState.toggleKeepAwake();
        } else if (cmdId === "shot-area") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/screenshot.sh"), "--area"]);
        } else if (cmdId === "shot-win") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/screenshot.sh"), "--window"]);
        } else if (cmdId === "shot-full") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/screenshot.sh"), "--full"]);
        } else if (cmdId === "captures") {
            root.openCaptureHubRequested();
        } else if (cmdId === "distro-stat") {
            root.openSettingsRequested("system");
        } else if (cmdId === "color-pick") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/screenshot.sh"), "--color"]);
        } else if (cmdId === "record-area") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/record-screen.sh"), "toggle", "--area"]);
        } else if (cmdId === "keybinds") {
            root.openKeybindsRequested();
        } else if (cmdId === "win-switch") {
            Quickshell.execDetached(["qs", "ipc", "call", "island", "toggleWindowSwitcher"]);
        } else if (cmdId === "power-menu") {
            Quickshell.execDetached(["qs", "ipc", "call", "island", "togglePowerOverlay"]);
        } else if (cmdId === "sleep-30") {
            ShellState.startSleepTimer(30, "poweroff", true);
        } else if (cmdId === "sleep-60") {
            ShellState.startSleepTimer(60, "poweroff", true);
        } else if (cmdId === "sleep-cancel") {
            ShellState.cancelSleepTimer();
        } else if (cmdId === "game-mode") {
            ShellState.toggleGameMode();
        } else if (cmdId === "sync-sddm") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/sync-sddm-theme.sh")]);
        } else if (cmdId === "open-sddm") {
            root.openSettingsRequested("sddm");
        } else if (cmdId === "writer") {
            Quickshell.execDetached(["qs", "ipc", "call", "island", "toggleEditor"]);
        } else if (cmdId === "player") {
            Quickshell.execDetached(["qs", "ipc", "call", "island", "togglePlayer"]);
        } else if (cmdId === "refresh-wx") {
            ShellState.refreshWeather(true);
        } else if (cmdId === "store") {
            root.openStoreRequested();
        } else if (cmdId === "debloat") {
            root.openSettingsRequested("debloat");
        } else if (cmdId === "split-set") {
            root.openSettingsRequested("split");
        } else if (cmdId === "seq-set") {
            root.openSettingsRequested("sequoia");
        } else if (cmdId === "files") {
            root.openFilesRequested("");
        } else if (cmdId === "settings" || cmdId === "open-appearance") {
            root.openSettingsRequested("appearance");
        } else if (cmdId === "open-showcase") {
            root.openSettingsRequested("showcase");
        } else if (cmdId === "toggle-dock") {
            ShellState.toggleDock();
        } else if (cmdId === "toggle-widgets") {
            ShellState.toggleDesktopWidgets();
        } else if (cmdId === "toggle-widgets-lock") {
            ShellState.toggleWidgetsLocked();
        } else if (cmdId === "toggle-spectrum") {
            ShellState.toggleAudioSpectrum();
        } else if (cmdId === "toggle-lyrics") {
            ShellState.toggleLyrics();
        } else if (cmdId === "open-display") {
            root.openSettingsRequested("displays");
        } else if (cmdId === "open-audio") {
            root.openSettingsRequested("audio");
        } else if (cmdId === "open-shortcuts") {
            root.openSettingsRequested("shortcuts");
        } else if (cmdId === "open-monitor") {
            root.openSettingsRequested("monitor");
        } else if (cmdId === "open-windows") {
            root.openSettingsRequested("windows");
        } else if (cmdId === "doctor") {
            root.openSettingsRequested("system");
        } else if (cmdId === "toggle-mute") {
            MangoState.toggleMute();
        } else if (cmdId === "cycle-sink") {
            MangoState.cycleAudioSink();
        } else if (cmdId === "night-light") {
            ShellState.setNightLight(!ShellState.nightLightEnabled, ShellState.nightLightTemp);
        } else if (cmdId === "net-speed") {
            ShellState.setPref("barShowNetSpeed", !ShellState.barShowNetSpeed);
        } else if (cmdId === "eth-share") {
            ShellState.toggleEthShare();
        } else if (cmdId === "open-network") {
            root.openSettingsRequested("network");
        } else if (cmdId === "pip-toggle") {
            ShellState.togglePip();
        } else if (cmdId === "pip-corner") {
            ShellState.cyclePipCorner();
        } else if (cmdId === "kb-layout") {
            MangoState.switchKeyboardLayout();
        } else if (cmdId === "focus-timer") {
            ShellState.toggleTimer();
        } else if (cmdId === "notifications") {
            Quickshell.execDetached(["qs", "ipc", "call", "island", "toggleNotifications"]);
        } else if (cmdId === "hub-cycle") {
            ShellState.cycleHubUiStyle();
        } else if (cmdId === "bar-cycle") {
            ShellState.cycleBarUiStyle();
        } else if (cmdId === "anim-speed") {
            ShellState.cycleUiAnimSpeed();
        } else if (cmdId === "warm-cache") {
            ShellState.setPref("warmPanelCache", !ShellState.warmPanelCache);
        } else if (cmdId === "clear-notifs") {
            ShellState.clearHistory();
        } else if (cmdId === "reload-wm") {
            Quickshell.execDetached(["mmsg", "dispatch", "reload_config"]);
        } else if (cmdId === "restart-qs") {
            Quickshell.execDetached([Quickshell.shellPath("scripts/launch-shell.sh"), "--restart"]);
        }
    }

    function activateSelected(keepOpen: bool): void {
        if (root.effectiveMode === "apps" && root.directActionInfo !== null) {
            root.launchDirectAction(root.directActionInfo, !!keepOpen);
            return;
        }
        if (root.effectiveMode === "apps" && root.filteredApps.length === 0 && root.cleanQuery.length > 0) {
            root.launchWebSearch(root.cleanQuery);
            return;
        }
        const idx = root.selectedIndex;
        if (root.effectiveMode === "apps" && idx < root.filteredApps.length) {
            launchEntry(root.filteredApps[idx], false);
        } else if (root.effectiveMode === "clip" && idx < root.filteredClipboard.length) {
            runClipboardAction("copy", root.filteredClipboard[idx].id, !!keepOpen);
        } else if (root.effectiveMode === "snippets" && idx < root.filteredSnippets.length) {
            runSnippetAction("copy", root.filteredSnippets[idx].id, !!keepOpen);
        } else if (root.effectiveMode === "calc" && idx < root.calcResults.length) {
            const item = root.calcResults[idx];
            if (!item.isHistory && root.cleanQuery.length > 0)
                root.recordCalcHistory(root.cleanQuery, item.copyVal);
            if (keepOpen) {
                searchInput.text = "= " + String(item.copyVal || "");
                searchInput.forceActiveFocus();
            } else {
                copyPlainText(item.copyVal);
                root.closeRequested();
            }
        } else if (root.effectiveMode === "cmds" && idx < root.filteredCommands.length) {
            runQuickCommand(root.filteredCommands[idx].id);
        } else if (root.effectiveMode === "windows" && idx < root.filteredWindows.length) {
            root.focusWindowClient(root.filteredWindows[idx]);
        } else if (root.effectiveMode === "emoji" && idx < root.filteredEmojis.length) {
            pickEmoji(root.filteredEmojis[idx].g, !!keepOpen);
        }
    }

    readonly property bool anyInputFocused: searchInput.activeFocus || (snippetsLoader.item ? !!snippetsLoader.item.hasInputFocus : false)
    onAnyInputFocusedChanged: root.searchFocusChanged(anyInputFocused)

    // --- M3 Expressive Spotlight Search / App Drawer Header (DarkShadowShell LauncherM3) ---
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: 56
        Layout.minimumHeight: 56
        Layout.maximumHeight: 56
        radius: Theme.r(28)
        color: searchInput.activeFocus ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
        border.width: 1
        border.color: Theme.m3Line

        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animNormal } }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 18
            anchors.rightMargin: 14
            spacing: 12

            Text {
                text: {
                    if (root.effectiveMode === "clip") return "󰅌";
                    if (root.effectiveMode === "snippets") return "󰅍";
                    if (root.effectiveMode === "calc") return "󰪚";
                    if (root.effectiveMode === "cmds") return "󰘳";
                    if (root.effectiveMode === "emoji") return "󰞅";
                    if (root.effectiveMode === "windows") return "󰖯";
                    return "󰍉";
                }
                font.family: Theme.iconFont
                font.pixelSize: 21
                color: Theme.m3Primary
                rotation: searchInput.text.length > 0 ? -12 : 0
                Behavior on rotation { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animSlow; easing.type: Theme.m3Springy } }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: searchInput.text.length === 0
                    text: {
                        if (root.effectiveMode === "clip") return "Search clipboard history...";
                        if (root.effectiveMode === "snippets") return "Search snippets by title, tag, or body...";
                        if (root.effectiveMode === "calc") return "Math, units (100f to c), now/epoch, time <city>, uuid, pass, b64, #hex...";
                        if (root.effectiveMode === "cmds") return "Search desktop commands...";
                        if (root.effectiveMode === "emoji") return "Search emojis & Nerd Font icons...";
                        if (root.effectiveMode === "windows") return "Jump to open window by title, app, or tag...";
                        return "Search apps, @ windows, $ run, ? web, > cmds, ; snippets, = math...";
                    }
                    elide: Text.ElideRight
                    width: parent.width
                    font.family: Theme.fontFamily
                    font.pixelSize: 15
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
                    font.pixelSize: 16
                    clip: true

                    onTextChanged: {
                        root.query = text;
                        root.selectedIndex = 0;
                    }

                    Keys.onPressed: event => {
                        if (event.modifiers & Qt.AltModifier) {
                            const modes = ["apps", "clip", "snippets", "calc", "cmds", "emoji", "windows"];
                            let mIdx = -1;
                            if (event.key === Qt.Key_1) mIdx = 0;
                            else if (event.key === Qt.Key_2) mIdx = 1;
                            else if (event.key === Qt.Key_3) mIdx = 2;
                            else if (event.key === Qt.Key_4) mIdx = 3;
                            else if (event.key === Qt.Key_5) mIdx = 4;
                            else if (event.key === Qt.Key_6) mIdx = 5;
                            else if (event.key === Qt.Key_7) mIdx = 6;
                            if (mIdx >= 0) {
                                root.openInMode(modes[mIdx]);
                                event.accepted = true;
                                return;
                            }
                        }
                        if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
                            root.cycleMode(event.key === Qt.Key_Backtab ? -1 : 1);
                            event.accepted = true;
                            return;
                        }
                        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_P) {
                            const idx = root.selectedIndex;
                            if (root.effectiveMode === "apps" && idx < root.filteredApps.length) {
                                const ent = root.filteredApps[idx];
                                ShellState.togglePinnedApp(ent.id || ent.name || "");
                                event.accepted = true;
                                return;
                            } else if (root.effectiveMode === "clip" && idx < root.filteredClipboard.length) {
                                root.runClipboardAction("pin", root.filteredClipboard[idx].id, false);
                                event.accepted = true;
                                return;
                            } else if (root.effectiveMode === "snippets" && idx < root.filteredSnippets.length) {
                                root.runSnippetAction("pin", root.filteredSnippets[idx].id, false);
                                event.accepted = true;
                                return;
                            }
                        }
                        if (root.effectiveMode === "windows" && (event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
                            const idx = root.selectedIndex;
                            if (idx < root.filteredWindows.length) {
                                root.toggleWindowFloat(root.filteredWindows[idx]);
                                event.accepted = true;
                                return;
                            }
                        }
                        if (root.effectiveMode === "snippets" && (event.modifiers & Qt.ControlModifier)) {
                            if (event.key === Qt.Key_N) {
                                root.openSnippetComposer(false, "", null);
                                event.accepted = true;
                                return;
                            } else if (event.key === Qt.Key_V && (event.modifiers & Qt.ShiftModifier)) {
                                root.openSnippetComposer(true, "", null);
                                event.accepted = true;
                                return;
                            }
                        }
                        if ((event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_Delete) {
                            const idx = root.selectedIndex;
                            if (root.effectiveMode === "clip" && idx < root.filteredClipboard.length) {
                                root.runClipboardAction("delete", root.filteredClipboard[idx].id, false);
                                event.accepted = true;
                                return;
                            } else if (root.effectiveMode === "snippets" && idx < root.filteredSnippets.length) {
                                root.runSnippetAction("delete", root.filteredSnippets[idx].id, false);
                                event.accepted = true;
                                return;
                            } else if (root.effectiveMode === "windows" && idx < root.filteredWindows.length) {
                                root.closeWindowClient(root.filteredWindows[idx]);
                                event.accepted = true;
                                return;
                            }
                        }
                        if (root.effectiveMode === "clip" && event.key === Qt.Key_Space && searchInput.text.length === 0) {
                            const idx = root.selectedIndex;
                            if (idx < root.filteredClipboard.length) {
                                const cid = Number(root.filteredClipboard[idx].id || 0);
                                root.expandedClipId = (root.expandedClipId === cid) ? 0 : cid;
                                event.accepted = true;
                                return;
                            }
                        }
                    }

                    Keys.onLeftPressed: event => {
                        if (text.length === 0 && (root.inAppGrid || root.effectiveMode === "emoji")) {
                            root.moveSelection(-1);
                            event.accepted = true;
                        }
                    }
                    Keys.onRightPressed: event => {
                        if (text.length === 0 && (root.inAppGrid || root.effectiveMode === "emoji")) {
                            root.moveSelection(1);
                            event.accepted = true;
                        }
                    }
                    Keys.onUpPressed: {
                        const emCols = (emojiLoader.item && emojiLoader.item.gridCols) ? emojiLoader.item.gridCols : 6;
                        const step = root.inAppGrid ? -appGrid.gridCols : (root.effectiveMode === "emoji" ? -emCols : -1);
                        root.moveSelection(step);
                    }
                    Keys.onDownPressed: {
                        const emCols = (emojiLoader.item && emojiLoader.item.gridCols) ? emojiLoader.item.gridCols : 6;
                        const step = root.inAppGrid ? appGrid.gridCols : (root.effectiveMode === "emoji" ? emCols : 1);
                        root.moveSelection(step);
                    }
                    Keys.onTabPressed: event => {
                        if (event.modifiers & Qt.ControlModifier) {
                            root.cycleMode(1);
                            event.accepted = true;
                        } else {
                            root.moveSelection(1);
                        }
                    }
                    Keys.onBacktabPressed: event => {
                        if (event.modifiers & Qt.ControlModifier) {
                            root.cycleMode(-1);
                            event.accepted = true;
                        } else {
                            root.moveSelection(-1);
                        }
                    }
                    Keys.onReturnPressed: event => root.activateSelected(!!(event.modifiers & Qt.ShiftModifier))
                    Keys.onEnterPressed: event => root.activateSelected(!!(event.modifiers & Qt.ShiftModifier))
                    Keys.onEscapePressed: {
                        if (root.contextAppEntry)
                            root.contextAppEntry = null;
                        else if (text.length > 0)
                            text = "";
                        else
                            root.closeRequested();
                    }
                }
            }

            Rectangle {
                visible: searchInput.text.length > 0
                implicitWidth: 30
                implicitHeight: 30
                radius: Theme.r(clrSearchMouse.pressed ? 10 : 15)
                scale: clrSearchMouse.pressed ? 0.90 : 1.0
                color: clrSearchMouse.containsMouse ? Theme.m3SurfaceC : Theme.m3SurfaceHigh
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Text {
                    anchors.centerIn: parent
                    text: "󰅖"
                    font.family: Theme.iconFont
                    font.pixelSize: 13
                    color: Theme.m3InkDim
                }

                MouseArea {
                    id: clrSearchMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        searchInput.text = "";
                        searchInput.forceActiveFocus();
                    }
                }
            }
        }
    }

    function ensureActiveModeChipVisible(): void {
        if (!modeFlick || !modeChipRow)
            return;
        for (let i = 0; i < modeRepeater.count; i++) {
            const it = modeRepeater.itemAt(i);
            if (it && it.selected) {
                const left = it.x;
                const right = it.x + it.width;
                if (left < modeFlick.contentX)
                    modeFlick.contentX = left;
                else if (right > modeFlick.contentX + modeFlick.width)
                    modeFlick.contentX = Math.max(0, right - modeFlick.width);
                break;
            }
        }
    }

    // --- M3 Expressive Morphing Mode Chips Row ---
    RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: 34
        Layout.minimumHeight: 34
        Layout.maximumHeight: 34
        spacing: 6

            Flickable {
                id: modeFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: modeChipRow.implicitWidth
                contentHeight: height
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                WheelHandler {
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: event => {
                        const d = Math.abs(event.pixelDelta.x) > Math.abs(event.pixelDelta.y)
                            ? event.pixelDelta.x
                            : (event.angleDelta.y !== 0 ? event.angleDelta.y : event.pixelDelta.y);
                        const maxX = Math.max(0, modeFlick.contentWidth - modeFlick.width);
                        modeFlick.contentX = Math.max(0, Math.min(maxX, modeFlick.contentX - d * 0.6));
                        event.accepted = true;
                    }
                }

                RowLayout {
                    id: modeChipRow
                    height: parent.height
                    spacing: 6

                Repeater {
                    id: modeRepeater
                    model: [
                        { id: "apps",     label: "Apps",      icon: "󰀻" },
                        { id: "clip",     label: "Clipboard", icon: "󰅌" },
                        { id: "snippets", label: "Snippets",  icon: "󰅍" },
                        { id: "calc",     label: "Calc",      icon: "󰪚" },
                        { id: "cmds",     label: "Commands",  icon: "󰘳" },
                        { id: "emoji",    label: "Emoji",     icon: "󰞅" },
                        { id: "windows",  label: "Windows",   icon: "󰖯" }
                    ]

                    delegate: Rectangle {
                        id: modeBtn
                        required property var modelData
                        readonly property bool selected: root.effectiveMode === modeBtn.modelData.id

                        implicitHeight: 32
                        implicitWidth: modeContent.implicitWidth + 20
                        radius: Theme.r(modeMouse.pressed ? 8 : (modeBtn.selected ? 10 : 16))
                        scale: modeMouse.pressed ? 0.94 : 1.0
                        color: modeBtn.selected
                            ? Theme.m3PrimaryContainer
                            : (modeMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                        border.width: modeBtn.selected ? 0 : 1
                        border.color: Theme.m3Line

                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        RowLayout {
                            id: modeContent
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                text: modeBtn.selected ? "󰄬" : modeBtn.modelData.icon
                                font.family: Theme.iconFont
                                font.pixelSize: 12
                                color: modeBtn.selected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                            }

                            Text {
                                text: modeBtn.modelData.label
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                font.weight: modeBtn.selected ? Font.Bold : Font.Medium
                                color: modeBtn.selected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                            }
                        }

                        MouseArea {
                            id: modeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.openInMode(modeBtn.modelData.id);
                                searchInput.forceActiveFocus();
                            }
                        }
                    }
                }
            }
        }

        // Clear Calc History button
        Rectangle {
            visible: root.effectiveMode === "calc" && root.cleanQuery.length === 0 && root.calcHistory.length > 0
            implicitHeight: 32
            implicitWidth: clrCalcLbl.implicitWidth + 18
            radius: Theme.r(clrCalcMouse.pressed ? 10 : 16)
            scale: clrCalcMouse.pressed ? 0.94 : 1.0
            color: clrCalcMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceC
            border.width: 1
            border.color: clrCalcMouse.containsMouse ? Theme.m3Error : Theme.m3Line
            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

            Text {
                id: clrCalcLbl
                anchors.centerIn: parent
                text: "Clear History"
                font.family: Theme.fontFamily
                font.pixelSize: 10
                font.weight: Font.Bold
                color: clrCalcMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
            }

            MouseArea {
                id: clrCalcMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.calcHistory = []
            }
        }

        // Clear unpinned clipboard entries button (2-step confirm)
        Rectangle {
            visible: root.effectiveMode === "clip" && root.clipboardItems.length > 0
            implicitHeight: 32
            implicitWidth: clrClipLbl.implicitWidth + 18
            radius: Theme.r(clrClipMouse.pressed ? 10 : 16)
            scale: clrClipMouse.pressed ? 0.94 : 1.0
            color: root.confirmClearClip
                ? Theme.m3Error
                : (clrClipMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceC)
            border.width: 1
            border.color: (root.confirmClearClip || clrClipMouse.containsMouse) ? Theme.m3Error : Theme.m3Line
            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

            Text {
                id: clrClipLbl
                anchors.centerIn: parent
                text: root.confirmClearClip ? "Confirm Clear?" : "Clear Unpinned"
                font.family: Theme.fontFamily
                font.pixelSize: 10
                font.weight: Font.Bold
                color: root.confirmClearClip ? Theme.m3OnError : (clrClipMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim)
            }

            MouseArea {
                id: clrClipMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (!root.confirmClearClip) {
                        root.confirmClearClip = true;
                        clipClearResetTimer.restart();
                    } else {
                        root.runClipboardAction("clear", 0, false);
                    }
                }
            }
        }

        // Snippet Composer Quick Actions
        RowLayout {
            visible: root.effectiveMode === "snippets"
            spacing: 6

            Rectangle {
                implicitHeight: 32
                implicitWidth: newSnipLbl.implicitWidth + 18
                radius: Theme.r(newSnipMouse.pressed ? 10 : 16)
                scale: newSnipMouse.pressed ? 0.94 : 1.0
                color: (root.composerOpen && !root._composerClipboardMode && root.editingSnippetId === 0)
                    ? Theme.m3Primary
                    : (newSnipMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Text {
                    id: newSnipLbl
                    anchors.centerIn: parent
                    text: "+ New"
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    color: (root.composerOpen && !root._composerClipboardMode && root.editingSnippetId === 0) ? Theme.m3OnPrimary : Theme.m3Ink
                }

                MouseArea {
                    id: newSnipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.composerOpen && !root._composerClipboardMode && root.editingSnippetId === 0) {
                            root.composerOpen = false;
                            searchInput.forceActiveFocus();
                        } else {
                            root.openSnippetComposer(false, "", null);
                        }
                    }
                }
            }

            Rectangle {
                implicitHeight: 32
                implicitWidth: clipSnipLbl.implicitWidth + 18
                radius: Theme.r(clipSnipMouse.pressed ? 10 : 16)
                scale: clipSnipMouse.pressed ? 0.94 : 1.0
                color: (root.composerOpen && root._composerClipboardMode)
                    ? Theme.m3Primary
                    : (clipSnipMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Text {
                    id: clipSnipLbl
                    anchors.centerIn: parent
                    text: "+ Clipboard"
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    font.weight: Font.Bold
                    color: (root.composerOpen && root._composerClipboardMode) ? Theme.m3OnPrimary : Theme.m3InkDim
                }

                MouseArea {
                    id: clipSnipMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.composerOpen && root._composerClipboardMode) {
                            root.composerOpen = false;
                            searchInput.forceActiveFocus();
                        } else {
                            root.openSnippetComposer(true, "", null);
                        }
                    }
                }
            }
        }
    }

    // --- Quick Web Search / Direct URL / File Path / Zero-Result Fallback Card ---
    readonly property var _fallbackAction: {
        if (root.directActionInfo)
            return root.directActionInfo;
        if (root.effectiveMode === "apps" && root.filteredApps.length === 0 && root.cleanQuery.length > 0)
            return { kind: "web", query: root.cleanQuery, title: "Search web for \"" + root.cleanQuery + "\"", engine: "DuckDuckGo (!g !gh !yt !aw !rs !mdn !w)", url: "https://duckduckgo.com/?q=" + encodeURIComponent(root.cleanQuery), icon: "󰖟" };
        return null;
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: false
        visible: root._fallbackAction !== null
        implicitHeight: 62
        radius: Theme.r(webSearchMouse.pressed ? 16 : 22)
        scale: webSearchMouse.pressed ? 0.985 : 1.0
        color: Theme.m3PrimaryContainer
        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 14
            spacing: 12

            Rectangle {
                implicitWidth: 38
                implicitHeight: 38
                radius: Theme.r(19)
                color: Theme.m3Primary
                Text { anchors.centerIn: parent; text: root._fallbackAction ? root._fallbackAction.icon : "󰖟"; font.family: Theme.iconFont; font.pixelSize: 18; color: Theme.m3OnPrimary }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: root._fallbackAction ? root._fallbackAction.title : ""
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                    font.weight: Font.Bold
                    color: Theme.m3OnPrimaryContainer
                }
                Text {
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                    text: (root._fallbackAction ? root._fallbackAction.engine : "") + " · Press Enter to open"
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    color: Theme.m3OnPrimaryContainer
                }
            }

            Rectangle {
                implicitHeight: 26
                implicitWidth: webGoLbl.implicitWidth + 16
                radius: Theme.r(13)
                color: Theme.m3Primary
                Text { id: webGoLbl; anchors.centerIn: parent; text: root._fallbackAction ? (root._fallbackAction.kind === "path" ? "Files" : (root._fallbackAction.kind === "shell" ? "Run" : "Open")) : "Open"; font.family: Theme.fontFamily; font.pixelSize: 10; font.weight: Font.Bold; color: Theme.m3OnPrimary }
            }
        }

        MouseArea {
            id: webSearchMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: mouse => root.launchDirectAction(root._fallbackAction, !!(mouse.modifiers & Qt.ShiftModifier))
        }
    }

    // --- Quick Launch Shelf (Apps Home View, DarkShadowShell LauncherM3 strip) ---
    ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: false
        visible: root.inAppGrid && root.quickLaunchApps.length > 0
        spacing: 6

        Text {
            text: "Quick Launch"
            font.family: Theme.fontFamily
            font.pixelSize: 11
            font.weight: Font.DemiBold
            color: Theme.m3Primary
            leftPadding: 4
        }

        Row {
            Layout.alignment: Qt.AlignHCenter
            spacing: 8

            Repeater {
                model: root.quickLaunchApps

                delegate: Rectangle {
                    id: qTile
                    required property var modelData
                    readonly property bool isPinned: ShellState.isAppPinned(qTile.modelData.id || qTile.modelData.name || "")
                    width: Math.max(90, Math.min(114, Math.floor((root.width - 48) / Math.max(1, root.quickLaunchApps.length))))
                    height: 86
                    radius: Theme.r(qMouse.pressed ? 16 : 22)
                    scale: qMouse.pressed ? 0.93 : 1.0
                    color: qMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent"

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Rectangle {
                        visible: qTile.isPinned
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 6
                        implicitWidth: 16
                        implicitHeight: 16
                        radius: 8
                        color: Theme.m3PrimaryContainer
                        z: 2
                        Text {
                            anchors.centerIn: parent
                            text: "󰐃"
                            font.family: Theme.iconFont
                            font.pixelSize: 9
                            color: Theme.m3OnPrimaryContainer
                        }
                    }

                    Column {
                        anchors.centerIn: parent
                        width: parent.width - 12
                        spacing: 6

                        Item {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 44
                            height: 44

                            IconImage {
                                id: qIcon
                                anchors.fill: parent
                                asynchronous: true
                                readonly property string resolvedIcon: LauncherIndex.resolveIcon(qTile.modelData.icon)
                                source: resolvedIcon
                                visible: resolvedIcon.length > 0 && status === Image.Ready
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: Theme.r(14)
                                visible: !qIcon.visible
                                color: Theme.m3SecondaryContainer

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰣆"
                                    font.family: Theme.iconFont
                                    font.pixelSize: 20
                                    color: Theme.m3OnSecondaryContainer
                                }
                            }
                        }

                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            text: qTile.modelData.name || ""
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: Theme.m3Ink
                        }
                    }

                    MouseArea {
                        id: qMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton)
                                root.contextAppEntry = qTile.modelData;
                            else
                                root.launchEntry(qTile.modelData, false);
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            color: Theme.m3Line
        }
    }

    // --- Results Container (open surface, zero clashing cards around every row) ---
    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true

        // 1A. Applications A-to-Z Icon Grid (Home Drawer when query is empty)
        GridView {
            id: appGrid
            readonly property int gridCols: Math.max(4, Math.min(6, Math.floor(Math.max(400, width) / 118)))
            readonly property bool shownMode: root.inAppGrid && root.filteredApps.length > 0
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            anchors.fill: parent
            cellWidth: Math.floor(width / gridCols)
            cellHeight: 88
            cacheBuffer: 176
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: appGrid.shownMode ? root.filteredApps : []

            delegate: Rectangle {
                id: gridTile
                required property var modelData
                required property int index
                readonly property bool isSelected: gridTile.index === root.selectedIndex

                width: Math.max(88, appGrid.cellWidth - 4)
                height: 84
                radius: Theme.r(gridMouse.pressed ? 16 : 22)
                scale: gridMouse.pressed ? 0.94 : 1.0
                color: gridTile.isSelected
                    ? Theme.m3PrimaryContainer
                    : (gridMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")

                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Column {
                    anchors.centerIn: parent
                    width: parent.width - 14
                    spacing: 6

                    Item {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 44
                        height: 44

                        IconImage {
                            id: gridIcon
                            anchors.fill: parent
                            asynchronous: true
                            readonly property string resolvedIcon: LauncherIndex.resolveIcon(gridTile.modelData.icon)
                            source: resolvedIcon
                            visible: resolvedIcon.length > 0 && status === Image.Ready
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.r(14)
                            visible: !gridIcon.visible
                            color: gridTile.isSelected ? Theme.m3Primary : Theme.m3SurfaceHigh

                            Text {
                                anchors.centerIn: parent
                                text: "󰣆"
                                font.family: Theme.iconFont
                                font.pixelSize: 20
                                color: gridTile.isSelected ? Theme.m3OnPrimary : Theme.m3InkDim
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        text: gridTile.modelData.name || ""
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        font.weight: gridTile.isSelected ? Font.Bold : Font.Medium
                        color: gridTile.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                    }
                }

                MouseArea {
                    id: gridMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.selectedIndex = gridTile.index
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton)
                            root.contextAppEntry = gridTile.modelData;
                        else
                            root.launchEntry(gridTile.modelData, !!(mouse.modifiers & Qt.ShiftModifier));
                    }
                }
            }
        }

        // 1B. Applications Spotlight List (when searching)
        ListView {
            id: appList
            readonly property bool shownMode: root.effectiveMode === "apps" && !root.inAppGrid && root.webSearchQuery.length === 0
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            anchors.fill: parent
            spacing: 4
            cacheBuffer: 180
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: appList.shownMode ? root.filteredApps : []

            delegate: Rectangle {
                id: appRow
                required property var modelData
                required property int index

                readonly property bool isSelected: appRow.index === root.selectedIndex

                width: appList.width
                height: 58
                radius: Theme.r(rowMouse.pressed ? 16 : 22)
                scale: rowMouse.pressed ? 0.985 : 1.0
                color: appRow.isSelected
                    ? Theme.m3PrimaryContainer
                    : (rowMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")

                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 14
                    spacing: 12

                    Item {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 38
                        implicitHeight: 38

                        IconImage {
                            id: appIcon
                            anchors.fill: parent
                            asynchronous: true
                            readonly property string resolvedIcon: LauncherIndex.resolveIcon(appRow.modelData.icon)
                            source: resolvedIcon
                            visible: resolvedIcon.length > 0 && status === Image.Ready
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.r(12)
                            visible: !appIcon.visible
                            color: appRow.isSelected ? Theme.m3Primary : Theme.m3SurfaceHigh

                            Text {
                                anchors.centerIn: parent
                                text: "󰣆"
                                font.family: Theme.iconFont
                                font.pixelSize: 17
                                color: appRow.isSelected ? Theme.m3OnPrimary : Theme.m3InkDim
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            text: appRow.modelData.name || ""
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            font.family: Theme.fontFamily
                            font.pixelSize: 13
                            font.weight: appRow.isSelected ? Font.Bold : Font.DemiBold
                            color: appRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                        }

                        Text {
                            Layout.fillWidth: true
                            visible: {
                                const sub = String(appRow.modelData.genericName || appRow.modelData.comment || "").trim();
                                const nm = String(appRow.modelData.name || "").trim();
                                return sub.length > 0 && sub.toLowerCase() !== nm.toLowerCase();
                            }
                            text: appRow.modelData.genericName || appRow.modelData.comment || ""
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            color: appRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                        }
                    }

                    Rectangle {
                        visible: appRow.isSelected
                        implicitHeight: 26
                        implicitWidth: openHintLbl.implicitWidth + 16
                        radius: Theme.r(13)
                        color: Theme.m3Primary

                        Text {
                            id: openHintLbl
                            anchors.centerIn: parent
                            text: "Open"
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: Theme.m3OnPrimary
                        }
                    }
                }

                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.selectedIndex = appRow.index
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton)
                            root.contextAppEntry = appRow.modelData;
                        else
                            root.launchEntry(appRow.modelData, !!(mouse.modifiers & Qt.ShiftModifier));
                    }
                }
            }
        }

        // Right-Click App Context Action Bar
        Rectangle {
            id: appCtxBar
            visible: root.effectiveMode === "apps" && root.contextAppEntry !== null
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 6
            height: 44
            radius: Theme.r(16)
            color: Theme.m3SurfaceHighest
            border.width: 1
            border.color: Theme.m3Primary
            z: 20

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 10
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: root.contextAppEntry ? String(root.contextAppEntry.name || "") : ""
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: ctxPinLbl.implicitWidth + 14
                    radius: Theme.r(13)
                    color: Theme.m3PrimaryContainer
                    Text {
                        id: ctxPinLbl
                        anchors.centerIn: parent
                        text: root.contextAppEntry && ShellState.isAppPinned(root.contextAppEntry.id || root.contextAppEntry.name || "") ? "Unpin" : "Pin Top"
                        font.family: Theme.fontFamily
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Theme.m3OnPrimaryContainer
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.contextAppEntry)
                                ShellState.togglePinnedApp(root.contextAppEntry.id || root.contextAppEntry.name || "");
                            root.contextAppEntry = null;
                        }
                    }
                }

                Rectangle {
                    visible: root.contextAppEntry && root.contextAppEntry.command && root.contextAppEntry.command.length > 0
                    implicitHeight: 26
                    implicitWidth: ctxTermLbl.implicitWidth + 14
                    radius: Theme.r(13)
                    color: Theme.m3SurfaceC
                    Text {
                        id: ctxTermLbl
                        anchors.centerIn: parent
                        text: "Terminal"
                        font.family: Theme.fontFamily
                        font.pixelSize: 10
                        font.weight: Font.Medium
                        color: Theme.m3Ink
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const ent = root.contextAppEntry;
                            root.contextAppEntry = null;
                            if (ent)
                                root.launchEntry(ent, true);
                        }
                    }
                }

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: ctxHideLbl.implicitWidth + 14
                    radius: Theme.r(13)
                    color: Theme.m3ErrorContainer
                    Text {
                        id: ctxHideLbl
                        anchors.centerIn: parent
                        text: "Hide"
                        font.family: Theme.fontFamily
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Theme.m3OnErrorContainer
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const ent = root.contextAppEntry;
                            if (ent) {
                                const cid = String(ent.id || ent.name || "").replace(/\.desktop$/i, "").toLowerCase().trim();
                                if (cid.length > 0) {
                                    Quickshell.execDetached([
                                        Quickshell.shellPath("scripts/manage-settings.sh"),
                                        "hidden-apps-add", "id", cid
                                    ]);
                                }
                            }
                            root.contextAppEntry = null;
                        }
                    }
                }

                Rectangle {
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: 12
                    color: Theme.m3SurfaceC
                    Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: 11; color: Theme.m3InkDim }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.contextAppEntry = null
                    }
                }
            }
        }

        // 2. Clipboard History List + Filters + Inline Preview (Lazy Loaded)
        Loader {
            id: clipLoader
            anchors.fill: parent
            readonly property bool shownMode: root.effectiveMode === "clip"
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            active: root._loadedClip
            sourceComponent: clipViewComp
        }

        Component {
            id: clipViewComp

            ColumnLayout {
                id: clipWrap
                spacing: 6
                function scrollToIndex(idx: int): void {
                    clipList.positionViewAtIndex(idx, ListView.Contain);
                }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: [
                        { id: "all",    label: "All" },
                        { id: "pinned", label: "Pinned" },
                        { id: "text",   label: "Text" },
                        { id: "images", label: "Images" }
                    ]
                    delegate: Rectangle {
                        id: cfChip
                        required property var modelData
                        readonly property bool active: root.clipFilter === cfChip.modelData.id
                        implicitHeight: 26
                        implicitWidth: cfLbl.implicitWidth + 16
                        radius: Theme.r(13)
                        scale: cfMouse.pressed ? 0.94 : 1.0
                        color: cfChip.active ? Theme.m3Primary : (cfMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: cfLbl
                            anchors.centerIn: parent
                            text: cfChip.modelData.label
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.weight: cfChip.active ? Font.Bold : Font.Medium
                            color: cfChip.active ? Theme.m3OnPrimary : Theme.m3InkDim
                        }

                        MouseArea {
                            id: cfMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.clipFilter = cfChip.modelData.id;
                                root.selectedIndex = 0;
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: root.filteredClipboard.length > 0
                    text: "Space Preview · Ctrl+P Pin"
                    font.family: Theme.fontFamily
                    font.pixelSize: 9
                    color: Theme.m3InkDim
                }
            }

            ListView {
                id: clipList
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 4
                cacheBuffer: 160
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: clipLoader.shownMode ? root.filteredClipboard : []

                remove: Transition {
                    enabled: !Theme.reducedMotion
                    ParallelAnimation {
                        NumberAnimation { property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.InCubic }
                        NumberAnimation { property: "x"; to: 28; duration: Theme.animFast; easing.type: Easing.InCubic }
                    }
                }
                displaced: Transition {
                    enabled: !Theme.reducedMotion
                    NumberAnimation { property: "y"; duration: Theme.animFast; easing.type: Easing.OutCubic }
                }

                delegate: Rectangle {
                    id: clipRow
                    required property var modelData
                    required property int index

                    readonly property bool isSelected: clipRow.index === root.selectedIndex
                    readonly property bool isImage: String(clipRow.modelData.kind || "text") === "image"
                        && String(clipRow.modelData.imagePath || "").length > 0
                    readonly property bool isExpanded: Number(clipRow.modelData.id || 0) === root.expandedClipId

                    width: clipList.width
                    height: clipRow.isExpanded ? (clipRow.isImage ? 210 : 126) : (clipRow.isImage ? 64 : 54)
                    radius: Theme.r(clipMouse.pressed ? 14 : 20)
                    scale: clipMouse.pressed ? 0.985 : 1.0
                    color: clipRow.isSelected
                        ? Theme.m3PrimaryContainer
                        : (clipMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    MouseArea {
                        id: clipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: root.selectedIndex = clipRow.index
                        onClicked: mouse => root.runClipboardAction("copy", clipRow.modelData.id, !!(mouse.modifiers & Qt.ShiftModifier))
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
                            spacing: 10

                            Rectangle {
                                implicitWidth: 28
                                implicitHeight: 28
                                radius: Theme.r(pinMouse.pressed ? 9 : 14)
                                scale: pinMouse.pressed ? 0.90 : 1.0
                                color: clipRow.modelData.pinned
                                    ? Theme.m3Primary
                                    : (pinMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰐃"
                                    font.family: Theme.iconFont
                                    font.pixelSize: 12
                                    color: clipRow.modelData.pinned ? Theme.m3OnPrimary : Theme.m3InkDim
                                }

                                MouseArea {
                                    id: pinMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.runClipboardAction("pin", clipRow.modelData.id, false)
                                }
                            }

                            ClippingRectangle {
                                visible: clipRow.isImage && !clipRow.isExpanded
                                implicitWidth: 56
                                implicitHeight: 46
                                radius: Theme.r(10)
                                color: Theme.m3SurfaceHigh
                                border.width: 1
                                border.color: Theme.m3Line

                                Image {
                                    anchors.fill: parent
                                    asynchronous: true
                                    fillMode: Image.PreserveAspectCrop
                                    sourceSize: Qt.size(112, 92)
                                    source: clipRow.isImage ? ("file://" + clipRow.modelData.imagePath) : ""
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        Layout.fillWidth: true
                                        text: clipRow.modelData.preview || (clipRow.isImage ? "Copied image" : "")
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 11
                                        font.weight: clipRow.isSelected ? Font.Bold : Font.Medium
                                        color: clipRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                                    }

                                    Rectangle {
                                        visible: clipRow.isImage && Number(clipRow.modelData.width || 0) > 0 && Number(clipRow.modelData.height || 0) > 0
                                        implicitHeight: 18
                                        implicitWidth: imgDimLbl.implicitWidth + 10
                                        radius: Theme.r(9)
                                        color: clipRow.isSelected ? Theme.m3Primary : Theme.m3SecondaryContainer

                                        Text {
                                            id: imgDimLbl
                                            anchors.centerIn: parent
                                            text: Number(clipRow.modelData.width || 0) + "×" + Number(clipRow.modelData.height || 0)
                                            font.family: Theme.monoFont
                                            font.pixelSize: 9
                                            font.weight: Font.Bold
                                            color: clipRow.isSelected ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                                        }
                                    }
                                }

                                Text {
                                    text: (clipRow.isImage ? "PNG image · " : "")
                                        + (clipRow.modelData.pinned ? "Pinned · " : "")
                                        + (clipRow.modelData.time || "")
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 9
                                    color: clipRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                }
                            }

                            Rectangle {
                                visible: !clipRow.isImage && String(clipRow.modelData.text || "").trim().length > 0
                                implicitWidth: 28
                                implicitHeight: 28
                                radius: Theme.r(saveSnipClipMouse.pressed ? 9 : 14)
                                scale: saveSnipClipMouse.pressed ? 0.90 : 1.0
                                color: saveSnipClipMouse.containsMouse ? Theme.m3SecondaryContainer : "transparent"
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅍"
                                    font.family: Theme.iconFont
                                    font.pixelSize: 12
                                    color: saveSnipClipMouse.containsMouse ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                                }

                                MouseArea {
                                    id: saveSnipClipMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const body = String(clipRow.modelData.text || "");
                                        root.openInMode("snippets");
                                        root.openSnippetComposer(false, body, null);
                                    }
                                }
                            }

                            Rectangle {
                                implicitWidth: 28
                                implicitHeight: 28
                                radius: Theme.r(expClipMouse.pressed ? 9 : 14)
                                scale: expClipMouse.pressed ? 0.90 : 1.0
                                color: clipRow.isExpanded ? Theme.m3Primary : (expClipMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: clipRow.isExpanded ? "󰅃" : "󰈈"
                                    font.family: Theme.iconFont
                                    font.pixelSize: 12
                                    color: clipRow.isExpanded ? Theme.m3OnPrimary : Theme.m3InkDim
                                }

                                MouseArea {
                                    id: expClipMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const cid = Number(clipRow.modelData.id || 0);
                                        root.expandedClipId = (root.expandedClipId === cid) ? 0 : cid;
                                    }
                                }
                            }

                            Rectangle {
                                implicitWidth: 28
                                implicitHeight: 28
                                radius: Theme.r(delMouse.pressed ? 9 : 14)
                                scale: delMouse.pressed ? 0.90 : 1.0
                                color: delMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰆴"
                                    font.family: Theme.iconFont
                                    font.pixelSize: 12
                                    color: delMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                                }

                                MouseArea {
                                    id: delMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.runClipboardAction("delete", clipRow.modelData.id, false)
                                }
                            }
                        }

                        // Expandable full preview pane
                        Rectangle {
                            visible: clipRow.isExpanded
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Theme.r(12)
                            color: Theme.m3SurfaceC
                            border.width: 1
                            border.color: Theme.m3Line
                            clip: true

                            Image {
                                visible: clipRow.isImage
                                anchors.fill: parent
                                anchors.margins: 4
                                asynchronous: true
                                cache: false
                                sourceSize: Qt.size(480, 320)
                                fillMode: Image.PreserveAspectFit
                                source: (clipRow.isImage && clipRow.isExpanded) ? ("file://" + clipRow.modelData.imagePath) : ""
                            }

                            Text {
                                visible: !clipRow.isImage
                                anchors.fill: parent
                                anchors.margins: 8
                                text: String(clipRow.modelData.text || clipRow.modelData.preview || "")
                                wrapMode: Text.WrapAnywhere
                                elide: Text.ElideRight
                                maximumLineCount: 4
                                font.family: Theme.monoFont
                                font.pixelSize: 10
                                color: Theme.m3Ink
                            }
                        }
                    }
                }
            }
            }
        }

        // 3. Calculator, Dev Tools & History (Lazy Loaded)
        Loader {
            id: calcLoader
            anchors.fill: parent
            readonly property bool shownMode: root.effectiveMode === "calc"
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            active: root._loadedCalc
            sourceComponent: calcViewComp
        }

        Component {
            id: calcViewComp

            Item {
                function scrollToIndex(idx: int): void {
                    calcList.positionViewAtIndex(idx, ListView.Contain);
                }

                ListView {
                    id: calcList
                    anchors.fill: parent
                    spacing: 4
                    cacheBuffer: 180
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: calcLoader.shownMode ? root.calcResults : []

            remove: Transition {
                enabled: !Theme.reducedMotion
                NumberAnimation { property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.InCubic }
            }
            displaced: Transition {
                enabled: !Theme.reducedMotion
                NumberAnimation { property: "y"; duration: Theme.animFast; easing.type: Easing.OutCubic }
            }

            delegate: Rectangle {
                id: calcRow
                required property var modelData
                required property int index

                readonly property bool isSelected: calcRow.index === root.selectedIndex
                readonly property bool hasSwatch: !!calcRow.modelData.swatch && String(calcRow.modelData.swatch).length > 0

                width: calcList.width
                height: 62
                radius: Theme.r(calcMouse.pressed ? 16 : 22)
                scale: calcMouse.pressed ? 0.985 : 1.0
                color: calcRow.isSelected
                    ? Theme.m3PrimaryContainer
                    : (calcMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                MouseArea {
                    id: calcMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.selectedIndex = calcRow.index
                    onClicked: mouse => {
                        if (!calcRow.modelData.isHistory && root.cleanQuery.length > 0)
                            root.recordCalcHistory(root.cleanQuery, calcRow.modelData.copyVal);
                        if (mouse.modifiers & Qt.ShiftModifier) {
                            searchInput.text = "= " + String(calcRow.modelData.copyVal || "");
                            searchInput.forceActiveFocus();
                        } else {
                            root.copyPlainText(calcRow.modelData.copyVal);
                            root.closeRequested();
                        }
                    }
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 12

                    Item {
                        implicitWidth: 40
                        implicitHeight: 40

                        M3Blob {
                            anchors.fill: parent
                            kind: ShellState.m3Shape
                            color: calcRow.hasSwatch
                                ? calcRow.modelData.swatch
                                : (calcRow.isSelected ? Theme.m3Primary : Theme.m3SecondaryContainer)
                        }

                        Text {
                            anchors.centerIn: parent
                            text: calcRow.hasSwatch ? "" : calcRow.modelData.icon
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                            color: calcRow.isSelected ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            text: calcRow.modelData.title
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: 18
                            font.weight: Font.Bold
                            color: calcRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                        }

                        Text {
                            text: calcRow.modelData.sub
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            color: calcRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                        }
                    }

                    Rectangle {
                        visible: !!calcRow.modelData.isHistory
                        implicitHeight: 26
                        implicitWidth: useHistLbl.implicitWidth + 14
                        radius: Theme.r(13)
                        scale: useHistMouse.pressed ? 0.93 : 1.0
                        color: useHistMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: useHistLbl
                            anchors.centerIn: parent
                            text: "Use"
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }

                        MouseArea {
                            id: useHistMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                searchInput.text = "= " + String(calcRow.modelData.copyVal || "");
                                searchInput.forceActiveFocus();
                            }
                        }
                    }

                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: copyHintLbl.implicitWidth + 16
                        radius: Theme.r(13)
                        color: calcRow.isSelected ? Theme.m3Primary : Theme.m3SecondaryContainer

                        Text {
                            id: copyHintLbl
                            anchors.centerIn: parent
                            text: "Copy"
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.weight: Font.Bold
                            color: calcRow.isSelected ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                        }
                    }
                }
            }
            }
            }
        }

        // 4. Quick Desktop Commands (Lazy Loaded)
        Loader {
            id: cmdsLoader
            anchors.fill: parent
            readonly property bool shownMode: root.effectiveMode === "cmds"
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            active: root._loadedCmds
            sourceComponent: cmdsViewComp
        }

        Component {
            id: cmdsViewComp

            Item {
                function scrollToIndex(idx: int): void {
                    cmdsList.positionViewAtIndex(idx, ListView.Contain);
                }

                ListView {
                    id: cmdsList
                    anchors.fill: parent
                    spacing: 4
                    cacheBuffer: 180
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: cmdsLoader.shownMode ? root.filteredCommands : []

            delegate: Rectangle {
                id: cmdRow
                required property var modelData
                required property int index

                readonly property bool isSelected: cmdRow.index === root.selectedIndex

                width: cmdsList.width
                height: 54
                radius: Theme.r(cmdMouse.pressed ? 14 : 20)
                scale: cmdMouse.pressed ? 0.985 : 1.0
                color: cmdRow.isSelected
                    ? Theme.m3PrimaryContainer
                    : (cmdMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 14
                    spacing: 12

                    Rectangle {
                        implicitWidth: 34
                        implicitHeight: 34
                        radius: Theme.r(17)
                        color: cmdRow.isSelected ? Theme.m3Primary : Theme.m3SurfaceHigh

                        Text {
                            anchors.centerIn: parent
                            text: cmdRow.modelData.icon
                            font.family: Theme.iconFont
                            font.pixelSize: 15
                            color: cmdRow.isSelected ? Theme.m3OnPrimary : Theme.m3Primary
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            Layout.fillWidth: true
                            text: cmdRow.modelData.title
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: 12
                            font.weight: cmdRow.isSelected ? Font.Bold : Font.DemiBold
                            color: cmdRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                        }

                        Text {
                            Layout.fillWidth: true
                            text: cmdRow.modelData.sub
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            color: cmdRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                        }
                    }

                    Rectangle {
                        readonly property var stInfo: root.cmdStatusInfo(cmdRow.modelData.id)
                        visible: stInfo.has
                        implicitHeight: 22
                        implicitWidth: cmdStateLbl.implicitWidth + 12
                        radius: Theme.r(11)
                        color: stInfo.active ? Theme.m3Primary : Theme.m3SurfaceHigh

                        Text {
                            id: cmdStateLbl
                            anchors.centerIn: parent
                            text: stInfo.label
                            font.family: Theme.monoFont
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            color: stInfo.active ? Theme.m3OnPrimary : Theme.m3InkDim
                        }
                    }

                    Rectangle {
                        visible: cmdRow.isSelected
                        implicitHeight: 24
                        implicitWidth: runHintLbl.implicitWidth + 16
                        radius: Theme.r(12)
                        color: Theme.m3Primary

                        Text {
                            id: runHintLbl
                            anchors.centerIn: parent
                            text: "Run"
                            font.family: Theme.fontFamily
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            color: Theme.m3OnPrimary
                        }
                    }
                }

                MouseArea {
                    id: cmdMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: root.selectedIndex = cmdRow.index
                    onClicked: root.runQuickCommand(cmdRow.modelData.id)
                }
            }
            }
            }
        }

        // 5. Emoji & Nerd Font Picker (Lazy Loaded)
        Loader {
            id: emojiLoader
            anchors.fill: parent
            readonly property bool shownMode: root.effectiveMode === "emoji"
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            active: root._loadedEmoji
            sourceComponent: emojiViewComp
        }

        Component {
            id: emojiViewComp

            ColumnLayout {
                id: emojiWrap
                property alias gridCols: emojiGrid.gridCols
                spacing: 6
                function scrollToIndex(idx: int): void {
                    emojiGrid.positionViewAtIndex(idx, GridView.Contain);
                }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: [
                        { id: "all",     label: "All" },
                        { id: "faces",   label: "Faces" },
                        { id: "hands",   label: "Hands" },
                        { id: "tech",    label: "Tech" },
                        { id: "objects", label: "Objects" },
                        { id: "nerd",    label: "Nerd" }
                    ]
                    delegate: Rectangle {
                        id: emCatChip
                        required property var modelData
                        readonly property bool active: root.emojiCat === emCatChip.modelData.id
                        implicitHeight: 26
                        implicitWidth: emCatLbl.implicitWidth + 14
                        radius: Theme.r(13)
                        scale: emCatMouse.pressed ? 0.94 : 1.0
                        color: emCatChip.active ? Theme.m3Primary : (emCatMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: emCatLbl
                            anchors.centerIn: parent
                            text: emCatChip.modelData.label
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.weight: emCatChip.active ? Font.Bold : Font.Medium
                            color: emCatChip.active ? Theme.m3OnPrimary : Theme.m3InkDim
                        }

                        MouseArea {
                            id: emCatMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.emojiCat = emCatChip.modelData.id;
                                root.selectedIndex = 0;
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: root.hoveredEmojiName.length > 0 || (root.selectedIndex < root.filteredEmojis.length)
                    text: root.hoveredEmojiName.length > 0
                        ? root.hoveredEmojiName
                        : (root.selectedIndex < root.filteredEmojis.length ? root.filteredEmojis[root.selectedIndex].n : "")
                    elide: Text.ElideRight
                    Layout.maximumWidth: 210
                    font.family: Theme.monoFont
                    font.pixelSize: 10
                    color: Theme.m3InkDim
                }
            }

            // Recent Emojis Strip
            RowLayout {
                visible: ShellState.recentEmojis && ShellState.recentEmojis.length > 0 && root.cleanQuery.length === 0
                Layout.fillWidth: true
                spacing: 4

                Text {
                    text: "Recent:"
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    color: Theme.m3InkDim
                }

                Repeater {
                    model: (ShellState.recentEmojis || []).slice(0, 10)
                    delegate: Rectangle {
                        id: recEmPill
                        required property string modelData
                        implicitWidth: 28
                        implicitHeight: 28
                        radius: Theme.r(9)
                        scale: recEmMouse.pressed ? 0.90 : 1.0
                        color: recEmMouse.containsMouse ? Theme.m3PrimaryContainer : Theme.m3SurfaceHigh
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            anchors.centerIn: parent
                            text: recEmPill.modelData
                            font.family: Theme.iconFont
                            font.pixelSize: 15
                        }

                        MouseArea {
                            id: recEmMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: mouse => root.pickEmoji(recEmPill.modelData, !!(mouse.modifiers & Qt.ShiftModifier))
                        }
                    }
                }
            }

            GridView {
                id: emojiGrid
                readonly property int gridCols: Math.max(6, Math.floor(Math.max(360, width) / 60))
                Layout.fillWidth: true
                Layout.fillHeight: true
                cellWidth: Math.floor(width / gridCols)
                cellHeight: 56
                cacheBuffer: 168
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: emojiLoader.shownMode ? root.filteredEmojis : []

                delegate: Rectangle {
                    id: emojiCell
                    required property var modelData
                    required property int index
                    readonly property bool isSelected: emojiCell.index === root.selectedIndex

                    width: emojiGrid.cellWidth - 4
                    height: emojiGrid.cellHeight - 4
                    radius: Theme.r(emojiCell.isSelected ? 12 : 16)
                    color: emojiCell.isSelected
                        ? Theme.m3PrimaryContainer
                        : (emojiMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                    scale: emojiMouse.pressed ? 0.92 : (emojiMouse.containsMouse ? 1.06 : 1.0)

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: emojiCell.modelData.g
                        font.family: Theme.iconFont
                        font.pixelSize: 21
                        color: emojiCell.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                    }

                    MouseArea {
                        id: emojiMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: {
                            root.selectedIndex = emojiCell.index;
                            root.hoveredEmojiName = emojiCell.modelData.n;
                        }
                        onExited: root.hoveredEmojiName = ""
                        onClicked: mouse => root.pickEmoji(emojiCell.modelData.g, !!(mouse.modifiers & Qt.ShiftModifier))
                    }
                }
            }
            }
        }

        // 6. Snippets Vault List + Animated Inline Composer (Lazy Loaded)
        Loader {
            id: snippetsLoader
            anchors.fill: parent
            anchors.margins: 10
            readonly property bool shownMode: root.effectiveMode === "snippets"
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            active: root._loadedSnippets
            sourceComponent: snippetsViewComp
            onLoaded: {
                if (item) {
                    item.syncFromRoot();
                    if (root._pendingFocusComposer) {
                        root._pendingFocusComposer = false;
                        item.focusTitle();
                    }
                }
            }
        }

        Component {
            id: snippetsViewComp

            ColumnLayout {
                id: snippetsWrap
                spacing: 8
                readonly property bool hasInputFocus: snipTitleInput.activeFocus || snipTagInput.activeFocus || snipBodyInput.activeFocus
                function syncFromRoot(): void {
                    snipTitleInput.text = root.composerTitle;
                    snipTagInput.text = root.composerTag;
                    snipBodyInput.text = root.composerBody;
                }
                function focusTitle(): void {
                    snipTitleInput.forceActiveFocus();
                }
                function scrollToIndex(idx: int): void {
                    snipList.positionViewAtIndex(idx, ListView.Contain);
                }
                Connections {
                    target: root
                    function onComposerSeqChanged() {
                        snippetsWrap.syncFromRoot();
                    }
                }
                Component.onCompleted: syncFromRoot()

            // Tag Filter Chips
            Flickable {
                visible: root.snippetTags.length > 0
                Layout.fillWidth: true
                implicitHeight: 28
                contentWidth: snipTagRow.implicitWidth
                contentHeight: height
                clip: true

                RowLayout {
                    id: snipTagRow
                    spacing: 6

                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: allTagLbl.implicitWidth + 14
                        radius: Theme.r(13)
                        color: root.snippetTagFilter.length === 0 ? Theme.m3Primary : Theme.m3SurfaceHigh
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Text {
                            id: allTagLbl
                            anchors.centerIn: parent
                            text: "All"
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            font.weight: root.snippetTagFilter.length === 0 ? Font.Bold : Font.Medium
                            color: root.snippetTagFilter.length === 0 ? Theme.m3OnPrimary : Theme.m3InkDim
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.snippetTagFilter = ""
                        }
                    }

                    Repeater {
                        model: root.snippetTags
                        delegate: Rectangle {
                            id: tagChip
                            required property string modelData
                            readonly property bool active: root.snippetTagFilter.toLowerCase() === tagChip.modelData.toLowerCase()
                            implicitHeight: 26
                            implicitWidth: tChipLbl.implicitWidth + 14
                            radius: Theme.r(13)
                            color: tagChip.active ? Theme.m3Primary : (tChipMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Text {
                                id: tChipLbl
                                anchors.centerIn: parent
                                text: "#" + tagChip.modelData
                                font.family: Theme.monoFont
                                font.pixelSize: 9
                                font.weight: tagChip.active ? Font.Bold : Font.Medium
                                color: tagChip.active ? Theme.m3OnPrimary : Theme.m3InkDim
                            }
                            MouseArea {
                                id: tChipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.snippetTagFilter = tagChip.active ? "" : tagChip.modelData
                            }
                        }
                    }
                }
            }

            Rectangle {
                id: composerBox
                Layout.fillWidth: true
                readonly property real targetHeight: root.composerOpen ? (compCol.implicitHeight + 20) : 0
                implicitHeight: targetHeight
                opacity: root.composerOpen ? 1.0 : 0.0
                visible: implicitHeight > 1 || opacity > 0.01
                clip: true
                radius: Theme.r(18)
                color: Theme.m3SurfaceC
                border.width: root.composerOpen ? 1 : 0
                border.color: Theme.m3Line
                Behavior on implicitHeight { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                ColumnLayout {
                    id: compCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 36
                            radius: Theme.r(18)
                            color: Theme.m3SurfaceHigh
                            border.width: snipTitleInput.activeFocus ? 1 : 0
                            border.color: Theme.m3Primary

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 12
                                visible: snipTitleInput.text.length === 0
                                text: root.editingSnippetId > 0 ? "Edit snippet title" : "Snippet title"
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                color: Theme.m3InkDim
                            }

                            TextInput {
                                id: snipTitleInput
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.m3Ink
                                selectionColor: Theme.m3Primary
                                selectedTextColor: Theme.m3OnPrimary
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                clip: true
                                onTextChanged: {
                                    if (text !== root.composerTitle)
                                        root.composerTitle = text;
                                }
                                Keys.onTabPressed: snipTagInput.forceActiveFocus()
                                Keys.onEscapePressed: {
                                    root.composerOpen = false;
                                    root.editingSnippetId = 0;
                                    searchInput.forceActiveFocus();
                                }
                                Keys.onReturnPressed: {
                                    if (root._composerClipboardMode)
                                        root.saveComposerSnippet();
                                    else
                                        snipBodyInput.forceActiveFocus();
                                }
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: 120
                            implicitHeight: 36
                            radius: Theme.r(18)
                            color: Theme.m3SurfaceHigh
                            border.width: snipTagInput.activeFocus ? 1 : 0
                            border.color: Theme.m3Primary

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 12
                                visible: snipTagInput.text.length === 0
                                text: "Tag (shell)"
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                                color: Theme.m3InkDim
                            }

                            TextInput {
                                id: snipTagInput
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                verticalAlignment: TextInput.AlignVCenter
                                color: Theme.m3Ink
                                selectionColor: Theme.m3Primary
                                selectedTextColor: Theme.m3OnPrimary
                                font.family: Theme.monoFont
                                font.pixelSize: 10
                                clip: true
                                onTextChanged: {
                                    if (text !== root.composerTag)
                                        root.composerTag = text;
                                }
                                Keys.onTabPressed: {
                                    if (root._composerClipboardMode)
                                        snipTitleInput.forceActiveFocus();
                                    else
                                        snipBodyInput.forceActiveFocus();
                                }
                                Keys.onEscapePressed: {
                                    root.composerOpen = false;
                                    root.editingSnippetId = 0;
                                    searchInput.forceActiveFocus();
                                }
                                Keys.onReturnPressed: {
                                    if (root._composerClipboardMode)
                                        root.saveComposerSnippet();
                                    else
                                        snipBodyInput.forceActiveFocus();
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: !root._composerClipboardMode
                        Layout.fillWidth: true
                        implicitHeight: 74
                        radius: Theme.r(14)
                        color: Theme.m3SurfaceHigh
                        border.width: snipBodyInput.activeFocus ? 1 : 0
                        border.color: Theme.m3Primary
                        clip: true

                        Text {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.margins: 10
                            visible: snipBodyInput.text.length === 0
                            text: "Command or template (supports {{date}}, {{time}}, {{iso}}, {{uuid}})..."
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            color: Theme.m3InkDim
                        }

                        Flickable {
                            id: snipBodyFlick
                            anchors.fill: parent
                            anchors.margins: 8
                            contentWidth: width
                            contentHeight: Math.max(height, snipBodyInput.contentHeight)
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            TextEdit {
                                id: snipBodyInput
                                width: snipBodyFlick.width
                                height: Math.max(snipBodyFlick.height, contentHeight)
                                color: Theme.m3Ink
                                selectionColor: Theme.m3Primary
                                selectedTextColor: Theme.m3OnPrimary
                                font.family: Theme.monoFont
                                font.pixelSize: 11
                                wrapMode: TextEdit.Wrap
                                onTextChanged: {
                                    if (text !== root.composerBody)
                                        root.composerBody = text;
                                }
                                onCursorRectangleChanged: {
                                    const cr = cursorRectangle;
                                    if (cr.y < snipBodyFlick.contentY)
                                        snipBodyFlick.contentY = cr.y;
                                    else if (cr.y + cr.height > snipBodyFlick.contentY + snipBodyFlick.height)
                                        snipBodyFlick.contentY = cr.y + cr.height - snipBodyFlick.height;
                                }
                                Keys.onPressed: event => {
                                    if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                                        root.saveComposerSnippet();
                                        event.accepted = true;
                                    }
                                }
                                Keys.onEscapePressed: {
                                    root.composerOpen = false;
                                    root.editingSnippetId = 0;
                                    searchInput.forceActiveFocus();
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: root.snippetsError.length > 0
                                ? root.snippetsError
                                : (root._composerClipboardMode ? "Reads current clipboard text safely into vault" : "Ctrl+Enter to save · {{date}} {{time}} {{uuid}}")
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            color: root.snippetsError.length > 0 ? Theme.m3Error : Theme.m3InkDim
                        }

                        Rectangle {
                            implicitHeight: 28
                            implicitWidth: cnlSnipTxt.implicitWidth + 16
                            radius: Theme.r(14)
                            color: cnlSnipMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh

                            Text {
                                id: cnlSnipTxt
                                anchors.centerIn: parent
                                text: "Cancel"
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                color: Theme.m3InkDim
                            }

                            MouseArea {
                                id: cnlSnipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.composerOpen = false;
                                    root.editingSnippetId = 0;
                                    searchInput.forceActiveFocus();
                                }
                            }
                        }

                        Rectangle {
                            implicitHeight: 28
                            implicitWidth: svSnipTxt.implicitWidth + 18
                            radius: Theme.r(14)
                            color: Theme.m3Primary

                            Text {
                                id: svSnipTxt
                                anchors.centerIn: parent
                                text: root.editingSnippetId > 0 ? "Update snippet" : "Save snippet"
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                color: Theme.m3OnPrimary
                            }

                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.saveComposerSnippet()
                            }
                        }
                    }
                }
            }

            Rectangle {
                visible: !root.composerOpen && root.snippetsError.length > 0
                Layout.fillWidth: true
                implicitHeight: 30
                radius: Theme.r(10)
                color: Theme.m3ErrorContainer
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 8
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: root.snippetsError
                        font.family: Theme.fontFamily
                        font.pixelSize: 10
                        color: Theme.m3OnErrorContainer
                    }
                    Text {
                        text: "󰅖"
                        font.family: Theme.iconFont
                        font.pixelSize: 11
                        color: Theme.m3OnErrorContainer
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.snippetsError = "" }
                    }
                }
            }

            ListView {
                id: snipList
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: !root.snippetsLoading && root.filteredSnippets.length > 0
                spacing: 4
                cacheBuffer: 160
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: snippetsLoader.shownMode ? root.filteredSnippets : []

                remove: Transition {
                    enabled: !Theme.reducedMotion
                    ParallelAnimation {
                        NumberAnimation { property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.InCubic }
                        NumberAnimation { property: "x"; to: 28; duration: Theme.animFast; easing.type: Easing.InCubic }
                    }
                }
                displaced: Transition {
                    enabled: !Theme.reducedMotion
                    NumberAnimation { property: "y"; duration: Theme.animFast; easing.type: Easing.OutCubic }
                }

                delegate: Rectangle {
                    id: snipRow
                    required property var modelData
                    required property int index

                    readonly property bool isSelected: snipRow.index === root.selectedIndex

                    width: snipList.width
                    height: 54
                    radius: Theme.r(snipMouse.pressed ? 14 : 20)
                    scale: snipMouse.pressed ? 0.985 : 1.0
                    color: snipRow.isSelected
                        ? Theme.m3PrimaryContainer
                        : (snipMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    MouseArea {
                        id: snipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: root.selectedIndex = snipRow.index
                        onClicked: mouse => root.runSnippetAction("copy", snipRow.modelData.id, !!(mouse.modifiers & Qt.ShiftModifier))
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 10

                        Rectangle {
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: Theme.r(snipPinMouse.pressed ? 9 : 14)
                            scale: snipPinMouse.pressed ? 0.90 : 1.0
                            color: snipRow.modelData.pinned
                                ? Theme.m3Primary
                                : (snipPinMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰐃"
                                font.family: Theme.iconFont
                                font.pixelSize: 12
                                color: snipRow.modelData.pinned ? Theme.m3OnPrimary : Theme.m3InkDim
                            }

                            MouseArea {
                                id: snipPinMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.runSnippetAction("pin", snipRow.modelData.id, false)
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    text: String(snipRow.modelData.title || "")
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 11
                                    font.weight: snipRow.isSelected ? Font.Bold : Font.DemiBold
                                    color: snipRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                                }

                                Rectangle {
                                    implicitHeight: 20
                                    implicitWidth: tagBadgeLbl.implicitWidth + 12
                                    radius: Theme.r(10)
                                    color: snipRow.isSelected ? Theme.m3Primary : Theme.m3SecondaryContainer

                                    Text {
                                        id: tagBadgeLbl
                                        anchors.centerIn: parent
                                        text: String(snipRow.modelData.tag || "general")
                                        font.family: Theme.monoFont
                                        font.pixelSize: 9
                                        color: snipRow.isSelected ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const tg = String(snipRow.modelData.tag || "");
                                            root.snippetTagFilter = (root.snippetTagFilter === tg) ? "" : tg;
                                        }
                                    }
                                }

                                Text {
                                    visible: Number(snipRow.modelData.useCount || 0) > 0
                                    text: "×" + Number(snipRow.modelData.useCount || 0)
                                    font.family: Theme.monoFont
                                    font.pixelSize: 9
                                    color: snipRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                text: String(snipRow.modelData.preview || "")
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                font.family: Theme.monoFont
                                font.pixelSize: 10
                                color: snipRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                            }
                        }

                        Rectangle {
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: Theme.r(snipEditMouse.pressed ? 9 : 14)
                            scale: snipEditMouse.pressed ? 0.90 : 1.0
                            color: snipEditMouse.containsMouse ? Theme.m3SecondaryContainer : "transparent"
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰏫"
                                font.family: Theme.iconFont
                                font.pixelSize: 12
                                color: snipEditMouse.containsMouse ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                            }

                            MouseArea {
                                id: snipEditMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.openSnippetComposer(false, "", snipRow.modelData)
                            }
                        }

                        Rectangle {
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: Theme.r(snipDelMouse.pressed ? 9 : 14)
                            scale: snipDelMouse.pressed ? 0.90 : 1.0
                            color: snipDelMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰆴"
                                font.family: Theme.iconFont
                                font.pixelSize: 12
                                color: snipDelMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                            }

                            MouseArea {
                                id: snipDelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.runSnippetAction("delete", snipRow.modelData.id, false)
                            }
                        }
                    }
                }
            }
            }
        }

        // 7. Live Window Jump (Lazy Loaded)
        Loader {
            id: windowsLoader
            anchors.fill: parent
            readonly property bool shownMode: root.effectiveMode === "windows"
            opacity: shownMode ? 1.0 : 0.0
            visible: opacity > 0.01
            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
            active: root._loadedWindows
            sourceComponent: windowsViewComp
        }

        Component {
            id: windowsViewComp

            Item {
                function scrollToIndex(idx: int): void {
                    winList.positionViewAtIndex(idx, ListView.Contain);
                }

                ListView {
                    id: winList
                    anchors.fill: parent
                    spacing: 4
                    cacheBuffer: 180
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: windowsLoader.shownMode ? root.filteredWindows : []

                    delegate: Rectangle {
                        id: winRow
                        required property var modelData
                        required property int index

                        readonly property bool isSelected: winRow.index === root.selectedIndex
                        readonly property int winId: parseInt(winRow.modelData.id, 10) || 0
                        readonly property string appId: String(winRow.modelData.appid || "")
                        readonly property int primaryTag: (Array.isArray(winRow.modelData.tags) && winRow.modelData.tags.length > 0) ? Number(winRow.modelData.tags[0]) : 0
                        readonly property bool pickingTag: root.moveTagWindowId > 0 && root.moveTagWindowId === winRow.winId

                        width: winList.width
                        height: winRow.pickingTag ? 92 : 58
                        radius: Theme.r(winMouse.pressed ? 16 : 22)
                        scale: winMouse.pressed ? 0.985 : 1.0
                        color: winRow.isSelected
                            ? Theme.m3PrimaryContainer
                            : (winMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")

                        Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        MouseArea {
                            id: winMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onEntered: root.selectedIndex = winRow.index
                            onClicked: root.focusWindowClient(winRow.modelData)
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
                                spacing: 10

                                Rectangle {
                                    implicitWidth: 34
                                    implicitHeight: 34
                                    radius: Theme.r(11)
                                    color: winIc.visible ? "transparent" : (winRow.isSelected ? Theme.m3Primary : Theme.m3SurfaceHigh)

                                    IconImage {
                                        id: winIc
                                        anchors.fill: parent
                                        asynchronous: true
                                        readonly property string resolvedIcon: LauncherIndex.resolveClientIcon(winRow.appId)
                                        source: resolvedIcon
                                        visible: resolvedIcon.length > 0 && status === Image.Ready
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: !winIc.visible
                                        text: "󰖯"
                                        font.family: Theme.iconFont
                                        font.pixelSize: 16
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
                                            color: Theme.m3Primary
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: String(winRow.modelData.title || winRow.appId || "Window")
                                            font.family: Theme.fontFamily
                                            font.pixelSize: 12
                                            font.weight: winRow.isSelected ? Font.Bold : Font.DemiBold
                                            color: winRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3Ink
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Text {
                                            elide: Text.ElideRight
                                            text: (winRow.appId.length > 0 ? winRow.appId : "window")
                                                + (winRow.modelData.monitor ? (" · " + winRow.modelData.monitor) : "")
                                            font.family: Theme.fontFamily
                                            font.pixelSize: 10
                                            color: winRow.isSelected ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                                        }

                                        Rectangle {
                                            visible: winRow.primaryTag > 0
                                            implicitHeight: 18
                                            implicitWidth: wTagLbl.implicitWidth + 10
                                            radius: Theme.r(9)
                                            color: winRow.pickingTag ? Theme.m3Primary : Theme.m3SecondaryContainer

                                            Text {
                                                id: wTagLbl
                                                anchors.centerIn: parent
                                                text: "Tag " + winRow.primaryTag
                                                font.family: Theme.monoFont
                                                font.pixelSize: 8
                                                font.weight: Font.Bold
                                                color: winRow.pickingTag ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    root.moveTagWindowId = (root.moveTagWindowId === winRow.winId) ? 0 : winRow.winId;
                                                }
                                            }
                                        }

                                        Rectangle {
                                            visible: !!winRow.modelData.is_floating
                                            implicitHeight: 18
                                            implicitWidth: fltLbl.implicitWidth + 10
                                            radius: Theme.r(9)
                                            color: Theme.m3SurfaceC

                                            Text {
                                                id: fltLbl
                                                anchors.centerIn: parent
                                                text: "Float"
                                                font.family: Theme.monoFont
                                                font.pixelSize: 8
                                                font.weight: Font.Bold
                                                color: Theme.m3Primary
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: Theme.r(13)
                                    scale: wFltMouse.pressed ? 0.90 : 1.0
                                    color: !!winRow.modelData.is_floating
                                        ? Theme.m3Primary
                                        : (wFltMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰒄"
                                        font.family: Theme.iconFont
                                        font.pixelSize: 12
                                        color: !!winRow.modelData.is_floating ? Theme.m3OnPrimary : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: wFltMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleWindowFloat(winRow.modelData)
                                    }
                                }

                                Rectangle {
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    radius: Theme.r(13)
                                    scale: wClsMouse.pressed ? 0.90 : 1.0
                                    color: wClsMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰅖"
                                        font.family: Theme.iconFont
                                        font.pixelSize: 11
                                        color: wClsMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                                    }

                                    MouseArea {
                                        id: wClsMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.closeWindowClient(winRow.modelData)
                                    }
                                }

                                Rectangle {
                                    visible: winRow.isSelected
                                    implicitHeight: 24
                                    implicitWidth: jmpLbl.implicitWidth + 14
                                    radius: Theme.r(12)
                                    color: Theme.m3Primary

                                    Text {
                                        id: jmpLbl
                                        anchors.centerIn: parent
                                        text: "Jump"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 9
                                        font.weight: Font.Bold
                                        color: Theme.m3OnPrimary
                                    }
                                }
                            }

                            // Inline 1..9 Move-to-Tag Picker
                            RowLayout {
                                visible: winRow.pickingTag
                                Layout.fillWidth: true
                                spacing: 4

                                Text {
                                    text: "Move to Tag:"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 9
                                    color: Theme.m3InkDim
                                }

                                Repeater {
                                    model: [1, 2, 3, 4, 5, 6, 7, 8, 9]
                                    delegate: Rectangle {
                                        id: tagMvBtn
                                        required property int modelData
                                        readonly property bool onTag: winRow.primaryTag === tagMvBtn.modelData
                                        implicitWidth: 24
                                        implicitHeight: 22
                                        radius: Theme.r(7)
                                        color: tagMvBtn.onTag ? Theme.m3Primary : (tagMvMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC)

                                        Text {
                                            anchors.centerIn: parent
                                            text: String(tagMvBtn.modelData)
                                            font.family: Theme.monoFont
                                            font.pixelSize: 9
                                            font.weight: Font.Bold
                                            color: tagMvBtn.onTag ? Theme.m3OnPrimary : Theme.m3Ink
                                        }

                                        MouseArea {
                                            id: tagMvMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.moveWindowToTag(winRow.modelData, tagMvBtn.modelData)
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }
                        }
                    }
                }
            }
        }

        // Empty / Loading / Error State Text
        ColumnLayout {
            anchors.centerIn: parent
            visible: (root._fallbackAction !== null)
                ? false
                : (root.effectiveMode === "snippets"
                    ? (!root.composerOpen && (root.snippetsLoading || root.filteredSnippets.length === 0))
                    : (root.currentCount === 0))
            spacing: 10

            Item {
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: 64
                implicitHeight: 64

                M3Blob {
                    anchors.fill: parent
                    kind: ShellState.m3Shape
                    color: (root.effectiveMode === "snippets" && root.snippetsError.length > 0) ? Theme.m3ErrorContainer : Theme.m3PrimaryContainer
                }

                Text {
                    anchors.centerIn: parent
                    text: {
                        if (root.effectiveMode === "clip") return "󰅌";
                        if (root.effectiveMode === "snippets") return root.snippetsError.length > 0 ? "󰀦" : "󰅍";
                        if (root.effectiveMode === "calc") return "󰪚";
                        if (root.effectiveMode === "cmds") return "󰘳";
                        if (root.effectiveMode === "emoji") return "󰞅";
                        if (root.effectiveMode === "windows") return "󰖯";
                        return "󰍉";
                    }
                    font.family: Theme.iconFont
                    font.pixelSize: 26
                    color: (root.effectiveMode === "snippets" && root.snippetsError.length > 0) ? Theme.m3OnErrorContainer : Theme.m3OnPrimaryContainer
                }
            }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: {
                    if (root.effectiveMode === "clip")
                        return root.clipboardLoading ? "Loading clipboard..." : "Clipboard history is empty";
                    if (root.effectiveMode === "snippets") {
                        if (root.snippetsLoading) return "Loading snippets...";
                        if (root.snippetsError.length > 0) return root.snippetsError;
                        return root.cleanQuery.length > 0
                            ? "No matching snippets"
                            : "No saved snippets yet. Click + New or + Clipboard above.";
                    }
                    if (root.effectiveMode === "calc")
                        return "Enter math, units, now/epoch, time <city>, uuid, pass, b64 <txt>, or #hex";
                    if (root.effectiveMode === "cmds")
                        return "No matching commands";
                    if (root.effectiveMode === "emoji")
                        return "No matching emojis or glyphs";
                    if (root.effectiveMode === "windows")
                        return root.windowsLoading ? "Scanning open windows..." : "No matching open windows";
                    return "No matching applications";
                }
                font.family: Theme.fontFamily
                font.pixelSize: 11
                color: Theme.m3InkDim
            }
        }
    }

    // --- Clean M3 Bottom Keyboard Hints + Item Count Footer (DarkShadowShell LauncherM3) ---
    Item {
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: 34
        Layout.minimumHeight: 34
        Layout.maximumHeight: 34

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: Theme.m3Line
        }

        RowLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.topMargin: 8
            spacing: 12

            Repeater {
                model: {
                    if (root.effectiveMode === "clip")
                        return [{ k: "Space", l: "Preview" }, { k: "Ctrl+P", l: "Pin" }, { k: "Shift+Enter", l: "Copy Only" }, { k: "Shift+Del", l: "Delete" }];
                    if (root.effectiveMode === "snippets")
                        return [{ k: "Ctrl+N", l: "New" }, { k: "Ctrl+P", l: "Pin" }, { k: "Shift+Enter", l: "Raw Copy" }, { k: "Alt+1..7", l: "Modes" }];
                    if (root.effectiveMode === "calc")
                        return [{ k: "Enter", l: "Copy" }, { k: "Shift+Enter", l: "Chain" }, { k: "Esc", l: "Clear" }, { k: "Alt+1..7", l: "Modes" }];
                    if (root.effectiveMode === "emoji")
                        return [{ k: "Arrows", l: "Navigate" }, { k: "Enter", l: "Copy" }, { k: "Shift+Enter", l: "Multi-Pick" }, { k: "Alt+1..7", l: "Modes" }];
                    if (root.effectiveMode === "windows")
                        return [{ k: "Enter", l: "Jump" }, { k: "Ctrl+F", l: "Float" }, { k: "Shift+Del", l: "Close" }, { k: "Alt+1..7", l: "Modes" }];
                    return [
                        { k: "Ctrl+P", l: "Pin" },
                        { k: "Right-Click", l: "Menu" },
                        { k: "Alt+1..7", l: "Modes" },
                        { k: "@ $ ? > = ; :", l: "Prefixes" }
                    ];
                }
                delegate: RowLayout {
                    id: khFoot
                    required property var modelData
                    spacing: 4

                    Rectangle {
                        implicitHeight: 20
                        implicitWidth: khFootTxt.implicitWidth + 10
                        radius: Theme.r(7)
                        color: Theme.m3SurfaceHigh

                        Text {
                            id: khFootTxt
                            anchors.centerIn: parent
                            text: khFoot.modelData.k
                            font.family: Theme.monoFont
                            font.pixelSize: 9
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }
                    }

                    Text {
                        text: khFoot.modelData.l
                        font.family: Theme.fontFamily
                        font.pixelSize: 10
                        color: Theme.m3InkDim
                    }
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                text: root.currentCount + (root.effectiveMode === "apps" ? " apps" : " items")
                font.family: Theme.monoFont
                font.pixelSize: 10
                font.weight: Font.Medium
                color: Theme.m3InkDim
            }
        }
    }
}
