import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// Category filter chip. Drop tiles on it to move them in, or files to add them into it.
AbstractButton {
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    id: chip
    property string catId
    property int itemCount
    property string special // "screenshots" | "downloads" | "kdeconnect" | ""
    property bool locked    // a locked (vault) category
    readonly property bool active: notch.categoryFilter === catId
    readonly property bool dropHover: chipDrop.containsDrag
    signal menuRequested()
    signal dropDone()
    implicitHeight: 28
    implicitWidth: chipRow.implicitWidth + (theme.onedesk ? 20 : 24)
    // The active chip is tinted (soft accent fill, accent text and outline), the way Washi's vermilion outline is.
    readonly property bool filled: false
    readonly property color ink: theme.onedesk ? (chip.active ? theme.text : theme.textDim) : chip.active ? theme.accentText : theme.text
    background: Rectangle {
        radius: theme.washi ? theme.chipRadius : theme.radiusSm
        color: chip.dropHover ? theme.accentFaint : chip.active && !theme.onedesk ? Qt.alpha(theme.accent, 0.16) : chip.hovered ? theme.hoverFill : "transparent"
        border.width: theme.onedesk && !chip.dropHover ? 0 : 1
        border.color: chip.dropHover ? theme.accent : chip.active ? Qt.alpha(theme.accent, 0.45) : theme.washi ? theme.outline : theme.hairline
        Behavior on color { enabled: activities.animations; ColorAnimation { duration: 120 } }
        Rectangle { // OneDesk: the open category is underlined
            visible: theme.onedesk && chip.active
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
            width: 16; height: 2; radius: 1
            color: theme.accent
        }
    }
    contentItem: Item {
        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 5
            BusyIndicator {
                anchors.verticalCenter: parent.verticalCenter
                visible: chip.special === "cloud" && cloud.uploadsPending > 0
                running: visible
                width: 13
                height: 13
            }
            LineIcon {
                anchors.verticalCenter: parent.verticalCenter
                glyph: chip.locked ? (notch.vaultUnlocked ? "unlock" : "lock")
                    : chip.special === "screenshots" ? "camera" : chip.special === "downloads" ? "download"
                    : chip.special === "kdeconnect" ? "phone" : chip.special === "cloud" ? "cloud" : ""
                visible: glyph !== "" && !(chip.special === "cloud" && cloud.uploadsPending > 0)
                sourceSize: Qt.size(13, 13)
                color: chip.ink
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.text
                color: chip.ink
                font.pixelSize: 12
                font.weight: Font.Medium
            }
            Rectangle { // the count, as a small badge
                visible: !theme.onedesk
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(18, countText.implicitWidth + 10)
                height: 16
                radius: 4
                color: chip.active ? Qt.alpha(theme.accent, 0.22) : theme.hoverFill
                Text {
                    id: countText
                    anchors.centerIn: parent
                    text: chip.itemCount
                    color: chip.active ? theme.accent : theme.textDim
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
            }
        }
    }
    onClicked: notch.categoryFilter = catId
    TapHandler {
        acceptedButtons: Qt.RightButton
        enabled: chip.catId !== "" && chip.special !== "cloud"
        onTapped: chip.menuRequested()
    }

    // Drag the chip: the category becomes one .zip (made in the background, with its progress in the pill; when it is ready, drag
    // that file out). With Ctrl held the files themselves go along (to Dolphin, a chat, …), and dropped on another chip they move
    // into that category.
    property var draggedIds: []
    DragHandler {
        id: chipDragHandler
        target: null
        enabled: chip.itemCount > 0 && chip.special !== "cloud"
        onActiveChanged: {
            if (!active)
                return
            if (!(Qt.application.keyboardModifiers & Qt.ControlModifier)) {
                notch.zipCategory(chip.catId)
                return
            }
            chip.draggedIds = notch.categoryItemIds(chip.catId)
            chip.Drag.mimeData = { "text/uri-list": notch.uriList(chip.draggedIds) }
            notch.setDragging(chip.draggedIds, true)
            chip.Drag.active = true
        }
    }
    Drag.dragType: Drag.Automatic
    Drag.supportedActions: Qt.CopyAction
    Drag.onDragFinished: {
        chip.Drag.active = false
        notch.setDragging(chip.draggedIds, false)
    }

    DropArea {
        id: chipDrop
        anchors.fill: parent
        // From inside Notch only tiles/chips carrying draggedIds count (never this chip itself);
        // from outside, files.
        onEntered: (drag) => {
            drag.accepted = drag.source ? drag.source.draggedIds !== undefined && drag.source !== chip
                                        : drag.hasUrls || drag.hasText
        }
        onDropped: (d) => {
            chip.dropDone()
            if (d.source === chip)
                return
            if (chip.special === "cloud") { // onto the cloud shelf: a copy of each file goes up
                if (d.source && d.source.draggedIds !== undefined)
                    cloud.uploadItems(d.source.draggedIds)
                else if (d.hasUrls)
                    cloud.uploadUrls(d.urls)
                d.accept(Qt.CopyAction)
            } else if (d.source && d.source.draggedIds !== undefined) {
                notch.setCategory(d.source.draggedIds, chip.catId)
                d.accept(Qt.CopyAction)
            } else if (!d.hasUrls && d.hasText) { // a text selection: becomes a note here
                notch.addTextNote(d.text, chip.catId)
                d.acceptProposedAction()
            } else if (d.hasUrls) {
                notch.addDrop(d.urls, d.html, chip.catId)
                d.acceptProposedAction()
            }
        }
    }
}
