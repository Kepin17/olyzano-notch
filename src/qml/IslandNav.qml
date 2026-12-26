import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// OneDesk look: the pages as a small dock along the bottom of the open panel, each with its name. The ones used less are in More.
// The other looks keep ActionBar, above the page.
Rectangle {
    id: nav
    required property string page
    property int tasksBadge: 0 // overdue tasks
    property bool moreOpen: false
    signal pick(string target)
    signal more(Item from)
    readonly property var pages: [
        { id: "shelf", label: "Files", icon: "folder" },
        { id: "tasks", label: "Tasks", icon: "check" },
        { id: "audio", label: "Audio", icon: "mic" },
        { id: "docs", label: "Docs", icon: "doc" },
        { id: "assistant", label: "Assistant", icon: "ai" },
        { id: "", label: "More", icon: "grid" }
    ]
    readonly property bool inMore: !pages.some(p => p.id === page)
    implicitHeight: 60
    radius: 16
    color: theme.well
    Accessible.role: Accessible.PageTabList

    RowLayout {
        anchors.fill: parent
        anchors.margins: 5
        spacing: 4
        Repeater {
            model: nav.pages
            AbstractButton {
                id: tab
                required property var modelData
                readonly property bool isMore: modelData.id === ""
                readonly property bool current: isMore ? nav.inMore || nav.moreOpen : modelData.id === nav.page && !nav.moreOpen
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: 1 // all the same width
                activeFocusOnTab: true
                Accessible.role: Accessible.PageTab
                Accessible.name: modelData.label
                onClicked: isMore ? nav.more(tab) : nav.pick(modelData.id)
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                background: Rectangle {
                    radius: 11
                    color: tab.current ? theme.surface : tab.down ? theme.pressFill : tab.hovered ? theme.hoverFill : "transparent"
                    border.width: tab.visualFocus ? 1 : 0
                    border.color: theme.accent
                    Behavior on color { enabled: activities.animations; ColorAnimation { duration: 120 } }
                }
                contentItem: Item {
                    Column {
                        anchors.centerIn: parent
                        spacing: 4
                        LineIcon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            glyph: tab.modelData.icon
                            sourceSize: Qt.size(18, 18)
                            color: tab.current ? theme.accentText : theme.textDim
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: tab.modelData.label
                            color: tab.current ? theme.text : theme.textDim
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                    }
                    Rectangle { // overdue tasks
                        visible: tab.modelData.id === "tasks" && nav.tasksBadge > 0
                        x: parent.width / 2 + 7
                        y: 2
                        width: Math.max(15, count.implicitWidth + 7)
                        height: 15
                        radius: 7.5
                        color: theme.danger
                        Text { id: count; anchors.centerIn: parent; text: nav.tasksBadge; color: theme.onColor(theme.danger); font.pixelSize: 9; font.weight: Font.DemiBold }
                    }
                }
            }
        }
    }
}
