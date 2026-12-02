pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import ".."

Rectangle {
    id: bar

    property var tabs: []
    property string currentTab: ""

    signal tabSelected(string tabId)

    Layout.fillWidth: true
    implicitHeight: 42
    radius: Theme.r(21)
    color: Theme.m3SurfaceC
    border.width: 1
    border.color: Theme.m3Line
    clip: true

    Flickable {
        id: tabFlick
        anchors.fill: parent
        anchors.margins: 4
        contentWidth: Math.max(width, tabRow.implicitWidth)
        contentHeight: height
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        RowLayout {
            id: tabRow
            height: parent.height
            width: Math.max(tabFlick.width, implicitWidth)
            spacing: 4

            Repeater {
                model: bar.tabs

                delegate: Rectangle {
                    id: tabBtn
                    required property var modelData
                    readonly property bool sel: bar.currentTab === tabBtn.modelData.id

                    Layout.fillWidth: true
                    Layout.minimumWidth: tabInner.implicitWidth + 22
                    Layout.fillHeight: true
                    radius: Theme.r(tabMouse.pressed ? 11 : (tabBtn.sel ? 17 : 15))
                    scale: tabMouse.pressed ? 0.96 : 1.0
                    color: tabBtn.sel
                        ? Theme.m3Primary
                        : (tabMouse.containsMouse ? Theme.m3SurfaceHighest : "transparent")
                    border.width: tabBtn.sel ? 1 : 0
                    border.color: Theme.m3Primary

                    Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                    Behavior on radius { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Theme.m3Springy } }
                    Behavior on scale { enabled: !Theme.reducedMotion; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

                    RowLayout {
                        id: tabInner
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            visible: !!tabBtn.modelData.icon && String(tabBtn.modelData.icon).length > 0
                            text: tabBtn.modelData.icon ? String(tabBtn.modelData.icon) : ""
                            font.family: Theme.iconFont
                            font.pixelSize: Theme.fs(12)
                            color: tabBtn.sel ? Theme.m3OnPrimary : (tabMouse.containsMouse ? Theme.m3Ink : Theme.m3InkDim)
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        }

                        Text {
                            text: String(tabBtn.modelData.label || "")
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                            font.weight: tabBtn.sel ? Font.Bold : Font.Medium
                            color: tabBtn.sel ? Theme.m3OnPrimary : (tabMouse.containsMouse ? Theme.m3Ink : Theme.m3InkDim)
                            Behavior on color { enabled: !Theme.reducedMotion; ColorAnimation { duration: Theme.animFast } }
                        }
                    }

                    MouseArea {
                        id: tabMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bar.tabSelected(tabBtn.modelData.id)
                    }
                }
            }
        }
    }
}
