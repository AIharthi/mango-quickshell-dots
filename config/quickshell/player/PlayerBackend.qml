pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root

    property bool active: false
    property bool ready: false
    property string lastError: ""

    property int _nextId: 1
    property var _callbacks: ({})
    property var _queue: []
    property int _restartAttempts: 0

    onActiveChanged: {
        if (!active) {
            root.ready = false;
            root._callbacks = ({});
            root._queue = [];
            root._restartAttempts = 0;
        } else if (!daemon.running) {
            daemon.running = true;
        }
    }

    function _flushQueue(): void {
        if (!daemon.running || !root.ready || root._queue.length === 0)
            return;
        const pending = root._queue;
        root._queue = [];
        for (let i = 0; i < pending.length; i++)
            daemon.write(pending[i] + "\n");
    }

    function _handleLine(rawLine: string): void {
        const trimmed = (rawLine || "").trim();
        if (trimmed.length === 0)
            return;
        let msg = null;
        try {
            msg = JSON.parse(trimmed);
        } catch (err) {
            return;
        }
        if (!msg)
            return;
        if (msg.event === "ready") {
            root.ready = true;
            root.lastError = "";
            root._restartAttempts = 0;
            root._flushQueue();
            return;
        }
        const rid = Number(msg.id || 0);
        const cb = root._callbacks[rid];
        if (cb) {
            const copy = Object.assign({}, root._callbacks);
            delete copy[rid];
            root._callbacks = copy;
            cb(!!msg.ok, msg.data, msg.error ? String(msg.error) : "");
        }
    }

    function request(op: string, params: var, callback: var): int {
        const rid = root._nextId++;
        const payload = Object.assign({ id: rid, op: op }, params || {});
        if (callback) {
            const copy = Object.assign({}, root._callbacks);
            copy[rid] = callback;
            root._callbacks = copy;
        }
        const line = JSON.stringify(payload);
        if (daemon.running && root.ready) {
            daemon.write(line + "\n");
        } else {
            root._queue = root._queue.concat([line]);
            if (root.active && !daemon.running)
                daemon.running = true;
        }
        return rid;
    }

    function probe(path: string, cb: var): void { request("probe", { path: path }, cb); }
    function loadSubtitles(path: string, sidecarPath: string, streamIndex: int, cb: var): void {
        request("subtitles", { path: path, sidecarPath: sidecarPath, streamIndex: streamIndex }, cb);
    }
    function scanFolder(path: string, cb: var): void { request("scan_folder", { path: path }, cb); }
    function getPlaylist(path: string, cb: var): void { request("playlist", { path: path }, cb); }
    function saveResume(path: string, positionMs: int, durationMs: int, title: string, cb: var): void {
        request("resume_save", { path: path, positionMs: positionMs, durationMs: durationMs, title: title }, cb);
    }
    function getHistory(cb: var): void { request("history", {}, cb); }
    function clearHistory(cb: var): void { request("history_clear", {}, cb); }
    function listBookmarks(path: string, cb: var): void { request("bookmarks_list", { path: path }, cb); }
    function addBookmark(path: string, positionMs: int, label: string, cb: var): void {
        request("bookmark_add", { path: path, positionMs: positionMs, label: label }, cb);
    }
    function removeBookmark(id: string, cb: var): void { request("bookmark_remove", { id: id }, cb); }
    function captureFrame(path: string, positionMs: int, copyClipboard: bool, cb: var): void {
        request("capture_frame", { path: path, positionMs: positionMs, copyClipboard: copyClipboard }, cb);
    }
    function openMpv(path: string, positionMs: int, cb: var): void {
        request("open_mpv", { path: path, positionMs: positionMs }, cb);
    }

    Process {
        id: daemon
        command: [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-player", "serve"]
        stdinEnabled: true
        running: root.active
        stdout: SplitParser {
            onRead: line => root._handleLine(line)
        }
        onExited: exitCode => {
            root.ready = false;
            if (root.active && root._restartAttempts < 3) {
                root._restartAttempts += 1;
                root.lastError = "Player backend restarted (" + exitCode + ")";
                restartTimer.restart();
            } else if (root.active) {
                root.lastError = "aurora-player backend exited (" + exitCode + ")";
            }
        }
    }

    Timer {
        id: restartTimer
        interval: 250
        repeat: false
        onTriggered: {
            if (root.active && !daemon.running)
                daemon.running = true;
        }
    }
}
