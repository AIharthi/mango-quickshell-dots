pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import ".."

PanelWindow {
    id: root

    property bool isOpen: false
    property bool _entered: false
    property bool _closing: false
    readonly property bool shown: root.isOpen && root._entered

    signal closeRequested()
    signal openSettingsRequested(string page)

    Component.onCompleted: {
        if (Theme.reducedMotion)
            root._entered = root.isOpen;
        else
            Qt.callLater(() => { if (root.isOpen) root._entered = true; });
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

    onIsOpenChanged: {
        if (root.isOpen) {
            hideWinTimer.stop();
            root._closing = false;
            if (Theme.reducedMotion)
                root._entered = true;
            else if (!root._entered)
                Qt.callLater(() => { if (root.isOpen) root._entered = true; });
        } else if (!Theme.reducedMotion) {
            root._closing = true;
            hideWinTimer.restart();
        } else {
            root._closing = false;
            root._entered = false;
        }
    }

    visible: root.isOpen || root._closing
    color: "transparent"

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-store"
    WlrLayershell.keyboardFocus: root.isOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.closeRequested()

        // Dim Backdrop
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, root.shown ? 0.45 : 0.0)
            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.animNormal; easing.type: root.isOpen ? Easing.OutCubic : Easing.InCubic }
            }

            MouseArea {
                anchors.fill: parent
                enabled: root.isOpen
                onClicked: root.closeRequested()
            }
        }

        // Centered App Store Dialog
        Rectangle {
            id: dialog
            anchors.centerIn: parent
            width: Math.min(parent.width - 48, 1020)
            height: Math.min(parent.height - 48, 690)
            radius: Theme.r(30)
            color: Theme.m3PanelBg
            clip: true
            border.width: 1
            border.color: Theme.m3Line

            opacity: root.shown ? 1.0 : 0.0
            scale: root.shown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.96)

            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: root.isOpen ? Theme.animNormal : Theme.animFast; easing.type: root.isOpen ? Easing.OutCubic : Easing.InCubic }
            }
            Behavior on scale {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: root.isOpen ? Theme.animNormal : Theme.animFast; easing.type: root.isOpen ? Theme.m3Springy : Easing.InCubic }
            }

            // Eat clicks inside dialog so backdrop does not dismiss it
            MouseArea {
                anchors.fill: parent
            }

            StoreView {
                id: storeView
                anchors.fill: parent
                anchors.margins: 20
                active: root.isOpen
                embedded: false
                onCloseRequested: root.closeRequested()
            }
        }
    }
}
