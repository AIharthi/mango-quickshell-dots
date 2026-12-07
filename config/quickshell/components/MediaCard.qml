pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Mpris
import Quickshell.Widgets
import ".."
import "../m3"

// Material 3 Expressive media card modeled on DarkShadowShell ControlCenter & DynIsland.
ClippingRectangle {
    id: root

    property var player: null
    property bool active: false
    property real displayPosition: 0
    property bool _lyricsAcquired: false

    readonly property bool _wantLyrics: root.active && root.visible && root.hasPlayer && ShellState.lyricsEnabled

    function _syncLyricsAcq(): void {
        if (root._wantLyrics && !root._lyricsAcquired) {
            root._lyricsAcquired = true;
            MediaAudioState.acquireLyrics();
        } else if (!root._wantLyrics && root._lyricsAcquired) {
            root._lyricsAcquired = false;
            MediaAudioState.releaseLyrics();
        }
    }

    on_WantLyricsChanged: _syncLyricsAcq()
    Component.onCompleted: _syncLyricsAcq()
    Component.onDestruction: {
        if (root._lyricsAcquired) {
            root._lyricsAcquired = false;
            MediaAudioState.releaseLyrics();
        }
    }

    signal seekingChanged(bool seeking)

    readonly property bool hasPlayer: root.player !== null
    readonly property bool isPlaying: root.player !== null && root.player.isPlaying
    readonly property real trackLength: (root.player && root.player.length > 0) ? root.player.length : 0
    readonly property string artUrl: (root.player && root.player.trackArtUrl) ? root.player.trackArtUrl : ""
    readonly property bool wideArt: root.width >= 360
    readonly property bool canSeek: root.hasPlayer && !!(root.player.canSeek && root.player.positionSupported && root.trackLength > 0)
    readonly property int playerCount: {
        const vals = Mpris.players.values;
        if (!vals) return 0;
        let c = 0;
        for (let i = 0; i < vals.length; i++) {
            const p = vals[i];
            if (p && (p.isPlaying || (p.trackTitle && p.trackTitle.length > 0) || p.identity))
                c++;
        }
        return c;
    }
    readonly property int currentPlayerIndex: {
        const vals = Mpris.players.values;
        if (!vals || !root.player) return 1;
        let idx = 0;
        for (let i = 0; i < vals.length; i++) {
            const p = vals[i];
            if (p && (p.isPlaying || (p.trackTitle && p.trackTitle.length > 0) || p.identity)) {
                idx++;
                if (p === root.player)
                    return idx;
            }
        }
        return 1;
    }
    readonly property bool canShuffle: root.hasPlayer && !!root.player.shuffleSupported
    readonly property bool isShuffle: root.canShuffle && !!root.player.shuffle
    readonly property bool canLoop: root.hasPlayer && !!root.player.loopSupported
    readonly property var loopState: root.canLoop ? root.player.loopState : MprisLoopState.None
    readonly property bool isLoopActive: root.canLoop && root.loopState !== MprisLoopState.None
    readonly property real progressRatio: (root.trackLength > 0)
        ? Math.max(0.0, Math.min(1.0, root.displayPosition / root.trackLength))
        : 0.0

    function formatTime(secs: real): string {
        if (!secs || secs < 0 || isNaN(secs))
            return "0:00";
        const total = Math.floor(secs);
        const m = Math.floor(total / 60);
        const s = total % 60;
        return m + ":" + (s < 10 ? "0" + s : s);
    }

    function seekToRatio(ratio: real): void {
        if (!root.canSeek)
            return;
        const clamped = Math.max(0.0, Math.min(1.0, ratio));
        const targetSec = clamped * root.trackLength;
        root.displayPosition = targetSec;
        const delta = targetSec - (root.player.position || 0);
        root.player.seek(delta);
    }

    function seekRelative(deltaSec: real): void {
        if (!root.canSeek)
            return;
        const targetSec = Math.max(0, Math.min(root.trackLength, root.displayPosition + deltaSec));
        root.displayPosition = targetSec;
        root.player.seek(targetSec - (root.player.position || 0));
    }

    onPlayerChanged: {
        root.displayPosition = (root.player && root.player.position >= 0) ? root.player.position : 0;
    }

    Connections {
        target: root.player
        ignoreUnknownSignals: true
        function onPositionChanged(): void {
            if (!wavyProgress.isDragging && root.player)
                root.displayPosition = root.player.position;
        }
        function onPostTrackChanged(): void {
            if (root.player)
                root.displayPosition = root.player.position || 0;
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.active && root.isPlaying && !wavyProgress.isDragging
        onTriggered: {
            if (!root.player)
                return;
            if (root.player.position >= 0 && Math.abs(root.player.position - root.displayPosition) > 2.5) {
                root.displayPosition = root.player.position;
            } else if (root.trackLength > 0) {
                root.displayPosition = Math.min(root.trackLength, root.displayPosition + 1);
            } else {
                root.displayPosition += 1;
            }
        }
    }

    radius: Theme.r(28)
    implicitHeight: Math.max(154, mediaRow.implicitHeight + 24)
    color: Theme.m3SurfaceC
    border.width: 1
    border.color: Theme.m3Line
    contentUnderBorder: false
    contentInsideBorder: true

    // Soft ambient art glow
    Image {
        anchors.fill: parent
        source: root.artUrl
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: false
        sourceSize: Qt.size(64, 64)
        opacity: (root.artUrl.length > 0 && status === Image.Ready && !Theme.isSimple && !Theme.isRetro) ? 0.12 : 0.0
        visible: opacity > 0.01
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animSlow } }
    }

    // Subtle ambient live spectrum ribbon along card base
    AudioSpectrum {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 18
        anchors.rightMargin: 18
        anchors.bottomMargin: 4
        height: 22
        active: root.active && root.isPlaying
        playing: root.isPlaying
        barCount: ShellState.audioSpectrumBars
        visible: ShellState.audioSpectrumEnabled && root.isPlaying && !Theme.reducedMotion && !Theme.isSimple
        opacity: 0.24
    }

    RowLayout {
        id: mediaRow
        anchors.fill: parent
        anchors.margins: 12
        spacing: 14

        // Left: Cookie-shaped album art inside wavy circular progress ring (click to raise player)
        Item {
            id: artFrame
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: root.wideArt ? 116 : 86
            implicitHeight: root.wideArt ? 116 : 86
            scale: artMouse.pressed ? 0.94 : (artMouse.containsMouse && root.hasPlayer && root.player.canRaise ? 1.04 : 1.0)
            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

            M3WavyArc {
                anchors.fill: parent
                value: root.hasPlayer ? root.progressRatio : 0.0
                moving: root.active && root.isPlaying
                color: Theme.m3Primary
                track: Theme.m3Track
            }

            M3ShapeImage {
                anchors.centerIn: parent
                width: root.wideArt ? 88 : 64
                height: root.wideArt ? 88 : 64
                kind: Theme.isSimple ? "square" : "cookie"
                source: root.artUrl
                empty: Theme.m3PrimaryContainer
                fallbackGlyph: "󰓇"
                fallbackColor: Theme.m3OnPrimaryContainer
                spinning: root.active && root.isPlaying && ShellState.pillSpinArt
                spinDurationMs: 24000
            }

            MouseArea {
                id: artMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: root.hasPlayer && !!root.player.canRaise
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                    if (root.player && root.player.canRaise)
                        root.player.raise();
                }
            }
        }

        // Right: Track info + M3WavyLine + 5 morphing M3 transport buttons
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    Layout.fillWidth: true
                    text: (root.player && root.player.trackTitle)
                        ? root.player.trackTitle
                        : "Nothing Playing"
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    font.weight: Font.DemiBold
                    color: Theme.m3Ink
                }

                Rectangle {
                    visible: root.hasPlayer
                    implicitHeight: 20
                    implicitWidth: badgeText.implicitWidth + 12
                    radius: Theme.r(playerSwitchMouse.pressed ? 7 : 10)
                    color: (root.playerCount > 1 && playerSwitchMouse.containsMouse)
                        ? Theme.m3SecondaryContainer
                        : (root.isPlaying ? Theme.m3PrimaryContainer : Theme.m3SurfaceHigh)
                    scale: (root.playerCount > 1 && playerSwitchMouse.pressed) ? 0.94 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: badgeText
                        anchors.centerIn: parent
                        text: {
                            if (!root.hasPlayer) return "";
                            const name = root.player.identity || "Media";
                            return root.playerCount > 1
                                ? (name + " · " + root.currentPlayerIndex + "/" + root.playerCount + " 󰅀")
                                : name;
                        }
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(9)
                        font.weight: Font.Bold
                        color: root.isPlaying ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                    }

                    MouseArea {
                        id: playerSwitchMouse
                        anchors.fill: parent
                        enabled: root.playerCount > 1
                        hoverEnabled: root.playerCount > 1
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: ShellState.cycleMprisPlayer()
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                text: {
                    if (!root.player)
                        return "Open Spotify or any MPRIS player";
                    const artist = root.player.trackArtist || "";
                    const album = root.player.trackAlbum || "";
                    if (artist && album)
                        return artist + "  ·  " + album;
                    return artist || album || "Ready";
                }
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                color: Theme.m3InkDim
            }

            // Compact Synced Lyric Line (click to jump to next line or open lyrics context)
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                visible: ShellState.lyricsEnabled && root.hasPlayer && MediaAudioState.currentLyricLine.length > 0

                Text {
                    text: MediaAudioState.lyricsSynced ? "󰝚" : "󰎇"
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.fs(10)
                    color: Theme.m3Primary
                }

                Text {
                    id: cardLyricText
                    Layout.fillWidth: true
                    text: MediaAudioState.currentLyricLine
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.DemiBold
                    color: Theme.m3Primary

                    onTextChanged: {
                        if (!Theme.reducedMotion && visible)
                            cardLyricPulse.restart();
                        else
                            opacity = 1.0;
                    }

                    NumberAnimation {
                        id: cardLyricPulse
                        target: cardLyricText
                        property: "opacity"
                        from: 0.45
                        to: 1.0
                        duration: Theme.animNormal
                        easing.type: Easing.OutCubic
                    }
                }
            }

            M3WavyLine {
                id: wavyProgress
                Layout.fillWidth: true
                Layout.topMargin: 2
                implicitHeight: 20
                value: root.progressRatio
                moving: root.active && root.isPlaying
                seekable: root.canSeek
                color: Theme.m3Primary
                track: Theme.m3Track
                onMoved: v => root.seekToRatio(v)
                onDraggingChanged: active => root.seekingChanged(active)
            }

            RowLayout {
                Layout.fillWidth: true
                visible: root.trackLength > 0

                Text {
                    text: root.formatTime(root.displayPosition)
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    color: Theme.m3InkDim
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: root.formatTime(root.trackLength)
                    font.family: Theme.monoFont
                    font.pixelSize: Theme.fs(10)
                    color: Theme.m3InkDim
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 2
                spacing: 5

                // Optional Shuffle button
                Rectangle {
                    visible: root.canShuffle && root.width >= 320
                    implicitWidth: 26
                    implicitHeight: 26
                    radius: Theme.r(shufMouse.pressed ? 8 : 13)
                    color: root.isShuffle
                        ? Theme.m3PrimaryContainer
                        : (shufMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                    scale: shufMouse.pressed ? 0.90 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰒟"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(12)
                        color: root.isShuffle ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                    }

                    MouseArea {
                        id: shufMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.player && root.player.shuffleSupported)
                                root.player.shuffle = !root.player.shuffle;
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Repeater {
                    model: [
                        { id: "prev",   icon: "󰒮", big: false, extra: false },
                        { id: "back",   icon: "󰓕", big: false, extra: true  },
                        { id: "toggle", icon: "",  big: true,  extra: false },
                        { id: "fwd",    icon: "󰓗", big: false, extra: true  },
                        { id: "next",   icon: "󰒭", big: false, extra: false }
                    ]

                    delegate: Rectangle {
                        id: tBtn
                        required property var modelData
                        readonly property bool isBig: tBtn.modelData.big
                        readonly property bool isEnabled: {
                            if (!root.hasPlayer) return false;
                            if (tBtn.modelData.id === "prev") return root.player.canGoPrevious;
                            if (tBtn.modelData.id === "next") return root.player.canGoNext;
                            if (tBtn.modelData.id === "toggle") return root.player.canTogglePlaying;
                            return root.canSeek;
                        }

                        visible: !tBtn.modelData.extra || root.width >= 300
                        implicitWidth: tBtn.isBig ? 52 : 34
                        implicitHeight: 36
                        radius: Theme.isSimple ? 0 : Theme.r(tMouse.pressed ? 11 : (tBtn.isBig && root.isPlaying ? 14 : 18))
                        color: tBtn.isBig
                            ? Theme.m3Primary
                            : (tMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceHigh)
                        opacity: tBtn.isEnabled ? 1.0 : 0.42
                        scale: tMouse.pressed ? 0.92 : 1.0

                        Behavior on radius {
                            enabled: !Theme.reducedMotion
                            NumberAnimation { duration: Theme.animSlow; easing.type: Theme.m3Springy; easing.overshoot: 1.5 }
                        }
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

                        Text {
                            anchors.centerIn: parent
                            text: tBtn.isBig ? (root.isPlaying ? "󰏤" : "󰐊") : tBtn.modelData.icon
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(tBtn.isBig ? 18 : 14)
                            color: tBtn.isBig ? Theme.m3OnPrimary : Theme.m3Ink
                        }

                        MouseArea {
                            id: tMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: tBtn.isEnabled
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                const act = tBtn.modelData.id;
                                if (act === "toggle") root.player.togglePlaying();
                                else if (act === "prev") root.player.previous();
                                else if (act === "next") root.player.next();
                                else if (act === "back") root.seekRelative(-10);
                                else if (act === "fwd") root.seekRelative(10);
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                // Optional Loop button
                Rectangle {
                    visible: root.canLoop && root.width >= 320
                    implicitWidth: 26
                    implicitHeight: 26
                    radius: Theme.r(loopMouse.pressed ? 8 : 13)
                    color: root.isLoopActive
                        ? Theme.m3PrimaryContainer
                        : (loopMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                    scale: loopMouse.pressed ? 0.90 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        anchors.centerIn: parent
                        text: root.loopState === MprisLoopState.Track ? "󰑘" : "󰑖"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(12)
                        color: root.isLoopActive ? Theme.m3OnPrimaryContainer : Theme.m3InkDim
                    }

                    MouseArea {
                        id: loopMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.player && root.player.loopSupported) {
                                if (root.player.loopState === MprisLoopState.None)
                                    root.player.loopState = MprisLoopState.Playlist;
                                else if (root.player.loopState === MprisLoopState.Playlist)
                                    root.player.loopState = MprisLoopState.Track;
                                else
                                    root.player.loopState = MprisLoopState.None;
                            }
                        }
                    }
                }
            }
        }
    }
}
