pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../m3"

PanelWindow {
    id: root

    property bool isOpen: true
    property string initialPath: "~"
    property bool _entered: false
    property bool _closing: false
    readonly property bool shown: root.isOpen && root._entered

    signal closeRequested()
    signal openSettingsRequested(string page)

    visible: root.isOpen || root._closing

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

    Component.onCompleted: {
        if (Theme.reducedMotion)
            root._entered = root.isOpen;
        else
            Qt.callLater(() => { if (root.isOpen) root._entered = true; });
    }
    onIsOpenChanged: {
        if (isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            if (Theme.reducedMotion)
                root._entered = true;
            else if (!root._entered)
                Qt.callLater(() => { if (root.isOpen) root._entered = true; });
        } else {
            customizeOpen = false;
            contextOpen = false;
            promptOpen = false;
            pathEditOpen = false;
            lightboxPath = "";
            if (!Theme.reducedMotion) {
                root._closing = true;
                hideWinTimer.restart();
            } else {
                root._closing = false;
                root._entered = false;
            }
        }
    }

    // --- Visual Styling & Rust Daemon Bridge ---
    FileStyleHelper { id: fstyle }
    FilesBackend {
        id: backend
        active: root.isOpen
        onReadyChanged: {
            if (ready) {
                refreshPlaces();
                loadActiveTab(true);
            }
        }
    }

    // --- State Model ---
    property var placesData: ({ places: [], bookmarks: [], drives: [], trashCount: 0 })
    property bool customizeOpen: false
    property string statusToast: ""
    property bool isErrorToast: false

    // Internal Clipboard (also mirrored to Wayland text/uri-list)
    property var clipboardPaths: []
    property string clipboardOp: "" // "copy" | "cut"

    // Tab State: [{ id, title, activePane (0|1), panes: [paneObj, paneObj] }]
    function createPaneState(startPath: string): var {
        return {
            path: startPath,
            displayPath: startPath,
            parent: "",
            breadcrumbs: [],
            dirStamp: "",
            history: [startPath],
            histIndex: 0,
            entries: [],
            parentEntries: [],
            millerChildEntries: [],
            millerChildTitle: "",
            filteredEntries: [],
            selectedPaths: [],
            focusedIndex: -1,
            anchorIndex: -1,
            isTrashView: false,
            searchQuery: "",
            recursiveSearch: false,
            searchEntries: [],
            searching: false,
            loading: false,
            totalCount: 0,
            dirCount: 0,
            fileCount: 0,
            totalHumanSize: "0 B",
            gitStatus: ({ inRepo: false, branch: "", ahead: 0, behind: 0, dirtyCount: 0, entries: ({}) })
        };
    }

    function resolvedStartPath(): string {
        if (root.initialPath && root.initialPath.length > 0 && root.initialPath !== "")
            return root.initialPath;
        if (ShellState.fmStartDir === "@last" && ShellState.fmLastDir && ShellState.fmLastDir.length > 0)
            return ShellState.fmLastDir;
        return "~";
    }

    property int _nextTabId: 2
    property var tabs: [
        {
            id: 1,
            title: "Home",
            activePane: 0,
            panes: [createPaneState(resolvedStartPath()), createPaneState("~")]
        }
    ]
    property int activeTabIndex: 0

    // Preview State
    property var previewData: null
    property bool previewLoading: false

    // Context Menu State
    property bool contextOpen: false
    property real contextX: 0
    property real contextY: 0
    property var contextEntry: null

    // Path Edit / Prompt / Undo / Lightbox / Modals State
    property bool pathEditOpen: false
    property bool promptOpen: false
    property string promptKind: ""     // "mkdir" | "touch" | "rename" | "compress" | "delete" | "empty_trash"
    property string promptTitle: ""
    property string promptText: ""
    property var promptTarget: null
    property string compressFormat: "tar.gz"
    property var undoStack: []
    property bool toastUndoable: false
    property string lightboxPath: ""
    property string lightboxName: ""
    property string _lastLightboxPath: ""

    // Batch Rename Modal State
    property bool batchRenameOpen: false
    property var batchRenameItems: []
    property string batchFind: ""
    property string batchReplace: ""
    property string batchPrefix: ""
    property string batchSuffix: ""
    property string batchCaseMode: "none"   // "none" | "lower" | "upper" | "title"
    property int batchStartNum: 1

    // Properties & Chmod Matrix Modal State
    property bool propsModalOpen: false
    property var propsData: null
    property int propsBits: 420              // 0o644
    property string propsOctalText: "0644"
    property bool propsRecursive: false

    Timer {
        id: toastTimer
        interval: 2800
        repeat: false
        onTriggered: {
            root.statusToast = "";
            root.isErrorToast = false;
            root.toastUndoable = false;
        }
    }

    function showToast(msg: string, isErr: bool): void {
        root.statusToast = msg;
        root.isErrorToast = !!isErr;
        root.toastUndoable = false;
        toastTimer.restart();
    }

    function showUndoToast(msg: string): void {
        root.statusToast = msg;
        root.isErrorToast = false;
        root.toastUndoable = true;
        toastTimer.restart();
    }

    function dirOf(p: string): string {
        const s = String(p || "");
        const idx = s.lastIndexOf("/");
        if (idx <= 0) return "/";
        return s.slice(0, idx);
    }

    function baseName(p: string): string {
        const s = String(p || "").replace(/\/+$/, "");
        const idx = s.lastIndexOf("/");
        return idx === -1 ? s : s.slice(idx + 1);
    }

    function pushUndo(item: var): void {
        const next = root.undoStack.concat([item]);
        if (next.length > 15)
            next.shift();
        root.undoStack = next;
    }

    function undoLast(): void {
        if (root.undoStack.length === 0) {
            root.showToast("Nothing to undo", false);
            return;
        }
        const next = root.undoStack.slice();
        const op = next.pop();
        root.undoStack = next;
        root.toastUndoable = false;

        if (op.kind === "rename") {
            backend.renameItem(String(op.newPath || ""), String(op.oldName || ""), (ok, data, err) => {
                if (ok) {
                    root.reloadBothActivePanes(false);
                    root.showToast("Undid rename", false);
                } else {
                    root.showToast(err || "Undo rename failed", true);
                }
            });
        } else if (op.kind === "batch_rename") {
            const list = Array.isArray(op.renamed) ? op.renamed : [];
            const revItems = [];
            for (let i = 0; i < list.length; i++) {
                const it = list[i];
                if (it && it.from && it.to)
                    revItems.push({ path: String(it.to), newName: root.baseName(String(it.from)) });
            }
            if (revItems.length === 0)
                return;
            backend.batchRename(revItems, (ok, data, err) => {
                if (ok) {
                    root.reloadBothActivePanes(false);
                    root.showToast("Undid batch rename (" + revItems.length + ")", false);
                } else {
                    root.showToast(err || "Undo batch rename failed", true);
                }
            });
        } else if (op.kind === "move") {
            const byDir = ({});
            const dirs = [];
            const moves = op.moves || [];
            for (let i = 0; i < moves.length; i++) {
                const mv = moves[i];
                if (!mv || !mv.path || !mv.origDir)
                    continue;
                if (!byDir[mv.origDir]) {
                    byDir[mv.origDir] = [];
                    dirs.push(mv.origDir);
                }
                byDir[mv.origDir].push(mv.path);
            }
            if (dirs.length === 0)
                return;
            let failMsg = "";
            function stepMove(idx: int): void {
                if (idx >= dirs.length) {
                    root.reloadBothActivePanes(false);
                    if (failMsg.length > 0)
                        root.showToast(failMsg, true);
                    else
                        root.showToast("Undid move", false);
                    return;
                }
                const dst = dirs[idx];
                backend.movePaths(byDir[dst], dst, (ok, data, err) => {
                    if (!ok && err && failMsg.length === 0)
                        failMsg = err;
                    stepMove(idx + 1);
                });
            }
            stepMove(0);
        } else if (op.kind === "trash") {
            backend.trashList((ok, data, err) => {
                if (!ok || !data || !Array.isArray(data.entries)) {
                    root.showToast(err || "Undo trash failed", true);
                    return;
                }
                const entries = data.entries;
                const matched = [];
                const used = ({});
                const origPaths = op.origPaths || [];
                for (let i = 0; i < origPaths.length; i++) {
                    const orig = String(origPaths[i] || "");
                    let bestName = "";
                    let bestDate = "";
                    for (let j = 0; j < entries.length; j++) {
                        const e = entries[j];
                        if (!e || String(e.originalPath || "") !== orig)
                            continue;
                        const tn = String(e.trashName || "");
                        if (tn.length === 0 || used[tn])
                            continue;
                        const dt = String(e.deletionDate || "");
                        if (bestName.length === 0 || dt > bestDate) {
                            bestName = tn;
                            bestDate = dt;
                        }
                    }
                    if (bestName.length > 0) {
                        used[bestName] = true;
                        matched.push(bestName);
                    }
                }
                if (matched.length === 0) {
                    root.showToast("Trashed item(s) no longer in Trash", true);
                    return;
                }
                let failMsg = "";
                let restoredCount = 0;
                function stepRestore(idx: int): void {
                    if (idx >= matched.length) {
                        root.reloadBothActivePanes(false);
                        if (failMsg.length > 0 && restoredCount === 0)
                            root.showToast(failMsg, true);
                        else
                            root.showToast("Restored " + restoredCount + (restoredCount === 1 ? " item" : " items"), false);
                        return;
                    }
                    backend.trashRestore(matched[idx], (rOk, rData, rErr) => {
                        if (rOk)
                            restoredCount += 1;
                        else if (rErr && failMsg.length === 0)
                            failMsg = rErr;
                        stepRestore(idx + 1);
                    });
                }
                stepRestore(0);
            });
        }
    }

    function currentTab(): var {
        if (!root.tabs || root.tabs.length === 0)
            return null;
        const idx = Math.max(0, Math.min(root.tabs.length - 1, root.activeTabIndex));
        return root.tabs[idx];
    }

    function getPane(tabIdx: int, paneIdx: int): var {
        const t = root.tabs[tabIdx];
        return (t && t.panes && t.panes[paneIdx]) ? t.panes[paneIdx] : null;
    }

    function activePane(): var {
        const t = currentTab();
        if (!t) return null;
        return t.panes[t.activePane] || t.panes[0];
    }

    function otherPaneIndex(): int {
        const t = currentTab();
        return t ? (t.activePane === 0 ? 1 : 0) : 0;
    }

    function updatePane(tabIdx: int, paneIdx: int, mutator: var): void {
        const nextTabs = root.tabs.slice();
        const t = Object.assign({}, nextTabs[tabIdx]);
        const panes = t.panes.slice();
        const p = Object.assign({}, panes[paneIdx]);
        mutator(p, t);
        p.filteredEntries = computeFiltered(p);
        panes[paneIdx] = p;
        t.panes = panes;
        nextTabs[tabIdx] = t;
        root.tabs = nextTabs;
    }

    function computeFiltered(pane: var): var {
        if (pane.recursiveSearch && (pane.searchQuery || "").trim().length > 0)
            return pane.searchEntries || [];
        const base = pane.entries || [];
        const q = (pane.searchQuery || "").trim().toLowerCase();
        if (q.length === 0)
            return base;
        return base.filter(e => String(e.name || "").toLowerCase().indexOf(q) !== -1);
    }

    function isPathBookmarked(p: string): bool {
        const list = root.placesData.bookmarks || [];
        for (let i = 0; i < list.length; i++) {
            if (String(list[i].path || "") === p)
                return true;
        }
        return false;
    }

    function displayBreadcrumbs(rawList: var): var {
        const raw = Array.isArray(rawList) ? rawList : [];
        const home = Quickshell.env("HOME") || "";
        if (home.length > 0) {
            for (let i = 0; i < raw.length; i++) {
                if (String(raw[i].path || "") === home) {
                    const out = [{ label: "Home", path: home, isHome: true }];
                    for (let j = i + 1; j < raw.length; j++) {
                        out.push({
                            label: String(raw[j].label || ""),
                            path: String(raw[j].path || ""),
                            isHome: false
                        });
                    }
                    return out;
                }
            }
        }
        return raw.map(c => ({
            label: String(c.label || ""),
            path: String(c.path || ""),
            isHome: false
        }));
    }

    function refreshPlaces(): void {
        backend.getPlaces((ok, data, err) => {
            if (ok && data)
                root.placesData = data;
        });
    }

    function loadPane(tabIdx: int, paneIdx: int, preserveSelection: bool): void {
        const pane = getPane(tabIdx, paneIdx);
        if (!pane) return;

        if (pane.isTrashView) {
            updatePane(tabIdx, paneIdx, (p) => {
                p.loading = true;
                p.gitStatus = ({ inRepo: false, branch: "", ahead: 0, behind: 0, dirtyCount: 0, entries: ({}) });
            });
            backend.trashList((ok, data, err) => {
                updatePane(tabIdx, paneIdx, (p, t) => {
                    p.loading = false;
                    if (ok && data) {
                        p.entries = data.entries || [];
                        p.displayPath = "Trash";
                        p.totalCount = Number(data.totalCount || 0);
                        p.dirCount = 0;
                        p.fileCount = p.totalCount;
                        p.totalHumanSize = "";
                        if (!preserveSelection) {
                            p.selectedPaths = [];
                            p.focusedIndex = p.entries.length > 0 ? 0 : -1;
                        }
                        if (paneIdx === t.activePane)
                            t.title = "Trash";
                    } else if (err) {
                        root.showToast(err, true);
                    }
                });
            });
            return;
        }

        const reqPath = pane.path;
        updatePane(tabIdx, paneIdx, (p) => { p.loading = true; });
        backend.listDir(reqPath, ShellState.fmShowHidden, ShellState.fmSortBy, ShellState.fmSortDesc, ShellState.fmDirsFirst, (ok, data, err) => {
            if (!ok || !data) {
                updatePane(tabIdx, paneIdx, (p) => { p.loading = false; });
                if (err) root.showToast(err, true);
                return;
            }
            const realPath = String(data.path || reqPath);
            updatePane(tabIdx, paneIdx, (p, t) => {
                p.loading = false;
                p.path = realPath;
                p.displayPath = String(data.displayPath || realPath);
                p.parent = String(data.parent || "");
                p.breadcrumbs = data.breadcrumbs || [];
                p.dirStamp = String(data.dirStamp || "");
                p.entries = data.entries || [];
                p.totalCount = Number(data.totalCount || 0);
                p.dirCount = Number(data.dirCount || 0);
                p.fileCount = Number(data.fileCount || 0);
                p.totalHumanSize = String(data.totalHumanSize || "0 B");
                if (p.history && p.history.length > 0 && p.histIndex >= 0 && p.histIndex < p.history.length)
                    p.history[p.histIndex] = realPath;
                if (!preserveSelection) {
                    p.selectedPaths = [];
                    p.focusedIndex = p.entries.length > 0 ? 0 : -1;
                }
                if (paneIdx === t.activePane) {
                    const segs = realPath.split("/").filter(s => s.length > 0);
                    t.title = segs.length > 0 ? segs[segs.length - 1] : "/";
                }
            });

            backend.gitStatus(realPath, (gOk, gData) => {
                const cur = getPane(tabIdx, paneIdx);
                if (!cur || cur.isTrashView || String(cur.path || "") !== realPath)
                    return;
                updatePane(tabIdx, paneIdx, (p) => {
                    if (gOk && gData && gData.inRepo)
                        p.gitStatus = gData;
                    else
                        p.gitStatus = ({ inRepo: false, branch: "", ahead: 0, behind: 0, dirtyCount: 0, entries: ({}) });
                });
            });

            if (tabIdx === root.activeTabIndex && paneIdx === root.currentTab().activePane) {
                ShellState.setPref("fmLastDir", realPath);
                const updated = getPane(tabIdx, paneIdx);
                if (updated && updated.filteredEntries.length > 0) {
                    const idx = Math.max(0, Math.min(updated.filteredEntries.length - 1, updated.focusedIndex));
                    inspectEntry(updated.filteredEntries[idx]);
                } else {
                    inspectEntry({ path: realPath, isDir: true });
                }
                if (ShellState.fmViewMode === "miller")
                    loadMillerParent(tabIdx, paneIdx, String(data.parent || ""));
            }
        });
    }

    function loadMillerParent(tabIdx: int, paneIdx: int, parentPath: string): void {
        if (!parentPath || parentPath.length === 0) {
            updatePane(tabIdx, paneIdx, (p) => { p.parentEntries = []; });
            return;
        }
        backend.listDir(parentPath, ShellState.fmShowHidden, ShellState.fmSortBy, ShellState.fmSortDesc, ShellState.fmDirsFirst, (ok, data) => {
            if (ok && data) {
                updatePane(tabIdx, paneIdx, (p) => { p.parentEntries = data.entries || []; });
            }
        });
    }

    function loadMillerChild(tabIdx: int, paneIdx: int, entry: var): void {
        if (ShellState.fmViewMode !== "miller")
            return;
        if (!entry || !entry.isDir) {
            updatePane(tabIdx, paneIdx, (p) => {
                p.millerChildEntries = [];
                p.millerChildTitle = entry ? String(entry.name || "") : "";
            });
            return;
        }
        backend.listDir(String(entry.path || ""), ShellState.fmShowHidden, ShellState.fmSortBy, ShellState.fmSortDesc, ShellState.fmDirsFirst, (ok, data) => {
            if (ok && data) {
                updatePane(tabIdx, paneIdx, (p) => {
                    p.millerChildEntries = (data.entries || []).slice(0, 80);
                    p.millerChildTitle = String(entry.name || "");
                });
            }
        });
    }

    function loadActiveTab(bothPanes: bool): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        loadPane(ti, t.activePane, false);
        if (bothPanes || ShellState.fmDualPane)
            loadPane(ti, root.otherPaneIndex(), false);
    }

    function reloadBothActivePanes(preserveSel: bool): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        loadPane(ti, t.activePane, preserveSel);
        if (ShellState.fmDualPane)
            loadPane(ti, root.otherPaneIndex(), preserveSel);
        refreshPlaces();
    }

    function inspectEntry(entry: var): void {
        if (!entry || !entry.path)
            return;
        const targetPath = String(entry.path);
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (t && ShellState.fmViewMode === "miller")
            loadMillerChild(ti, t.activePane, entry);
        if (!ShellState.fmPreviewVisible)
            return;
        root.previewLoading = true;
        backend.previewPath(targetPath, (ok, data) => {
            root.previewLoading = false;
            if (ok && data)
                root.previewData = data;
        });
    }

    function navigateTo(rawPath: string, targetPaneIdx: int): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        const pi = targetPaneIdx >= 0 ? targetPaneIdx : t.activePane;
        root.pathEditOpen = false;
        updatePane(ti, pi, (p) => {
            const trimmedHist = p.history.slice(0, p.histIndex + 1);
            if (trimmedHist.length === 0 || trimmedHist[trimmedHist.length - 1] !== rawPath) {
                trimmedHist.push(rawPath);
                p.history = trimmedHist;
                p.histIndex = trimmedHist.length - 1;
            }
            p.path = rawPath;
            p.isTrashView = false;
            p.searchQuery = "";
            p.recursiveSearch = false;
            p.searchEntries = [];
        });
        loadPane(ti, pi, false);
    }

    function openTrashInActivePane(): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        updatePane(ti, t.activePane, (p) => {
            p.isTrashView = true;
            p.searchQuery = "";
            p.recursiveSearch = false;
        });
        loadPane(ti, t.activePane, false);
    }

    function goBack(): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        const p = activePane();
        if (!p || p.histIndex <= 0) return;
        updatePane(ti, t.activePane, (pane) => {
            pane.histIndex -= 1;
            pane.path = pane.history[pane.histIndex];
            pane.isTrashView = false;
            pane.searchQuery = "";
            pane.recursiveSearch = false;
        });
        loadPane(ti, t.activePane, false);
    }

    function goForward(): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        const p = activePane();
        if (!p || p.histIndex + 1 >= p.history.length) return;
        updatePane(ti, t.activePane, (pane) => {
            pane.histIndex += 1;
            pane.path = pane.history[pane.histIndex];
            pane.isTrashView = false;
            pane.searchQuery = "";
            pane.recursiveSearch = false;
        });
        loadPane(ti, t.activePane, false);
    }

    function goUp(): void {
        const p = activePane();
        if (!p || p.isTrashView || !p.parent || p.parent.length === 0)
            return;
        navigateTo(p.parent, -1);
    }

    function addTab(startPath: string): void {
        const id = root._nextTabId++;
        const sp = startPath && startPath.length > 0 ? startPath : "~";
        const newTab = {
            id: id,
            title: sp === "~" ? "Home" : sp.split("/").pop(),
            activePane: 0,
            panes: [createPaneState(sp), createPaneState("~")]
        };
        const nextTabs = root.tabs.concat([newTab]);
        root.tabs = nextTabs;
        root.activeTabIndex = nextTabs.length - 1;
        loadActiveTab(false);
    }

    function closeTab(idx: int): void {
        if (root.tabs.length <= 1) {
            root.closeRequested();
            return;
        }
        const nextTabs = root.tabs.slice();
        nextTabs.splice(idx, 1);
        root.tabs = nextTabs;
        root.activeTabIndex = Math.max(0, Math.min(nextTabs.length - 1, root.activeTabIndex));
        loadActiveTab(false);
    }

    function runRecursiveSearch(): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        const p = activePane();
        if (!p) return;
        const q = (p.searchQuery || "").trim();
        if (!p.recursiveSearch || q.length === 0) {
            updatePane(ti, t.activePane, (pane) => {
                pane.searchEntries = [];
                pane.searching = false;
            });
            return;
        }
        updatePane(ti, t.activePane, (pane) => { pane.searching = true; });
        backend.searchDir(p.path, q, ShellState.fmShowHidden, 140, (ok, data, err) => {
            updatePane(ti, t.activePane, (pane) => {
                pane.searching = false;
                if (ok && data)
                    pane.searchEntries = data.entries || [];
            });
            if (!ok && err) root.showToast(err, true);
        });
    }

    // --- Selection Helpers ---
    function handleSelection(tabIdx: int, paneIdx: int, path: string, ctrl: bool, shift: bool): void {
        const pane = getPane(tabIdx, paneIdx);
        if (!pane) return;
        const list = pane.filteredEntries || [];
        let clickedIdx = -1;
        for (let i = 0; i < list.length; i++) {
            if (String(list[i].path || "") === path) {
                clickedIdx = i;
                break;
            }
        }
        updatePane(tabIdx, paneIdx, (p) => {
            const cur = p.selectedPaths ? p.selectedPaths.slice() : [];
            if (shift && p.anchorIndex >= 0 && clickedIdx >= 0) {
                const lo = Math.min(p.anchorIndex, clickedIdx);
                const hi = Math.max(p.anchorIndex, clickedIdx);
                const range = [];
                for (let j = lo; j <= hi; j++)
                    range.push(String(list[j].path || ""));
                p.selectedPaths = range;
            } else if (ctrl) {
                const pos = cur.indexOf(path);
                if (pos === -1) cur.push(path);
                else cur.splice(pos, 1);
                p.selectedPaths = cur;
                if (clickedIdx >= 0) p.anchorIndex = clickedIdx;
            } else {
                p.selectedPaths = [path];
                if (clickedIdx >= 0) p.anchorIndex = clickedIdx;
            }
            if (clickedIdx >= 0) p.focusedIndex = clickedIdx;
        });
    }

    function selectAllActive(): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        if (!t) return;
        updatePane(ti, t.activePane, (p) => {
            const all = [];
            for (let i = 0; i < p.filteredEntries.length; i++)
                all.push(String(p.filteredEntries[i].path || ""));
            p.selectedPaths = all;
        });
    }

    function activeSelectionPaths(): var {
        const p = activePane();
        if (!p) return [];
        if (p.selectedPaths && p.selectedPaths.length > 0)
            return p.selectedPaths;
        if (p.focusedIndex >= 0 && p.focusedIndex < p.filteredEntries.length)
            return [String(p.filteredEntries[p.focusedIndex].path || "")];
        return [];
    }

    function focusedEntry(): var {
        const p = activePane();
        if (!p || p.focusedIndex < 0 || p.focusedIndex >= p.filteredEntries.length)
            return null;
        return p.filteredEntries[p.focusedIndex];
    }

    function activateEntry(entry: var, paneIdx: int): void {
        if (!entry) return;
        if (entry.isDir) {
            root.navigateTo(String(entry.path || ""), paneIdx);
        } else {
            const p = String(entry.path || "");
            const cat = String(entry.category || "");
            if (cat === "video") {
                Quickshell.execDetached(["qs", "ipc", "call", "island", "openPlayer", p]);
                root.showToast("Playing " + String(entry.name || ""), false);
                return;
            }
            if (cat === "doc" && /\.(md|markdown|txt|rst|csv|json|toml|yaml|yml|rs|py|js|ts|sh|conf|log)$/i.test(p)) {
                Quickshell.execDetached(["qs", "ipc", "call", "island", "openEditor", p]);
                root.showToast("Opening " + String(entry.name || "") + " in Writer", false);
                return;
            }
            backend.openPath(p, (ok, data, err) => {
                if (!ok && err) root.showToast(err, true);
                else root.showToast("Opening " + String(entry.name || ""), false);
            });
        }
    }

    // --- Actions & Prompts ---
    function copySelected(cutMode: bool): void {
        const paths = activeSelectionPaths();
        if (paths.length === 0) return;
        root.clipboardPaths = paths;
        root.clipboardOp = cutMode ? "cut" : "copy";
        if (!cutMode)
            backend.copyUri(paths, null);
        root.showToast((cutMode ? "Cut " : "Copied ") + paths.length + (paths.length === 1 ? " item" : " items"), false);
    }

    function duplicateSelected(): void {
        const p = activePane();
        if (!p || p.isTrashView)
            return;
        const paths = activeSelectionPaths();
        if (paths.length === 0)
            return;
        backend.copyPaths(paths, p.path, (ok, data, err) => {
            if (ok) {
                root.reloadBothActivePanes(false);
                root.showToast("Duplicated " + paths.length + (paths.length === 1 ? " item" : " items"), false);
            } else {
                root.showToast(err || "Duplicate failed", true);
            }
        });
    }

    function moveFocusBy(delta: int, shift: bool): void {
        const ti = root.activeTabIndex;
        const t = root.currentTab();
        const p = root.activePane();
        if (!t || !p || !p.filteredEntries || p.filteredEntries.length === 0)
            return;
        const baseIdx = p.focusedIndex < 0 ? 0 : p.focusedIndex;
        const nextIdx = Math.max(0, Math.min(p.filteredEntries.length - 1, baseIdx + delta));
        const targetEntry = p.filteredEntries[nextIdx];
        root.handleSelection(ti, t.activePane, String(targetEntry.path || ""), false, shift);
        const paneRef = t.activePane === 0 ? primaryPaneView : secondaryPaneView;
        paneRef.ensureVisibleIndex(nextIdx);
        root.inspectEntry(targetEntry);
    }

    function pasteIntoActive(): void {
        const p = activePane();
        if (!p || p.isTrashView || root.clipboardPaths.length === 0) return;
        const isCut = root.clipboardOp === "cut";
        const srcPaths = root.clipboardPaths.slice();
        const fn = isCut ? backend.movePaths : backend.copyPaths;
        fn(srcPaths, p.path, (ok, data, err) => {
            if (ok) {
                if (isCut) {
                    const created = (data && Array.isArray(data.created)) ? data.created : [];
                    const moves = [];
                    for (let i = 0; i < created.length && i < srcPaths.length; i++)
                        moves.push({ path: String(created[i]), origDir: root.dirOf(String(srcPaths[i])) });
                    if (moves.length > 0)
                        root.pushUndo({ kind: "move", moves: moves });
                    root.clipboardPaths = [];
                    root.clipboardOp = "";
                }
                root.reloadBothActivePanes(false);
                if (isCut)
                    root.showUndoToast("Moved items");
                else
                    root.showToast("Pasted items", false);
            } else {
                root.showToast(err || "Paste failed", true);
            }
        });
    }

    function transferToOtherPane(isMove: bool): void {
        const t = root.currentTab();
        if (!t || !ShellState.fmDualPane) return;
        const dstPane = getPane(root.activeTabIndex, root.otherPaneIndex());
        const paths = activeSelectionPaths();
        if (!dstPane || dstPane.isTrashView || paths.length === 0) return;
        const srcPaths = paths.slice();
        const fn = isMove ? backend.movePaths : backend.copyPaths;
        fn(srcPaths, dstPane.path, (ok, data, err) => {
            if (ok) {
                if (isMove) {
                    const created = (data && Array.isArray(data.created)) ? data.created : [];
                    const moves = [];
                    for (let i = 0; i < created.length && i < srcPaths.length; i++)
                        moves.push({ path: String(created[i]), origDir: root.dirOf(String(srcPaths[i])) });
                    if (moves.length > 0)
                        root.pushUndo({ kind: "move", moves: moves });
                }
                root.reloadBothActivePanes(false);
                if (isMove)
                    root.showUndoToast("Moved " + srcPaths.length + " to other pane");
                else
                    root.showToast("Copied " + srcPaths.length + " to other pane", false);
            } else {
                root.showToast(err || "Transfer failed", true);
            }
        });
    }

    function trashSelected(): void {
        const p = activePane();
        if (!p || p.isTrashView) return;
        const paths = activeSelectionPaths();
        if (paths.length === 0) return;
        const orig = paths.slice();
        backend.trashPaths(orig, (ok, data, err) => {
            if (ok) {
                root.pushUndo({ kind: "trash", origPaths: orig });
                root.reloadBothActivePanes(false);
                root.showUndoToast("Moved " + orig.length + " to Trash");
            } else {
                root.showToast(err || "Trash failed", true);
            }
        });
    }

    function openPrompt(kind: string, title: string, initialText: string, target: var): void {
        root.contextOpen = false;
        root.promptKind = kind;
        root.promptTitle = title;
        root.promptText = initialText;
        root.promptTarget = target;
        root.promptOpen = true;
        promptFocusTimer.restart();
    }

    function submitPrompt(): void {
        const kind = root.promptKind;
        const txt = (root.promptText || "").trim();
        const pane = activePane();
        root.promptOpen = false;

        if (kind === "mkdir" && txt.length > 0 && pane) {
            backend.mkdir(pane.path, txt, (ok, data, err) => {
                if (ok) { root.reloadBothActivePanes(false); root.showToast("Created folder " + txt, false); }
                else root.showToast(err || "Failed to create folder", true);
            });
        } else if (kind === "touch" && txt.length > 0 && pane) {
            backend.touch(pane.path, txt, (ok, data, err) => {
                if (ok) { root.reloadBothActivePanes(false); root.showToast("Created file " + txt, false); }
                else root.showToast(err || "Failed to create file", true);
            });
        } else if (kind === "rename" && txt.length > 0 && root.promptTarget) {
            const oldPath = String(root.promptTarget.path || "");
            const oldName = root.baseName(oldPath);
            const oldDir = root.dirOf(oldPath);
            backend.renameItem(oldPath, txt, (ok, data, err) => {
                if (ok) {
                    const newPath = String((data && data.path) || (oldDir + "/" + txt));
                    root.pushUndo({ kind: "rename", newPath: newPath, oldName: oldName });
                    root.reloadBothActivePanes(false);
                    root.showUndoToast("Renamed to " + txt);
                } else {
                    root.showToast(err || "Rename failed", true);
                }
            });
        } else if (kind === "compress" && txt.length > 0 && pane && root.promptTarget) {
            const cleanName = txt.replace(/\.(tar\.gz|tar\.xz|tar\.zst|zip)$/i, "");
            const validFmts = ["tar.gz", "tar.xz", "tar.zst", "zip"];
            const fmt = validFmts.indexOf(root.compressFormat) !== -1 ? root.compressFormat : "tar.gz";
            backend.compressPaths(root.promptTarget, pane.path, cleanName.length > 0 ? cleanName : txt, fmt, (ok, data, err) => {
                if (ok) { root.reloadBothActivePanes(false); root.showToast("Created ." + fmt + " archive", false); }
                else root.showToast(err || "Compress failed", true);
            });
        } else if (kind === "delete" && root.promptTarget) {
            backend.deletePaths(root.promptTarget, (ok, data, err) => {
                if (ok) { root.reloadBothActivePanes(false); root.showToast("Deleted permanently", false); }
                else root.showToast(err || "Delete failed", true);
            });
        } else if (kind === "empty_trash") {
            backend.trashEmpty((ok, data, err) => {
                if (ok) { root.reloadBothActivePanes(false); root.showToast("Trash emptied", false); }
                else root.showToast(err || "Failed to empty trash", true);
            });
        }
    }

    function expandCounterTpl(tpl: string, num: int): string {
        return String(tpl || "").replace(/\{n(?::0*(\d+))?\}/g, (_, w) => {
            const width = w ? Math.max(1, Math.min(8, Number(w))) : 1;
            return String(num).padStart(width, "0");
        });
    }

    function openBatchRename(paths: var): void {
        const ap = activePane();
        if (!ap || ap.isTrashView || !Array.isArray(paths) || paths.length === 0)
            return;
        const dirMap = ({});
        const list = ap.filteredEntries || [];
        for (let i = 0; i < list.length; i++)
            dirMap[String(list[i].path || "")] = !!list[i].isDir;
        const items = [];
        for (let j = 0; j < paths.length; j++) {
            const p = String(paths[j] || "");
            if (p.length > 0)
                items.push({ path: p, oldName: root.baseName(p), isDir: !!dirMap[p] });
        }
        if (items.length === 0)
            return;
        root.contextOpen = false;
        root.batchFind = "";
        root.batchReplace = "";
        root.batchPrefix = "";
        root.batchSuffix = "";
        root.batchCaseMode = "none";
        root.batchStartNum = 1;
        root.batchRenameItems = items;
        root.batchRenameOpen = true;
    }

    function computeBatchRenamePlan(): var {
        const items = root.batchRenameItems || [];
        const rows = [];
        const seenDst = ({});
        let changedCount = 0;
        let invalidCount = 0;
        let firstErr = "";
        const startN = isNaN(root.batchStartNum) ? 1 : Number(root.batchStartNum);

        for (let i = 0; i < items.length; i++) {
            const it = items[i];
            const oldName = String(it.oldName || "");
            const num = startN + i;
            let cur = oldName;
            if (root.batchFind.length > 0) {
                const rep = root.expandCounterTpl(root.batchReplace, num);
                cur = cur.split(root.batchFind).join(rep);
            }
            const pref = root.expandCounterTpl(root.batchPrefix, num);
            const suff = root.expandCounterTpl(root.batchSuffix, num);
            let stem = cur;
            let ext = "";
            if (!it.isDir) {
                const dot = cur.lastIndexOf(".");
                if (dot > 0 && dot < cur.length - 1) {
                    stem = cur.slice(0, dot);
                    ext = cur.slice(dot);
                }
            }
            let nextStem = pref + stem + suff;
            if (root.batchCaseMode === "lower") {
                nextStem = nextStem.toLowerCase();
                ext = ext.toLowerCase();
            } else if (root.batchCaseMode === "upper") {
                nextStem = nextStem.toUpperCase();
                ext = ext.toUpperCase();
            } else if (root.batchCaseMode === "title") {
                nextStem = nextStem.toLowerCase().replace(/\b[a-z0-9]/g, ch => ch.toUpperCase());
                ext = ext.toLowerCase();
            }
            const newName = (nextStem + ext).trim();
            let err = "";
            if (newName.length === 0)
                err = "Empty filename";
            else if (newName.indexOf("/") !== -1 || newName === "." || newName === "..")
                err = "Invalid filename";
            else if (seenDst[newName])
                err = "Duplicate target";
            seenDst[newName] = true;
            if (err.length > 0) {
                invalidCount += 1;
                if (firstErr.length === 0)
                    firstErr = err + " (" + oldName + ")";
            } else if (newName !== oldName) {
                changedCount += 1;
            }
            rows.push({ path: String(it.path || ""), oldName: oldName, newName: newName, changed: newName !== oldName, err: err });
        }
        return { rows: rows, changedCount: changedCount, invalidCount: invalidCount, errorMsg: firstErr };
    }

    function applyBatchRename(): void {
        const plan = root.computeBatchRenamePlan();
        if (plan.invalidCount > 0) {
            root.showToast(plan.errorMsg || "Fix invalid filenames first", true);
            return;
        }
        if (plan.changedCount === 0) {
            root.batchRenameOpen = false;
            return;
        }
        const payload = [];
        for (let i = 0; i < plan.rows.length; i++) {
            const r = plan.rows[i];
            if (r.changed)
                payload.push({ path: r.path, newName: r.newName });
        }
        root.batchRenameOpen = false;
        backend.batchRename(payload, (ok, data, err) => {
            if (ok) {
                const renamedList = (data && Array.isArray(data.renamed)) ? data.renamed : [];
                if (renamedList.length > 0)
                    root.pushUndo({ kind: "batch_rename", renamed: renamedList });
                root.reloadBothActivePanes(false);
                if (renamedList.length > 0)
                    root.showUndoToast("Batch renamed " + renamedList.length + " item(s)");
                else
                    root.showToast("No items renamed", false);
            } else {
                root.showToast(err || "Batch rename failed", true);
            }
        });
    }

    function openPropertiesModal(entry: var): void {
        const ap = activePane();
        const target = entry || (ap && !ap.isTrashView ? { path: ap.path, name: root.baseName(ap.path), isDir: true } : null);
        if (!target || !target.path || (ap && ap.isTrashView))
            return;
        const p = String(target.path);
        root.contextOpen = false;
        root.propsData = target;
        const initMode = parseInt(String(target.modeOctal || "0644"), 8);
        const bits = isNaN(initMode) ? (target.isDir ? 493 : 420) : (initMode & 511);
        root.propsBits = bits;
        root.propsOctalText = "0" + bits.toString(8).padStart(3, "0");
        root.propsRecursive = false;
        root.propsModalOpen = true;
        backend.previewPath(p, (ok, data) => {
            if (ok && data && root.propsModalOpen && root.propsData && String(root.propsData.path || "") === p) {
                root.propsData = data;
                const parsed = parseInt(String(data.modeOctal || ""), 8);
                if (!isNaN(parsed)) {
                    root.propsBits = parsed & 511;
                    root.propsOctalText = "0" + (parsed & 511).toString(8).padStart(3, "0");
                }
            }
        });
    }

    function togglePropBit(mask: int): void {
        const nextBits = (root.propsBits ^ mask) & 511;
        root.propsBits = nextBits;
        root.propsOctalText = "0" + nextBits.toString(8).padStart(3, "0");
    }

    function setOctalFromInput(raw: string): void {
        root.propsOctalText = raw;
        const clean = String(raw || "").trim().replace(/^0o/i, "");
        if (/^[0-7]{3,4}$/.test(clean)) {
            const parsed = parseInt(clean, 8);
            if (!isNaN(parsed))
                root.propsBits = parsed & 511;
        }
    }

    function applyPropertiesChmod(): void {
        if (!root.propsData || !root.propsData.path)
            return;
        const clean = (root.propsOctalText || "").trim().replace(/^0o/i, "");
        if (!/^[0-7]{3,4}$/.test(clean)) {
            root.showToast("Enter a 3 or 4 digit octal mode (e.g. 0755)", true);
            return;
        }
        const targetPath = String(root.propsData.path);
        const rec = !!(root.propsRecursive && root.propsData.isDir && !root.propsData.isSymlink);
        root.propsModalOpen = false;
        backend.chmodPathRecursive(targetPath, clean, rec, (ok, data, err) => {
            if (ok) {
                root.reloadBothActivePanes(true);
                root.inspectEntry({ path: targetPath });
                const cnt = (data && data.count) ? Number(data.count) : 1;
                root.showToast("Updated mode -> " + clean + (cnt > 1 ? (" (" + cnt + " items)") : ""), false);
            } else {
                root.showToast(err || "chmod failed", true);
            }
        });
    }

    function toggleBookmarkActiveDir(): void {
        const ap = activePane();
        if (!ap || ap.isTrashView || !ap.path)
            return;
        const p = String(ap.path);
        if (root.isPathBookmarked(p)) {
            backend.bookmarkRemove(p, (ok, data) => {
                if (ok && data) {
                    root.placesData = data;
                    root.showToast("Removed bookmark", false);
                }
            });
        } else {
            backend.bookmarkAdd(p, "", (ok, data) => {
                if (ok && data) {
                    root.placesData = data;
                    root.showToast("Pinned bookmark", false);
                }
            });
        }
    }

    function toggleSort(field: string): void {
        if (ShellState.fmSortBy === field)
            ShellState.setPref("fmSortDesc", !ShellState.fmSortDesc);
        else {
            ShellState.setPrefsBatch({ fmSortBy: field, fmSortDesc: false });
        }
        reloadBothActivePanes(true);
    }

    // Re-load when sort/hidden prefs change dynamically from Customize drawer
    Connections {
        target: ShellState
        function onFmShowHiddenChanged(): void { if (backend.ready) root.reloadBothActivePanes(true); }
        function onFmDirsFirstChanged(): void { if (backend.ready) root.reloadBothActivePanes(true); }
        function onFmSortByChanged(): void { if (backend.ready) root.reloadBothActivePanes(true); }
        function onFmSortDescChanged(): void { if (backend.ready) root.reloadBothActivePanes(true); }
        function onFmDualPaneChanged(): void {
            if (ShellState.fmDualPane && backend.ready) {
                const ti = root.activeTabIndex;
                root.loadPane(ti, root.otherPaneIndex(), false);
            }
        }
        function onFmViewModeChanged(): void {
            if (ShellState.fmViewMode === "miller" && backend.ready) {
                const p = root.activePane();
                const t = root.currentTab();
                if (p && t) {
                    root.loadMillerParent(root.activeTabIndex, t.activePane, p.parent);
                    const foc = root.focusedEntry();
                    if (foc) root.loadMillerChild(root.activeTabIndex, t.activePane, foc);
                }
            }
        }
        function onFmPreviewVisibleChanged(): void {
            if (ShellState.fmPreviewVisible && backend.ready) {
                const foc = root.focusedEntry();
                if (foc) root.inspectEntry(foc);
            }
        }
    }

    // Lightweight 2.5s external filesystem change detector (runs ONLY while window is open)
    Timer {
        interval: 2500
        repeat: true
        running: root.isOpen && backend.ready
        onTriggered: {
            const p = root.activePane();
            const t = root.currentTab();
            if (!p || !t || p.isTrashView || (p.searchQuery || "").trim().length > 0)
                return;
            const ti = root.activeTabIndex;
            const pi = t.activePane;
            const expectedStamp = p.dirStamp;
            backend.dirStamp(p.path, (ok, data) => {
                if (ok && data && data.stamp && String(data.stamp) !== expectedStamp)
                    root.loadPane(ti, pi, true);
            });
        }
    }

    Timer { id: pathFocusTimer; interval: 20; repeat: false; onTriggered: { pathInput.forceActiveFocus(); pathInput.selectAll(); } }
    Timer { id: filterFocusTimer; interval: 20; repeat: false; onTriggered: { filterInput.forceActiveFocus(); filterInput.selectAll(); } }
    Timer { id: promptFocusTimer; interval: 20; repeat: false; onTriggered: { if (promptInput.visible) { promptInput.forceActiveFocus(); promptInput.selectAll(); } } }

    // Reload tabs if re-opened with an explicit initialPath from Island/IPC
    onInitialPathChanged: {
        if (root.initialPath && root.initialPath.length > 0 && backend.ready) {
            root.navigateTo(root.initialPath, -1);
        }
    }

    // --- Layer Shell Window Configuration ---
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-files"
    WlrLayershell.keyboardFocus: root.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    FocusScope {
        id: keyScope
        anchors.fill: parent
        focus: root.isOpen

        Keys.onPressed: event => {
            if (event.key === Qt.Key_Escape) {
                if (root.lightboxPath.length > 0) { root.lightboxPath = ""; event.accepted = true; return; }
                if (root.contextOpen) { root.contextOpen = false; event.accepted = true; return; }
                if (root.batchRenameOpen) { root.batchRenameOpen = false; event.accepted = true; return; }
                if (root.propsModalOpen) { root.propsModalOpen = false; event.accepted = true; return; }
                if (root.promptOpen) { root.promptOpen = false; event.accepted = true; return; }
                if (root.pathEditOpen) { root.pathEditOpen = false; event.accepted = true; return; }
                if (root.customizeOpen) { root.customizeOpen = false; event.accepted = true; return; }
                if (filterInput.activeFocus) { keyScope.forceActiveFocus(); event.accepted = true; return; }
                root.closeRequested();
                event.accepted = true;
                return;
            }

            if (root.lightboxPath.length > 0 || root.batchRenameOpen || root.propsModalOpen || root.promptOpen || root.pathEditOpen || filterInput.activeFocus)
                return;

            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
            const shift = (event.modifiers & Qt.ShiftModifier) !== 0;
            const alt = (event.modifiers & Qt.AltModifier) !== 0;

            if (ctrl && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
                if (root.tabs.length > 1) {
                    const step = (event.key === Qt.Key_Backtab || shift) ? -1 : 1;
                    root.activeTabIndex = (root.activeTabIndex + step + root.tabs.length) % root.tabs.length;
                    root.loadActiveTab(false);
                }
                event.accepted = true;
            } else if (ctrl && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                const targetTab = event.key - Qt.Key_1;
                if (targetTab < root.tabs.length) {
                    root.activeTabIndex = targetTab;
                    root.loadActiveTab(false);
                }
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_Z) {
                root.undoLast();
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_D) {
                root.duplicateSelected();
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_B) {
                root.toggleBookmarkActiveDir();
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_L) {
                const p = root.activePane();
                pathInput.text = p ? p.path : "~";
                root.pathEditOpen = true;
                pathFocusTimer.restart();
                event.accepted = true;
            } else if (event.key === Qt.Key_Slash || (ctrl && event.key === Qt.Key_F)) {
                filterFocusTimer.restart();
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_H) {
                ShellState.setPref("fmShowHidden", !ShellState.fmShowHidden);
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_T) {
                const p = root.activePane();
                root.addTab(p && !p.isTrashView ? p.path : "~");
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_W) {
                root.closeTab(root.activeTabIndex);
                event.accepted = true;
            } else if (ctrl && shift && event.key === Qt.Key_C) {
                const foc = root.focusedEntry();
                if (foc && foc.path) {
                    backend.copyText(String(foc.path), null);
                    root.showToast("Path copied", false);
                }
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_C) {
                root.copySelected(false);
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_X) {
                root.copySelected(true);
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_V) {
                root.pasteIntoActive();
                event.accepted = true;
            } else if (ctrl && event.key === Qt.Key_A) {
                root.selectAllActive();
                event.accepted = true;
            } else if (ctrl && shift && event.key === Qt.Key_N) {
                root.openPrompt("mkdir", "New Folder Name", "New Folder", null);
                event.accepted = true;
            } else if (event.key === Qt.Key_F2) {
                const ap = root.activePane();
                const sel = root.activeSelectionPaths();
                if (ap && !ap.isTrashView && sel.length > 1) {
                    root.openBatchRename(sel);
                } else {
                    const foc = root.focusedEntry();
                    if (foc && ap && !ap.isTrashView)
                        root.openPrompt("rename", "Rename Item", String(foc.name || ""), foc);
                }
                event.accepted = true;
            } else if (event.key === Qt.Key_F3) {
                ShellState.setPref("fmDualPane", !ShellState.fmDualPane);
                event.accepted = true;
            } else if (event.key === Qt.Key_F5) {
                if (ShellState.fmDualPane) root.transferToOtherPane(false);
                else root.reloadBothActivePanes(true);
                event.accepted = true;
            } else if (event.key === Qt.Key_F6) {
                if (ShellState.fmDualPane) root.transferToOtherPane(true);
                event.accepted = true;
            } else if (event.key === Qt.Key_Space) {
                ShellState.setPref("fmPreviewVisible", !ShellState.fmPreviewVisible);
                event.accepted = true;
            } else if (event.key === Qt.Key_Delete) {
                const paths = root.activeSelectionPaths();
                if (paths.length === 0) return;
                if (shift || root.activePane().isTrashView)
                    root.openPrompt("delete", "Delete " + paths.length + " item(s) permanently?", "", paths);
                else
                    root.trashSelected();
                event.accepted = true;
            } else if (event.key === Qt.Key_Backspace || (alt && event.key === Qt.Key_Left)) {
                if (alt && event.key === Qt.Key_Left) root.goBack();
                else root.goUp();
                event.accepted = true;
            } else if (alt && event.key === Qt.Key_Right) {
                root.goForward();
                event.accepted = true;
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                const t = root.currentTab();
                const p = root.activePane();
                if (!t || !p || p.filteredEntries.length === 0) return;
                const paneRef = t.activePane === 0 ? primaryPaneView : secondaryPaneView;
                const isGrid = ShellState.fmViewMode === "grid" && !p.isTrashView && !((p.searchQuery || "").trim().length > 0 && p.recursiveSearch);
                const step = isGrid ? paneRef.gridColumns : 1;
                root.moveFocusBy(event.key === Qt.Key_Down ? step : -step, shift);
                event.accepted = true;
            } else if (!alt && (event.key === Qt.Key_Left || event.key === Qt.Key_Right)) {
                const t = root.currentTab();
                const p = root.activePane();
                if (!t || !p) return;
                const isGrid = ShellState.fmViewMode === "grid" && !p.isTrashView && !((p.searchQuery || "").trim().length > 0 && p.recursiveSearch);
                if (isGrid) {
                    root.moveFocusBy(event.key === Qt.Key_Right ? 1 : -1, shift);
                } else if (event.key === Qt.Key_Left) {
                    root.goUp();
                } else {
                    const foc = root.focusedEntry();
                    if (foc && foc.isDir && !p.isTrashView)
                        root.activateEntry(foc, t.activePane);
                }
                event.accepted = true;
            } else if (event.key === Qt.Key_Home) {
                root.moveFocusBy(-1000000, shift);
                event.accepted = true;
            } else if (event.key === Qt.Key_End) {
                root.moveFocusBy(1000000, shift);
                event.accepted = true;
            } else if (event.key === Qt.Key_PageUp) {
                root.moveFocusBy(-10, shift);
                event.accepted = true;
            } else if (event.key === Qt.Key_PageDown) {
                root.moveFocusBy(10, shift);
                event.accepted = true;
            } else if (alt && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                root.openPropertiesModal(root.focusedEntry());
                event.accepted = true;
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                const foc = root.focusedEntry();
                if (foc && !root.activePane().isTrashView)
                    root.activateEntry(foc, root.currentTab().activePane);
                event.accepted = true;
            } else if (event.key === Qt.Key_Tab && ShellState.fmDualPane) {
                const ti = root.activeTabIndex;
                const nextTabs = root.tabs.slice();
                const t = Object.assign({}, nextTabs[ti]);
                t.activePane = t.activePane === 0 ? 1 : 0;
                nextTabs[ti] = t;
                root.tabs = nextTabs;
                event.accepted = true;
            }
        }

        // Scrim Backdrop
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, Theme.isSimple ? 0.56 : 0.44)
            opacity: root.shown ? 1.0 : 0.0

            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
            }

            MouseArea {
                anchors.fill: parent
                enabled: root.isOpen
                onClicked: root.closeRequested()
            }
        }

        // Centered Dynamic File Manager Dialog
        Rectangle {
            id: dialog
            anchors.centerIn: parent

            readonly property int targetW: {
                if (ShellState.fmWindowSize === "compact") return 960;
                if (ShellState.fmWindowSize === "wide") return 1340;
                if (ShellState.fmWindowSize === "max") return Math.round(parent.width * 0.94);
                return 1140;
            }
            readonly property int targetH: {
                if (ShellState.fmWindowSize === "compact") return 600;
                if (ShellState.fmWindowSize === "wide") return 780;
                if (ShellState.fmWindowSize === "max") return Math.round(parent.height * 0.90);
                return 700;
            }

            width: Math.min(parent.width - 36, targetW)
            height: Math.min(parent.height - 44, targetH)
            radius: Theme.r(30)
            color: fstyle.windowBg
            border.width: 1
            border.color: fstyle.borderCol
            clip: true

            opacity: root.shown ? 1.0 : 0.0
            scale: (Theme.reducedMotion || root.shown) ? 1.0 : 0.94

            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation {
                    duration: root.shown ? Theme.animNormal : Theme.animFast
                    easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
                }
            }
            Behavior on scale {
                enabled: !Theme.reducedMotion
                NumberAnimation {
                    duration: root.shown ? Theme.animNormal : Theme.animFast
                    easing.type: root.shown ? Theme.m3Springy : Easing.InCubic
                    easing.overshoot: 1.2
                }
            }

            // Consume clicks inside dialog so scrim doesn't close
            MouseArea {
                anchors.fill: parent
                onClicked: root.contextOpen = false
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                // ==================== 1. TOP WINDOW & TABS HEADER ====================
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 46
                    radius: Theme.r(20)
                    color: Theme.m3SurfaceC
                    border.width: ShellState.fmHeaderStyle === "minimal" ? 0 : 1
                    border.color: Theme.m3Line

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        // App Title Badge
                        RowLayout {
                            spacing: 8
                            Item {
                                implicitWidth: 30
                                implicitHeight: 30

                                M3Blob {
                                    anchors.fill: parent
                                    kind: ShellState.m3Shape
                                    color: Theme.m3PrimaryContainer
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰉋"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(14)
                                    color: Theme.m3OnPrimaryContainer
                                }
                            }
                            Text {
                                text: "Files"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                                color: Theme.m3Ink
                            }
                        }

                        // Tabs Strip
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 5

                            Repeater {
                                model: root.tabs
                                delegate: Rectangle {
                                    id: tabChip
                                    required property var modelData
                                    required property int index
                                    readonly property bool cur: root.activeTabIndex === tabChip.index

                                    implicitHeight: 30
                                    implicitWidth: Math.min(180, tabInner.implicitWidth + 18)
                                    radius: Theme.r(tabChip.cur ? 11 : 15)
                                    color: tabChip.cur
                                        ? Theme.m3Primary
                                        : (tcMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal } }

                                    RowLayout {
                                        id: tabInner
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 8
                                        spacing: 6

                                        Text {
                                            Layout.fillWidth: true
                                            text: String(tabChip.modelData.title || "Folder")
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(10)
                                            font.weight: tabChip.cur ? Font.Bold : Font.Medium
                                            color: tabChip.cur ? Theme.m3OnPrimary : Theme.m3Ink
                                            elide: Text.ElideRight
                                        }

                                        Rectangle {
                                            visible: root.tabs.length > 1
                                            implicitWidth: 16
                                            implicitHeight: 16
                                            radius: Theme.r(8)
                                            color: xTabMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                                            z: 2
                                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                            Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(9); color: xTabMouse.containsMouse ? Theme.m3OnErrorContainer : (tabChip.cur ? Theme.m3OnPrimary : Theme.m3InkDim) }
                                            MouseArea {
                                                id: xTabMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.closeTab(tabChip.index)
                                            }
                                        }
                                    }

                                    MouseArea {
                                        id: tcMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: mouse => {
                                            if (mouse.button === Qt.MiddleButton) {
                                                if (root.tabs.length > 1)
                                                    root.closeTab(tabChip.index);
                                                return;
                                            }
                                            root.activeTabIndex = tabChip.index;
                                            root.loadActiveTab(false);
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                implicitWidth: 28
                                implicitHeight: 28
                                radius: Theme.r(14)
                                color: newTabMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                                scale: newTabMouse.pressed ? 0.94 : 1.0
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Text { anchors.centerIn: parent; text: "󰐕"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: Theme.m3Ink }
                                MouseArea {
                                    id: newTabMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const p = root.activePane();
                                        root.addTab(p && !p.isTrashView ? p.path : "~");
                                    }
                                }
                            }

                            Item { Layout.fillWidth: true }
                        }

                        // Quick View Mode Switcher (List | Grid | Miller)
                        RowLayout {
                            spacing: 4
                            Repeater {
                                model: [
                                    { id: "list",   icon: "󰕮" },
                                    { id: "grid",   icon: "󰀻" },
                                    { id: "miller", icon: "󰝰" }
                                ]
                                delegate: Rectangle {
                                    id: qvmBtn
                                    required property var modelData
                                    readonly property bool sel: ShellState.fmViewMode === qvmBtn.modelData.id
                                    implicitWidth: 30
                                    implicitHeight: 30
                                    radius: Theme.r(qvmBtn.sel ? 10 : 15)
                                    color: qvmBtn.sel ? Theme.m3Primary : (qvmMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                                    scale: qvmMouse.pressed ? 0.94 : 1.0
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Text { anchors.centerIn: parent; text: qvmBtn.modelData.icon; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: qvmBtn.sel ? Theme.m3OnPrimary : Theme.m3InkDim }
                                    MouseArea { id: qvmMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.setPref("fmViewMode", qvmBtn.modelData.id) }
                                }
                            }
                        }

                        // Dual-Pane Toggle
                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(ShellState.fmDualPane ? 10 : 15)
                            color: ShellState.fmDualPane ? Theme.m3Primary : (dpMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                            scale: dpMouse.pressed ? 0.94 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "󰤼"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: ShellState.fmDualPane ? Theme.m3OnPrimary : Theme.m3InkDim }
                            MouseArea { id: dpMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.setPref("fmDualPane", !ShellState.fmDualPane) }
                        }

                        // Preview Toggle
                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(ShellState.fmPreviewVisible ? 10 : 15)
                            color: ShellState.fmPreviewVisible ? Theme.m3Primary : (pvMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                            scale: pvMouse.pressed ? 0.94 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "󰈙"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: ShellState.fmPreviewVisible ? Theme.m3OnPrimary : Theme.m3InkDim }
                            MouseArea { id: pvMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.setPref("fmPreviewVisible", !ShellState.fmPreviewVisible) }
                        }

                        // Customize Button
                        Rectangle {
                            implicitHeight: 30
                            implicitWidth: custLbl.implicitWidth + 18
                            radius: Theme.r(root.customizeOpen ? 10 : 15)
                            color: root.customizeOpen ? Theme.m3Primary : (custMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SecondaryContainer)
                            scale: custMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: custLbl
                                anchors.centerIn: parent
                                text: "󰏘 Customize"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Bold
                                color: root.customizeOpen ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                            }
                            MouseArea {
                                id: custMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.customizeOpen = !root.customizeOpen
                            }
                        }

                        // Settings Shortcut
                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(15)
                            color: stgMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh
                            scale: stgMouse.pressed ? 0.94 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "󰒓"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3InkDim }
                            MouseArea {
                                id: stgMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.closeRequested();
                                    root.openSettingsRequested("appearance");
                                }
                            }
                        }

                        // Close Button
                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(15)
                            color: clsWinMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceHigh
                            scale: clsWinMouse.pressed ? 0.94 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: clsWinMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim }
                            MouseArea { id: clsWinMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.closeRequested() }
                        }
                    }
                }

                // ==================== 2. NAVIGATION, BREADCRUMBS & SEARCH BAR ====================
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    readonly property var ap: root.activePane()

                    // Back / Forward / Up / Refresh
                    Rectangle {
                        implicitWidth: 34; implicitHeight: 34; radius: Theme.r(bkMouse.pressed ? 11 : 17)
                        color: bkMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: 1; border.color: Theme.m3Line
                        opacity: (parent.ap && parent.ap.histIndex > 0) ? 1.0 : 0.45
                        scale: bkMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰁍"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                        MouseArea { id: bkMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.goBack() }
                    }

                    Rectangle {
                        implicitWidth: 34; implicitHeight: 34; radius: Theme.r(fwMouse.pressed ? 11 : 17)
                        color: fwMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: 1; border.color: Theme.m3Line
                        opacity: (parent.ap && parent.ap.histIndex + 1 < parent.ap.history.length) ? 1.0 : 0.45
                        scale: fwMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰁔"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                        MouseArea { id: fwMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.goForward() }
                    }

                    Rectangle {
                        implicitWidth: 34; implicitHeight: 34; radius: Theme.r(upBtnMouse.pressed ? 11 : 17)
                        color: upBtnMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: 1; border.color: Theme.m3Line
                        opacity: (parent.ap && !parent.ap.isTrashView && parent.ap.parent.length > 0) ? 1.0 : 0.45
                        scale: upBtnMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰁝"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                        MouseArea { id: upBtnMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.goUp() }
                    }

                    // Breadcrumbs OR Editable Path Bar
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        radius: Theme.r(17)
                        color: Theme.m3SurfaceC
                        border.width: root.pathEditOpen ? 2 : 1
                        border.color: root.pathEditOpen ? fstyle.accent : Theme.m3Line
                        clip: true

                        // Breadcrumb strip
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            visible: !root.pathEditOpen
                            spacing: 2

                            ScrollView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                ScrollBar.vertical.policy: ScrollBar.AlwaysOff

                                RowLayout {
                                    spacing: 2

                                    Text {
                                        visible: root.activePane() && root.activePane().isTrashView
                                        text: "󰩹 Trash"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: Font.Bold
                                        color: Theme.error
                                    }

                                    Repeater {
                                        model: (root.activePane() && !root.activePane().isTrashView) ? root.displayBreadcrumbs(root.activePane().breadcrumbs) : []
                                        delegate: RowLayout {
                                            id: crumbWrap
                                            required property var modelData
                                            required property int index
                                            spacing: 2

                                            Text {
                                                visible: crumbWrap.index > 0
                                                text: "󰅂"
                                                font.family: Theme.iconFont
                                                font.pixelSize: Theme.fs(10)
                                                color: Theme.fgSurfaceVariant
                                            }

                                            Rectangle {
                                                implicitHeight: 20
                                                implicitWidth: cbRow.implicitWidth + 10
                                                radius: Theme.r(5)
                                                color: cbMouse.containsMouse ? Theme.hoverBg : "transparent"
                                                scale: cbMouse.pressed ? 0.96 : 1.0
                                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                                RowLayout {
                                                    id: cbRow
                                                    anchors.centerIn: parent
                                                    spacing: 4

                                                    Text {
                                                        visible: !!crumbWrap.modelData.isHome
                                                        text: "󰋜"
                                                        font.family: Theme.iconFont
                                                        font.pixelSize: Theme.fs(11)
                                                        color: Theme.fgSurfaceVariant
                                                    }

                                                    Text {
                                                        id: cbLbl
                                                        text: String(crumbWrap.modelData.label || "/")
                                                        font.family: Theme.fontFamily
                                                        font.pixelSize: Theme.fs(10)
                                                        font.weight: Font.Medium
                                                        color: Theme.fgSurface
                                                    }
                                                }
                                                MouseArea {
                                                    id: cbMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: root.navigateTo(String(crumbWrap.modelData.path || "/"), -1)
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                implicitWidth: 22; implicitHeight: 22; radius: Theme.r(5)
                                color: edPathMouse.containsMouse ? Theme.hoverBg : "transparent"
                                scale: edPathMouse.pressed ? 0.94 : 1.0
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Text { anchors.centerIn: parent; text: "󰑕"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.fgSurfaceVariant }
                                MouseArea {
                                    id: edPathMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const p = root.activePane();
                                        pathInput.text = p ? p.path : "~";
                                        root.pathEditOpen = true;
                                        pathFocusTimer.restart();
                                    }
                                }
                            }
                        }

                        // Editable Path Field
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 6
                            visible: root.pathEditOpen
                            spacing: 6

                            TextField {
                                id: pathInput
                                Layout.fillWidth: true
                                color: Theme.fgSurface
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(11)
                                placeholderText: "Enter path (e.g. ~/Pictures or /etc)..."
                                placeholderTextColor: Theme.fgSurfaceVariant
                                background: null
                                padding: 0
                                onAccepted: root.navigateTo(text.trim(), -1)
                            }

                            Rectangle {
                                implicitHeight: 20; implicitWidth: 34; radius: Theme.r(5)
                                color: Theme.withAlpha(fstyle.accent, 0.22)
                                Text { anchors.centerIn: parent; text: "Go"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: fstyle.accent }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.navigateTo(pathInput.text.trim(), -1) }
                            }
                        }
                    }

                    // Filter / Recursive Search Input
                    Rectangle {
                        Layout.preferredWidth: 230
                        implicitHeight: 28
                        radius: Theme.r(8)
                        color: Theme.cardBg
                        border.width: filterInput.activeFocus ? 1.5 : Theme.subBorderWidth
                        border.color: filterInput.activeFocus ? fstyle.accent : Theme.cardBorder

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 4
                            spacing: 5

                            Text { text: "󰍉"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: Theme.fgSurfaceVariant }

                            TextField {
                                id: filterInput
                                Layout.fillWidth: true
                                text: root.activePane() ? String(root.activePane().searchQuery || "") : ""
                                placeholderText: (root.activePane() && root.activePane().recursiveSearch) ? "Recursive search..." : "Filter (/)"
                                placeholderTextColor: Theme.fgSurfaceVariant
                                color: Theme.fgSurface
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                background: null
                                padding: 0
                                onTextChanged: {
                                    const t = root.currentTab();
                                    if (!t) return;
                                    const ap = root.activePane();
                                    if (ap && String(ap.searchQuery || "") === text)
                                        return;
                                    root.updatePane(root.activeTabIndex, t.activePane, (p) => {
                                        p.searchQuery = text;
                                    });
                                    if (ap && ap.recursiveSearch)
                                        searchDebounceTimer.restart();
                                }
                            }

                            // Deep Recursive Search Toggle
                            Rectangle {
                                implicitHeight: 20
                                implicitWidth: recLbl.implicitWidth + 8
                                radius: Theme.r(5)
                                readonly property bool recOn: root.activePane() ? !!root.activePane().recursiveSearch : false
                                color: recOn ? fstyle.accent : (recMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                                border.width: recOn ? Theme.activeControlBorderWidth : 0
                                border.color: fstyle.accent
                                scale: recMouse.pressed ? 0.94 : 1.0
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    id: recLbl
                                    anchors.centerIn: parent
                                    text: "Deep"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(8)
                                    font.weight: Font.Bold
                                    color: parent.recOn ? fstyle.onAccent : Theme.fgSurfaceVariant
                                }
                                MouseArea {
                                    id: recMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const t = root.currentTab();
                                        if (!t) return;
                                        root.updatePane(root.activeTabIndex, t.activePane, (p) => {
                                            p.recursiveSearch = !p.recursiveSearch;
                                        });
                                        root.runRecursiveSearch();
                                    }
                                }
                            }
                        }
                    }

                    // Action Icons: New Folder | New File | Sort | Hidden | Terminal
                    Rectangle {
                        implicitWidth: 34; implicitHeight: 34; radius: Theme.r(mkdMouse.pressed ? 11 : 17)
                        color: mkdMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: 1; border.color: Theme.m3Line
                        scale: mkdMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰉖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                        MouseArea { id: mkdMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openPrompt("mkdir", "New Folder Name", "New Folder", null) }
                    }

                    Rectangle {
                        implicitWidth: 34; implicitHeight: 34; radius: Theme.r(mkfMouse.pressed ? 11 : 17)
                        color: mkfMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: 1; border.color: Theme.m3Line
                        scale: mkfMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰈤"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                        MouseArea { id: mkfMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openPrompt("touch", "New File Name", "notes.txt", null) }
                    }

                    // Sort Button
                    Rectangle {
                        implicitHeight: 34; implicitWidth: sortLbl.implicitWidth + 18; radius: Theme.r(srtMouse.pressed ? 11 : 17)
                        color: srtMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: 1; border.color: Theme.m3Line
                        scale: srtMouse.pressed ? 0.95 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: sortLbl
                            anchors.centerIn: parent
                            text: {
                                const map = { name: "Name", size: "Size", mtime: "Date", ext: "Type" };
                                const arr = ShellState.fmSortDesc ? " ↓" : " ↑";
                                return (map[ShellState.fmSortBy] || "Name") + arr;
                            }
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }
                        MouseArea {
                            id: srtMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: mouse => {
                                if (mouse.button === Qt.RightButton) {
                                    ShellState.setPref("fmSortDesc", !ShellState.fmSortDesc);
                                } else {
                                    const order = ["name", "mtime", "size", "ext"];
                                    const next = order[(order.indexOf(ShellState.fmSortBy) + 1) % order.length];
                                    ShellState.setPref("fmSortBy", next);
                                }
                            }
                        }
                    }

                    Rectangle {
                        implicitWidth: 34; implicitHeight: 34; radius: Theme.r(ShellState.fmShowHidden ? 11 : 17)
                        color: ShellState.fmShowHidden ? Theme.m3Primary : (hidMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC)
                        border.width: ShellState.fmShowHidden ? 0 : 1; border.color: Theme.m3Line
                        scale: hidMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: ShellState.fmShowHidden ? "󰈈" : "󰈉"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: ShellState.fmShowHidden ? Theme.m3OnPrimary : Theme.m3InkDim }
                        MouseArea { id: hidMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.setPref("fmShowHidden", !ShellState.fmShowHidden) }
                    }

                    Rectangle {
                        implicitWidth: 34; implicitHeight: 34; radius: Theme.r(trmMouse.pressed ? 11 : 17)
                        color: trmMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: 1; border.color: Theme.m3Line
                        scale: trmMouse.pressed ? 0.94 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰆍"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: Theme.m3Ink }
                        MouseArea {
                            id: trmMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const p = root.activePane();
                                backend.openTerminal(p && !p.isTrashView ? p.path : "~", (ok, d, e) => {
                                    if (!ok && e) root.showToast(e, true);
                                    else root.showToast("Terminal opened", false);
                                });
                            }
                        }
                    }
                }

                // ==================== 3. MAIN WORKSPACE (SIDEBAR + PANES + INSPECTOR) ====================
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    // LEFT SIDEBAR
                    Rectangle {
                        id: sbCard
                        Layout.preferredWidth: fstyle.sidebarWidth
                        Layout.fillHeight: true
                        visible: ShellState.fmSidebarVisible
                        radius: Theme.r(22)
                        color: Theme.m3SurfaceC
                        border.width: 1
                        border.color: Theme.m3Line
                        clip: true

                        readonly property bool iconsOnly: ShellState.fmSidebarStyle === "icons"

                        ScrollView {
                            anchors.fill: parent
                            anchors.margins: 8
                            clip: true
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                            ColumnLayout {
                                width: Math.max(32, fstyle.sidebarWidth - 18)
                                spacing: 4

                                Text {
                                    visible: !sbCard.iconsOnly
                                    text: "Places"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Bold
                                    color: Theme.m3InkDim
                                }

                                Repeater {
                                    model: root.placesData.places || []
                                    delegate: Rectangle {
                                        id: sbPlace
                                        required property var modelData
                                        readonly property var ap: root.activePane()
                                        readonly property bool cur: ap && !ap.isTrashView && ap.path === String(sbPlace.modelData.path || "")
                                        readonly property bool iconMode: ShellState.fmSidebarStyle === "icons"

                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: Theme.r(17)
                                        color: cur ? Theme.m3SecondaryContainer : (spMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: sbPlace.iconMode ? 0 : 12
                                            anchors.rightMargin: sbPlace.iconMode ? 0 : 10
                                            spacing: 9

                                            Text {
                                                Layout.alignment: sbPlace.iconMode ? Qt.AlignHCenter : Qt.AlignVCenter
                                                Layout.fillWidth: sbPlace.iconMode
                                                horizontalAlignment: sbPlace.iconMode ? Text.AlignHCenter : Text.AlignLeft
                                                text: String(sbPlace.modelData.icon || "󰉋")
                                                font.family: Theme.iconFont
                                                font.pixelSize: Theme.fs(14)
                                                color: sbPlace.cur ? Theme.m3OnSecondaryContainer : Theme.m3InkDim
                                            }
                                            Text {
                                                visible: !sbPlace.iconMode
                                                Layout.fillWidth: true
                                                text: String(sbPlace.modelData.name || "")
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(11)
                                                font.weight: sbPlace.cur ? Font.Bold : Font.Medium
                                                color: sbPlace.cur ? Theme.m3OnSecondaryContainer : Theme.m3Ink
                                                elide: Text.ElideRight
                                            }
                                        }
                                        MouseArea {
                                            id: spMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.navigateTo(String(sbPlace.modelData.path || "~"), -1)
                                        }
                                    }
                                }

                                // Trash row
                                Rectangle {
                                    id: sbTrashItem
                                    readonly property var ap: root.activePane()
                                    readonly property bool cur: ap && ap.isTrashView
                                    readonly property bool iconMode: ShellState.fmSidebarStyle === "icons"

                                    Layout.fillWidth: true
                                    implicitHeight: 34
                                    radius: Theme.r(17)
                                    color: cur ? Theme.m3ErrorContainer : (stMouse.containsMouse ? Theme.m3SurfaceHigh : "transparent")
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: sbTrashItem.iconMode ? 0 : 12
                                        anchors.rightMargin: sbTrashItem.iconMode ? 0 : 10
                                        spacing: 9
                                        Text {
                                            Layout.fillWidth: sbTrashItem.iconMode
                                            horizontalAlignment: sbTrashItem.iconMode ? Text.AlignHCenter : Text.AlignLeft
                                            text: "󰩹"
                                            font.family: Theme.iconFont
                                            font.pixelSize: Theme.fs(14)
                                            color: sbTrashItem.cur ? Theme.m3OnErrorContainer : Theme.m3InkDim
                                        }
                                        Text {
                                            visible: !sbTrashItem.iconMode
                                            Layout.fillWidth: true
                                            text: "Trash"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(11)
                                            font.weight: sbTrashItem.cur ? Font.Bold : Font.Medium
                                            color: sbTrashItem.cur ? Theme.m3OnErrorContainer : Theme.m3Ink
                                        }
                                        Text {
                                            visible: !sbTrashItem.iconMode && Number(root.placesData.trashCount || 0) > 0
                                            text: String(root.placesData.trashCount || 0)
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(9)
                                            font.weight: Font.Bold
                                            color: sbTrashItem.cur ? Theme.m3OnErrorContainer : Theme.m3InkDim
                                        }
                                    }
                                    MouseArea {
                                        id: stMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.openTrashInActivePane()
                                    }
                                }

                                // Bookmarks Section
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.topMargin: 6
                                    visible: ShellState.fmSidebarStyle !== "icons"

                                    Text {
                                        Layout.fillWidth: true
                                        text: "Bookmarks"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: Font.Bold
                                        color: Theme.fgSurfaceVariant
                                    }
                                    Rectangle {
                                        implicitWidth: 18; implicitHeight: 18; radius: Theme.r(5)
                                        color: pinBmMouse.containsMouse ? Theme.hoverBg : "transparent"
                                        scale: pinBmMouse.pressed ? 0.92 : 1.0
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                        Text { anchors.centerIn: parent; text: "󰐕"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: fstyle.accent }
                                        MouseArea {
                                            id: pinBmMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                const p = root.activePane();
                                                if (!p || p.isTrashView) return;
                                                backend.bookmarkAdd(p.path, "", (ok, data) => {
                                                    if (ok && data) { root.placesData = data; root.showToast("Pinned bookmark", false); }
                                                });
                                            }
                                        }
                                    }
                                }

                                Repeater {
                                    model: root.placesData.bookmarks || []
                                    delegate: Rectangle {
                                        id: sbBm
                                        required property var modelData
                                        required property int index
                                        readonly property bool iconMode: ShellState.fmSidebarStyle === "icons"
                                        readonly property var ap: root.activePane()
                                        readonly property bool cur: ap && !ap.isTrashView && ap.path === String(sbBm.modelData.path || "")
                                        readonly property int totalCount: (root.placesData.bookmarks || []).length

                                        Layout.fillWidth: true
                                        implicitHeight: 26
                                        radius: Theme.r(7)
                                        color: cur ? Theme.withAlpha(fstyle.accent, 0.22) : (bmRowHover.hovered ? Theme.hoverBg : "transparent")
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                        HoverHandler { id: bmRowHover }

                                        MouseArea {
                                            anchors.fill: parent
                                            acceptedButtons: Qt.LeftButton
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.navigateTo(String(sbBm.modelData.path || "~"), -1)
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: sbBm.iconMode ? 0 : 8
                                            anchors.rightMargin: sbBm.iconMode ? 0 : 4
                                            spacing: 4
                                            Text {
                                                Layout.fillWidth: sbBm.iconMode
                                                horizontalAlignment: sbBm.iconMode ? Text.AlignHCenter : Text.AlignLeft
                                                text: "󰃀"
                                                font.family: Theme.iconFont
                                                font.pixelSize: Theme.fs(12)
                                                color: sbBm.cur ? fstyle.accent : Theme.secondary
                                            }
                                            Text {
                                                visible: !sbBm.iconMode
                                                Layout.fillWidth: true
                                                text: String(sbBm.modelData.name || "")
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(10)
                                                color: sbBm.cur ? fstyle.accent : Theme.fgSurface
                                                elide: Text.ElideRight
                                            }
                                            Rectangle {
                                                visible: !sbBm.iconMode && bmRowHover.hovered && sbBm.index > 0
                                                implicitWidth: 16; implicitHeight: 16; radius: Theme.r(4)
                                                color: upBmMouse.containsMouse ? Theme.hoverBg : "transparent"
                                                scale: upBmMouse.pressed ? 0.90 : 1.0
                                                z: 2
                                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                                Text { anchors.centerIn: parent; text: "󰅃"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                                                MouseArea {
                                                    id: upBmMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        backend.bookmarkReorder(String(sbBm.modelData.path || ""), -1, (ok, data) => {
                                                            if (ok && data) root.placesData = data;
                                                        });
                                                    }
                                                }
                                            }
                                            Rectangle {
                                                visible: !sbBm.iconMode && bmRowHover.hovered && sbBm.index + 1 < sbBm.totalCount
                                                implicitWidth: 16; implicitHeight: 16; radius: Theme.r(4)
                                                color: dnBmMouse.containsMouse ? Theme.hoverBg : "transparent"
                                                scale: dnBmMouse.pressed ? 0.90 : 1.0
                                                z: 2
                                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                                Text { anchors.centerIn: parent; text: "󰅀"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                                                MouseArea {
                                                    id: dnBmMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        backend.bookmarkReorder(String(sbBm.modelData.path || ""), 1, (ok, data) => {
                                                            if (ok && data) root.placesData = data;
                                                        });
                                                    }
                                                }
                                            }
                                            Rectangle {
                                                visible: !sbBm.iconMode && bmRowHover.hovered
                                                implicitWidth: 16; implicitHeight: 16; radius: Theme.r(4)
                                                color: rmBmMouse.containsMouse ? Theme.withAlpha(Theme.error, 0.24) : "transparent"
                                                scale: rmBmMouse.pressed ? 0.90 : 1.0
                                                z: 2
                                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                                Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(9); color: Theme.error }
                                                MouseArea {
                                                    id: rmBmMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: {
                                                        backend.bookmarkRemove(String(sbBm.modelData.path || ""), (ok, data) => {
                                                            if (ok && data) root.placesData = data;
                                                        });
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Mounted Drives Section
                                Text {
                                    visible: ShellState.fmSidebarStyle !== "icons" && (root.placesData.drives || []).length > 0
                                    Layout.topMargin: 6
                                    text: "Drives"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Bold
                                    color: Theme.fgSurfaceVariant
                                }

                                Repeater {
                                    model: root.placesData.drives || []
                                    delegate: Rectangle {
                                        id: sbDrive
                                        required property var modelData
                                        readonly property bool iconMode: ShellState.fmSidebarStyle === "icons"
                                        readonly property var ap: root.activePane()
                                        readonly property bool cur: ap && !ap.isTrashView && ap.path === String(sbDrive.modelData.mountPoint || "")

                                        Layout.fillWidth: true
                                        implicitHeight: sbDrive.iconMode ? 28 : 40
                                        radius: Theme.r(8)
                                        color: cur ? Theme.withAlpha(fstyle.accent, 0.20) : (drMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg)
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 6
                                            spacing: 3

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 5
                                                Text {
                                                    Layout.fillWidth: sbDrive.iconMode
                                                    horizontalAlignment: sbDrive.iconMode ? Text.AlignHCenter : Text.AlignLeft
                                                    text: sbDrive.modelData.removable ? "󰕓" : "󰋊"
                                                    font.family: Theme.iconFont
                                                    font.pixelSize: Theme.fs(12)
                                                    color: fstyle.accent
                                                }
                                                Text {
                                                    visible: !sbDrive.iconMode
                                                    Layout.fillWidth: true
                                                    text: String(sbDrive.modelData.label || "")
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fs(10)
                                                    font.weight: Font.DemiBold
                                                    color: Theme.fgSurface
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    visible: !sbDrive.iconMode
                                                    text: String(sbDrive.modelData.availHuman || "")
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fs(8)
                                                    color: Theme.fgSurfaceVariant
                                                }
                                            }

                                            Rectangle {
                                                visible: !sbDrive.iconMode
                                                Layout.fillWidth: true
                                                implicitHeight: 3
                                                radius: 1
                                                color: Theme.outlineVariant
                                                Rectangle {
                                                    height: parent.height
                                                    width: Math.round(parent.width * Math.min(1, Number(sbDrive.modelData.usedPct || 0) / 100))
                                                    radius: 1
                                                    color: Number(sbDrive.modelData.usedPct || 0) > 85 ? Theme.error : fstyle.accent
                                                }
                                            }
                                        }

                                        MouseArea {
                                            id: drMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.navigateTo(String(sbDrive.modelData.mountPoint || "/"), -1)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // CENTER PANE(S) + OPTIONAL DUAL PANE TRANSFER STRIP
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 8

                            readonly property var curTab: root.currentTab()
                            readonly property var p0: curTab ? curTab.panes[0] : root.createPaneState("~")
                            readonly property var p1: curTab ? curTab.panes[1] : root.createPaneState("~")

                            FilePaneView {
                                id: primaryPaneView
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                fileStyle: fstyle
                                isActivePane: !ShellState.fmDualPane || (parent.curTab && parent.curTab.activePane === 0)
                                isTrashView: !!parent.p0.isTrashView
                                isSearchView: (parent.p0.searchQuery || "").trim().length > 0 && !!parent.p0.recursiveSearch
                                viewMode: ShellState.fmViewMode
                                entries: parent.p0.filteredEntries || []
                                parentEntries: parent.p0.parentEntries || []
                                millerChildEntries: parent.p0.millerChildEntries || []
                                millerChildTitle: String(parent.p0.millerChildTitle || "")
                                currentDir: String(parent.p0.path || "~")
                                parentDir: String(parent.p0.parent || "")
                                focusedIndex: Number(parent.p0.focusedIndex)
                                selectedPaths: parent.p0.selectedPaths || []
                                gitEntries: (parent.p0.gitStatus && parent.p0.gitStatus.inRepo) ? (parent.p0.gitStatus.entries || ({})) : ({})
                                loading: !!parent.p0.loading || !!parent.p0.searching
                                emptyMessage: parent.p0.isTrashView ? "Trash is empty" : "Folder is empty"

                                onPaneClicked: {
                                    const nextTabs = root.tabs.slice();
                                    const t = Object.assign({}, nextTabs[root.activeTabIndex]);
                                    t.activePane = 0;
                                    nextTabs[root.activeTabIndex] = t;
                                    root.tabs = nextTabs;
                                }
                                onEntryFocused: (entry, idx) => root.inspectEntry(entry)
                                onEntryActivated: entry => root.activateEntry(entry, 0)
                                onSelectionToggled: (path, ctrl, shift) => root.handleSelection(root.activeTabIndex, 0, path, ctrl, shift)
                                onNavigatePathRequested: p => root.navigateTo(p, 0)
                                onSortRequested: field => root.toggleSort(field)
                                onTrashRestoreRequested: tn => {
                                    backend.trashRestore(tn, (ok, d, err) => {
                                        if (ok) { root.reloadBothActivePanes(false); root.showToast("Restored item", false); }
                                        else root.showToast(err || "Restore failed", true);
                                    });
                                }
                                onTrashEmptyRequested: root.openPrompt("empty_trash", "Empty Trash permanently?", "", null)
                                onContextMenuRequested: (entry, gx, gy) => {
                                    root.contextEntry = entry;
                                    root.contextX = Math.max(16, Math.min(keyScope.width - 210, gx));
                                    root.contextY = Math.max(16, Math.min(keyScope.height - 320, gy));
                                    root.contextOpen = true;
                                }
                                onEmptyContextMenuRequested: (gx, gy) => {
                                    root.contextEntry = null;
                                    root.contextX = Math.max(16, Math.min(keyScope.width - 210, gx));
                                    root.contextY = Math.max(16, Math.min(keyScope.height - 200, gy));
                                    root.contextOpen = true;
                                }
                            }

                            FilePaneView {
                                id: secondaryPaneView
                                visible: ShellState.fmDualPane
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                fileStyle: fstyle
                                isActivePane: parent.curTab && parent.curTab.activePane === 1
                                isTrashView: !!parent.p1.isTrashView
                                isSearchView: (parent.p1.searchQuery || "").trim().length > 0 && !!parent.p1.recursiveSearch
                                viewMode: ShellState.fmViewMode
                                entries: parent.p1.filteredEntries || []
                                parentEntries: parent.p1.parentEntries || []
                                millerChildEntries: parent.p1.millerChildEntries || []
                                millerChildTitle: String(parent.p1.millerChildTitle || "")
                                currentDir: String(parent.p1.path || "~")
                                parentDir: String(parent.p1.parent || "")
                                focusedIndex: Number(parent.p1.focusedIndex)
                                selectedPaths: parent.p1.selectedPaths || []
                                gitEntries: (parent.p1.gitStatus && parent.p1.gitStatus.inRepo) ? (parent.p1.gitStatus.entries || ({})) : ({})
                                loading: !!parent.p1.loading || !!parent.p1.searching
                                emptyMessage: parent.p1.isTrashView ? "Trash is empty" : "Folder is empty"

                                onPaneClicked: {
                                    const nextTabs = root.tabs.slice();
                                    const t = Object.assign({}, nextTabs[root.activeTabIndex]);
                                    t.activePane = 1;
                                    nextTabs[root.activeTabIndex] = t;
                                    root.tabs = nextTabs;
                                }
                                onEntryFocused: (entry, idx) => root.inspectEntry(entry)
                                onEntryActivated: entry => root.activateEntry(entry, 1)
                                onSelectionToggled: (path, ctrl, shift) => root.handleSelection(root.activeTabIndex, 1, path, ctrl, shift)
                                onNavigatePathRequested: p => root.navigateTo(p, 1)
                                onSortRequested: field => root.toggleSort(field)
                                onTrashRestoreRequested: tn => {
                                    backend.trashRestore(tn, (ok, d, err) => {
                                        if (ok) { root.reloadBothActivePanes(false); root.showToast("Restored item", false); }
                                        else root.showToast(err || "Restore failed", true);
                                    });
                                }
                                onTrashEmptyRequested: root.openPrompt("empty_trash", "Empty Trash permanently?", "", null)
                                onContextMenuRequested: (entry, gx, gy) => {
                                    root.contextEntry = entry;
                                    root.contextX = Math.max(16, Math.min(keyScope.width - 210, gx));
                                    root.contextY = Math.max(16, Math.min(keyScope.height - 320, gy));
                                    root.contextOpen = true;
                                }
                                onEmptyContextMenuRequested: (gx, gy) => {
                                    root.contextEntry = null;
                                    root.contextX = Math.max(16, Math.min(keyScope.width - 210, gx));
                                    root.contextY = Math.max(16, Math.min(keyScope.height - 200, gy));
                                    root.contextOpen = true;
                                }
                            }
                        }

                        // Dual-Pane Quick Transfer Bar
                        Rectangle {
                            Layout.fillWidth: true
                            visible: ShellState.fmDualPane
                            implicitHeight: 30
                            radius: Theme.r(8)
                            color: Theme.cardBg
                            border.width: Theme.cardBorderWidth
                            border.color: Theme.cardBorder

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    text: {
                                        const dst = root.getPane(root.activeTabIndex, root.otherPaneIndex());
                                        return "Other pane: " + (dst ? String(dst.displayPath || dst.path) : "~");
                                    }
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    color: Theme.fgSurfaceVariant
                                    elide: Text.ElideMiddle
                                }

                                Rectangle {
                                    implicitHeight: 22; implicitWidth: cpOtherLbl.implicitWidth + 12; radius: Theme.r(6)
                                    color: cpOtherMouse.containsMouse ? fstyle.accent : Theme.withAlpha(fstyle.accent, 0.20)
                                    scale: cpOtherMouse.pressed ? 0.94 : 1.0
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Text { id: cpOtherLbl; anchors.centerIn: parent; text: "F5 Copy to Other Pane"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: cpOtherMouse.containsMouse ? fstyle.onAccent : fstyle.accent }
                                    MouseArea { id: cpOtherMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.transferToOtherPane(false) }
                                }

                                Rectangle {
                                    implicitHeight: 22; implicitWidth: mvOtherLbl.implicitWidth + 12; radius: Theme.r(6)
                                    color: mvOtherMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                                    border.width: Theme.activeControlBorderWidth; border.color: Theme.cardBorder
                                    scale: mvOtherMouse.pressed ? 0.94 : 1.0
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                    Text { id: mvOtherLbl; anchors.centerIn: parent; text: "F6 Move to Other Pane"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.fgSurface }
                                    MouseArea { id: mvOtherMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.transferToOtherPane(true) }
                                }
                            }
                        }
                    }

                    // RIGHT INSPECTOR / PREVIEW PANE
                    FilePreviewPane {
                        id: previewPane
                        Layout.preferredWidth: 262
                        Layout.fillHeight: true
                        visible: ShellState.fmPreviewVisible && !root.customizeOpen
                        fileStyle: fstyle
                        previewData: root.previewData
                        loading: root.previewLoading
                        isBookmarked: root.previewData ? root.isPathBookmarked(String(root.previewData.path || "")) : false

                        onOpenRequested: p => backend.openPath(p, null)
                        onEditRequested: p => backend.openWith(p, ShellState.defaultEditor, null)
                        onTerminalRequested: p => backend.openTerminal(p, null)
                        onBookmarkToggleRequested: p => {
                            if (root.isPathBookmarked(p))
                                backend.bookmarkRemove(p, (ok, data) => { if (ok && data) { root.placesData = data; root.showToast("Removed bookmark", false); } });
                            else
                                backend.bookmarkAdd(p, "", (ok, data) => { if (ok && data) { root.placesData = data; root.showToast("Pinned bookmark", false); } });
                        }
                        onExtractRequested: p => {
                            const pane = root.activePane();
                            backend.extractArchive(p, pane ? pane.path : "", (ok, d, e) => {
                                if (ok) { root.reloadBothActivePanes(false); root.showToast("Archive extracted", false); }
                                else root.showToast(e || "Extraction failed", true);
                            });
                        }
                        onChmodRequested: (p, mode) => {
                            backend.chmodPath(p, mode, (ok, d, e) => {
                                if (ok) {
                                    root.reloadBothActivePanes(true);
                                    root.inspectEntry({ path: p });
                                    root.showToast("Permissions -> " + mode, false);
                                } else {
                                    root.showToast(e || "chmod failed", true);
                                }
                            });
                        }
                        onCopyTextRequested: (txt, lbl) => {
                            backend.copyText(txt, null);
                            root.showToast(lbl, false);
                        }
                        onChecksumRequested: p => {
                            previewPane.computingExtra = true;
                            backend.checksum(p, (ok, d, e) => {
                                previewPane.computingExtra = false;
                                if (ok && d && d.sha256) {
                                    if (previewPane.pPath === p || previewPane.pPath === String(d.path || ""))
                                        previewPane.computedHash = String(d.sha256);
                                } else {
                                    root.showToast(e || "Checksum failed", true);
                                }
                            });
                        }
                        onDirSizeRequested: p => {
                            previewPane.computingExtra = true;
                            backend.dirSize(p, (ok, d, e) => {
                                previewPane.computingExtra = false;
                                if (ok && d && d.humanSize !== undefined) {
                                    if (previewPane.pPath === p || previewPane.pPath === String(d.path || "")) {
                                        const summary = String(d.humanSize) + " · " + Number(d.files || 0) + " files, " + Number(d.dirs || 0) + " dirs" + (d.capped ? " (capped)" : "");
                                        previewPane.computedDirSummary = summary;
                                    }
                                } else {
                                    root.showToast(e || "Folder size failed", true);
                                }
                            });
                        }
                        onImportThemeRequested: p => {
                            Quickshell.execDetached([Quickshell.shellPath("scripts/manage-themes.sh"), "custom-import", p]);
                            root.showToast("Imported theme & applied", false);
                        }
                        onWallpaperApplied: (p, dyn) => {
                            root.showToast(dyn ? "Applied Matugen dynamic theme" : "Applied wallpaper", false);
                        }
                        onImageZoomRequested: (p, n) => {
                            root._lastLightboxPath = p;
                            root.lightboxName = n;
                            root.lightboxPath = p;
                        }
                    }

                    // INLINE CUSTOMIZE DRAWER
                    FileCustomizeDrawer {
                        Layout.preferredWidth: 336
                        Layout.fillHeight: true
                        visible: root.customizeOpen
                        fileStyle: fstyle
                        onCloseRequested: root.customizeOpen = false
                    }
                }

                // ==================== 4. FOOTER STATUS, CLIPBOARD & PROGRESS BAR ====================
                Rectangle {
                    id: footerBar
                    Layout.fillWidth: true
                    implicitHeight: 34
                    radius: Theme.r(17)
                    color: Theme.m3SurfaceC
                    border.width: 1
                    border.color: Theme.m3Line

                    readonly property var ap: root.activePane()
                    readonly property var gs: (ap && !ap.isTrashView && ap.gitStatus && ap.gitStatus.inRepo) ? ap.gitStatus : null

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 10

                        Text {
                            text: {
                                if (!footerBar.ap) return "";
                                const sel = footerBar.ap.selectedPaths ? footerBar.ap.selectedPaths.length : 0;
                                const base = footerBar.ap.dirCount + " folders, " + footerBar.ap.fileCount + " files (" + footerBar.ap.totalHumanSize + ")";
                                return sel > 1 ? (sel + " selected  ·  " + base) : base;
                            }
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: Theme.fgSurfaceVariant
                        }

                        // Async Git Branch Status Pill
                        Rectangle {
                            visible: !!footerBar.gs
                            implicitHeight: 20
                            implicitWidth: gitFootRow.implicitWidth + 12
                            radius: Theme.r(10)
                            color: Theme.subCardBg
                            border.width: 1
                            border.color: (footerBar.gs && Number(footerBar.gs.dirtyCount || 0) > 0) ? Theme.withAlpha(Theme.warning, 0.50) : Theme.m3Line

                            RowLayout {
                                id: gitFootRow
                                anchors.centerIn: parent
                                spacing: 5

                                Text {
                                    text: "󰊢"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(10)
                                    color: fstyle.accent
                                }

                                Text {
                                    text: footerBar.gs ? String(footerBar.gs.branch || "HEAD") : ""
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Bold
                                    color: Theme.fgSurface
                                }

                                Text {
                                    visible: !!footerBar.gs && (Number(footerBar.gs.ahead || 0) > 0 || Number(footerBar.gs.behind || 0) > 0)
                                    text: {
                                        if (!footerBar.gs) return "";
                                        const parts = [];
                                        if (Number(footerBar.gs.ahead || 0) > 0) parts.push("↑" + footerBar.gs.ahead);
                                        if (Number(footerBar.gs.behind || 0) > 0) parts.push("↓" + footerBar.gs.behind);
                                        return parts.join(" ");
                                    }
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    color: Theme.info
                                }

                                Text {
                                    visible: !!footerBar.gs && Number(footerBar.gs.dirtyCount || 0) > 0
                                    text: "•" + (footerBar.gs ? Number(footerBar.gs.dirtyCount || 0) : 0)
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Bold
                                    color: Theme.warning
                                }
                            }
                        }

                        // Clipboard indicator + Paste button
                        Rectangle {
                            visible: root.clipboardPaths.length > 0 && footerBar.ap && !footerBar.ap.isTrashView
                            implicitHeight: 20
                            implicitWidth: clipRow.implicitWidth + 12
                            radius: Theme.r(6)
                            color: clipBarMouse.containsMouse ? Theme.hoverBg : Theme.tileActiveBg
                            border.width: Theme.activeControlBorderWidth
                            border.color: fstyle.accent
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            RowLayout {
                                id: clipRow
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    text: (root.clipboardOp === "cut" ? "Cut " : "Copied ") + root.clipboardPaths.length + " · Paste (Ctrl+V)"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: Font.Bold
                                    color: fstyle.accent
                                }
                            }
                            MouseArea {
                                id: clipBarMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.pasteIntoActive()
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Live Async Progress Pill
                        RowLayout {
                            visible: ShellState.fmOpActive
                            spacing: 6
                            Text {
                                text: ShellState.fmOpLabel + " " + Math.round(ShellState.fmOpProgress * 100) + "% " + ShellState.fmOpCurrent
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                font.weight: Font.Bold
                                color: fstyle.accent
                            }
                            Rectangle {
                                implicitWidth: 80; implicitHeight: 6; radius: 3
                                color: Theme.outlineVariant
                                Rectangle {
                                    height: parent.height
                                    width: Math.round(parent.width * Math.max(0.08, ShellState.fmOpProgress))
                                    radius: 3
                                    color: fstyle.accent
                                }
                            }
                        }

                        // Toast Status + Undo Action
                        Text {
                            visible: root.statusToast.length > 0
                            text: root.statusToast
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: root.isErrorToast ? Theme.error : Theme.success
                        }

                        Rectangle {
                            visible: root.toastUndoable && root.undoStack.length > 0 && !root.isErrorToast
                            implicitHeight: 22
                            implicitWidth: undoLbl.implicitWidth + 14
                            radius: Theme.r(11)
                            color: undoBtnMouse.containsMouse ? Theme.m3Primary : Theme.m3SecondaryContainer
                            scale: undoBtnMouse.pressed ? 0.94 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                id: undoLbl
                                anchors.centerIn: parent
                                text: "Undo (Ctrl+Z)"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                font.weight: Font.Bold
                                color: undoBtnMouse.containsMouse ? Theme.m3OnPrimary : Theme.m3OnSecondaryContainer
                            }

                            MouseArea {
                                id: undoBtnMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.undoLast()
                            }
                        }

                        Text {
                            visible: root.statusToast.length === 0 && !ShellState.fmOpActive
                            text: "Ctrl+L Path · / Filter · F3 Split · Ctrl+D Dup · Ctrl+Z Undo · Del Trash"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            color: Theme.outline
                        }
                    }
                }
            }
        }

        // Floating Context Menu
        Rectangle {
            id: ctxMenu
            opacity: root.contextOpen ? 1.0 : 0.0
            visible: opacity > 0.01
            scale: root.contextOpen ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)
            transformOrigin: Item.TopLeft
            x: root.contextX
            y: root.contextY
            width: 204
            height: ctxCol.implicitHeight + 12
            radius: Theme.r(10)
            color: Theme.isSimple ? Theme.surfaceContainerLowest : Theme.notchBg
            border.width: 1
            border.color: fstyle.borderCol
            z: 20

            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.contextOpen ? Easing.OutCubic : Easing.InCubic } }
            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.contextOpen ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 } }

            readonly property var ce: root.contextEntry

            ColumnLayout {
                id: ctxCol
                anchors.fill: parent
                anchors.margins: 6
                spacing: 2

                Repeater {
                    model: {
                        const e = ctxMenu.ce;
                        const ap = root.activePane();
                        const inTrash = ap && ap.isTrashView;
                        const selLen = root.activeSelectionPaths().length;
                        const items = [];
                        if (e && !inTrash) {
                            items.push({ act: "open", label: e.isDir ? "Open Folder" : "Open File", icon: "󰏌" });
                            if (!e.isDir && String(e.category || "") === "video") items.push({ act: "play_player", label: "Play in Aurora Player", icon: "󰕧" });
                            if (!e.isDir) items.push({ act: "writer", label: "Open in Aurora Writer", icon: "󰈙" });
                            if (!e.isDir) items.push({ act: "edit", label: "Open in Editor", icon: "󰅩" });
                            if (!e.isDir) items.push({ act: "quick_share", label: selLen > 1 ? ("Quick Share " + selLen + " Files to Android") : "Quick Share to Android", icon: "󰒢" });
                            if (e.isDir) items.push({ act: "term", label: "Open Terminal Here", icon: "󰆍" });
                            if (e.isDir) items.push({ act: "newtab", label: "Open in New Tab", icon: "󰐕" });
                            if (String(e.category || "") === "image") items.push({ act: "wallpaper", label: "Set as Wallpaper", icon: "󰸉" });
                            if (String(e.category || "") === "archive") items.push({ act: "extract", label: "Extract Here", icon: "󰗄" });
                            items.push({ act: "copy", label: "Copy (Ctrl+C)", icon: "󰆏" });
                            items.push({ act: "duplicate", label: "Duplicate (Ctrl+D)", icon: "󰆏" });
                            items.push({ act: "cut", label: "Cut (Ctrl+X)", icon: "󰆐" });
                            items.push({ act: "rename", label: "Rename (F2)", icon: "󰑕" });
                            if (selLen > 1) items.push({ act: "batch_rename", label: "Batch Rename (" + selLen + ")...", icon: "󰑕" });
                            items.push({ act: "compress", label: "Compress...", icon: "󰗄" });
                            items.push({ act: "properties", label: "Properties (Alt+Enter)", icon: "󰋼" });
                            items.push({ act: "copypath", label: "Copy Path", icon: "󰌷" });
                            items.push({ act: "trash", label: "Move to Trash", icon: "󰩹" });
                        } else if (!inTrash) {
                            items.push({ act: "mkdir", label: "New Folder", icon: "󰉖" });
                            items.push({ act: "touch", label: "New File", icon: "󰈤" });
                            if (root.clipboardPaths.length > 0)
                                items.push({ act: "paste", label: "Paste Here", icon: "󰆒" });
                            items.push({ act: "term_here", label: "Open Terminal Here", icon: "󰆍" });
                            items.push({ act: "properties", label: "Folder Properties (Alt+Enter)", icon: "󰋼" });
                        }
                        return items;
                    }

                    delegate: Rectangle {
                        id: ctxBtn
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: 26
                        radius: Theme.r(6)
                        color: ctxBMouse.containsMouse ? Theme.hoverBg : "transparent"

                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 8
                            Text {
                                text: String(ctxBtn.modelData.icon || "")
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(12)
                                color: ctxBtn.modelData.act === "trash" ? Theme.error : fstyle.accent
                            }
                            Text {
                                Layout.fillWidth: true
                                text: String(ctxBtn.modelData.label || "")
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: ctxBtn.modelData.act === "trash" ? Theme.error : Theme.fgSurface
                            }
                        }
                        MouseArea {
                            id: ctxBMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const act = ctxBtn.modelData.act;
                                const e = ctxMenu.ce;
                                const ap = root.activePane();
                                root.contextOpen = false;
                                if (act === "open") root.activateEntry(e, root.currentTab().activePane);
                                else if (act === "play_player") Quickshell.execDetached(["qs", "ipc", "call", "island", "openPlayer", String(e.path)]);
                                else if (act === "writer") Quickshell.execDetached(["qs", "ipc", "call", "island", "openEditor", String(e.path)]);
                                else if (act === "edit") backend.openWith(String(e.path), ShellState.defaultEditor, null);
                                else if (act === "quick_share") {
                                    const sel = root.activeSelectionPaths();
                                    const paths = (sel && sel.length > 0) ? sel : [String(e.path)];
                                    Quickshell.execDetached(["qs", "ipc", "call", "aurora", "quickShareSend", JSON.stringify(paths)]);
                                }
                                else if (act === "term") backend.openTerminal(String(e.path), null);
                                else if (act === "newtab") root.addTab(String(e.path));
                                else if (act === "wallpaper") { Theme.applyWallpaperWithCurrentMode(String(e.path)); root.showToast("Applied wallpaper", false); }
                                else if (act === "extract" && ap) backend.extractArchive(String(e.path), ap.path, (ok) => { if (ok) { root.reloadBothActivePanes(false); root.showToast("Extracted", false); } });
                                else if (act === "copy") root.copySelected(false);
                                else if (act === "duplicate") root.duplicateSelected();
                                else if (act === "cut") root.copySelected(true);
                                else if (act === "rename") root.openPrompt("rename", "Rename Item", String(e.name || ""), e);
                                else if (act === "batch_rename") root.openBatchRename(root.activeSelectionPaths());
                                else if (act === "compress") root.openPrompt("compress", "Compress Archive", String(e.name || "archive"), root.activeSelectionPaths());
                                else if (act === "properties") root.openPropertiesModal(e);
                                else if (act === "copypath") { backend.copyText(String(e.path), null); root.showToast("Path copied", false); }
                                else if (act === "trash") root.trashSelected();
                                else if (act === "mkdir") root.openPrompt("mkdir", "New Folder Name", "New Folder", null);
                                else if (act === "touch") root.openPrompt("touch", "New File Name", "notes.txt", null);
                                else if (act === "paste") root.pasteIntoActive();
                                else if (act === "term_here" && ap) backend.openTerminal(ap.path, null);
                            }
                        }
                    }
                }
            }
        }

        // Inline Modal Prompt (Mkdir / Touch / Rename / Compress / Delete Confirm)
        Rectangle {
            opacity: root.promptOpen ? 1.0 : 0.0
            visible: opacity > 0.01
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.45)
            z: 30

            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.promptOpen ? Easing.OutCubic : Easing.InCubic } }

            MouseArea { anchors.fill: parent; onClicked: root.promptOpen = false }

            Rectangle {
                anchors.centerIn: parent
                width: 400
                height: prCol.implicitHeight + 28
                radius: Theme.r(14)
                color: Theme.isSimple ? Theme.surface : Theme.notchBg
                border.width: 1
                border.color: fstyle.accent
                scale: root.promptOpen ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)

                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: root.promptOpen ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 } }

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    id: prCol
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: root.promptTitle
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.Bold
                        color: (root.promptKind === "delete" || root.promptKind === "empty_trash") ? Theme.error : Theme.fgSurface
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        visible: root.promptKind !== "delete" && root.promptKind !== "empty_trash"
                        implicitHeight: 32
                        radius: Theme.r(8)
                        color: Theme.subCardBg
                        border.width: 1
                        border.color: fstyle.accent

                        TextField {
                            id: promptInput
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            text: root.promptText
                            color: Theme.fgSurface
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            background: null
                            padding: 0
                            onTextChanged: root.promptText = text
                            onAccepted: root.submitPrompt()
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.promptKind === "compress"
                        spacing: 6

                        Text {
                            text: "Format"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Bold
                            color: Theme.fgSurfaceVariant
                        }

                        Repeater {
                            model: [
                                { id: "tar.gz",  label: ".tar.gz" },
                                { id: "tar.xz",  label: ".tar.xz" },
                                { id: "tar.zst", label: ".tar.zst" },
                                { id: "zip",     label: ".zip" }
                            ]

                            delegate: Rectangle {
                                id: fmtChip
                                required property var modelData
                                readonly property bool sel: root.compressFormat === fmtChip.modelData.id
                                Layout.fillWidth: true
                                implicitHeight: 26
                                radius: Theme.r(fmtChip.sel ? 8 : 13)
                                color: fmtChip.sel ? fstyle.accent : (fmtMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                                border.width: fmtChip.sel ? Theme.activeControlBorderWidth : 0
                                border.color: fstyle.accent
                                scale: fmtMouse.pressed ? 0.95 : 1.0

                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: fmtChip.modelData.label
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: fmtChip.sel ? Font.Bold : Font.Medium
                                    color: fmtChip.sel ? Theme.contrastInk(fstyle.accent) : Theme.fgSurface
                                }

                                MouseArea {
                                    id: fmtMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.compressFormat = fmtChip.modelData.id
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitHeight: 28; implicitWidth: 74; radius: Theme.r(8)
                            color: prCancelMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                            border.width: Theme.activeControlBorderWidth; border.color: Theme.cardBorder
                            scale: prCancelMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "Cancel"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                            MouseArea { id: prCancelMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.promptOpen = false }
                        }

                        Rectangle {
                            implicitHeight: 28; implicitWidth: 86; radius: Theme.r(8)
                            readonly property bool danger: root.promptKind === "delete" || root.promptKind === "empty_trash"
                            color: danger ? Theme.error : fstyle.accent
                            scale: prApplyMouse.pressed ? 0.95 : 1.0
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: parent.danger ? "Confirm" : "Apply"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: parent.danger ? Theme.fgError : fstyle.onAccent }
                            MouseArea { id: prApplyMouse; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.submitPrompt() }
                        }
                    }
                }
            }
        }

        // Batch Rename Modal (F2 on multi-selection)
        Rectangle {
            id: batchRenameOverlay
            opacity: root.batchRenameOpen ? 1.0 : 0.0
            visible: opacity > 0.01
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.50)
            z: 32

            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.batchRenameOpen ? Easing.OutCubic : Easing.InCubic } }

            MouseArea { anchors.fill: parent; onClicked: root.batchRenameOpen = false }

            Rectangle {
                id: batchCard
                anchors.centerIn: parent
                width: Math.min(parent.width - 48, 560)
                height: Math.min(parent.height - 48, 520)
                radius: Theme.r(18)
                color: Theme.isSimple ? Theme.surface : Theme.notchBg
                border.width: 1
                border.color: fstyle.accent
                scale: root.batchRenameOpen ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)

                readonly property var plan: root.batchRenameOpen
                    ? root.computeBatchRenamePlan()
                    : ({ rows: [], changedCount: 0, invalidCount: 0, errorMsg: "" })

                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: root.batchRenameOpen ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 } }

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: "󰑕"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(15)
                            color: fstyle.accent
                        }
                        Text {
                            Layout.fillWidth: true
                            text: "Batch Rename (" + (root.batchRenameItems ? root.batchRenameItems.length : 0) + " items)"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.Bold
                            color: Theme.fgSurface
                        }
                        Rectangle {
                            implicitWidth: 26; implicitHeight: 26; radius: Theme.r(13)
                            color: brClsMouse.containsMouse ? Theme.m3ErrorContainer : Theme.subCardBg
                            scale: brClsMouse.pressed ? 0.92 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: brClsMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.fgSurfaceVariant }
                            MouseArea { id: brClsMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.batchRenameOpen = false }
                        }
                    }

                    // Find & Replace
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 30
                            radius: Theme.r(8)
                            color: Theme.subCardBg
                            border.width: brFindInput.activeFocus ? 1 : Theme.subBorderWidth
                            border.color: brFindInput.activeFocus ? fstyle.accent : Theme.cardBorder

                            TextField {
                                id: brFindInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                text: root.batchFind
                                placeholderText: "Find literal text..."
                                placeholderTextColor: Theme.fgSurfaceVariant
                                color: Theme.fgSurface
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                background: null
                                padding: 0
                                onTextEdited: root.batchFind = text
                                onAccepted: root.applyBatchRename()
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 30
                            radius: Theme.r(8)
                            color: Theme.subCardBg
                            border.width: brRepInput.activeFocus ? 1 : Theme.subBorderWidth
                            border.color: brRepInput.activeFocus ? fstyle.accent : Theme.cardBorder

                            TextField {
                                id: brRepInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                text: root.batchReplace
                                placeholderText: "Replace (supports {n:02})..."
                                placeholderTextColor: Theme.fgSurfaceVariant
                                color: Theme.fgSurface
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                background: null
                                padding: 0
                                onTextEdited: root.batchReplace = text
                                onAccepted: root.applyBatchRename()
                            }
                        }
                    }

                    // Prefix, Suffix & Start Number
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 30
                            radius: Theme.r(8)
                            color: Theme.subCardBg
                            border.width: brPrefInput.activeFocus ? 1 : Theme.subBorderWidth
                            border.color: brPrefInput.activeFocus ? fstyle.accent : Theme.cardBorder

                            TextField {
                                id: brPrefInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                text: root.batchPrefix
                                placeholderText: "Prefix ({n:02})..."
                                placeholderTextColor: Theme.fgSurfaceVariant
                                color: Theme.fgSurface
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                background: null
                                padding: 0
                                onTextEdited: root.batchPrefix = text
                                onAccepted: root.applyBatchRename()
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 30
                            radius: Theme.r(8)
                            color: Theme.subCardBg
                            border.width: brSuffInput.activeFocus ? 1 : Theme.subBorderWidth
                            border.color: brSuffInput.activeFocus ? fstyle.accent : Theme.cardBorder

                            TextField {
                                id: brSuffInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                text: root.batchSuffix
                                placeholderText: "Suffix before .ext ({n:02})..."
                                placeholderTextColor: Theme.fgSurfaceVariant
                                color: Theme.fgSurface
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                background: null
                                padding: 0
                                onTextEdited: root.batchSuffix = text
                                onAccepted: root.applyBatchRename()
                            }
                        }

                        RowLayout {
                            spacing: 4
                            Text { text: "Start #"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                            Rectangle {
                                implicitWidth: 24; implicitHeight: 26; radius: Theme.r(6)
                                color: brNumDec.containsMouse ? Theme.hoverBg : Theme.subCardBg
                                scale: brNumDec.pressed ? 0.92 : 1.0
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }
                                Text { anchors.centerIn: parent; text: "-"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(11); font.weight: Font.Bold; color: Theme.fgSurface }
                                MouseArea { id: brNumDec; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.batchStartNum = Math.max(0, root.batchStartNum - 1) }
                            }
                            Rectangle {
                                implicitWidth: 34; implicitHeight: 26; radius: Theme.r(6)
                                color: Theme.subCardBg
                                border.width: 1; border.color: Theme.cardBorder
                                Text { anchors.centerIn: parent; text: String(root.batchStartNum); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: fstyle.accent }
                            }
                            Rectangle {
                                implicitWidth: 24; implicitHeight: 26; radius: Theme.r(6)
                                color: brNumInc.containsMouse ? Theme.hoverBg : Theme.subCardBg
                                scale: brNumInc.pressed ? 0.92 : 1.0
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }
                                Text { anchors.centerIn: parent; text: "+"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(11); font.weight: Font.Bold; color: Theme.fgSurface }
                                MouseArea { id: brNumInc; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.batchStartNum = root.batchStartNum + 1 }
                            }
                        }
                    }

                    // Case Transform Row
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text { text: "Case"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgSurfaceVariant }

                        Repeater {
                            model: [
                                { id: "none",  label: "Unchanged" },
                                { id: "lower", label: "lowercase" },
                                { id: "upper", label: "UPPERCASE" },
                                { id: "title", label: "Title Case" }
                            ]
                            delegate: Rectangle {
                                id: caseChip
                                required property var modelData
                                readonly property bool sel: root.batchCaseMode === caseChip.modelData.id
                                Layout.fillWidth: true
                                implicitHeight: 26
                                radius: Theme.r(caseChip.sel ? 8 : 13)
                                color: caseChip.sel ? fstyle.accent : (caseMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                                border.width: caseChip.sel ? Theme.activeControlBorderWidth : 0
                                border.color: fstyle.accent
                                scale: caseMouse.pressed ? 0.95 : 1.0
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                Text {
                                    anchors.centerIn: parent
                                    text: caseChip.modelData.label
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: caseChip.sel ? Font.Bold : Font.Medium
                                    color: caseChip.sel ? Theme.contrastInk(fstyle.accent) : Theme.fgSurface
                                }
                                MouseArea {
                                    id: caseMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.batchCaseMode = caseChip.modelData.id
                                }
                            }
                        }
                    }

                    // Live Diff Preview List
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.r(10)
                        color: Theme.surfaceContainerLowest
                        border.width: 1
                        border.color: Theme.m3Line
                        clip: true

                        ListView {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 4
                            clip: true
                            model: batchCard.plan.rows

                            delegate: RowLayout {
                                id: brPreviewRow
                                required property var modelData
                                width: ListView.view.width
                                height: 22
                                spacing: 8

                                Text {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 1
                                    text: String(brPreviewRow.modelData.oldName || "")
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    color: Theme.fgSurfaceVariant
                                    elide: Text.ElideMiddle
                                }
                                Text {
                                    text: "→"
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(10)
                                    color: brPreviewRow.modelData.err.length > 0 ? Theme.error : (brPreviewRow.modelData.changed ? fstyle.accent : Theme.outline)
                                }
                                Text {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: 1
                                    text: String(brPreviewRow.modelData.newName || "")
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(9)
                                    font.weight: brPreviewRow.modelData.changed ? Font.Bold : Font.Normal
                                    color: brPreviewRow.modelData.err.length > 0 ? Theme.error : (brPreviewRow.modelData.changed ? fstyle.accent : Theme.fgSurfaceVariant)
                                    elide: Text.ElideMiddle
                                }
                                Text {
                                    visible: brPreviewRow.modelData.err.length > 0
                                    text: String(brPreviewRow.modelData.err || "")
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(8)
                                    font.weight: Font.Bold
                                    color: Theme.error
                                }
                            }
                        }
                    }

                    // Footer Status & Actions
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: batchCard.plan.invalidCount > 0
                                ? String(batchCard.plan.errorMsg || "Invalid target filename")
                                : (batchCard.plan.changedCount + " change(s) · Atomic Undo (Ctrl+Z)")
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            color: batchCard.plan.invalidCount > 0 ? Theme.error : Theme.fgSurfaceVariant
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            implicitHeight: 30; implicitWidth: 78; radius: Theme.r(8)
                            color: brCanMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                            border.width: Theme.activeControlBorderWidth; border.color: Theme.cardBorder
                            scale: brCanMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "Cancel"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                            MouseArea { id: brCanMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.batchRenameOpen = false }
                        }

                        Rectangle {
                            readonly property bool canApply: batchCard.plan.invalidCount === 0 && batchCard.plan.changedCount > 0
                            implicitHeight: 30; implicitWidth: 108; radius: Theme.r(8)
                            color: canApply ? (brAppMouse.containsMouse ? Qt.lighter(fstyle.accent, 1.08) : fstyle.accent) : Theme.subCardBg
                            opacity: canApply ? 1.0 : 0.45
                            scale: brAppMouse.pressed && canApply ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "Apply Rename"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: parent.canApply ? fstyle.onAccent : Theme.fgSurfaceVariant }
                            MouseArea { id: brAppMouse; anchors.fill: parent; enabled: parent.canApply; hoverEnabled: true; cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor; onClicked: root.applyBatchRename() }
                        }
                    }
                }
            }
        }

        // Properties & Interactive Chmod 3x3 Matrix Modal (Alt+Return)
        Rectangle {
            id: propsOverlay
            opacity: root.propsModalOpen ? 1.0 : 0.0
            visible: opacity > 0.01
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.50)
            z: 34

            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.propsModalOpen ? Easing.OutCubic : Easing.InCubic } }

            MouseArea { anchors.fill: parent; onClicked: root.propsModalOpen = false }

            Rectangle {
                id: propsCard
                anchors.centerIn: parent
                width: Math.min(parent.width - 48, 430)
                height: Math.min(parent.height - 48, propsCol.implicitHeight + 28)
                radius: Theme.r(18)
                color: Theme.isSimple ? Theme.surface : Theme.notchBg
                border.width: 1
                border.color: fstyle.accent
                scale: root.propsModalOpen ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)

                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: root.propsModalOpen ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 } }

                MouseArea { anchors.fill: parent }

                readonly property var pd: root.propsData || ({})

                ColumnLayout {
                    id: propsCol
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            text: fstyle.categoryIcon(String(propsCard.pd.category || "file"), String(propsCard.pd.ext || ""), !!propsCard.pd.isDir)
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(18)
                            color: fstyle.accent
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                Layout.fillWidth: true
                                text: String(propsCard.pd.name || root.baseName(String(propsCard.pd.path || "")))
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                                color: Theme.fgSurface
                                elide: Text.ElideMiddle
                            }
                            Text {
                                Layout.fillWidth: true
                                text: String(propsCard.pd.path || "")
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(9)
                                color: Theme.fgSurfaceVariant
                                elide: Text.ElideMiddle
                            }
                        }
                        Rectangle {
                            implicitWidth: 26; implicitHeight: 26; radius: Theme.r(13)
                            color: prpClsMouse.containsMouse ? Theme.m3ErrorContainer : Theme.subCardBg
                            scale: prpClsMouse.pressed ? 0.92 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: prpClsMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.fgSurfaceVariant }
                            MouseArea { id: prpClsMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.propsModalOpen = false }
                        }
                    }

                    // Metadata Box
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: pmCol.implicitHeight + 14
                        radius: Theme.r(10)
                        color: Theme.subCardBg
                        border.width: 1; border.color: Theme.cardBorder

                        ColumnLayout {
                            id: pmCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Kind"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: propsCard.pd.isDir
                                        ? "Folder"
                                        : (String(propsCard.pd.category || "file").toUpperCase()
                                            + (propsCard.pd.humanSize ? (" · " + String(propsCard.pd.humanSize)) : ""))
                                    font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurface
                                }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Modified"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                                Item { Layout.fillWidth: true }
                                Text { text: fstyle.formatMtime(propsCard.pd.mtime); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurface }
                            }
                            RowLayout {
                                visible: !!propsCard.pd.isSymlink
                                Layout.fillWidth: true
                                Text { text: "Target"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                                Text { Layout.fillWidth: true; horizontalAlignment: Text.AlignRight; elide: Text.ElideMiddle; text: String(propsCard.pd.target || ""); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.info }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Current Mode"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                                Item { Layout.fillWidth: true }
                                Text { text: String(propsCard.pd.perms || "") + " (" + String(propsCard.pd.modeOctal || root.propsOctalText) + ")"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: fstyle.accent }
                            }
                        }
                    }

                    // Interactive 3x3 Chmod Matrix
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: chmCol.implicitHeight + 16
                        radius: Theme.r(10)
                        color: Theme.subCardBg
                        border.width: 1; border.color: Theme.cardBorder

                        ColumnLayout {
                            id: chmCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Text { Layout.preferredWidth: 70; text: "Permissions"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgSurface }
                                Text { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: "Read (4)"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                                Text { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: "Write (2)"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                                Text { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: "Exec (1)"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                            }

                            Repeater {
                                model: [
                                    { label: "Owner", shift: 6 },
                                    { label: "Group", shift: 3 },
                                    { label: "Other", shift: 0 }
                                ]
                                delegate: RowLayout {
                                    id: chmScopeRow
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        Layout.preferredWidth: 70
                                        text: chmScopeRow.modelData.label
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: Font.DemiBold
                                        color: Theme.fgSurface
                                    }

                                    Repeater {
                                        model: [
                                            { bit: 4, lbl: "R" },
                                            { bit: 2, lbl: "W" },
                                            { bit: 1, lbl: "X" }
                                        ]
                                        delegate: Rectangle {
                                            id: chmBitBtn
                                            required property var modelData
                                            readonly property int mask: chmBitBtn.modelData.bit << chmScopeRow.modelData.shift
                                            readonly property bool on: (root.propsBits & mask) !== 0
                                            Layout.fillWidth: true
                                            implicitHeight: 26
                                            radius: Theme.r(chmBitBtn.on ? 8 : 13)
                                            color: chmBitBtn.on ? fstyle.accent : (chmBitMouse.containsMouse ? Theme.controlFillHover : Theme.cardBg)
                                            border.width: 1
                                            border.color: chmBitBtn.on ? fstyle.accent : Theme.cardBorder
                                            scale: chmBitMouse.pressed ? 0.94 : 1.0
                                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                                            Text {
                                                anchors.centerIn: parent
                                                text: chmBitBtn.modelData.lbl
                                                font.family: Theme.monoFont
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: Font.Bold
                                                color: chmBitBtn.on ? Theme.contrastInk(fstyle.accent) : Theme.fgSurfaceVariant
                                            }
                                            MouseArea {
                                                id: chmBitMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.togglePropBit(chmBitBtn.mask)
                                            }
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text { text: "Octal"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgSurfaceVariant }

                                Rectangle {
                                    Layout.preferredWidth: 74
                                    implicitHeight: 26
                                    radius: Theme.r(7)
                                    color: Theme.cardBg
                                    border.width: octInput.activeFocus ? 1.5 : 1
                                    border.color: octInput.activeFocus ? fstyle.accent : Theme.cardBorder

                                    TextField {
                                        id: octInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 8
                                        anchors.rightMargin: 8
                                        text: root.propsOctalText
                                        color: Theme.fgSurface
                                        font.family: Theme.monoFont
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: Font.Bold
                                        background: null
                                        padding: 0
                                        onTextEdited: root.setOctalFromInput(text)
                                        onAccepted: root.applyPropertiesChmod()
                                    }
                                }

                                Repeater {
                                    model: ["0644", "0755", "0600", "0700"]
                                    delegate: Rectangle {
                                        id: octPreset
                                        required property string modelData
                                        readonly property bool sel: root.propsOctalText === octPreset.modelData
                                        Layout.fillWidth: true
                                        implicitHeight: 24
                                        radius: Theme.r(6)
                                        color: octPreset.sel ? Theme.withAlpha(fstyle.accent, 0.22) : (opPreMouse.containsMouse ? Theme.controlFillHover : Theme.cardBg)
                                        border.width: 1
                                        border.color: octPreset.sel ? fstyle.accent : Theme.cardBorder
                                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                        Text { anchors.centerIn: parent; text: octPreset.modelData; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: octPreset.sel ? Font.Bold : Font.Normal; color: octPreset.sel ? fstyle.accent : Theme.fgSurfaceVariant }
                                        MouseArea { id: opPreMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.setOctalFromInput(octPreset.modelData) }
                                    }
                                }
                            }
                        }
                    }

                    // Recursive Directory Option
                    Rectangle {
                        visible: !!(propsCard.pd.isDir && !propsCard.pd.isSymlink)
                        Layout.fillWidth: true
                        implicitHeight: 32
                        radius: Theme.r(8)
                        color: root.propsRecursive ? Theme.withAlpha(Theme.warning, 0.16) : Theme.subCardBg
                        border.width: 1
                        border.color: root.propsRecursive ? Theme.warning : Theme.cardBorder
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            Rectangle {
                                implicitWidth: 16; implicitHeight: 16; radius: Theme.r(4)
                                color: root.propsRecursive ? Theme.warning : "transparent"
                                border.width: 1; border.color: root.propsRecursive ? Theme.warning : Theme.outline
                                Text { anchors.centerIn: parent; visible: root.propsRecursive; text: "✓"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.contrastInk(Theme.warning) }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: "Apply permissions recursively to subfolders & files"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: root.propsRecursive ? Font.Bold : Font.Normal
                                color: root.propsRecursive ? Theme.warning : Theme.fgSurface
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.propsRecursive = !root.propsRecursive
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            implicitHeight: 28; implicitWidth: 88; radius: Theme.r(8)
                            color: prpCpMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                            border.width: 1; border.color: Theme.cardBorder
                            scale: prpCpMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }
                            Text { anchors.centerIn: parent; text: "Copy Path"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                            MouseArea {
                                id: prpCpMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.propsData && root.propsData.path) {
                                        backend.copyText(String(root.propsData.path), null);
                                        root.showToast("Path copied", false);
                                    }
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitHeight: 28; implicitWidth: 74; radius: Theme.r(8)
                            color: prpCanMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                            border.width: Theme.activeControlBorderWidth; border.color: Theme.cardBorder
                            scale: prpCanMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }
                            Text { anchors.centerIn: parent; text: "Cancel"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                            MouseArea { id: prpCanMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.propsModalOpen = false }
                        }

                        Rectangle {
                            implicitHeight: 28; implicitWidth: 96; radius: Theme.r(8)
                            color: prpAppMouse.containsMouse ? Qt.lighter(fstyle.accent, 1.08) : fstyle.accent
                            scale: prpAppMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }
                            Text { anchors.centerIn: parent; text: "Apply Chmod"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: fstyle.onAccent }
                            MouseArea { id: prpAppMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.applyPropertiesChmod() }
                        }
                    }
                }
            }
        }

        // Click-to-Zoom Image Lightbox Overlay
        Rectangle {
            id: lightboxOverlay
            opacity: root.lightboxPath.length > 0 ? 1.0 : 0.0
            visible: opacity > 0.01
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.76)
            z: 40

            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: root.lightboxPath.length > 0 ? Easing.OutCubic : Easing.InCubic } }

            MouseArea { anchors.fill: parent; onClicked: root.lightboxPath = "" }

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - 72, 980)
                height: Math.min(parent.height - 72, 660)
                radius: Theme.r(24)
                color: Theme.m3PanelBg
                border.width: 1
                border.color: Theme.m3Line
                clip: true
                scale: root.lightboxPath.length > 0 ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)

                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: root.lightboxPath.length > 0 ? Theme.m3Springy : Easing.InCubic; easing.overshoot: 1.2 } }

                MouseArea { anchors.fill: parent }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideMiddle
                            text: root.lightboxName.length > 0 ? root.lightboxName : root.baseName(root._lastLightboxPath)
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                            font.weight: Font.Bold
                            color: Theme.m3Ink
                        }

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: Theme.r(lbWinClsMouse.pressed ? 9 : 15)
                            color: lbWinClsMouse.containsMouse ? Theme.m3ErrorContainer : Theme.m3SurfaceC
                            scale: lbWinClsMouse.pressed ? 0.92 : 1.0

                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(12)
                                color: lbWinClsMouse.containsMouse ? Theme.m3OnErrorContainer : Theme.m3InkDim
                            }

                            MouseArea {
                                id: lbWinClsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.lightboxPath = ""
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.r(16)
                        color: Theme.m3SurfaceLowest
                        clip: true

                        Image {
                            anchors.fill: parent
                            anchors.margins: 8
                            asynchronous: true
                            cache: false
                            fillMode: Image.PreserveAspectFit
                            source: root._lastLightboxPath.length > 0 ? fstyle.fileUrl(root._lastLightboxPath) : ""
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        M3Btn {
                            text: "Set Wallpaper"
                            icon: "󰸉"
                            primary: true
                            compact: true
                            onClicked: {
                                const p = root.lightboxPath.length > 0 ? root.lightboxPath : root._lastLightboxPath;
                                if (p.length > 0) {
                                    Theme.applyWallpaperWithCurrentMode(p);
                                    root.showToast("Applied wallpaper", false);
                                }
                            }
                        }

                        M3Btn {
                            text: "Open"
                            icon: "󰏌"
                            variant: "tonal"
                            compact: true
                            onClicked: {
                                const p = root.lightboxPath.length > 0 ? root.lightboxPath : root._lastLightboxPath;
                                if (p.length > 0)
                                    backend.openPath(p, null);
                            }
                        }

                        Item { Layout.fillWidth: true }

                        M3Btn {
                            text: "Close"
                            variant: "outlined"
                            compact: true
                            onClicked: root.lightboxPath = ""
                        }
                    }
                }
            }
        }
    }

    Timer {
        id: searchDebounceTimer
        interval: 150
        repeat: false
        onTriggered: root.runRecursiveSearch()
    }
}
