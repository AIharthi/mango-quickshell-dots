pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Widgets
import ".."

// Picture clipped into an M3Blob shape (circle, cookie, verysunny, etc.) with optional smooth rotation.
Item {
    id: si

    property string source: ""
    property string kind: "cookie"
    property color empty: Theme.m3SurfaceHigh
    property string fallbackGlyph: "󰎆"
    property color fallbackColor: Theme.m3InkDim
    property bool spinning: false
    property int spinDurationMs: 26000
    readonly property bool isCircleFast: si.kind === "circle"

    RotationAnimation on rotation {
        from: si.rotation
        to: si.rotation + 360
        duration: si.spinDurationMs
        loops: Animation.Infinite
        running: si.spinning && si.visible && !Theme.reducedMotion && !Theme.isSimple
        onRunningChanged: {
            if (!running && (Theme.isSimple || Theme.reducedMotion))
                si.rotation = 0;
        }
    }

    // Fast path for circular avatars/art (bars, widgets): zero Canvas backing textures, bounded decode size
    ClippingRectangle {
        anchors.fill: parent
        visible: si.isCircleFast
        radius: Math.min(width, height) / 2
        color: si.empty

        Text {
            anchors.centerIn: parent
            visible: circleImg.status !== Image.Ready
            text: si.fallbackGlyph
            font.family: Theme.iconFont
            font.pixelSize: Math.max(10, Math.round(Math.min(parent.width, parent.height) * 0.42))
            color: si.fallbackColor
        }

        Image {
            id: circleImg
            anchors.fill: parent
            asynchronous: true
            cache: false
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(Math.max(32, Math.ceil(si.width * 2)), Math.max(32, Math.ceil(si.height * 2)))
            source: si.isCircleFast ? si.source : ""
            visible: status === Image.Ready
        }
    }

    // Lazy Canvas path for expressive non-circle M3Blob shapes
    Loader {
        anchors.fill: parent
        active: !si.isCircleFast
        sourceComponent: canvasShapeComp
    }

    Component {
        id: canvasShapeComp

        Item {
            id: cs
            property string loaded: ""
            property real ratio: 1.0
            property string held: ""

            function syncSource(): void {
                if (cs.held !== "" && cs.held !== si.source)
                    cv.unloadImage(cs.held);
                cs.held = si.source;
                if (si.source === "") {
                    cs.loaded = "";
                    return;
                }
                if (cv.isImageLoaded(si.source)) {
                    cs.loaded = si.source;
                    cv.requestPaint();
                } else {
                    cv.loadImage(si.source);
                }
            }

            Connections {
                target: si
                function onSourceChanged(): void { cs.syncSource(); }
                function onKindChanged(): void { cv.requestPaint(); }
                function onVisibleChanged(): void {
                    if (si.visible && cs.loaded !== "" && cs.loaded === si.source)
                        cv.requestPaint();
                }
            }

            Image {
                id: probe
                visible: false
                asynchronous: true
                cache: false
                sourceSize: Qt.size(160, 160)
                source: si.source
                onStatusChanged: {
                    if (status === Image.Ready && implicitWidth > 0) {
                        cs.ratio = implicitHeight / implicitWidth;
                        if (si.source.length > 0) {
                            if (cv.isImageLoaded(si.source)) {
                                cs.loaded = si.source;
                                cv.requestPaint();
                            } else {
                                cv.loadImage(si.source);
                            }
                        }
                    }
                }
            }

            M3Blob {
                id: shape
                anchors.fill: parent
                kind: si.kind
                color: si.empty
                visible: cs.loaded === "" || cs.loaded !== si.source
                onSqrChanged: cv.requestPaint()

                Text {
                    anchors.centerIn: parent
                    text: si.fallbackGlyph
                    font.family: Theme.iconFont
                    font.pixelSize: Math.max(10, Math.round(Math.min(parent.width, parent.height) * 0.42))
                    color: si.fallbackColor
                }
            }

            Canvas {
                id: cv
                anchors.fill: parent
                visible: cs.loaded !== "" && cs.loaded === si.source
                renderStrategy: Canvas.Cooperative

                onImageLoaded: {
                    if (si.source !== "" && isImageLoaded(si.source)) {
                        cs.loaded = si.source;
                        requestPaint();
                    }
                }
                onPaint: {
                    if (width <= 1 || height <= 1)
                        return;
                    const c = getContext("2d");
                    c.reset();
                    if (si.source === "" || !isImageLoaded(si.source))
                        return;
                    shape.trace(c, width, height, 1);
                    c.clip();
                    const iw = width;
                    const ih = width * cs.ratio;
                    const k = Math.max(width / Math.max(1, iw), height / Math.max(1, ih));
                    c.drawImage(si.source, (width - iw * k) / 2, (height - ih * k) / 2, iw * k, ih * k);
                }
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
            }

            Component.onCompleted: cs.syncSource()
            Component.onDestruction: {
                if (cs.held !== "")
                    cv.unloadImage(cs.held);
            }
        }
    }
}
