pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../m3"

// Wallpaper-layer (WlrLayer.Bottom) draggable & lockable interactive desktop widgets.
PanelWindow {
    id: root

    property var screenObj: null
    property string screenName: ""
    property var player: null

    signal openSettingsRequested(string page)
    signal openNotificationsRequested()

    property int activeDragCount: 0
    property int unlockedHoverCount: 0
    property bool taskInputFocused: false
    property bool _lyricsAcquired: false

    readonly property bool _wantWidgetLyrics: root.visible
        && ShellState.desktopWidgetsEnabled
        && ShellState.widgetShowMedia
        && ShellState.lyricsEnabled
        && MediaAudioState.hasPlayer

    function _syncLyricsAcq(): void {
        if (root._wantWidgetLyrics && !root._lyricsAcquired) {
            root._lyricsAcquired = true;
            MediaAudioState.acquireLyrics();
        } else if (!root._wantWidgetLyrics && root._lyricsAcquired) {
            root._lyricsAcquired = false;
            MediaAudioState.releaseLyrics();
        }
    }

    on_WantWidgetLyricsChanged: _syncLyricsAcq()
    Component.onCompleted: _syncLyricsAcq()
    Component.onDestruction: {
        if (root._lyricsAcquired) {
            root._lyricsAcquired = false;
            MediaAudioState.releaseLyrics();
        }
    }

    screen: root.screenObj
    visible: ShellState.desktopWidgetsEnabled && !Theme.isSimple
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-widgets"
    WlrLayershell.keyboardFocus: root.taskInputFocused ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    Item {
        id: emptyMask
        width: 0
        height: 0
    }

    mask: Region {
        Region { item: clockFrame.shown ? clockFrame : emptyMask }
        Region { item: mediaFrame.shown ? mediaFrame : emptyMask }
        Region { item: telemetryFrame.shown ? telemetryFrame : emptyMask }
        Region { item: weatherFrame.shown ? weatherFrame : emptyMask }
        Region { item: tasksFrame.shown ? tasksFrame : emptyMask }
        Region { item: editBanner.bannerShown ? editBanner : emptyMask }
    }

    SystemClock {
        id: wClock
        precision: ShellState.clockShowSeconds ? SystemClock.Seconds : SystemClock.Minutes
    }

    // --- Reusable Draggable Surface Container ---
    component WidgetFrame : Rectangle {
        id: frame

        property string widgetId: ""
        property string prefShowKey: ""
        property real defaultXPct: 0.04
        property real defaultYPct: 0.10
        property bool shown: false
        property bool framed: true

        default property alias innerData: innerBody.data

        property bool _dragging: false
        property real _pressGlobalX: 0
        property real _pressGlobalY: 0
        property real _origX: 0
        property real _origY: 0
        property real _dragX: 0
        property real _dragY: 0
        property bool _hoverReported: false

        readonly property var savedPos: (ShellState.widgetPositions && ShellState.widgetPositions[frame.widgetId])
            ? ShellState.widgetPositions[frame.widgetId]
            : null
        readonly property real pctX: frame.savedPos && typeof frame.savedPos.x === "number"
            ? Number(frame.savedPos.x)
            : frame.defaultXPct
        readonly property real pctY: frame.savedPos && typeof frame.savedPos.y === "number"
            ? Number(frame.savedPos.y)
            : frame.defaultYPct

        function clampX(val: real): real {
            const maxX = Math.max(16, (root.width > 0 ? root.width : 1280) - frame.width - 16);
            return Math.max(16, Math.min(maxX, Math.round(val)));
        }
        function clampY(val: real): real {
            const maxY = Math.max(48, (root.height > 0 ? root.height : 720) - frame.height - 20);
            return Math.max(48, Math.min(maxY, Math.round(val)));
        }

        readonly property real resolvedX: frame.clampX((root.width > 0 ? root.width : 1280) * frame.pctX)
        readonly property real resolvedY: frame.clampY((root.height > 0 ? root.height : 720) * frame.pctY)

        readonly property bool showEditChrome: frame.shown && !ShellState.widgetsLocked && (frameHover.hovered || frame._dragging)
        onShowEditChromeChanged: {
            if (frame.showEditChrome && !frame._hoverReported) {
                frame._hoverReported = true;
                root.unlockedHoverCount += 1;
            } else if (!frame.showEditChrome && frame._hoverReported) {
                frame._hoverReported = false;
                root.unlockedHoverCount = Math.max(0, root.unlockedHoverCount - 1);
            }
        }
        Component.onDestruction: {
            if (frame._hoverReported) {
                frame._hoverReported = false;
                root.unlockedHoverCount = Math.max(0, root.unlockedHoverCount - 1);
            }
            if (frame._dragging) {
                frame._dragging = false;
                root.activeDragCount = Math.max(0, root.activeDragCount - 1);
            }
        }

        opacity: frame.shown ? 1.0 : 0.0
        visible: opacity > 0.01
        scale: frame.shown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)
        x: frame._dragging ? frame._dragX : frame.resolvedX
        y: frame._dragging ? frame._dragY : frame.resolvedY
        radius: frame.framed ? Theme.r(26) : Theme.r(18)

        color: {
            if (!frame.framed)
                return frame.showEditChrome ? Theme.withAlpha(Theme.m3PanelBg, 0.35) : "transparent";
            const base = Theme.m3PanelBg;
            return Qt.rgba(base.r, base.g, base.b, Math.max(0.32, Math.min(1.0, ShellState.widgetsOpacity)));
        }
        border.width: frame.showEditChrome ? 1.5 : (frame.framed ? Theme.islandBorderWidth : 0)
        border.color: frame.showEditChrome ? Theme.m3Primary : Theme.islandBorder
        clip: true

        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.m3Springy } }
        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
        Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

        HoverHandler { id: frameHover }

        // Background drag layer (z: -1 so child controls remain 100% clickable)
        MouseArea {
            id: bgDragMouse
            anchors.fill: parent
            z: -1
            hoverEnabled: false
            cursorShape: (!ShellState.widgetsLocked || frame._dragging) ? Qt.OpenHandCursor : Qt.ArrowCursor

            onPressed: mouse => {
                if (ShellState.widgetsLocked && !(mouse.modifiers & Qt.AltModifier)) {
                    mouse.accepted = false;
                    return;
                }
                const gpt = mapToItem(root.contentItem, mouse.x, mouse.y);
                frame._pressGlobalX = gpt.x;
                frame._pressGlobalY = gpt.y;
                frame._origX = frame.x;
                frame._origY = frame.y;
                frame._dragX = frame.x;
                frame._dragY = frame.y;
                frame._dragging = true;
                root.activeDragCount += 1;
            }
            onPositionChanged: mouse => {
                if (!frame._dragging)
                    return;
                const gpt = mapToItem(root.contentItem, mouse.x, mouse.y);
                const snapX = Math.round((frame._origX + (gpt.x - frame._pressGlobalX)) / 16) * 16;
                const snapY = Math.round((frame._origY + (gpt.y - frame._pressGlobalY)) / 16) * 16;
                frame._dragX = frame.clampX(snapX);
                frame._dragY = frame.clampY(snapY);
            }
            onReleased: {
                if (!frame._dragging)
                    return;
                frame._dragging = false;
                root.activeDragCount = Math.max(0, root.activeDragCount - 1);
                const w = Math.max(1, root.width);
                const h = Math.max(1, root.height);
                ShellState.setWidgetPosition(frame.widgetId, frame._dragX / w, frame._dragY / h);
            }
            onCanceled: {
                if (frame._dragging) {
                    frame._dragging = false;
                    root.activeDragCount = Math.max(0, root.activeDragCount - 1);
                }
            }
        }

        // Glass sheen & Neon accent bar aligned to active Aurora visual mode
        Rectangle {
            anchors.fill: parent
            radius: frame.radius
            visible: frame.framed && Theme.showGlassSheen
            gradient: Gradient {
                GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.22) }
                GradientStop { position: 0.45; color: "transparent" }
            }
        }

        Rectangle {
            visible: frame.framed && Theme.showNeonAccentBar
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: 2
            width: Math.max(40, parent.width * 0.45)
            height: 2
            radius: 1
            color: Theme.m3Primary
            opacity: 0.8
        }

        Item {
            id: innerBody
            anchors.fill: parent
        }

        // Hover-only corner drag pill & hide button when unlocked
        Row {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: 8
            spacing: 4
            visible: frame.showEditChrome
            opacity: visible ? 1.0 : 0.0
            z: 20

            Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }

            Rectangle {
                implicitWidth: 22
                implicitHeight: 22
                radius: Theme.r(11)
                color: Theme.withAlpha(Theme.m3SurfaceHighest, 0.90)
                border.width: 1
                border.color: Theme.m3Line

                Text {
                    anchors.centerIn: parent
                    text: "󰆾"
                    font.family: Theme.iconFont
                    font.pixelSize: 11
                    color: Theme.m3InkDim
                }
            }

            Rectangle {
                visible: frame.prefShowKey.length > 0
                implicitWidth: 22
                implicitHeight: 22
                radius: Theme.r(11)
                scale: hideWgMouse.pressed ? 0.88 : 1.0
                color: hideWgMouse.containsMouse ? Theme.m3ErrorContainer : Theme.withAlpha(Theme.m3SurfaceHighest, 0.90)
                border.width: 1
                border.color: Theme.m3Line
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Text {
                    anchors.centerIn: parent
                    text: "󰅖"
                    font.family: Theme.iconFont
                    font.pixelSize: 11
                    color: hideWgMouse.containsMouse ? Theme.m3Error : Theme.m3InkDim
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                }

                MouseArea {
                    id: hideWgMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (frame.prefShowKey.length > 0)
                            ShellState.setPref(frame.prefShowKey, false);
                    }
                }
            }
        }
    }

    // ==================== 1. KINETIC CLOCK & DATE WIDGET ====================
    WidgetFrame {
        id: clockFrame
        widgetId: "clock"
        prefShowKey: "widgetShowClock"
        defaultXPct: 0.04
        defaultYPct: 0.10
        shown: ShellState.desktopWidgetsEnabled && ShellState.widgetShowClock
        framed: ShellState.widgetClockStyle !== "minimal"
        width: ShellState.widgetClockStyle === "editorial" ? 312 : (ShellState.widgetClockStyle === "minimal" ? 276 : 228)
        height: ShellState.widgetClockStyle === "editorial" ? 128 : (ShellState.widgetClockStyle === "minimal" ? 132 : 206)

        // Variant A: Stacked two-tone clock
        Item {
            anchors.fill: parent
            anchors.margins: 16
            visible: ShellState.widgetClockStyle === "stacked"

            RowLayout {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 6

                Rectangle {
                    implicitHeight: 20
                    implicitWidth: clkDayTxt.implicitWidth + 12
                    radius: Theme.r(10)
                    color: Theme.m3PrimaryContainer

                    Text {
                        id: clkDayTxt
                        anchors.centerIn: parent
                        text: Qt.formatDate(wClock.date, "dddd").toUpperCase()
                        font.family: Theme.monoFont
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        color: Theme.m3OnPrimaryContainer
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    visible: !ShellState.clock24h
                    implicitHeight: 20
                    implicitWidth: clkAmTxt.implicitWidth + 10
                    radius: Theme.r(10)
                    color: Theme.m3SecondaryContainer

                    Text {
                        id: clkAmTxt
                        anchors.centerIn: parent
                        text: Qt.formatTime(wClock.date, "AP")
                        font.family: Theme.monoFont
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        color: Theme.m3OnSecondaryContainer
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 4
                spacing: -14

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatTime(wClock.date, ShellState.clock24h ? "HH" : "hh")
                    font.family: Theme.monoFont
                    font.pixelSize: 64
                    font.weight: Font.Black
                    color: Theme.m3Ink
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatTime(wClock.date, "mm")
                    font.family: Theme.monoFont
                    font.pixelSize: 64
                    font.weight: Font.Black
                    color: Theme.m3Primary
                }
            }

            Text {
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                text: ShellState.formatDate(wClock.date) + (ShellState.clockShowSeconds ? (":" + Qt.formatTime(wClock.date, "ss")) : "")
                font.family: Theme.fontFamily
                font.pixelSize: 11
                font.weight: Font.Medium
                color: Theme.m3InkDim
            }
        }

        // Variant B: Editorial horizontal glass card
        RowLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 14
            visible: ShellState.widgetClockStyle === "editorial"

            Rectangle {
                Layout.fillHeight: true
                implicitWidth: 4
                radius: 2
                color: Theme.m3Primary
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 2

                Text {
                    text: Qt.formatTime(wClock.date, ShellState.clock24h ? (ShellState.clockShowSeconds ? "HH:mm:ss" : "HH:mm") : (ShellState.clockShowSeconds ? "hh:mm:ss" : "hh:mm"))
                    font.family: Theme.monoFont
                    font.pixelSize: 42
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: Qt.formatDate(wClock.date, "dddd · MMMM d") + (!ShellState.clock24h ? (" " + Qt.formatTime(wClock.date, "AP")) : "")
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: Theme.m3InkDim
                }
            }
        }

        // Variant C: Minimal pure typography
        Column {
            anchors.centerIn: parent
            spacing: 2
            visible: ShellState.widgetClockStyle === "minimal"

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: ShellState.formatTime(wClock.date)
                font.family: Theme.monoFont
                font.pixelSize: 58
                font.weight: Font.Black
                color: Theme.m3Ink
                style: Text.Outline
                styleColor: Qt.rgba(0, 0, 0, 0.35)
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Qt.formatDate(wClock.date, "dddd, d MMMM")
                font.family: Theme.fontFamily
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: Theme.m3Primary
                style: Text.Outline
                styleColor: Qt.rgba(0, 0, 0, 0.40)
            }
        }

        // Crisp 2px seconds progress hairline on framed clock styles
        Rectangle {
            visible: ShellState.widgetClockStyle !== "minimal" && ShellState.clockShowSeconds
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: 20
            anchors.rightMargin: 20
            anchors.bottomMargin: 6
            height: 2
            radius: 1
            color: Theme.m3Track

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                radius: 1
                width: Math.max(2, Math.round(parent.width * ((wClock.date.getSeconds() + 1) / 60.0)))
                color: Theme.m3Primary

                Behavior on width {
                    enabled: !Theme.reducedMotion
                    NumberAnimation { duration: Theme.animSlow; easing.type: Easing.OutCubic }
                }
            }
        }
    }

    // ==================== 2. SPINNING VINYL NOW-PLAYING WIDGET ====================
    WidgetFrame {
        id: mediaFrame
        widgetId: "media"
        prefShowKey: "widgetShowMedia"
        defaultXPct: 0.04
        defaultYPct: 0.56
        shown: ShellState.desktopWidgetsEnabled && ShellState.widgetShowMedia && (!ShellState.widgetMediaHideIdle || MediaAudioState.hasPlayer)
        width: 356
        height: 174

        readonly property var player: MediaAudioState.activePlayer
        readonly property bool isPlaying: MediaAudioState.isPlaying
        readonly property bool canSeek: MediaAudioState.hasPlayer && !!(player.canSeek && player.positionSupported && MediaAudioState.trackLength > 0)
        readonly property real progressRatio: MediaAudioState.trackLength > 0
            ? Math.max(0.0, Math.min(1.0, MediaAudioState.displayPosition / MediaAudioState.trackLength))
            : 0.0

        RowLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 14

            // Spinning grooved vinyl record + album label
            Item {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 112
                implicitHeight: 112

                // Ambient energy halo reactive to MediaAudioState.energy
                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width + Math.round(MediaAudioState.energy * 14)
                    height: width
                    radius: width / 2
                    color: Theme.withAlpha(Theme.m3Primary, MediaAudioState.isPlaying ? (0.14 + MediaAudioState.energy * 0.24) : 0.04)
                    Behavior on width { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast } }
                }

                Item {
                    id: vinylDisc
                    anchors.centerIn: parent
                    width: 104
                    height: 104

                    RotationAnimation on rotation {
                        from: 0
                        to: 360
                        duration: 14000
                        loops: Animation.Infinite
                        running: mediaFrame.shown && mediaFrame.isPlaying && ShellState.pillSpinArt && !Theme.reducedMotion
                    }

                    Canvas {
                        id: grooveCanvas
                        anchors.fill: parent
                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.reset();
                            const cx = width * 0.5;
                            const cy = height * 0.5;
                            const r = Math.min(cx, cy) - 1;

                            ctx.fillStyle = "#141518";
                            ctx.beginPath();
                            ctx.arc(cx, cy, r, 0, Math.PI * 2);
                            ctx.fill();

                            ctx.strokeStyle = "rgba(255,255,255,0.08)";
                            ctx.lineWidth = 1;
                            const rings = [0.88, 0.78, 0.68, 0.58];
                            for (let i = 0; i < rings.length; i++) {
                                ctx.beginPath();
                                ctx.arc(cx, cy, r * rings[i], 0, Math.PI * 2);
                                ctx.stroke();
                            }

                            ctx.strokeStyle = "rgba(255,255,255,0.14)";
                            ctx.beginPath();
                            ctx.arc(cx, cy, r * 0.83, -0.9, -0.15);
                            ctx.stroke();
                        }
                    }

                    M3ShapeImage {
                        anchors.centerIn: parent
                        width: 48
                        height: 48
                        kind: "circle"
                        source: MediaAudioState.artUrl
                        empty: Theme.m3PrimaryContainer
                        fallbackGlyph: "󰓇"
                        fallbackColor: Theme.m3OnPrimaryContainer
                        spinning: false
                    }

                    // Center spindle hole
                    Rectangle {
                        anchors.centerIn: parent
                        width: 10
                        height: 10
                        radius: 5
                        color: Theme.m3SurfaceLowest
                        border.width: 1.5
                        border.color: Theme.m3Outline
                    }
                }

                // Pivoting turntable tonearm (tracks playing state)
                Item {
                    id: vinylTonearm
                    x: 90
                    y: 6
                    width: 16
                    height: 70
                    z: 5

                    transform: Rotation {
                        origin.x: 8
                        origin.y: 7
                        angle: mediaFrame.isPlaying ? 18 : -6

                        Behavior on angle {
                            enabled: !Theme.reducedMotion
                            NumberAnimation { duration: 420; easing.type: Theme.m3Springy }
                        }
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 7
                        width: 2.5
                        height: 48
                        radius: 1.25
                        color: Theme.m3Outline
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 52
                        width: 6
                        height: 10
                        radius: 2
                        rotation: 16
                        color: mediaFrame.isPlaying ? Theme.m3Primary : Theme.m3Ink
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 0
                        width: 14
                        height: 14
                        radius: 7
                        color: Theme.m3SurfaceHighest
                        border.width: 1.5
                        border.color: Theme.m3Outline

                        Rectangle {
                            anchors.centerIn: parent
                            width: 4
                            height: 4
                            radius: 2
                            color: Theme.m3Primary
                        }
                    }
                }
            }

            // Track info, lyrics, spectrum & transport controls
            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        Layout.fillWidth: true
                        text: MediaAudioState.trackTitle.length > 0 ? MediaAudioState.trackTitle : "Nothing Playing"
                        elide: Text.ElideRight
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Bold
                        color: Theme.m3Ink
                    }

                    Rectangle {
                        visible: MediaAudioState.hasPlayer
                        implicitHeight: 18
                        implicitWidth: wgBadgeTxt.implicitWidth + 10
                        radius: Theme.r(9)
                        color: wgBadgeMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3PrimaryContainer
                        scale: wgBadgeMouse.pressed ? 0.92 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: wgBadgeTxt
                            anchors.centerIn: parent
                            text: mediaFrame.player ? String(mediaFrame.player.identity || "Media") : ""
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(8)
                            font.weight: Font.Bold
                            color: wgBadgeMouse.containsMouse ? Theme.m3Ink : Theme.m3OnPrimaryContainer
                        }

                        MouseArea {
                            id: wgBadgeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ShellState.cycleMprisPlayer()
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: (ShellState.lyricsEnabled && mediaFrame.isPlaying && MediaAudioState.currentLyricLine.length > 0)
                        ? ("♪ " + MediaAudioState.currentLyricLine)
                        : (MediaAudioState.trackArtist.length > 0 ? MediaAudioState.trackArtist : "Play music to spin the platter")
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: (ShellState.lyricsEnabled && mediaFrame.isPlaying && MediaAudioState.currentLyricLine.length > 0) ? Font.DemiBold : Font.Normal
                    color: (ShellState.lyricsEnabled && mediaFrame.isPlaying && MediaAudioState.currentLyricLine.length > 0) ? Theme.m3Primary : Theme.m3InkDim
                }

                AudioSpectrum {
                    Layout.fillWidth: true
                    implicitHeight: 16
                    barCount: 14
                    active: mediaFrame.shown && mediaFrame.isPlaying
                    playing: mediaFrame.isPlaying
                    visible: ShellState.audioSpectrumEnabled && mediaFrame.isPlaying && !Theme.reducedMotion
                }

                M3WavyLine {
                    Layout.fillWidth: true
                    implicitHeight: 14
                    value: mediaFrame.progressRatio
                    moving: mediaFrame.shown && mediaFrame.isPlaying
                    seekable: mediaFrame.canSeek
                    color: Theme.m3Primary
                    track: Theme.m3Track
                    onMoved: v => {
                        if (mediaFrame.canSeek) {
                            const sec = Math.max(0, Math.min(1, v)) * MediaAudioState.trackLength;
                            MediaAudioState.displayPosition = sec;
                            mediaFrame.player.seek(sec - Number(mediaFrame.player.position || 0));
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Item { Layout.fillWidth: true }

                    Rectangle {
                        implicitWidth: 28; implicitHeight: 28; radius: Theme.r(wgPrevMouse.pressed ? 9 : 14)
                        color: wgPrevMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                        scale: wgPrevMouse.pressed ? 0.90 : 1.0
                        opacity: (MediaAudioState.hasPlayer && mediaFrame.player.canGoPrevious) ? 1.0 : 0.42
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰒮"; font.family: Theme.iconFont; font.pixelSize: 13; color: Theme.m3Ink }
                        MouseArea { id: wgPrevMouse; anchors.fill: parent; hoverEnabled: true; enabled: MediaAudioState.hasPlayer && mediaFrame.player.canGoPrevious; cursorShape: Qt.PointingHandCursor; onClicked: mediaFrame.player.previous() }
                    }

                    Rectangle {
                        implicitWidth: 42; implicitHeight: 28; radius: Theme.r(wgPlayMouse.pressed ? 9 : (mediaFrame.isPlaying ? 10 : 14))
                        color: wgPlayMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary
                        scale: wgPlayMouse.pressed ? 0.92 : 1.0
                        opacity: (MediaAudioState.hasPlayer && mediaFrame.player.canTogglePlaying) ? 1.0 : 0.45
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Theme.m3Springy } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: mediaFrame.isPlaying ? "󰏤" : "󰐊"; font.family: Theme.iconFont; font.pixelSize: 15; color: Theme.m3OnPrimary }
                        MouseArea { id: wgPlayMouse; anchors.fill: parent; hoverEnabled: true; enabled: MediaAudioState.hasPlayer && mediaFrame.player.canTogglePlaying; cursorShape: Qt.PointingHandCursor; onClicked: mediaFrame.player.togglePlaying() }
                    }

                    Rectangle {
                        implicitWidth: 28; implicitHeight: 28; radius: Theme.r(wgNextMouse.pressed ? 9 : 14)
                        color: wgNextMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                        scale: wgNextMouse.pressed ? 0.90 : 1.0
                        opacity: (MediaAudioState.hasPlayer && mediaFrame.player.canGoNext) ? 1.0 : 0.42
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Text { anchors.centerIn: parent; text: "󰒭"; font.family: Theme.iconFont; font.pixelSize: 13; color: Theme.m3Ink }
                        MouseArea { id: wgNextMouse; anchors.fill: parent; hoverEnabled: true; enabled: MediaAudioState.hasPlayer && mediaFrame.player.canGoNext; cursorShape: Qt.PointingHandCursor; onClicked: mediaFrame.player.next() }
                    }

                    Item { Layout.fillWidth: true }
                }
            }
        }
    }

    // ==================== 3. TELEMETRY GAUGES WIDGET ====================
    WidgetFrame {
        id: telemetryFrame
        widgetId: "telemetry"
        prefShowKey: "widgetShowTelemetry"
        defaultXPct: 0.74
        defaultYPct: 0.10
        shown: ShellState.desktopWidgetsEnabled && ShellState.widgetShowTelemetry
        width: 292
        height: 196

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Text { text: "󰍛"; font.family: Theme.iconFont; font.pixelSize: 14; color: Theme.m3Primary }
                Text {
                    Layout.fillWidth: true
                    text: "System Telemetry"
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Rectangle {
                    implicitHeight: 20
                    implicitWidth: monLinkTxt.implicitWidth + 12
                    radius: Theme.r(10)
                    color: monLinkMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    scale: monLinkMouse.pressed ? 0.92 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: monLinkTxt
                        anchors.centerIn: parent
                        text: "Monitor 󰁔"
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                        color: Theme.m3Primary
                    }

                    MouseArea {
                        id: monLinkMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openSettingsRequested("monitor")
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                // CPU Wavy Ring
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Item {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 66
                        implicitHeight: 66

                        M3WavyArc {
                            anchors.fill: parent
                            value: Math.max(0.0, Math.min(1.0, SystemTelemetry.cpuPercent / 100.0))
                            moving: telemetryFrame.shown
                            color: SystemTelemetry.cpuPercent > 85 ? Theme.m3Error : Theme.m3Primary
                            track: Theme.m3Track
                            thick: 3.5
                        }

                        Text {
                            anchors.centerIn: parent
                            text: SystemTelemetry.cpuPercent + "%"
                            font.family: Theme.monoFont
                            font.pixelSize: 12
                            font.weight: Font.Bold
                            color: SystemTelemetry.cpuPercent > 85 ? Theme.m3Error : Theme.m3Ink
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: SystemTelemetry.cpuTempC > 0 ? ("CPU · " + SystemTelemetry.cpuTempC + "°C") : "CPU Load"
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                        color: Theme.m3InkDim
                    }
                }

                // RAM Wavy Ring
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    Item {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 66
                        implicitHeight: 66

                        M3WavyArc {
                            anchors.fill: parent
                            value: Math.max(0.0, Math.min(1.0, SystemTelemetry.memPercent / 100.0))
                            moving: telemetryFrame.shown
                            color: SystemTelemetry.memPercent > 85 ? Theme.warning : Theme.secondary
                            track: Theme.m3Track
                            thick: 3.5
                        }

                        Text {
                            anchors.centerIn: parent
                            text: SystemTelemetry.memPercent + "%"
                            font.family: Theme.monoFont
                            font.pixelSize: 12
                            font.weight: Font.Bold
                            color: SystemTelemetry.memPercent > 85 ? Theme.warning : Theme.m3Ink
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        }
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "RAM · " + SystemTelemetry.memUsedGb.toFixed(1) + "/" + SystemTelemetry.memTotalGb.toFixed(0) + "G"
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                        color: Theme.m3InkDim
                    }
                }
            }

            // Live CPU history mini sparkbar
            Row {
                id: histRow
                Layout.fillWidth: true
                Layout.preferredHeight: 22
                spacing: 2

                Repeater {
                    model: (SystemTelemetry.cpuHistory || []).slice(-18)

                    delegate: Item {
                        id: histCol
                        required property var modelData
                        width: Math.max(4, (histRow.width - 17 * 2) / 18)
                        height: 22

                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: Math.max(2, Math.round((Number(histCol.modelData) / 100.0) * 20))
                            radius: 1.5
                            color: Number(histCol.modelData) > 85 ? Theme.m3Error : Theme.m3Primary
                            opacity: 0.35 + (Number(histCol.modelData) / 100.0) * 0.65
                            Behavior on height { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animSlow; easing.type: Easing.OutCubic } }
                        }
                    }
                }
            }

            // Micro telemetry footer
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "󰋊 " + SystemTelemetry.diskLabel
                    font.family: Theme.monoFont
                    font.pixelSize: 9
                    color: Theme.m3InkDim
                }

                Text {
                    visible: SystemTelemetry.gpuTempC > 0
                    text: "󰢮 " + SystemTelemetry.gpuTempC + "°C"
                    font.family: Theme.monoFont
                    font.pixelSize: 9
                    color: Theme.m3InkDim
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: DeviceCaps.hasBattery
                    text: DeviceCaps.batteryIcon + " " + DeviceCaps.batteryPercent + "%"
                    font.family: Theme.monoFont
                    font.pixelSize: 9
                    font.weight: Font.Bold
                    color: DeviceCaps.batteryLow ? Theme.error : Theme.m3Ink
                }

                Text {
                    visible: !DeviceCaps.hasBattery
                    text: "↓" + SystemTelemetry.netDown
                    font.family: Theme.monoFont
                    font.pixelSize: 9
                    color: Theme.m3InkDim
                }
            }
        }
    }

    // ==================== 4. AMBIENT WEATHER WIDGET ====================
    WidgetFrame {
        id: weatherFrame
        widgetId: "weather"
        prefShowKey: "widgetShowWeather"
        defaultXPct: 0.44
        defaultYPct: 0.10
        shown: ShellState.desktopWidgetsEnabled && ShellState.widgetShowWeather
        width: 288
        height: 150

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            // Opt-in helper state when weatherEnabled is off
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: !ShellState.weatherEnabled
                spacing: 6

                Item { Layout.fillHeight: true }
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: "󰖐  Weather Lookup Disabled"
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }
                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "Weather fetching is opt-in (wttr.in, cached 30m)."
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    color: Theme.m3InkDim
                }
                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    implicitHeight: 26
                    implicitWidth: enWxTxt.implicitWidth + 20
                    radius: Theme.r(13)
                    color: enWxMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary
                    scale: enWxMouse.pressed ? 0.94 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: enWxTxt
                        anchors.centerIn: parent
                        text: "Enable Weather"
                        font.family: Theme.fontFamily
                        font.pixelSize: 10
                        font.weight: Font.Bold
                        color: Theme.m3OnPrimary
                    }

                    MouseArea {
                        id: enWxMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.setPref("weatherEnabled", true)
                    }
                }
                Item { Layout.fillHeight: true }
            }

            // Active live weather view
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: ShellState.weatherEnabled
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: ShellState.weatherIcon
                        font.family: Theme.iconFont
                        font.pixelSize: 32
                        color: Theme.m3Primary
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        RowLayout {
                            spacing: 6
                            Text {
                                text: ShellState.weatherAvailable ? ShellState.weatherTemp : (ShellState.weatherLoading ? "Loading…" : "Offline")
                                font.family: Theme.monoFont
                                font.pixelSize: 20
                                font.weight: Font.Bold
                                color: Theme.m3Ink
                            }
                            Text {
                                visible: ShellState.weatherAvailable && ShellState.weatherCondition.length > 0
                                text: ShellState.weatherCondition
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                                font.family: Theme.fontFamily
                                font.pixelSize: 10
                                color: Theme.m3InkDim
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: ShellState.weatherAvailable
                                ? (ShellState.weatherCity + " · Feels " + ShellState.weatherFeelsLike)
                                : "Tap refresh to fetch forecast"
                            font.family: Theme.fontFamily
                            font.pixelSize: 10
                            color: Theme.m3InkDim
                        }
                    }

                    Rectangle {
                        implicitWidth: 26
                        implicitHeight: 26
                        radius: Theme.r(13)
                        color: wxRefMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                        scale: wxRefMouse.pressed ? 0.90 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                        Text {
                            id: wxRefIcon
                            anchors.centerIn: parent
                            text: ShellState.weatherLoading ? "󰑓" : "󰑐"
                            font.family: Theme.iconFont
                            font.pixelSize: 13
                            color: Theme.m3Primary

                            RotationAnimator on rotation {
                                from: 0
                                to: 360
                                duration: 1000
                                loops: Animation.Infinite
                                running: ShellState.weatherLoading && weatherFrame.shown && !Theme.reducedMotion
                                onRunningChanged: {
                                    if (!running)
                                        wxRefIcon.rotation = 0;
                                }
                            }
                        }

                        MouseArea {
                            id: wxRefMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ShellState.refreshWeather(true)
                        }
                    }
                }

                // 3-day mini forecast strip
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    visible: (ShellState.weatherForecast || []).length > 0

                    Repeater {
                        model: (ShellState.weatherForecast || []).slice(0, 3)

                        delegate: Rectangle {
                            id: wxDayPill
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 42
                            radius: Theme.r(12)
                            color: Theme.m3SurfaceC

                            Column {
                                anchors.centerIn: parent
                                spacing: 1
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: String(wxDayPill.modelData.day || "")
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 9
                                    color: Theme.m3InkDim
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: String(wxDayPill.modelData.icon || "󰖐") + " " + String(wxDayPill.modelData.max || "")
                                    font.family: Theme.monoFont
                                    font.pixelSize: 10
                                    font.weight: Font.Bold
                                    color: Theme.m3Ink
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ==================== 5. PINNED QUICK TASKS STICKY NOTE ====================
    WidgetFrame {
        id: tasksFrame
        widgetId: "tasks"
        prefShowKey: "widgetShowTasks"
        defaultXPct: 0.74
        defaultYPct: 0.46
        shown: ShellState.desktopWidgetsEnabled && ShellState.widgetShowTasks
        width: 292
        height: 244

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Text { text: "󰄲"; font.family: Theme.iconFont; font.pixelSize: 14; color: Theme.m3Primary }
                Text {
                    Layout.fillWidth: true
                    text: "Quick Tasks"
                    font.family: Theme.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.Bold
                    color: Theme.m3Ink
                }

                Rectangle {
                    implicitHeight: 18
                    implicitWidth: tCntTxt.implicitWidth + 10
                    radius: Theme.r(9)
                    color: Theme.m3PrimaryContainer

                    Text {
                        id: tCntTxt
                        anchors.centerIn: parent
                        text: ShellState.scratchDoneCount + "/" + (ShellState.scratchTasks || []).length
                        font.family: Theme.monoFont
                        font.pixelSize: 9
                        font.weight: Font.Bold
                        color: Theme.m3OnPrimaryContainer
                    }
                }

                Rectangle {
                    visible: ShellState.scratchDoneCount > 0
                    implicitHeight: 18
                    implicitWidth: pruneTxt.implicitWidth + 10
                    radius: Theme.r(9)
                    color: pruneMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    scale: pruneMouse.pressed ? 0.92 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: pruneTxt
                        anchors.centerIn: parent
                        text: "Prune"
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        color: Theme.m3InkDim
                    }

                    MouseArea {
                        id: pruneMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.clearDoneScratchTasks()
                    }
                }

                Rectangle {
                    implicitHeight: 18
                    implicitWidth: hubOpenTxt.implicitWidth + 10
                    radius: Theme.r(9)
                    color: hubOpenMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                    scale: hubOpenMouse.pressed ? 0.92 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    Text {
                        id: hubOpenTxt
                        anchors.centerIn: parent
                        text: "Hub"
                        font.family: Theme.fontFamily
                        font.pixelSize: 9
                        color: Theme.m3Primary
                    }

                    MouseArea {
                        id: hubOpenMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openNotificationsRequested()
                    }
                }
            }

            ListView {
                id: widgetTaskList
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 4
                model: ShellState.scratchTasks

                delegate: Rectangle {
                    id: wTaskRow
                    required property var modelData
                    width: widgetTaskList.width
                    height: 28
                    radius: Theme.r(9)
                    color: wTaskMouse.containsMouse ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                    scale: wTaskMouse.pressed ? 0.98 : 1.0
                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 6
                        spacing: 8

                        Text {
                            text: wTaskRow.modelData.done ? "󰄲" : "󰄱"
                            font.family: Theme.iconFont
                            font.pixelSize: 13
                            color: wTaskRow.modelData.done ? Theme.m3Primary : Theme.m3InkDim
                        }

                        Text {
                            Layout.fillWidth: true
                            text: String(wTaskRow.modelData.text || "")
                            elide: Text.ElideRight
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            font.strikeout: !!wTaskRow.modelData.done
                            color: wTaskRow.modelData.done ? Theme.m3InkDim : Theme.m3Ink
                        }

                        Rectangle {
                            visible: wTaskMouse.containsMouse || wTaskDelMouse.containsMouse
                            implicitWidth: 20
                            implicitHeight: 20
                            radius: Theme.r(6)
                            color: wTaskDelMouse.containsMouse ? Theme.m3ErrorContainer : "transparent"
                            scale: wTaskDelMouse.pressed ? 0.88 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: Theme.iconFont
                                font.pixelSize: 10
                                color: wTaskDelMouse.containsMouse ? Theme.m3Error : Theme.m3InkDim
                            }

                            MouseArea {
                                id: wTaskDelMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ShellState.deleteScratchTask(wTaskRow.modelData.lineIdx)
                            }
                        }
                    }

                    MouseArea {
                        id: wTaskMouse
                        anchors.fill: parent
                        anchors.rightMargin: 24
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ShellState.toggleScratchTask(wTaskRow.modelData.lineIdx)
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: widgetTaskList.count === 0
                    text: "No tasks yet, add one below"
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    color: Theme.m3InkDim
                }
            }

            // Inline + Add task input
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 30
                radius: Theme.r(12)
                color: Theme.m3SurfaceLowest
                border.width: 1
                border.color: wgTaskInput.activeFocus ? Theme.m3Primary : Theme.m3Line

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 6
                    spacing: 6

                    Text { text: "󰐕"; font.family: Theme.iconFont; font.pixelSize: 12; color: Theme.m3Primary }

                    TextInput {
                        id: wgTaskInput
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        color: Theme.m3Ink
                        selectionColor: Theme.m3Primary
                        font.family: Theme.fontFamily
                        font.pixelSize: 11
                        clip: true

                        onActiveFocusChanged: root.taskInputFocused = wgTaskInput.activeFocus
                        Keys.onEscapePressed: wgTaskInput.focus = false
                        Keys.onReturnPressed: {
                            if (text.trim().length > 0) {
                                ShellState.addScratchTask(text);
                                text = "";
                            }
                        }

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            visible: wgTaskInput.text.length === 0 && !wgTaskInput.activeFocus
                            text: "Add quick task…"
                            font.family: Theme.fontFamily
                            font.pixelSize: 11
                            color: Theme.m3InkDim
                        }
                    }
                }
            }
        }
    }

    // --- Floating Edit Bar while dragging or hovering unlocked widgets ---
    Rectangle {
        id: editBanner
        readonly property bool bannerShown: ShellState.desktopWidgetsEnabled && !ShellState.widgetsLocked && (root.activeDragCount > 0 || root.unlockedHoverCount > 0)
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottomMargin: ShellState.dockEnabled ? 86 : 20
        opacity: editBanner.bannerShown ? 1.0 : 0.0
        visible: opacity > 0.01
        implicitWidth: editRow.implicitWidth + 22
        implicitHeight: 36
        radius: Theme.r(18)
        color: Theme.m3PanelBg
        border.width: 1
        border.color: Theme.m3Primary
        z: 50

        transform: Translate {
            y: (editBanner.bannerShown || Theme.reducedMotion) ? 0 : 12
            Behavior on y { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animNormal; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

        RowLayout {
            id: editRow
            anchors.centerIn: parent
            spacing: 10

            Text {
                text: root.activeDragCount > 0 ? "󰆾 Snapping to 16px grid" : "󰆾 Drag widgets or Alt+Drag anywhere"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                font.weight: Font.DemiBold
                color: Theme.m3Ink
            }

            Rectangle {
                implicitHeight: 24
                implicitWidth: rstLayTxt.implicitWidth + 14
                radius: Theme.r(12)
                color: rstLayMouse.containsMouse ? Theme.m3SurfaceHighest : Theme.m3SurfaceC
                scale: rstLayMouse.pressed ? 0.92 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Text {
                    id: rstLayTxt
                    anchors.centerIn: parent
                    text: "Reset Layout"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    color: Theme.m3Ink
                }

                MouseArea {
                    id: rstLayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ShellState.resetWidgetPositions()
                }
            }

            Rectangle {
                implicitHeight: 24
                implicitWidth: lockLayTxt.implicitWidth + 14
                radius: Theme.r(12)
                color: lockLayMouse.containsMouse ? Qt.lighter(Theme.m3Primary, 1.08) : Theme.m3Primary
                scale: lockLayMouse.pressed ? 0.92 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                Text {
                    id: lockLayTxt
                    anchors.centerIn: parent
                    text: "󰌾 Lock"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: Theme.m3OnPrimary
                }

                MouseArea {
                    id: lockLayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ShellState.setPref("widgetsLocked", true)
                }
            }
        }
    }
}
