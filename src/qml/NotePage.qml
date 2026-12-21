import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// Quick note editor page, Washi 和紙: a sheet of paper with a vermilion (shu) margin line in the dark notch, the name in a Mincho
// serif, quiet text tools and a save button like a hanko seal. State lives in the shell.
// Kept light on purpose: no pictures, no blur or shader, no bundled font (the serif comes from what the system has), and the
// paper's ruled lines are plain 1 px rectangles that scroll with the text.
ColumnLayout {
    id: page
    required property var shell
    visible: shell.page === "note"

    // The sheet keeps these colours in every style and mode: it is paper. They are the Washi style's light paper and ink.
    readonly property color paper: "#f3eee2"
    readonly property color ink: "#2b2520"
    readonly property color inkFaint: "#8a8070" // placeholder on paper
    readonly property color shu: "#c8372d"
    readonly property color rule: Qt.rgba(0.47, 0.39, 0.31, 0.12)
    readonly property int lineStep: 26
    // A Mincho serif for the name and the little kanji labels: the first one this system has (Windows ships Yu Mincho,
    // Linux usually Noto Serif CJK), else the system's own font. Looked up once, when the page is built.
    readonly property string serif: {
        const want = ["Shippori Mincho", "Yu Mincho", "Noto Serif CJK JP", "Noto Serif JP", "Hiragino Mincho ProN", "MS Mincho", "Noto Serif"]
        const have = Qt.fontFamilies()
        for (let i = 0; i < want.length; ++i)
            if (have.indexOf(want[i]) >= 0)
                return want[i]
        return theme.displayFont !== "" ? theme.displayFont : Qt.application.font.family
    }

    // Fill the fields from the shell's draft and focus the editor (called when the page opens).
    function load() {
        noteNameField.text = shell.noteName
        noteEditor.text = shell.noteText
        noteEditor.forceActiveFocus()
    }

    // Note toolkit: transforms the selection, or the whole note when nothing is selected.
    function applyTransform(kind) {
        const start = noteEditor.selectionStart, end = noteEditor.selectionEnd
        const partial = end > start
        const r = notch.transformText(kind, partial ? noteEditor.text.substring(start, end) : noteEditor.text)
        if (!r.ok) {
            shell.infoText = "⚠ " + r.error
            shell.restartInfo()
            return
        }
        if (partial) {
            noteEditor.remove(start, end)
            noteEditor.insert(start, r.text)
            noteEditor.select(start, start + r.text.length)
        } else {
            noteEditor.text = r.text
        }
        noteEditor.forceActiveFocus()
    }
    Layout.fillWidth: true
    Layout.leftMargin: 12
    Layout.rightMargin: 12
    spacing: 12

    // like ink settling on paper: a short fade, nothing that moves (off when animations are off)
    NumberAnimation on opacity { from: 0; to: 1; duration: 160; running: activities.animations }

    // ---- name and format ----
    RowLayout {
        Layout.fillWidth: true
        spacing: 12
        Text {
            text: "メモ"
            color: page.shu
            font.family: page.serif
            font.pixelSize: 12
            font.letterSpacing: 3
            Accessible.ignored: true
        }
        TextField {
            id: noteNameField
            Layout.fillWidth: true
            implicitHeight: 34
            leftPadding: 0
            rightPadding: 0
            topPadding: 2
            bottomPadding: 6
            verticalAlignment: TextInput.AlignBottom
            placeholderText: "Untitled"
            placeholderTextColor: theme.placeholder
            color: shell.textPrimary
            selectionColor: Qt.alpha(page.shu, 0.45)
            font.family: page.serif
            font.pixelSize: 18
            Accessible.name: "Note name"
            background: Item { // an ink line under the name, vermilion while typing
                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 1
                    color: noteNameField.activeFocus ? page.shu : theme.hairline
                }
            }
            onTextChanged: shell.noteName = text
            Keys.onPressed: (e) => {
                if (e.key === Qt.Key_S && (e.modifiers & Qt.ControlModifier)) {
                    shell.saveNote()
                    e.accepted = true
                }
            }
            Keys.onEscapePressed: shell.page = "shelf"
        }
        // .txt / .md as one segmented pill (only for a new note: an existing file keeps its kind)
        Rectangle {
            visible: shell.noteId === ""
            implicitWidth: formatRow.implicitWidth + 4
            implicitHeight: 28
            radius: height / 2
            color: "transparent"
            border.width: 1
            border.color: theme.hairline
            Row {
                id: formatRow
                anchors.centerIn: parent
                Repeater {
                    model: ["txt", "md"]
                    AbstractButton {
                        id: fmt
                        required property string modelData
                        readonly property bool chosen: shell.noteFormat === modelData
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                        implicitWidth: 44
                        implicitHeight: 24
                        checkable: true
                        checked: chosen
                        Accessible.name: "." + modelData
                        onClicked: shell.noteFormat = modelData
                        background: Rectangle {
                            radius: height / 2
                            color: fmt.chosen ? shell.textPrimary : fmt.hovered ? theme.surfaceHover : "transparent"
                            border.width: fmt.visualFocus ? 1 : 0
                            border.color: page.shu
                        }
                        contentItem: Text {
                            text: "." + fmt.modelData
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            font.pixelSize: 12
                            color: fmt.chosen ? theme.island : theme.textDim
                        }
                    }
                }
            }
        }
    }

    // ---- the tools, as quiet words with dots between the groups ----
    Flow {
        Layout.fillWidth: true
        spacing: 2
        Repeater {
            model: [["json", "{ } JSON"], ["sep"], ["base64-encode", "Base64 ↑"], ["base64-decode", "Base64 ↓"], ["sep"],
                    ["url-encode", "URL ↑"], ["url-decode", "URL ↓"], ["sep"], ["upper", "ABC"], ["lower", "abc"]]
            Item {
                id: toolSlot
                required property var modelData
                readonly property bool sep: modelData[0] === "sep"
                implicitWidth: sep ? 12 : tool.implicitWidth
                implicitHeight: 28
                width: implicitWidth
                height: implicitHeight
                Text {
                    visible: toolSlot.sep
                    anchors.centerIn: parent
                    text: "·"
                    color: theme.textFaint
                    font.pixelSize: 12
                    Accessible.ignored: true
                }
                AbstractButton {
                    id: tool
                    visible: !toolSlot.sep
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    implicitWidth: toolText.implicitWidth + 16
                    implicitHeight: 28
                    Accessible.name: toolSlot.sep ? "" : toolSlot.modelData[0]
                    onClicked: page.applyTransform(toolSlot.modelData[0])
                    background: Rectangle {
                        radius: theme.radiusSm
                        color: tool.down ? theme.surfacePressed : tool.hovered ? theme.surfaceHover : "transparent"
                        border.width: tool.visualFocus ? 1 : 0
                        border.color: page.shu
                    }
                    contentItem: Text {
                        id: toolText
                        text: toolSlot.sep ? "" : toolSlot.modelData[1]
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.pixelSize: 11.5
                        color: tool.hovered ? shell.textPrimary : theme.textSoft
                    }
                }
            }
        }
    }

    // ---- the sheet ----
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 260
        radius: 14
        color: page.paper
        border.width: 1
        border.color: noteEditor.activeFocus ? Qt.alpha(page.shu, 0.45) : "transparent"
        clip: true
        Rectangle { // the margin line, as on genkō paper
            x: 22
            width: 1
            height: parent.height
            color: Qt.alpha(page.shu, 0.35)
        }
        ScrollView {
            id: noteScroll
            anchors.fill: parent
            anchors.leftMargin: 34
            anchors.rightMargin: 14
            anchors.topMargin: 12
            anchors.bottomMargin: 8
            contentWidth: availableWidth
            TextArea {
                id: noteEditor
                width: noteScroll.availableWidth
                // at least the sheet's height, so the ruled lines reach the bottom of a short note too
                height: Math.max(implicitHeight, noteScroll.availableHeight)
                wrapMode: TextArea.Wrap
                color: page.ink
                selectionColor: Qt.alpha(page.shu, 0.30)
                selectedTextColor: page.ink
                // a new Markdown note reads in the system font; plain text and snippets keep monospace, as before
                font.family: shell.noteId === "" && shell.noteFormat === "md" ? Qt.application.font.family : "monospace"
                font.pixelSize: 13
                lineHeightMode: Text.FixedHeight
                lineHeight: page.lineStep
                placeholderText: "Write a note or paste a snippet…"
                placeholderTextColor: page.inkFaint
                padding: 0
                background: Item { // the ruled lines: one under each line of text
                    Repeater {
                        model: Math.ceil(noteEditor.height / page.lineStep)
                        Rectangle {
                            required property int index
                            y: (index + 1) * page.lineStep - 1
                            width: parent.width
                            height: 1
                            color: page.rule
                        }
                    }
                }
                onTextChanged: shell.noteText = text
                Keys.onPressed: (e) => {
                    if (e.key === Qt.Key_S && (e.modifiers & Qt.ControlModifier)) {
                        shell.saveNote()
                        e.accepted = true
                    }
                }
                Keys.onEscapePressed: shell.page = "shelf"
            }
        }
    }

    // ---- where it goes, and the seal ----
    RowLayout {
        Layout.fillWidth: true
        spacing: 14
        Caption {
            Layout.fillWidth: true
            text: (shell.noteId !== "" ? "Saving updates this file in Olyzano Notch" : "Saved as " + shell.noteFileName())
                  + " · Ctrl+S to save · Esc to go back (draft is kept)"
        }
        AbstractButton {
            id: seal
            HoverHandler { cursorShape: Qt.PointingHandCursor }
            implicitWidth: 46
            implicitHeight: 46
            Accessible.name: "Save note"
            ToolTip.visible: hovered
            ToolTip.delay: 400
            ToolTip.text: "Save (Ctrl+S)"
            onClicked: shell.saveNote()
            background: Rectangle {
                radius: 9
                color: seal.down ? Qt.alpha(page.shu, 0.28) : seal.hovered ? Qt.alpha(page.shu, 0.18) : Qt.alpha(page.shu, 0.10)
                border.width: seal.visualFocus ? 2 : 1.5
                border.color: page.shu
                Behavior on color { enabled: activities.animations; ColorAnimation { duration: 120 } }
            }
            contentItem: Text {
                text: "保\n存"
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                lineHeight: 0.95
                font.family: page.serif
                font.pixelSize: 14
                font.bold: true
                color: theme.island.hslLightness < 0.5 ? Qt.lighter(page.shu, 1.18) : page.shu // brighter on the dark notch, plain on a light one
            }
        }
    }
}
