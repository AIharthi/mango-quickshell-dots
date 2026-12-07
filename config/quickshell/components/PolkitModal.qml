pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Polkit
import ".."
import "../m3"

Item {
    id: root

    PolkitAgent {
        id: agent
    }

    readonly property bool authActive: agent.isActive && agent.flow !== null
    property bool _closing: false

    Timer {
        id: polkitHideTimer
        interval: Theme.reducedMotion ? 10 : (Theme.animNormal + 30)
        repeat: false
        onTriggered: {
            if (!root.authActive)
                root._closing = false;
        }
    }

    onAuthActiveChanged: {
        if (root.authActive) {
            polkitHideTimer.stop();
            root._closing = false;
        } else if (!Theme.reducedMotion) {
            root._closing = true;
            polkitHideTimer.restart();
        } else {
            root._closing = false;
        }
    }

    LazyLoader {
        active: root.authActive || root._closing

        PanelWindow {
            id: polkitWin
            property bool _entered: false
            property bool revealPwd: false
            property bool submitting: false
            property real shakeOffset: 0
            readonly property bool shown: root.authActive && polkitWin._entered
            color: "transparent"

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "quickshell-polkit"
            WlrLayershell.keyboardFocus: root.authActive ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            function submitFlow(): void {
                if (!agent.flow || polkitWin.submitting)
                    return;
                polkitWin.submitting = true;
                const val = pwdInput.text;
                pwdInput.text = "";
                agent.flow.submit(val);
            }

            function cancelFlow(): void {
                polkitWin.submitting = false;
                pwdInput.text = "";
                if (agent.flow)
                    agent.flow.cancelAuthenticationRequest();
            }

            SequentialAnimation {
                id: shakeAnim
                NumberAnimation { target: polkitWin; property: "shakeOffset"; to: -10; duration: 45; easing.type: Easing.OutQuad }
                NumberAnimation { target: polkitWin; property: "shakeOffset"; to: 10; duration: 55; easing.type: Easing.InOutQuad }
                NumberAnimation { target: polkitWin; property: "shakeOffset"; to: -7; duration: 50; easing.type: Easing.InOutQuad }
                NumberAnimation { target: polkitWin; property: "shakeOffset"; to: 7; duration: 50; easing.type: Easing.InOutQuad }
                NumberAnimation { target: polkitWin; property: "shakeOffset"; to: -3; duration: 40; easing.type: Easing.InOutQuad }
                NumberAnimation { target: polkitWin; property: "shakeOffset"; to: 0; duration: 40; easing.type: Easing.OutQuad }
            }

            Connections {
                target: root
                function onAuthActiveChanged(): void {
                    if (root.authActive) {
                        if (Theme.reducedMotion)
                            polkitWin._entered = true;
                        else
                            Qt.callLater(() => { if (root.authActive) polkitWin._entered = true; });
                        focusTimer.restart();
                    } else if (Theme.reducedMotion) {
                        polkitWin._entered = false;
                    }
                }
            }

            Connections {
                target: agent.flow
                ignoreUnknownSignals: true
                function onIsResponseRequiredChanged(): void {
                    polkitWin.submitting = false;
                    if (agent.flow && agent.flow.isResponseRequired)
                        focusTimer.restart();
                }
                function onSupplementaryIsErrorChanged(): void {
                    if (agent.flow && agent.flow.supplementaryIsError) {
                        polkitWin.submitting = false;
                        if (!Theme.reducedMotion)
                            shakeAnim.restart();
                        focusTimer.restart();
                    }
                }
            }

            Component.onCompleted: {
                if (Theme.reducedMotion)
                    polkitWin._entered = root.authActive;
                else
                    Qt.callLater(() => { if (root.authActive) polkitWin._entered = true; });
                if (root.authActive)
                    focusTimer.restart();
            }

            Timer {
                id: focusTimer
                interval: 35
                repeat: false
                onTriggered: {
                    if (agent.flow && agent.flow.isResponseRequired)
                        pwdInput.forceActiveFocus();
                    else
                        polkitBackdrop.forceActiveFocus();
                }
            }

            // Modal Backdrop
            Rectangle {
                id: polkitBackdrop
                anchors.fill: parent
                color: Qt.rgba(0, 0, 0, 0.52)
                opacity: polkitWin.shown ? 1.0 : 0.0
                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: root.authActive ? Easing.OutCubic : Easing.InCubic } }

                Keys.onEscapePressed: polkitWin.cancelFlow()

                MouseArea {
                    anchors.fill: parent
                    enabled: root.authActive
                    onClicked: {}
                }
            }

            // Authentication Card
            Rectangle {
                id: polkitCard
                readonly property bool _animating: !Theme.reducedMotion && ((opacity > 0.01 && opacity < 0.999) || Math.abs(scale - 1.0) > 0.001)
                layer.enabled: polkitCard._animating
                layer.smooth: true
                anchors.centerIn: parent
                width: Math.min(460, Math.max(320, polkitWin.width - 48))
                implicitHeight: cardCol.implicitHeight + 44
                radius: Theme.r(30)
                color: Theme.m3PanelBg
                clip: true
                border.width: 1
                border.color: (agent.flow && agent.flow.supplementaryIsError) ? Theme.m3Error : Theme.m3Line
                opacity: polkitWin.shown ? 1.0 : 0.0
                scale: polkitWin.shown ? 1.0 : (Theme.reducedMotion ? 1.0 : 0.94)
                transform: Translate { x: polkitWin.shakeOffset }
                Behavior on opacity { enabled: !Theme.reducedMotion; NumberAnimation { duration: root.authActive ? Theme.animNormal : Theme.animFast; easing.type: root.authActive ? Easing.OutCubic : Easing.InCubic } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: root.authActive ? Theme.animNormal : Theme.animFast; easing.type: root.authActive ? Theme.m3Springy : Easing.InCubic } }
                Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                Rectangle {
                    anchors.fill: parent
                    radius: polkitCard.radius
                    visible: Theme.showGlassSheen
                    z: 0
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: Theme.isDark ? Qt.rgba(1, 1, 1, 0.07) : Qt.rgba(1, 1, 1, 0.22) }
                        GradientStop { position: 0.45; color: "transparent" }
                    }
                }

                Rectangle {
                    visible: Theme.showNeonAccentBar
                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.topMargin: 2
                    width: Math.max(48, Math.round(polkitCard.width * 0.36))
                    height: 2
                    radius: 1
                    color: (agent.flow && agent.flow.supplementaryIsError) ? Theme.m3Error : Theme.m3Primary
                    opacity: 0.85
                    z: 5
                }

                ColumnLayout {
                    id: cardCol
                    anchors.fill: parent
                    anchors.margins: 22
                    spacing: 14

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            implicitWidth: 46
                            implicitHeight: 46

                            M3Blob {
                                id: polkitBadgeBlob
                                anchors.fill: parent
                                kind: ShellState.m3Shape
                                color: Theme.m3PrimaryContainer

                                RotationAnimator on rotation {
                                    from: 0
                                    to: 360
                                    duration: 1800
                                    loops: Animation.Infinite
                                    running: polkitWin.submitting && !Theme.reducedMotion
                                    onRunningChanged: {
                                        if (!running)
                                            polkitBadgeBlob.rotation = 0;
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                text: "󰒃"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(21)
                                color: Theme.m3OnPrimaryContainer
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                Layout.fillWidth: true
                                text: "Authentication Required"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(15)
                                font.weight: Font.Bold
                                color: Theme.m3Ink
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: text.length > 0
                                text: agent.flow ? (agent.flow.actionId || "") : ""
                                elide: Text.ElideRight
                                font.family: Theme.monoFont
                                font.pixelSize: Theme.fs(10)
                                color: Theme.m3InkDim
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: agent.flow ? (agent.flow.message || "Privileged action requires authentication.") : ""
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        color: Theme.m3Ink
                    }

                    // Selected Identity Chip
                    Rectangle {
                        visible: agent.flow !== null && agent.flow.selectedIdentity !== null
                        Layout.fillWidth: true
                        implicitHeight: 36
                        radius: Theme.r(16)
                        color: Theme.m3SurfaceC
                        border.width: 1
                        border.color: Theme.m3Line

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 8

                            Text {
                                text: "󰀄"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(14)
                                color: Theme.m3Primary
                            }

                            Text {
                                Layout.fillWidth: true
                                text: (agent.flow && agent.flow.selectedIdentity)
                                    ? agent.flow.selectedIdentity.displayName
                                    : ""
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.DemiBold
                                color: Theme.m3Ink
                            }
                        }
                    }

                    // Secret Response Field
                    Rectangle {
                        visible: agent.flow !== null && agent.flow.isResponseRequired
                        Layout.fillWidth: true
                        implicitHeight: 46
                        radius: Theme.r(23)
                        color: pwdInput.activeFocus ? Theme.m3SurfaceHigh : Theme.m3SurfaceC
                        border.width: pwdInput.activeFocus ? 2 : 1
                        border.color: pwdInput.activeFocus ? Theme.m3Primary : Theme.m3Line
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 12
                            spacing: 10

                            Text {
                                text: "󰌋"
                                font.family: Theme.iconFont
                                font.pixelSize: Theme.fs(15)
                                color: pwdInput.activeFocus ? Theme.m3Primary : Theme.m3InkDim
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: pwdInput.text.length === 0
                                    text: (agent.flow && agent.flow.inputPrompt)
                                        ? agent.flow.inputPrompt.replace(/:\s*$/, "")
                                        : "Password"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.m3InkDim
                                }

                                TextInput {
                                    id: pwdInput
                                    anchors.fill: parent
                                    verticalAlignment: TextInput.AlignVCenter
                                    echoMode: ((agent.flow && agent.flow.responseVisible) || polkitWin.revealPwd)
                                        ? TextInput.Normal
                                        : TextInput.Password
                                    color: Theme.m3Ink
                                    selectionColor: Theme.m3Primary
                                    selectedTextColor: Theme.m3OnPrimary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    clip: true

                                    Keys.onReturnPressed: polkitWin.submitFlow()
                                    Keys.onEnterPressed: polkitWin.submitFlow()
                                    Keys.onEscapePressed: polkitWin.cancelFlow()
                                }
                            }

                            Rectangle {
                                visible: !(agent.flow && agent.flow.responseVisible)
                                implicitWidth: 28
                                implicitHeight: 28
                                radius: Theme.r(eyeMouse.pressed ? 9 : 14)
                                scale: eyeMouse.pressed ? 0.90 : 1.0
                                color: eyeMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent"
                                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: polkitWin.revealPwd ? "󰈉" : "󰈈"
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(14)
                                    color: polkitWin.revealPwd ? Theme.m3Primary : Theme.m3InkDim
                                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                                }

                                MouseArea {
                                    id: eyeMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        polkitWin.revealPwd = !polkitWin.revealPwd;
                                        pwdInput.forceActiveFocus();
                                    }
                                }
                            }
                        }
                    }

                    // Supplementary Feedback
                    Text {
                        Layout.fillWidth: true
                        visible: agent.flow !== null && (agent.flow.supplementaryMessage || "").length > 0
                        wrapMode: Text.WordWrap
                        text: agent.flow ? (agent.flow.supplementaryMessage || "") : ""
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: (agent.flow && agent.flow.supplementaryIsError) ? Theme.m3Error : Theme.warning
                    }

                    // Actions Row
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Item { Layout.fillWidth: true }

                        M3Btn {
                            text: "Cancel"
                            variant: "tonal"
                            onClicked: polkitWin.cancelFlow()
                        }

                        M3Btn {
                            text: polkitWin.submitting ? "Verifying..." : "Authenticate"
                            icon: "󰌋"
                            primary: true
                            enabled: !polkitWin.submitting
                            onClicked: polkitWin.submitFlow()
                        }
                    }
                }
            }
        }
    }
}
