pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ".."

ColumnLayout {
    id: root
    spacing: 12

    signal openPageRequested(string page)

    property bool confirmResetBar: false
    property string barStatusMsg: ""

    Timer {
        id: barConfirmTimer
        interval: 4000
        repeat: false
        onTriggered: root.confirmResetBar = false
    }

    Timer {
        id: barStatusTimer
        interval: 3500
        repeat: false
        onTriggered: root.barStatusMsg = ""
    }

    // --- Quick Recovery Row ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: resetBarRow.implicitHeight + 16
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        RowLayout {
            id: resetBarRow
            anchors.fill: parent
            anchors.margins: 8
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    text: root.barStatusMsg.length > 0 ? root.barStatusMsg : "Restore active top bar switcher and Simple edge bar defaults."
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    font.weight: root.barStatusMsg.length > 0 ? Font.DemiBold : Font.Normal
                    color: root.barStatusMsg.length > 0 ? Theme.success : Theme.fgSurfaceVariant
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                implicitHeight: 26
                implicitWidth: rstBarLbl.implicitWidth + 16
                radius: Theme.r(8)
                color: root.confirmResetBar
                    ? Theme.warning
                    : (rstBarMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                border.width: Theme.activeControlBorderWidth
                border.color: root.confirmResetBar ? Theme.warning : Theme.cardBorder

                Text {
                    id: rstBarLbl
                    anchors.centerIn: parent
                    text: root.confirmResetBar ? "Confirm Reset?" : "󰑐 Reset Bar & Shell"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Bold
                    color: root.confirmResetBar ? Theme.contrastInk(Theme.warning) : Theme.warning
                }

                MouseArea {
                    id: rstBarMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!root.confirmResetBar) {
                            root.confirmResetBar = true;
                            barConfirmTimer.restart();
                            return;
                        }
                        root.confirmResetBar = false;
                        barConfirmTimer.stop();
                        ShellState.resetBar();
                        root.barStatusMsg = "Bar & Shell settings restored to defaults";
                        barStatusTimer.restart();
                    }
                }
            }
        }
    }

    // --- 0. Active Top Bar Architecture ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: archCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: archCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: "Active Top Bar Architecture"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                    color: Theme.fgSurface
                }

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: jIslLbl.implicitWidth + 14
                    radius: Theme.r(8)
                    color: jIslMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder

                    Text {
                        id: jIslLbl
                        anchors.centerIn: parent
                        text: "󰀵 Island Settings"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                        color: Theme.primary
                    }

                    MouseArea {
                        id: jIslMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openPageRequested("island")
                    }
                }

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: jSplLbl.implicitWidth + 14
                    radius: Theme.r(8)
                    color: jSplMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder

                    Text {
                        id: jSplLbl
                        anchors.centerIn: parent
                        text: "󰕰 Split Settings"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                        color: Theme.tertiary
                    }

                    MouseArea {
                        id: jSplMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openPageRequested("split")
                    }
                }

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: jSeqLbl.implicitWidth + 14
                    radius: Theme.r(8)
                    color: jSeqMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder

                    Text {
                        id: jSeqLbl
                        anchors.centerIn: parent
                        text: "󰘔 Sequoia"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                        color: Theme.secondary
                    }

                    MouseArea {
                        id: jSeqMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openPageRequested("sequoia")
                    }
                }

                Rectangle {
                    implicitHeight: 26
                    implicitWidth: jShowLbl.implicitWidth + 14
                    radius: Theme.r(8)
                    color: jShowMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg
                    border.width: Theme.subBorderWidth
                    border.color: Theme.cardBorder

                    Text {
                        id: jShowLbl
                        anchors.centerIn: parent
                        text: "󱂬 Dock & Widgets"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                        color: Theme.primary
                    }

                    MouseArea {
                        id: jShowMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openPageRequested("showcase")
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: "Switch your active top bar mode below, or switch to the Sequoia, Split, or Island tabs above to customize its modules."
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                color: Theme.fgSurfaceVariant
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 8
                rowSpacing: 8

                Repeater {
                    model: ShellState.availableBarStyles

                    delegate: Rectangle {
                        id: archCard
                        required property var modelData
                        readonly property bool selected: !Theme.isSimple && ShellState.barUiStyle === archCard.modelData.id

                        Layout.fillWidth: true
                        implicitHeight: archCardCol.implicitHeight + 16
                        radius: Theme.r(12)
                        color: archCard.selected
                            ? Theme.withAlpha(Theme.primary, 0.16)
                            : (archMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                        border.width: archCard.selected ? 2 : Theme.subBorderWidth
                        border.color: archCard.selected ? Theme.primary : Theme.cardBorder
                        scale: archMouse.pressed ? 0.97 : 1.0
                        Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                        Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

                        ColumnLayout {
                            id: archCardCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 3

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    text: archCard.modelData.icon
                                    font.family: Theme.iconFont
                                    font.pixelSize: Theme.fs(14)
                                    color: archCard.selected ? Theme.primary : Theme.fgSurfaceVariant
                                }

                                Text {
                                    text: archCard.modelData.label
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Bold
                                    color: Theme.fgSurface
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: "· " + archCard.modelData.vibe
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(9)
                                    color: Theme.fgSurfaceVariant
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: archCard.modelData.desc
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(9)
                                color: Theme.fgSurfaceVariant
                            }
                        }

                        MouseArea {
                            id: archMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (Theme.isSimple)
                                    ShellState.setPrefsBatch({ shellMode: "default", barUiStyle: archCard.modelData.id });
                                else
                                    ShellState.setBarUiStyle(archCard.modelData.id);
                            }
                        }
                    }
                }
            }

            // Simple Edge Bar Quick Card
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: simplePickRow.implicitHeight + 14
                radius: Theme.r(11)
                color: Theme.isSimple
                    ? Theme.withAlpha(Theme.tertiary, 0.16)
                    : (simplePickMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                border.width: Theme.isSimple ? 2 : Theme.subBorderWidth
                border.color: Theme.isSimple ? Theme.tertiary : Theme.cardBorder
                scale: simplePickMouse.pressed ? 0.98 : 1.0
                Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                Behavior on border.color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

                RowLayout {
                    id: simplePickRow
                    anchors.fill: parent
                    anchors.margins: 7
                    spacing: 8

                    Text {
                        text: "󰕮"
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.fs(15)
                        color: Theme.isSimple ? Theme.tertiary : Theme.fgSurfaceVariant
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1

                        Text {
                            text: "Simple Edge Bar (Minimal Flat Mode)"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.Bold
                            color: Theme.fgSurface
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            text: "Classic full-width edge bar configured below without floating morphing surfaces"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            color: Theme.fgSurfaceVariant
                        }
                    }

                    Text {
                        text: Theme.isSimple ? "Active" : "Enable"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Bold
                        color: Theme.isSimple ? Theme.tertiary : Theme.fgSurfaceVariant
                    }
                }

                MouseArea {
                    id: simplePickMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Theme.setShellMode(Theme.isSimple ? "default" : "simple")
                }
            }
        }
    }

    // --- 2. Simple Square Bar ---
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: barCol.implicitHeight + 24
        radius: Theme.r(22)
        color: Theme.m3SurfaceC
        border.width: 1
        border.color: Theme.m3Line

        ColumnLayout {
            id: barCol
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            Text {
                text: "Simple Mode Edge Bar"
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(12)
                font.weight: Font.DemiBold
                color: Theme.fgSurface
            }

            StepControl {
                label: "Bar Thickness"
                displayValue: ShellState.simpleBarHeight + " px"
                onDecremented: ShellState.setPref("simpleBarHeight", Math.max(22, ShellState.simpleBarHeight - 2))
                onIncremented: ShellState.setPref("simpleBarHeight", Math.min(44, ShellState.simpleBarHeight + 2))
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    text: "Screen Edge Position"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                RowLayout {
                    spacing: 6

                    Repeater {
                        model: ["top", "bottom"]

                        delegate: Rectangle {
                            id: posPill
                            required property string modelData
                            readonly property bool selected: ShellState.simpleBarPosition === posPill.modelData

                            implicitHeight: 24
                            implicitWidth: posTxt.implicitWidth + 16
                            radius: Theme.r(7)
                            color: posPill.selected
                                ? Theme.primary
                                : (posMouse.containsMouse ? Theme.controlFillHover : Theme.subCardBg)
                            border.width: posPill.selected ? Theme.activeControlBorderWidth : 0
                            border.color: Theme.primary
                            scale: posMouse.pressed ? 0.95 : 1.0
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
                            Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

                            Text {
                                id: posTxt
                                anchors.centerIn: parent
                                text: posPill.modelData === "top" ? "Top" : "Bottom"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                font.weight: posPill.selected ? Font.Bold : Font.Medium
                                color: posPill.selected ? Theme.fgPrimary : Theme.fgSurface
                            }

                            MouseArea {
                                id: posMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ShellState.setPref("simpleBarPosition", posPill.modelData)
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    text: "Show Layout Badge ([T]) Beside Workspaces"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                ToggleSwitch {
                    checked: ShellState.simpleBarShowLayout
                    onToggled: ShellState.setPref("simpleBarShowLayout", !ShellState.simpleBarShowLayout)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    text: "Show Date Next to Bar Clock"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgSurface
                }

                ToggleSwitch {
                    checked: ShellState.simpleBarShowDate
                    onToggled: ShellState.setPref("simpleBarShowDate", !ShellState.simpleBarShowDate)
                }
            }
        }
    }

}
