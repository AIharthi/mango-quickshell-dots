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

    function openFile(path: string, cb: var): void { request("open", { path: path }, cb); }
    function saveFile(path: string, content: string, cb: var): void { request("save", { path: path, content: content }, cb); }
    function listDir(path: string, cb: var): void { request("list_dir", { path: path }, cb); }
    function getRecent(cb: var): void { request("recent", {}, cb); }
    function getTemplates(cb: var): void { request("templates", {}, cb); }
    function getTemplate(id: string, cb: var): void { request("template_get", { id: id }, cb); }
    function analyze(content: string, cb: var): void { request("analyze", { content: content }, cb); }
    function preview(content: string, accent: string, fg: string, muted: string, surface: string, cb: var): void {
        request("preview", { content: content, accent: accent, fg: fg, muted: muted, surface: surface }, cb);
    }
    function findMatches(content: string, query: string, caseSensitive: bool, cb: var): void {
        request("find", { content: content, query: query, caseSensitive: caseSensitive }, cb);
    }
    function cite(style: string, authors: string, title: string, year: string, source: string, volume: string, pages: string, url: string, cb: var): void {
        request("cite", { style: style, authors: authors, title: title, year: year, source: source, volume: volume, pages: pages, url: url }, cb);
    }
    function exportDoc(format: string, content: string, title: string, path: string, preset: string, cb: var): void {
        request("export", { format: format, content: content, title: title, path: path, preset: preset }, cb);
    }
    function autosave(draftId: string, title: string, path: string, content: string, cb: var): void {
        request("autosave", { draftId: draftId, title: title, path: path, content: content }, cb);
    }
    function listAutosaves(cb: var): void { request("autosave_list", {}, cb); }
    function spellcheck(content: string, cb: var): void { request("spellcheck", { content: content }, cb); }

    Process {
        id: daemon
        command: [Quickshell.shellPath("scripts/run-bin.sh"), "aurora-editor", "serve"]
        stdinEnabled: true
        running: root.active
        stdout: SplitParser {
            onRead: line => root._handleLine(line)
        }
        onExited: exitCode => {
            root.ready = false;
            if (root.active && root._restartAttempts < 3) {
                root._restartAttempts += 1;
                root.lastError = "Editor backend restarted (" + exitCode + ")";
                restartTimer.restart();
            } else if (root.active) {
                root.lastError = "aurora-editor backend exited (" + exitCode + ")";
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
