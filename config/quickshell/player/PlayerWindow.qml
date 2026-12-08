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
    WlrLayershell.namespace: "quickshell-player"
    WlrLayershell.keyboardFocus: root.isOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // --- Player & Library State ---
    property string currentPath: ""
    property var mediaInfo: ({
        name: "No Video Loaded", displayPath: "", dir: "", durationMs: 0,
        width: 0, height: 0, fps: 0, videoCodec: "", audioCodec: "",
        bitrateKbps: 0, audioTracks: [], subtitleTracks: [], chapters: [], hasFfprobe: false
    })
    property real volume: 0.85
    property bool muted: false
    property real playbackRate: 1.0
    property int activeAudioTrackIdx: 0
    property var subtitleCues: []
    property int activeSubTrackIdx: -1
    property bool subsEnabled: true
    property int subtitleOffsetMs: 0
    property int subtitleFontSize: 18
    property int loopAMs: -1
    property int loopBMs: -1

    property bool drawerOpen: true
    property string drawerTab: "library" // "library" | "playlist" | "chapters" | "bookmarks" | "history"
    property bool sleepPopoverOpen: false
    property string sleepActionChoice: "poweroff"
    property bool hudVisible: true
    property string statusMsg: ""

    property string browseDir: "~"
    property string browseDisplayDir: "~"
    property string browseParentDir: ""
    property var folderDirs: []
    property var folderVideos: []
    property var playlistItems: []
    property int playlistIndex: -1
    property var bookmarks: []
    property var watchHistory: []

    readonly property var surfaceItem: videoLoader.item
    readonly property int curPosMs: surfaceItem ? surfaceItem.position : 0
    readonly property int totalDurMs: {
        const d1 = surfaceItem ? surfaceItem.duration : 0;
        const d2 = Number(root.mediaInfo.durationMs || 0);
        return Math.max(d1, d2);
    }
    readonly property bool isPlaying: surfaceItem ? surfaceItem.playing : false

    readonly property string activeSubtitleText: {
        if (!root.subsEnabled || root.subtitleCues.length === 0)
            return "";
        const t = root.curPosMs - root.subtitleOffsetMs;
        for (let i = 0; i < root.subtitleCues.length; i++) {
            const c = root.subtitleCues[i];
            if (t >= c.startMs && t <= c.endMs)
                return String(c.text || "");
        }
        return "";
    }

    function fmtMs(ms: int): string {
        const totalSec = Math.max(0, Math.floor(ms / 1000));
        const h = Math.floor(totalSec / 3600);
        const m = Math.floor((totalSec % 3600) / 60);
        const s = totalSec % 60;
        const mm = m < 10 ? ("0" + m) : String(m);
        const ss = s < 10 ? ("0" + s) : String(s);
        return h > 0 ? (h + ":" + mm + ":" + ss) : (mm + ":" + ss);
    }

    function showToast(msg: string): void {
        root.statusMsg = msg;
        toastTimer.restart();
    }

    function saveCurrentResume(): void {
        if (root.currentPath.length > 0 && root.curPosMs > 2000) {
            backend.saveResume(root.currentPath, root.curPosMs, root.totalDurMs, String(root.mediaInfo.name || ""), null);
        }
    }

    function openVideo(path: string, startMs: int): void {
        const clean = (path || "").trim();
        if (clean.length === 0)
            return;
        root.saveCurrentResume();
        root.loopAMs = -1;
        root.loopBMs = -1;
        root.subtitleCues = [];
        root.activeSubTrackIdx = -1;
        root.currentPath = clean;
        if (root.surfaceItem) {
            root.surfaceItem.mediaSource = clean;
            Qt.callLater(() => {
                if (root.surfaceItem) {
                    root.surfaceItem.play();
                    if (startMs > 0)
                        root.surfaceItem.seek(startMs);
                }
            });
        }
        backend.probe(clean, (ok, data) => {
            if (!ok || !data) return;
            root.mediaInfo = data;
            if (data.subtitleTracks && data.subtitleTracks.length > 0) {
                root.selectSubtitleTrack(0);
            }
        });
        backend.getPlaylist(clean, (ok, data) => {
            if (!ok || !data) return;
            root.playlistItems = Array.isArray(data.items) ? data.items : [];
            root.playlistIndex = Number(data.currentIndex !== undefined ? data.currentIndex : -1);
        });
        backend.listBookmarks(clean, (ok, data) => {
            if (ok && data && Array.isArray(data.bookmarks))
                root.bookmarks = data.bookmarks;
        });
        root.drawerOpen = false;
        hudAutoHide.restart();
    }

    function selectSubtitleTrack(idx: int): void {
        const tracks = root.mediaInfo.subtitleTracks || [];
        if (idx < 0 || idx >= tracks.length) {
            root.activeSubTrackIdx = -1;
            root.subtitleCues = [];
            return;
        }
        const tr = tracks[idx];
        root.activeSubTrackIdx = idx;
        backend.loadSubtitles(root.currentPath, tr.source === "sidecar" ? String(tr.path) : "", Number(tr.streamIndex || -1), (ok, data) => {
            if (ok && data && Array.isArray(data.cues)) {
                root.subtitleCues = data.cues;
                root.subsEnabled = true;
                root.showToast("Subtitles: " + String(tr.label || "Loaded"));
            }
        });
    }

    function stepPlaylist(delta: int): void {
        if (root.playlistItems.length === 0) return;
        const nxt = (root.playlistIndex + delta + root.playlistItems.length) % root.playlistItems.length;
        root.openVideo(String(root.playlistItems[nxt].path), 0);
    }

    function browseFolder(dirPath: string): void {
        backend.scanFolder(dirPath, (ok, data) => {
            if (!ok || !data) return;
            root.browseDir = String(data.path || dirPath);
            root.browseDisplayDir = String(data.displayPath || dirPath);
            root.browseParentDir = String(data.parent || "");
            root.folderDirs = Array.isArray(data.dirs) ? data.dirs : [];
            root.folderVideos = Array.isArray(data.videos) ? data.videos : [];
        });
    }

    function refreshHistory(): void {
        backend.getHistory((ok, data) => {
            if (ok && data && Array.isArray(data.items))
                root.watchHistory = data.items;
        });
    }

    onIsOpenChanged: {
        if (root.isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            if (Theme.reducedMotion)
                root._entered = true;
            else if (!root._entered)
                Qt.callLater(() => { if (root.isOpen) root._entered = true; });
            root.browseFolder(root.browseDir);
            root.refreshHistory();
            if ((root.initialPath || "").trim().length > 0) {
                root.openVideo(root.initialPath, 0);
                root.initialPath = "";
            }
            Qt.callLater(() => playerFrame.forceActiveFocus());
        } else {
            root.saveCurrentResume();
            if (root.surfaceItem)
                root.surfaceItem.pause();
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
        if (root.isOpen && (root.initialPath || "").trim().length > 0) {
            root.openVideo(root.initialPath, 0);
            root.initialPath = "";
        }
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

    Timer {
        id: hudAutoHide
        interval: 3200
        repeat: false
        onTriggered: {
            if (root.isPlaying && !root.drawerOpen && !root.sleepPopoverOpen)
                root.hudVisible = false;
        }
    }

    Timer {
        id: loopCheckTimer
        interval: 120
        repeat: true
        running: root.isPlaying && root.loopAMs >= 0 && root.loopBMs > root.loopAMs
        onTriggered: {
            if (root.surfaceItem && root.curPosMs >= root.loopBMs)
                root.surfaceItem.seek(root.loopAMs);
        }
    }

    Timer {
        id: toastTimer
        interval: 3200
        repeat: false
        onTriggered: root.statusMsg = ""
    }

    PlayerBackend {
        id: backend
        active: root.isOpen || root._closing
    }

    // Backdrop Scrim
    Rectangle {
        anchors.fill: parent
        color: Theme.withAlpha("#030306", 0.72)
        opacity: root.shown ? 1.0 : 0.0
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        MouseArea { anchors.fill: parent; onClicked: root.closeRequested() }
    }

    // Main Cinema Container
    Rectangle {
        id: playerFrame
        anchors.centerIn: parent
        width: Math.min(1340, parent.width - 36)
        height: Math.min(860, parent.height - 36)
        radius: Theme.isSimple ? 0 : Theme.r(24)
        color: "#090a0f"
        border.width: Theme.islandBorderWidth > 0 ? Theme.islandBorderWidth : 1
        border.color: Theme.cardBorder
        clip: true

        opacity: root.shown ? 1.0 : 0.0
        scale: Theme.reducedMotion ? 1.0 : (root.shown ? 1.0 : 0.96)
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animSlow; easing.type: Theme.m3Springy } }

        Keys.onPressed: event => {
            root.hudVisible = true;
            hudAutoHide.restart();
            if (event.key === Qt.Key_Escape) {
                if (root.sleepPopoverOpen) { root.sleepPopoverOpen = false; event.accepted = true; }
                else { root.closeRequested(); event.accepted = true; }
            } else if (event.key === Qt.Key_Space && root.surfaceItem) {
                root.surfaceItem.togglePlay();
                event.accepted = true;
            } else if (event.key === Qt.Key_Left && root.surfaceItem) {
                root.surfaceItem.seek(Math.max(0, root.curPosMs - 10000));
                event.accepted = true;
            } else if (event.key === Qt.Key_Right && root.surfaceItem) {
                root.surfaceItem.seek(root.curPosMs + 10000);
                event.accepted = true;
            } else if (event.key === Qt.Key_Up) {
                root.volume = Math.min(1.0, Math.round((root.volume + 0.05) * 100) / 100);
                event.accepted = true;
            } else if (event.key === Qt.Key_Down) {
                root.volume = Math.max(0.0, Math.round((root.volume - 0.05) * 100) / 100);
                event.accepted = true;
            } else if (event.key === Qt.Key_M) {
                root.muted = !root.muted;
                event.accepted = true;
            } else if (event.key === Qt.Key_S) {
                root.subsEnabled = !root.subsEnabled;
                event.accepted = true;
            } else if (event.key === Qt.Key_BracketLeft) {
                root.playbackRate = Math.max(0.5, Math.round((root.playbackRate - 0.25) * 100) / 100);
                event.accepted = true;
            } else if (event.key === Qt.Key_BracketRight) {
                root.playbackRate = Math.min(2.0, Math.round((root.playbackRate + 0.25) * 100) / 100);
                event.accepted = true;
            } else if (event.key === Qt.Key_A) {
                root.loopAMs = root.curPosMs;
                root.showToast("Loop A set at " + root.fmtMs(root.loopAMs));
                event.accepted = true;
            } else if (event.key === Qt.Key_B) {
                root.loopBMs = root.curPosMs;
                root.showToast("Loop B set at " + root.fmtMs(root.loopBMs));
                event.accepted = true;
            } else if (event.key === Qt.Key_L) {
                root.drawerOpen = !root.drawerOpen;
                event.accepted = true;
            } else if (event.key === Qt.Key_C && root.currentPath.length > 0) {
                backend.captureFrame(root.currentPath, root.curPosMs, true, (ok, d, err) => {
                    root.showToast(ok && d ? ("Captured: " + d.displayPath) : err);
                });
                event.accepted = true;
            }
        }

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // --- Video Stage ---
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                // Dynamic Safe Loader isolating QtMultimedia import
                Loader {
                    id: videoLoader
                    anchors.fill: parent
                    active: root.isOpen || root._closing
                    source: Qt.resolvedUrl("PlayerVideoSurface.qml")
                    onLoaded: {
                        if (item) {
                            item.volume = Qt.binding(() => root.volume);
                            item.muted = Qt.binding(() => root.muted);
                            item.playbackRate = Qt.binding(() => root.playbackRate);
                            item.activeAudioTrack = Qt.binding(() => root.activeAudioTrackIdx);
                            item.mediaFinished.connect(() => root.stepPlaylist(1));
                            if (root.currentPath.length > 0) {
                                item.mediaSource = root.currentPath;
                                item.play();
                            }
                        }
                    }
                }

                // Graceful Fallback if QtMultimedia plugin absent
                Rectangle {
                    visible: videoLoader.status === Loader.Error || root.currentPath.length === 0
                    anchors.centerIn: parent
                    width: Math.min(460, parent.width - 48)
                    implicitHeight: fbCol.implicitHeight + 36
                    radius: Theme.r(20)
                    color: Theme.m3SurfaceC
                    border.width: 1
                    border.color: Theme.cardBorder

                    ColumnLayout {
                        id: fbCol
                        anchors.fill: parent
                        anchors.margins: 18
                        spacing: 10

                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "󰕧"
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(32)
                            color: Theme.primary
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: videoLoader.status === Loader.Error ? "QtMultimedia QML Plugin Unavailable" : "Aurora Video Player"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(15)
                            font.weight: Font.Bold
                            color: Theme.fgSurface
                        }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: videoLoader.status === Loader.Error
                                ? "Install qt6-multimedia / gstreamer plugins or launch directly in external mpv."
                                : "Select a video from the Library drawer or open a lecture/movie file to begin playback."
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            color: Theme.fgSurfaceVariant
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 8
                            Rectangle {
                                implicitHeight: 30
                                implicitWidth: libBtnLbl.implicitWidth + 16
                                radius: Theme.r(8)
                                color: Theme.primary
                                Text { id: libBtnLbl; anchors.centerIn: parent; text: "Browse Videos"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgPrimary }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.drawerOpen = true }
                            }
                            Rectangle {
                                visible: root.currentPath.length > 0
                                implicitHeight: 30
                                implicitWidth: mpvFbLbl.implicitWidth + 16
                                radius: Theme.r(8)
                                color: Theme.m3SecondaryContainer
                                Text { id: mpvFbLbl; anchors.centerIn: parent; text: "Open in mpv"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.m3OnSecondaryContainer }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: backend.openMpv(root.currentPath, root.curPosMs, null) }
                            }
                        }
                    }
                }

                // Mouse click / hover on video stage
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    onPositionChanged: { root.hudVisible = true; hudAutoHide.restart(); }
                    onClicked: {
                        if (root.surfaceItem && root.currentPath.length > 0)
                            root.surfaceItem.togglePlay();
                        root.hudVisible = true;
                        hudAutoHide.restart();
                    }
                }

                // Live SRT / VTT Subtitle Overlay
                Rectangle {
                    visible: root.activeSubtitleText.length > 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: bottomHud.top
                    anchors.bottomMargin: 18
                    width: Math.min(parent.width - 80, subText.implicitWidth + 28)
                    implicitHeight: subText.implicitHeight + 14
                    radius: Theme.r(10)
                    color: Theme.withAlpha("#05060a", 0.78)

                    Text {
                        id: subText
                        anchors.centerIn: parent
                        width: Math.min(720, root.width - 120)
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: root.activeSubtitleText
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(root.subtitleFontSize)
                        font.weight: Font.Medium
                        color: "#ffffff"
                    }
                }

                // Status Toast Pill
                Rectangle {
                    visible: root.statusMsg.length > 0
                    anchors.top: topHud.bottom
                    anchors.topMargin: 12
                    anchors.horizontalCenter: parent.horizontalCenter
                    implicitHeight: 28
                    implicitWidth: tstLbl.implicitWidth + 20
                    radius: Theme.r(14)
                    color: Theme.withAlpha("#11111b", 0.88)
                    border.width: 1
                    border.color: Theme.primary
                    Text { id: tstLbl; anchors.centerIn: parent; text: root.statusMsg; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgSurface }
                }

                // --- Top HUD Bar ---
                Rectangle {
                    id: topHud
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 52
                    color: Theme.withAlpha("#090a0f", 0.82)
                    opacity: (root.hudVisible || !root.isPlaying) ? 1.0 : 0.0
                    visible: opacity > 0.01
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 8

                        Text { text: "󰕧"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(16); color: Theme.primary }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text {
                                Layout.fillWidth: true
                                text: String(root.mediaInfo.name || "Aurora Video Player")
                                elide: Text.ElideMiddle
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.Bold
                                color: Theme.fgSurface
                            }
                            Text {
                                visible: Number(root.mediaInfo.width || 0) > 0
                                text: root.mediaInfo.width + "x" + root.mediaInfo.height
                                    + (root.mediaInfo.videoCodec ? (" · " + String(root.mediaInfo.videoCodec).toUpperCase()) : "")
                                    + (Number(root.mediaInfo.fps || 0) > 0 ? (" @ " + Number(root.mediaInfo.fps).toFixed(1) + "fps") : "")
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(9)
                                color: Theme.fgSurfaceVariant
                            }
                        }

                        // Sleep Timer Button inside Video Player
                        Rectangle {
                            implicitHeight: 28
                            implicitWidth: slpBtnRow.implicitWidth + 14
                            radius: Theme.r(8)
                            color: ShellState.sleepTimerActive ? Theme.primary : (root.sleepPopoverOpen ? Theme.m3PrimaryContainer : Theme.subCardBg)
                            RowLayout {
                                id: slpBtnRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text { text: "󰔟"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(11); color: ShellState.sleepTimerActive ? Theme.fgPrimary : Theme.secondary }
                                Text {
                                    text: ShellState.sleepTimerActive ? ShellState.formatSleepTimer(ShellState.sleepTimerRemainingSec) : "Sleep Timer"
                                    font.family: ShellState.sleepTimerActive ? Theme.monoFont : Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Bold
                                    color: ShellState.sleepTimerActive ? Theme.fgPrimary : Theme.fgSurface
                                }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sleepPopoverOpen = !root.sleepPopoverOpen }
                        }

                        Rectangle {
                            visible: root.currentPath.length > 0
                            implicitHeight: 28
                            implicitWidth: mpvTopLbl.implicitWidth + 14
                            radius: Theme.r(8)
                            color: Theme.subCardBg
                            Text { id: mpvTopLbl; anchors.centerIn: parent; text: "mpv"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.fgSurface }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: backend.openMpv(root.currentPath, root.curPosMs, null) }
                        }

                        Rectangle {
                            implicitHeight: 28
                            implicitWidth: drwBtnLbl.implicitWidth + 14
                            radius: Theme.r(8)
                            color: root.drawerOpen ? Theme.m3SecondaryContainer : Theme.subCardBg
                            Text { id: drwBtnLbl; anchors.centerIn: parent; text: "Library & Chapters"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: root.drawerOpen ? Theme.m3OnSecondaryContainer : Theme.fgSurface }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.drawerOpen = !root.drawerOpen }
                        }

                        Rectangle {
                            implicitWidth: 28
                            implicitHeight: 28
                            radius: Theme.r(8)
                            color: clsPlMouse.containsMouse ? Theme.error : Theme.subCardBg
                            Text { anchors.centerIn: parent; text: "󰅖"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(13); color: clsPlMouse.containsMouse ? Theme.fgError : Theme.fgSurface }
                            MouseArea { id: clsPlMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.closeRequested() }
                        }
                    }
                }

                // --- Sleep Timer Popover inside Player ---
                Rectangle {
                    visible: root.sleepPopoverOpen
                    anchors.top: topHud.bottom
                    anchors.topMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 16
                    width: 280
                    implicitHeight: slpPopCol.implicitHeight + 20
                    radius: Theme.r(16)
                    color: Theme.m3SurfaceC
                    border.width: 1
                    border.color: Theme.primary

                    ColumnLayout {
                        id: slpPopCol
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            Text { Layout.fillWidth: true; text: "Device Sleep Timer"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(12); font.weight: Font.Bold; color: Theme.fgSurface }
                            Text { visible: ShellState.sleepTimerActive; text: ShellState.formatSleepTimer(ShellState.sleepTimerRemainingSec); font.family: Theme.monoFont; font.pixelSize: Theme.fs(11); font.weight: Font.Bold; color: Theme.primary }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Repeater {
                                model: [
                                    { id: "poweroff", label: "Power Off" },
                                    { id: "suspend",  label: "Suspend" }
                                ]
                                delegate: Rectangle {
                                    id: psAct
                                    required property var modelData
                                    readonly property bool sel: root.sleepActionChoice === psAct.modelData.id
                                    Layout.fillWidth: true
                                    implicitHeight: 24
                                    radius: Theme.r(6)
                                    color: psAct.sel ? Theme.primary : Theme.subCardBg
                                    Text { anchors.centerIn: parent; text: psAct.modelData.label; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: psAct.sel ? Theme.fgPrimary : Theme.fgSurface }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.sleepActionChoice = psAct.modelData.id }
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Repeater {
                                model: [15, 30, 45, 60, 120]
                                delegate: Rectangle {
                                    id: psMin
                                    required property int modelData
                                    Layout.fillWidth: true
                                    implicitHeight: 26
                                    radius: Theme.r(6)
                                    color: Theme.m3PrimaryContainer
                                    Text { anchors.centerIn: parent; text: psMin.modelData >= 60 ? (psMin.modelData / 60) + "h" : (psMin.modelData + "m"); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.m3OnPrimaryContainer }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            ShellState.startSleepTimer(psMin.modelData, root.sleepActionChoice, true);
                                            root.sleepPopoverOpen = false;
                                            root.showToast("Sleep timer armed for " + psMin.modelData + "m");
                                        }
                                    }
                                }
                            }
                        }

                        RowLayout {
                            visible: ShellState.sleepTimerActive
                            Layout.fillWidth: true
                            spacing: 6
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 24
                                radius: Theme.r(6)
                                color: Theme.subCardBg
                                Text { anchors.centerIn: parent; text: "+15m"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.fgSurface }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ShellState.extendSleepTimer(15) }
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 24
                                radius: Theme.r(6)
                                color: Theme.m3ErrorContainer
                                Text { anchors.centerIn: parent; text: "Cancel Timer"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: Font.Bold; color: Theme.m3OnErrorContainer }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { ShellState.cancelSleepTimer(); root.sleepPopoverOpen = false; } }
                            }
                        }
                    }
                }

                // --- Bottom HUD Controls ---
                Rectangle {
                    id: bottomHud
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 90
                    color: Theme.withAlpha("#090a0f", 0.88)
                    opacity: (root.hudVisible || !root.isPlaying) ? 1.0 : 0.0
                    visible: opacity > 0.01
                    Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8

                        // Seek Timeline with Chapter Ticks + A-B Loop Highlight
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Text { text: root.fmtMs(root.curPosMs); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }

                            Rectangle {
                                id: seekTrack
                                Layout.fillWidth: true
                                implicitHeight: 12
                                radius: Theme.r(6)
                                color: Theme.withAlpha("#ffffff", 0.16)

                                readonly property real frac: root.totalDurMs > 0 ? Math.max(0.0, Math.min(1.0, root.curPosMs / root.totalDurMs)) : 0.0

                                // Progress fill
                                Rectangle {
                                    width: seekTrack.width * seekTrack.frac
                                    height: parent.height
                                    radius: Theme.r(6)
                                    color: Theme.primary
                                }

                                // Chapter markers
                                Repeater {
                                    model: root.mediaInfo.chapters || []
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property real cf: root.totalDurMs > 0 ? Math.max(0.0, Math.min(1.0, Number(modelData.startMs || 0) / root.totalDurMs)) : 0.0
                                        x: seekTrack.width * cf
                                        width: 2
                                        height: parent.height
                                        color: Theme.warning
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onPressed: mouse => {
                                        if (root.surfaceItem && root.totalDurMs > 0) {
                                            const r = Math.max(0.0, Math.min(1.0, mouse.x / seekTrack.width));
                                            root.surfaceItem.seek(Math.round(r * root.totalDurMs));
                                        }
                                    }
                                    onPositionChanged: mouse => {
                                        if (pressed && root.surfaceItem && root.totalDurMs > 0) {
                                            const r = Math.max(0.0, Math.min(1.0, mouse.x / seekTrack.width));
                                            root.surfaceItem.seek(Math.round(r * root.totalDurMs));
                                        }
                                    }
                                }
                            }

                            Text { text: root.fmtMs(root.totalDurMs); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); color: Theme.fgSurfaceVariant }
                        }

                        // Action Controls Row
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Rectangle {
                                implicitHeight: 30
                                implicitWidth: 32
                                radius: Theme.r(8)
                                color: Theme.subCardBg
                                Text { anchors.centerIn: parent; text: "󰒮"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.fgSurface }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.stepPlaylist(-1) }
                            }
                            Rectangle {
                                implicitHeight: 32
                                implicitWidth: 42
                                radius: Theme.r(10)
                                color: Theme.primary
                                Text { anchors.centerIn: parent; text: root.isPlaying ? "󰏤" : "󰐊"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(16); color: Theme.fgPrimary }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { if (root.surfaceItem) root.surfaceItem.togglePlay(); } }
                            }
                            Rectangle {
                                implicitHeight: 30
                                implicitWidth: 32
                                radius: Theme.r(8)
                                color: Theme.subCardBg
                                Text { anchors.centerIn: parent; text: "󰒭"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(14); color: Theme.fgSurface }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.stepPlaylist(1) }
                            }

                            // Mute + Volume
                            Rectangle {
                                implicitHeight: 28
                                implicitWidth: volLbl.implicitWidth + 14
                                radius: Theme.r(7)
                                color: Theme.subCardBg
                                Text { id: volLbl; anchors.centerIn: parent; text: root.muted ? "Muted" : ("Vol " + Math.round(root.volume * 100) + "%"); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); color: root.muted ? Theme.warning : Theme.fgSurface }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.muted = !root.muted }
                            }

                            // Playback Speed Cycle
                            Rectangle {
                                implicitHeight: 28
                                implicitWidth: spdLbl.implicitWidth + 14
                                radius: Theme.r(7)
                                color: Theme.subCardBg
                                Text { id: spdLbl; anchors.centerIn: parent; text: root.playbackRate.toFixed(2).replace(/\.00$/, "") + "x"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: Theme.secondary }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
                                        const idx = speeds.findIndex(s => Math.abs(s - root.playbackRate) < 0.05);
                                        root.playbackRate = speeds[(idx + 1) % speeds.length];
                                    }
                                }
                            }

                            // Subtitles Toggle + Track Cycle
                            Rectangle {
                                visible: (root.mediaInfo.subtitleTracks || []).length > 0
                                implicitHeight: 28
                                implicitWidth: ccLbl.implicitWidth + 14
                                radius: Theme.r(7)
                                color: root.subsEnabled ? Theme.m3SecondaryContainer : Theme.subCardBg
                                Text { id: ccLbl; anchors.centerIn: parent; text: root.subsEnabled ? "CC ON" : "CC OFF"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); font.weight: Font.Bold; color: root.subsEnabled ? Theme.m3OnSecondaryContainer : Theme.fgSurfaceVariant }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.subsEnabled = !root.subsEnabled
                                }
                            }

                            // Audio Track Cycle
                            Rectangle {
                                visible: (root.mediaInfo.audioTracks || []).length > 1
                                implicitHeight: 28
                                implicitWidth: audTrkLbl.implicitWidth + 14
                                radius: Theme.r(7)
                                color: Theme.subCardBg
                                Text { id: audTrkLbl; anchors.centerIn: parent; text: "Audio #" + (root.activeAudioTrackIdx + 1); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const n = (root.mediaInfo.audioTracks || []).length;
                                        if (n > 1) root.activeAudioTrackIdx = (root.activeAudioTrackIdx + 1) % n;
                                    }
                                }
                            }

                            Item { Layout.fillWidth: true }

                            // A-B Loop
                            Rectangle {
                                implicitHeight: 28
                                implicitWidth: abLbl.implicitWidth + 14
                                radius: Theme.r(7)
                                color: (root.loopAMs >= 0 && root.loopBMs > root.loopAMs) ? Theme.m3PrimaryContainer : Theme.subCardBg
                                Text {
                                    id: abLbl
                                    anchors.centerIn: parent
                                    text: root.loopAMs < 0 ? "Loop A-B" : (root.loopBMs < 0 ? "Set B" : "Clear Loop")
                                    font.family: Theme.monoFont
                                    font.pixelSize: Theme.fs(10)
                                    color: Theme.fgSurface
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.loopAMs < 0) { root.loopAMs = root.curPosMs; root.showToast("Loop start A: " + root.fmtMs(root.loopAMs)); }
                                        else if (root.loopBMs < 0) { root.loopBMs = root.curPosMs; root.showToast("Looping A-B"); }
                                        else { root.loopAMs = -1; root.loopBMs = -1; root.showToast("Loop cleared"); }
                                    }
                                }
                            }

                            // Bookmark Timestamp
                            Rectangle {
                                visible: root.currentPath.length > 0
                                implicitHeight: 28
                                implicitWidth: bmBtnLbl.implicitWidth + 14
                                radius: Theme.r(7)
                                color: Theme.subCardBg
                                Text { id: bmBtnLbl; anchors.centerIn: parent; text: "+ Bookmark"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.primary }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        backend.addBookmark(root.currentPath, root.curPosMs, "", (ok) => {
                                            if (ok) {
                                                backend.listBookmarks(root.currentPath, (ok2, d2) => { if (ok2 && d2) root.bookmarks = d2.bookmarks || []; });
                                                root.showToast("Bookmarked at " + root.fmtMs(root.curPosMs));
                                            }
                                        });
                                    }
                                }
                            }

                            // Capture Frame PNG
                            Rectangle {
                                visible: root.currentPath.length > 0
                                implicitHeight: 28
                                implicitWidth: capLbl.implicitWidth + 14
                                radius: Theme.r(7)
                                color: Theme.subCardBg
                                Text { id: capLbl; anchors.centerIn: parent; text: "Frame PNG"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: backend.captureFrame(root.currentPath, root.curPosMs, true, (ok, d, err) => {
                                        root.showToast(ok && d ? ("Saved frame " + d.displayPath) : err);
                                    })
                                }
                            }
                        }
                    }
                }
            }

            // --- Side Library / Playlist / Chapters / Bookmarks / History Drawer ---
            Rectangle {
                visible: root.drawerOpen
                Layout.preferredWidth: 320
                Layout.fillHeight: true
                color: Theme.m3SurfaceLow

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 8

                    Flow {
                        Layout.fillWidth: true
                        spacing: 4
                        Repeater {
                            model: [
                                { id: "library",   label: "Library" },
                                { id: "playlist",  label: "Playlist" },
                                { id: "chapters",  label: "Chapters" },
                                { id: "bookmarks", label: "Bookmarks" },
                                { id: "history",   label: "History" }
                            ]
                            delegate: Rectangle {
                                id: dtChip
                                required property var modelData
                                readonly property bool sel: root.drawerTab === dtChip.modelData.id
                                implicitHeight: 24
                                implicitWidth: dtLbl.implicitWidth + 12
                                radius: Theme.r(7)
                                color: dtChip.sel ? Theme.primary : Theme.subCardBg
                                Text { id: dtLbl; anchors.centerIn: parent; text: dtChip.modelData.label; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); font.weight: dtChip.sel ? Font.Bold : Font.Medium; color: dtChip.sel ? Theme.fgPrimary : Theme.fgSurface }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.drawerTab = dtChip.modelData.id }
                            }
                        }
                    }

                    // Library Folder Browser
                    ColumnLayout {
                        visible: root.drawerTab === "library"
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
                            spacing: 4
                            model: root.folderDirs.map(d => ({ isDir: true, name: d.name, path: d.path })).concat(root.folderVideos.map(v => ({ isDir: false, name: v.name, path: v.path })))
                            delegate: Rectangle {
                                id: libItem
                                required property var modelData
                                width: ListView.view.width
                                implicitHeight: 30
                                radius: Theme.r(7)
                                color: libMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    spacing: 6
                                    Text { text: libItem.modelData.isDir ? "󰉋" : "󰕧"; font.family: Theme.iconFont; font.pixelSize: Theme.fs(12); color: libItem.modelData.isDir ? Theme.secondary : Theme.primary }
                                    Text { Layout.fillWidth: true; text: String(libItem.modelData.name || ""); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                }
                                MouseArea {
                                    id: libMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (libItem.modelData.isDir) root.browseFolder(String(libItem.modelData.path));
                                        else root.openVideo(String(libItem.modelData.path), 0);
                                    }
                                }
                            }
                        }
                    }

                    // Playlist Queue
                    ListView {
                        visible: root.drawerTab === "playlist"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 4
                        model: root.playlistItems
                        delegate: Rectangle {
                            id: plRow
                            required property var modelData
                            required property int index
                            readonly property bool cur: root.playlistIndex === plRow.index
                            width: ListView.view.width
                            implicitHeight: 30
                            radius: Theme.r(7)
                            color: plRow.cur ? Theme.m3PrimaryContainer : (plMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg)
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 6
                                spacing: 6
                                Text { text: plRow.cur ? "󰐊" : String(plRow.index + 1); font.family: Theme.monoFont; font.pixelSize: Theme.fs(10); color: plRow.cur ? Theme.primary : Theme.fgSurfaceVariant }
                                Text { Layout.fillWidth: true; text: String(plRow.modelData.name || ""); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                            }
                            MouseArea { id: plMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openVideo(String(plRow.modelData.path), 0) }
                        }
                    }

                    // Chapters & Subtitles
                    ColumnLayout {
                        visible: root.drawerTab === "chapters"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6

                        RowLayout {
                            visible: (root.mediaInfo.subtitleTracks || []).length > 0
                            Layout.fillWidth: true
                            spacing: 4
                            Text { text: "Sub Delay:"; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(9); color: Theme.fgSurfaceVariant }
                            Rectangle { implicitHeight: 22; implicitWidth: 34; radius: Theme.r(5); color: Theme.subCardBg; Text { anchors.centerIn: parent; text: "-0.5s"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurface } MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.subtitleOffsetMs -= 500 } }
                            Text { text: (root.subtitleOffsetMs / 1000).toFixed(1) + "s"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.primary }
                            Rectangle { implicitHeight: 22; implicitWidth: 34; radius: Theme.r(5); color: Theme.subCardBg; Text { anchors.centerIn: parent; text: "+0.5s"; font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.fgSurface } MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.subtitleOffsetMs += 500 } }
                        }

                        ListView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 4
                            model: root.mediaInfo.chapters || []
                            delegate: Rectangle {
                                id: chRow
                                required property var modelData
                                width: ListView.view.width
                                implicitHeight: 30
                                radius: Theme.r(7)
                                color: chMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    spacing: 6
                                    Text { text: root.fmtMs(Number(chRow.modelData.startMs || 0)); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.primary }
                                    Text { Layout.fillWidth: true; text: String(chRow.modelData.title || ""); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                }
                                MouseArea { id: chMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { if (root.surfaceItem) root.surfaceItem.seek(Number(chRow.modelData.startMs || 0)); } }
                            }
                        }
                    }

                    // Video Bookmarks
                    ListView {
                        visible: root.drawerTab === "bookmarks"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 4
                        model: root.bookmarks
                        delegate: Rectangle {
                            id: bmRow
                            required property var modelData
                            width: ListView.view.width
                            implicitHeight: 30
                            radius: Theme.r(7)
                            color: bmMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 6
                                spacing: 6
                                Text { text: root.fmtMs(Number(bmRow.modelData.positionMs || 0)); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.primary }
                                Text { Layout.fillWidth: true; text: String(bmRow.modelData.label || ""); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                Text {
                                    text: "󰅖"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(10)
                                    color: Theme.fgSurfaceVariant
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: backend.removeBookmark(String(bmRow.modelData.id), (ok) => {
                                            if (ok) backend.listBookmarks(root.currentPath, (ok2, d2) => { if (ok2 && d2) root.bookmarks = d2.bookmarks || []; });
                                        })
                                    }
                                }
                            }
                            MouseArea {
                                id: bmMouse
                                anchors.fill: parent
                                z: -1
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { if (root.surfaceItem) root.surfaceItem.seek(Number(bmRow.modelData.positionMs || 0)); }
                            }
                        }
                    }

                    // Watch History
                    ListView {
                        visible: root.drawerTab === "history"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 4
                        model: root.watchHistory
                        delegate: Rectangle {
                            id: hRow
                            required property var modelData
                            width: ListView.view.width
                            implicitHeight: 34
                            radius: Theme.r(7)
                            color: hMouse.containsMouse ? Theme.hoverBg : Theme.subCardBg
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 6
                                spacing: 6
                                Text { Layout.fillWidth: true; text: String(hRow.modelData.name || ""); elide: Text.ElideRight; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(10); color: Theme.fgSurface }
                                Text { text: root.fmtMs(Number(hRow.modelData.lastPosMs || 0)); font.family: Theme.monoFont; font.pixelSize: Theme.fs(9); color: Theme.primary }
                            }
                            MouseArea { id: hMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.openVideo(String(hRow.modelData.path), Number(hRow.modelData.lastPosMs || 0)) }
                        }
                    }
                }
            }
        }
    }
}
