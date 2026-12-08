pragma ComponentBehavior: Bound
import QtQuick
import QtMultimedia

Item {
    id: root

    property string mediaSource: ""
    property real volume: 0.85
    property bool muted: false
    property real playbackRate: 1.0
    property int fillMode: VideoOutput.PreserveAspectFit
    property int activeAudioTrack: -1

    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property int playbackState: player.playbackState
    readonly property int mediaStatus: player.mediaStatus
    readonly property int position: Math.max(0, player.position)
    readonly property int duration: Math.max(0, player.duration)
    readonly property bool hasVideo: player.hasVideo
    readonly property bool hasAudio: player.hasAudio
    readonly property bool seekable: player.seekable
    readonly property string errorString: player.errorString || ""

    signal mediaFinished()
    signal loaded()

    function play(): void { player.play(); }
    function pause(): void { player.pause(); }
    function stop(): void { player.stop(); }
    function togglePlay(): void {
        if (player.playbackState === MediaPlayer.PlayingState)
            player.pause();
        else
            player.play();
    }
    function seek(ms: int): void {
        player.position = Math.max(0, ms);
    }

    AudioOutput {
        id: audioOut
        volume: root.volume
        muted: root.muted
    }

    MediaPlayer {
        id: player
        source: root.mediaSource.length > 0 ? (root.mediaSource.indexOf("://") >= 0 ? root.mediaSource : ("file://" + root.mediaSource)) : ""
        audioOutput: audioOut
        videoOutput: videoOut
        playbackRate: root.playbackRate
        activeAudioTrack: root.activeAudioTrack
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.LoadedMedia)
                root.loaded();
            else if (mediaStatus === MediaPlayer.EndOfMedia)
                root.mediaFinished();
        }
    }

    VideoOutput {
        id: videoOut
        anchors.fill: parent
        fillMode: root.fillMode
    }
}
