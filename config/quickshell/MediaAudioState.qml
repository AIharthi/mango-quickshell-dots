pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

Singleton {
    id: root

    // --- Active MPRIS Player Resolution (preferred / Spotify priority) ---
    readonly property var activePlayer: {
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
            const hasTrack = !!(p.trackTitle && p.trackTitle.length > 0);
            if (ShellState.preferredPlayerId.length > 0
                && ShellState.playerKey(p) === ShellState.preferredPlayerId
                && (p.isPlaying || hasTrack)) {
                preferred = p;
            }
            const idStr = ((p.identity || "") + " " + (p.dbusName || "") + " " + (p.desktopEntry || "")).toLowerCase();
            const isSpotify = idStr.indexOf("spotify") !== -1;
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

    readonly property bool hasPlayer: root.activePlayer !== null
    readonly property bool isPlaying: root.activePlayer !== null && !!root.activePlayer.isPlaying
    readonly property string trackTitle: root.activePlayer ? String(root.activePlayer.trackTitle || "") : ""
    readonly property string trackArtist: root.activePlayer ? String(root.activePlayer.trackArtist || "") : ""
    readonly property string trackAlbum: root.activePlayer ? String(root.activePlayer.trackAlbum || "") : ""
    readonly property real trackLength: (root.activePlayer && root.activePlayer.length > 0) ? Number(root.activePlayer.length) : 0
    readonly property string artUrl: (root.activePlayer && root.activePlayer.trackArtUrl) ? String(root.activePlayer.trackArtUrl) : ""
    readonly property string trackUrl: {
        const md = root.activePlayer ? root.activePlayer.metadata : null;
        return (md && md["xesam:url"]) ? String(md["xesam:url"]) : "";
    }
    readonly property string trackKey: root.trackTitle.length > 0
        ? (root.trackTitle + "|" + root.trackArtist + "|" + root.trackAlbum + "|" + Math.round(root.trackLength) + "|" + (ShellState.lyricsOnlineLookup ? "1" : "0"))
        : ""

    // --- Demand-Driven Audio Spectrum Backend ---
    property int spectrumConsumers: 0
    property var bars: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    property real energy: 0.0
    property bool liveStreamActive: false
    property bool _spectrumUnavailable: false
    property bool _restartingSpectrum: false
    property int _liveFramesCount: 0

    readonly property bool spectrumRunning: root.spectrumConsumers > 0
        && ShellState.audioSpectrumEnabled
        && root.isPlaying
        && !Theme.reducedMotion
        && !Theme.isSimple
        && !root._spectrumUnavailable
        && !root._restartingSpectrum

    function acquireSpectrum(): void {
        root.spectrumConsumers += 1;
    }

    function releaseSpectrum(): void {
        root.spectrumConsumers = Math.max(0, root.spectrumConsumers - 1);
    }

    function _resetBars(): void {
        const cnt = Math.max(8, Math.min(28, ShellState.audioSpectrumBars));
        const z = [];
        for (let i = 0; i < cnt; i++)
            z.push(0);
        root.bars = z;
        root.energy = 0.0;
        root.liveStreamActive = false;
        root._liveFramesCount = 0;
    }

    function _applySpectrumLine(raw: string): void {
        const clean = (raw || "").trim();
        if (clean.length === 0)
            return;
        const parts = clean.split(",");
        if (parts.length < 4)
            return;
        const next = [];
        let sum = 0.0;
        for (let i = 0; i < parts.length; i++) {
            const v = Math.max(0, Math.min(100, parseInt(parts[i], 10) || 0)) / 100.0;
            next.push(v);
            sum += v;
        }
        root.bars = next;
        root.energy = next.length > 0 ? (sum / next.length) : 0.0;
        root._liveFramesCount += 1;
        root.liveStreamActive = true;
    }

    onSpectrumRunningChanged: {
        if (!root.spectrumRunning)
            root._resetBars();
    }

    Connections {
        target: ShellState
        function onAudioSpectrumBarsChanged(): void {
            if (root.spectrumRunning) {
                root._restartingSpectrum = true;
                spectrumRestartTimer.restart();
            }
        }
    }

    Timer {
        id: spectrumRestartTimer
        interval: 60
        repeat: false
        onTriggered: root._restartingSpectrum = false
    }

    Timer {
        id: spectrumCooldownTimer
        interval: 30000
        repeat: false
        onTriggered: root._spectrumUnavailable = false
    }

    Process {
        id: spectrumProc
        command: [
            Quickshell.shellPath("scripts/run-bin.sh"),
            "aurora-backend",
            "spectrum",
            "--bars", String(Math.max(8, Math.min(28, ShellState.audioSpectrumBars))),
            "--fps", "30"
        ]
        running: root.spectrumRunning
        stdout: SplitParser {
            onRead: line => root._applySpectrumLine(line)
        }
        onExited: exitCode => {
            root.liveStreamActive = false;
            root.energy = 0.0;
            if (exitCode !== 0 && root.spectrumRunning) {
                root._spectrumUnavailable = true;
                spectrumCooldownTimer.restart();
            }
        }
    }

    // --- Demand-Driven Synced Lyrics + Track Position Sync ---
    property int lyricsConsumers: 0
    property real displayPosition: 0
    property bool lyricsFound: false
    property bool lyricsSynced: false
    property bool lyricsLoading: false
    property string lyricsSource: "none"
    property var lyricsLines: []
    property string lyricsPlain: ""
    property string _lastFetchedKey: ""
    property string _inFlightKey: ""

    function acquireLyrics(): void {
        root.lyricsConsumers += 1;
    }

    function releaseLyrics(): void {
        root.lyricsConsumers = Math.max(0, root.lyricsConsumers - 1);
    }

    function _syncPosFromPlayer(): void {
        root.displayPosition = (root.activePlayer && root.activePlayer.position >= 0)
            ? Number(root.activePlayer.position)
            : 0;
    }

    function _clearLyrics(): void {
        root.lyricsFound = false;
        root.lyricsSynced = false;
        root.lyricsLoading = false;
        root.lyricsSource = "none";
        root.lyricsLines = [];
        root.lyricsPlain = "";
    }

    function refreshLyrics(force: bool): void {
        if (!ShellState.lyricsEnabled || root.trackTitle.length === 0) {
            root._lastFetchedKey = "";
            root._clearLyrics();
            return;
        }
        const key = root.trackKey;
        if (!force && key.length > 0 && key === root._lastFetchedKey)
            return;
        lyricsDebounceTimer.restart();
    }

    function _startLyricsFetch(): void {
        if (!ShellState.lyricsEnabled || root.trackTitle.length === 0)
            return;
        const cmd = [
            Quickshell.shellPath("scripts/run-bin.sh"),
            "aurora-backend", "lyrics",
            "--title", root.trackTitle,
            "--artist", root.trackArtist,
            "--album", root.trackAlbum,
            "--duration", String(Math.round(root.trackLength)),
            "--url", root.trackUrl
        ];
        if (!ShellState.lyricsOnlineLookup)
            cmd.push("--offline");
        root._inFlightKey = root.trackKey;
        root.lyricsLoading = true;
        lyricsProc.command = cmd;
        lyricsProc.running = true;
    }

    function seekToLyric(idx: int): void {
        if (!root.activePlayer || !root.activePlayer.canSeek || !root.activePlayer.positionSupported)
            return;
        const lines = root.lyricsLines || [];
        if (idx < 0 || idx >= lines.length)
            return;
        const target = Math.max(0, Number(lines[idx].t || 0));
        root.displayPosition = target;
        root.activePlayer.seek(target - Number(root.activePlayer.position || 0));
    }

    onActivePlayerChanged: _syncPosFromPlayer()
    onTrackKeyChanged: {
        _syncPosFromPlayer();
        if (root.trackTitle.length === 0) {
            root._lastFetchedKey = "";
            root._clearLyrics();
        } else if (root.lyricsConsumers > 0 && ShellState.lyricsEnabled) {
            refreshLyrics(false);
        } else {
            root._clearLyrics();
            root._lastFetchedKey = "";
        }
    }
    onLyricsConsumersChanged: {
        if (root.lyricsConsumers > 0 && ShellState.lyricsEnabled && root.trackTitle.length > 0) {
            _syncPosFromPlayer();
            refreshLyrics(false);
        }
    }

    Connections {
        target: root.activePlayer
        ignoreUnknownSignals: true
        function onPositionChanged(): void {
            if (root.activePlayer)
                root.displayPosition = Number(root.activePlayer.position || 0);
        }
        function onPostTrackChanged(): void {
            root._syncPosFromPlayer();
        }
    }

    Connections {
        target: ShellState
        function onLyricsEnabledChanged(): void {
            if (ShellState.lyricsEnabled && root.lyricsConsumers > 0 && root.trackTitle.length > 0)
                root.refreshLyrics(true);
            else if (!ShellState.lyricsEnabled)
                root._clearLyrics();
        }
        function onLyricsOnlineLookupChanged(): void {
            if (ShellState.lyricsEnabled && root.lyricsConsumers > 0 && root.trackTitle.length > 0)
                root.refreshLyrics(true);
        }
    }

    Timer {
        id: posTicker
        interval: 250
        repeat: true
        running: root.lyricsConsumers > 0 && ShellState.lyricsEnabled && root.isPlaying && root.hasPlayer
        onTriggered: {
            if (!root.activePlayer)
                return;
            const pPos = Number(root.activePlayer.position || 0);
            if (pPos >= 0 && Math.abs(pPos - root.displayPosition) > 1.5)
                root.displayPosition = pPos;
            else if (root.trackLength > 0)
                root.displayPosition = Math.min(root.trackLength, root.displayPosition + 0.25);
            else
                root.displayPosition += 0.25;
        }
    }

    Timer {
        id: lyricsDebounceTimer
        interval: 260
        repeat: false
        onTriggered: {
            if (!lyricsProc.running)
                root._startLyricsFetch();
        }
    }

    Process {
        id: lyricsProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.lyricsLoading = false;
                if (root._inFlightKey !== root.trackKey && root.trackTitle.length > 0) {
                    lyricsDebounceTimer.restart();
                    return;
                }
                root._lastFetchedKey = root._inFlightKey;
                const raw = (text || "").trim();
                if (raw.length === 0) {
                    root._clearLyrics();
                    return;
                }
                try {
                    const d = JSON.parse(raw);
                    root.lyricsFound = !!d.found;
                    root.lyricsSynced = !!d.synced;
                    root.lyricsSource = String(d.source || "none");
                    root.lyricsLines = Array.isArray(d.lines) ? d.lines : [];
                    root.lyricsPlain = String(d.plain || "");
                } catch (err) {
                    root._clearLyrics();
                }
            }
        }
        onExited: root.lyricsLoading = false
    }

    readonly property int currentLyricIndex: {
        if (!ShellState.lyricsEnabled || !root.lyricsSynced)
            return -1;
        const lines = root.lyricsLines || [];
        if (lines.length === 0)
            return -1;
        const pos = root.displayPosition + 0.12;
        let idx = -1;
        for (let i = 0; i < lines.length; i++) {
            if (Number(lines[i].t || 0) <= pos)
                idx = i;
            else
                break;
        }
        return idx;
    }

    readonly property string prevLyricLine: {
        const lines = root.lyricsLines || [];
        const i = root.currentLyricIndex - 1;
        return (i >= 0 && i < lines.length) ? String(lines[i].text || "") : "";
    }

    readonly property string currentLyricLine: {
        const lines = root.lyricsLines || [];
        const i = root.currentLyricIndex;
        if (i >= 0 && i < lines.length)
            return String(lines[i].text || "");
        if (root.lyricsFound && !root.lyricsSynced && root.lyricsPlain.length > 0) {
            const firstLine = root.lyricsPlain.split("\n")[0] || "";
            return firstLine.trim();
        }
        return "";
    }

    readonly property string nextLyricLine: {
        const lines = root.lyricsLines || [];
        const i = root.currentLyricIndex + 1;
        return (i >= 0 && i < lines.length) ? String(lines[i].text || "") : "";
    }
}
