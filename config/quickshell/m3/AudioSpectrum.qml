pragma ComponentBehavior: Bound
import QtQuick
import ".."

// Lightweight GPU-composited audio spectrum visualizer driven by MediaAudioState.
Item {
    id: root

    property bool active: true
    property int barCount: ShellState.audioSpectrumBars
    property string style: ShellState.audioSpectrumStyle   // "bars" | "mirror" | "dots"
    property color barColor: Theme.m3Primary
    property color secondaryColor: Theme.secondary
    property real minHeight: 3
    property bool compact: false
    property bool playing: MediaAudioState.isPlaying
    property real barRadius: 2
    property int barSpacing: compact ? 2 : 3

    property bool _acquired: false
    property real _fallbackPhase: 0.0

    readonly property bool shouldStream: root.active
        && root.visible
        && root.playing
        && ShellState.audioSpectrumEnabled
        && !Theme.reducedMotion
        && !Theme.isSimple

    function _syncAcquisition(): void {
        if (root.shouldStream && !root._acquired) {
            root._acquired = true;
            MediaAudioState.acquireSpectrum();
        } else if (!root.shouldStream && root._acquired) {
            root._acquired = false;
            MediaAudioState.releaseSpectrum();
        }
    }

    onShouldStreamChanged: _syncAcquisition()
    Component.onCompleted: _syncAcquisition()
    Component.onDestruction: {
        if (root._acquired) {
            root._acquired = false;
            MediaAudioState.releaseSpectrum();
        }
    }

    // Gentle organic motion if live monitor capture is unavailable in the host audio stack
    Timer {
        interval: 60
        repeat: true
        running: root.shouldStream && !MediaAudioState.liveStreamActive
        onTriggered: root._fallbackPhase = (root._fallbackPhase + 0.24) % (Math.PI * 20)
    }

    readonly property int effectiveBars: Math.max(3, Math.min(28, root.barCount))
    readonly property real maxBarH: Math.max(root.minHeight + 2, root.height)

    function levelForIndex(idx: int): real {
        if (!root.playing || Theme.reducedMotion)
            return 0.0;
        const src = MediaAudioState.bars || [];
        if (MediaAudioState.liveStreamActive && src.length > 0) {
            const pos = (idx + 0.5) / root.effectiveBars * src.length;
            const lo = Math.max(0, Math.min(src.length - 1, Math.floor(pos)));
            const hi = Math.max(0, Math.min(src.length - 1, lo + 1));
            const frac = pos - Math.floor(pos);
            const v = Number(src[lo] || 0) * (1.0 - frac) + Number(src[hi] || 0) * frac;
            return Math.max(0.0, Math.min(1.0, v));
        }
        const ph = root._fallbackPhase;
        const normIdx = (idx + 1) / (root.effectiveBars + 1);
        const envelope = Math.sin(Math.PI * normIdx);
        const wave = 0.5 + 0.35 * Math.sin(ph * 1.4 + idx * 0.72) + 0.15 * Math.cos(ph * 2.1 - idx * 1.15);
        return Math.max(0.08, Math.min(0.92, wave * (0.45 + 0.55 * envelope)));
    }

    implicitWidth: root.compact ? (root.effectiveBars * (2 + root.barSpacing)) : 180
    implicitHeight: root.compact ? 14 : 26

    Row {
        id: barRow
        anchors.fill: parent
        spacing: root.barSpacing

        Repeater {
            model: root.effectiveBars

            delegate: Item {
                id: slot
                required property int index

                readonly property real level: root.levelForIndex(slot.index)
                readonly property real barH: Math.max(root.minHeight, Math.min(root.maxBarH, root.minHeight + level * (root.maxBarH - root.minHeight)))
                readonly property real ratio: root.effectiveBars > 1 ? (slot.index / (root.effectiveBars - 1)) : 0.0
                readonly property color tintColor: Qt.tint(root.barColor, Qt.rgba(root.secondaryColor.r, root.secondaryColor.g, root.secondaryColor.b, slot.ratio * 0.55))

                width: Math.max(2, (barRow.width - Math.max(0, root.effectiveBars - 1) * barRow.spacing) / root.effectiveBars)
                height: barRow.height

                // Standard / Mirror bar rectangle
                Rectangle {
                    id: solidBar
                    visible: root.style !== "dots"
                    width: parent.width
                    height: slot.barH
                    radius: Math.min(root.barRadius, width / 2)
                    y: root.style === "mirror" ? Math.round((parent.height - height) * 0.5) : (parent.height - height)
                    color: slot.tintColor
                    opacity: root.playing ? (0.48 + slot.level * 0.52) : 0.28

                    Behavior on height {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { duration: 65; easing.type: Easing.OutQuad }
                    }
                    Behavior on y {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { duration: 65; easing.type: Easing.OutQuad }
                    }
                }

                // Segmented dot stack ("dots" mode)
                Column {
                    id: dotCol
                    visible: root.style === "dots"
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 2

                    readonly property int dotCount: Math.max(2, Math.min(6, Math.floor(barRow.height / 5)))
                    readonly property int litDots: root.playing ? Math.max(1, Math.round(slot.level * dotCount)) : 1

                    Repeater {
                        model: dotCol.dotCount

                        delegate: Rectangle {
                            id: dotCell
                            required property int index
                            readonly property int revIdx: dotCol.dotCount - 1 - dotCell.index
                            readonly property bool lit: root.playing && revIdx < dotCol.litDots

                            width: Math.max(3, Math.min(6, slot.width))
                            height: width
                            radius: width / 2
                            color: slot.tintColor
                            opacity: dotCell.lit ? (0.55 + slot.level * 0.45) : 0.16

                            Behavior on opacity {
                                enabled: !Theme.reducedMotion
                                NumberAnimation { duration: 70 }
                            }
                        }
                    }
                }
            }
        }
    }
}
