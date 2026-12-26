import QtQuick
import QtQuick.Controls.Basic

// The search field of the shelf: in its own row, or (OneDesk look) at the top of the panel.
TextField {
    id: field
    signal leave() // Escape in an empty field
    implicitHeight: 30
    leftPadding: 12
    rightPadding: 12
    placeholderText: "Search files"
    placeholderTextColor: theme.placeholder
    color: theme.text
    selectionColor: theme.accent
    font.pixelSize: 12
    text: notch.filter
    // Debounced: the shelf is filtered once the typing pauses, not on every key.
    onTextEdited: { if (notch.smartActive) knowledge.clearSmart(); text === "" ? applyFilter() : filterDebounce.restart() }
    Keys.onPressed: (e) => { if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && (e.modifiers & Qt.ControlModifier) && text.trim() !== "") { knowledge.smartSearch(text); e.accepted = true } }
    function applyFilter() {
        filterDebounce.stop()
        notch.filter = text
    }
    Timer {
        id: filterDebounce
        interval: 250
        onTriggered: field.applyFilter()
    }
    background: Rectangle {
        radius: theme.radiusSm
        color: theme.well
        border.width: 1
        border.color: field.activeFocus ? theme.accent : theme.hairline
    }
    Keys.onEscapePressed: {
        if (text !== "") {
            text = ""
            applyFilter()
        } else {
            leave()
        }
    }
}
