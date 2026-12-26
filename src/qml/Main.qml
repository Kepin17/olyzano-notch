import QtCore
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes

Window {
    id: root
    width: 1040 // the widest panel (Dev → Database, 980) and a margin; the rest of the window is click-through
    height: windowH
    visible: false
    color: "transparent"
    title: "Olyzano Notch"

    // Dev → Agent is a chat and wants the height: on Wayland (layer shell) the window grows to nearly the screen's height while
    // that tab is open, and goes back to baseH once the panel has closed or left it. The panel sizes itself from this window's
    // height, so if the compositor keeps the old size the panel simply stays as it was. Windows and X11 keep baseH.
    // It also stays grown while the card keeps that height for the next page (floorH below).
    readonly property bool tallPanel: mode === "open" && (floorH > baseH - floatTop || (page === "dev" && !!devPageLoader.item && devPageLoader.item.tab === "agent"))
                                      && desktop.layerShell && !geoWidget
    property int windowH: baseH
    onTallPanelChanged: {
        if (tallPanel) { shrinkWindow.stop(); windowH = Math.max(baseH, Math.min(Math.round(desktop.screenSize(root).height) - 80, 900)) }
        else shrinkWindow.restart()
    }
    onHeightChanged: updateMask()
    Timer { id: shrinkWindow; interval: 600; onTriggered: if (!root.tallPanel) root.windowH = root.baseH }

    readonly property color accent: theme.accent
    readonly property color textPrimary: theme.text
    readonly property color textSecondary: theme.textDim
    readonly property int openWidth: 560
    // ---- OneDesk look (theme.onedesk) ----
    // The capsule floats below the edge and grows into a card. In it: search and Add on top, the page, and a dock of pages
    // (IslandNav) at the bottom; the rest is in More. The other looks are not touched by any of this.
    readonly property int floatTop: theme.onedesk && !geoWidget ? 8 : 0
    readonly property int baseH: theme.onedesk ? 710 : 620 // room for the dock and the gap above
    readonly property int navExtra: theme.onedesk ? 36 : 0 // what the dock and the gap take more than the row of pages does (for pages sized by the window)
    onBaseHChanged: if (!tallPanel) windowH = baseH
    // The pages that can be switched between (Settings, a preview or a note have a Back button instead).
    readonly property bool navShown: !selecting && ["shelf", "music", "timer", "tasks", "color", "clipboard", "audio", "docs", "assistant", "camera", "dev"].includes(page)
    readonly property bool searchOnTop: theme.onedesk && page === "shelf" && !selecting && !inCloud && !lockedClosed
    // The Music page with lyrics is split in two (player left, words right): wider, so each half has room.
    readonly property bool lyricsSplit: page === "music" && lyrics.enabled && media.active
    // Database tab in Dev needs room for Databases | Tables | values grid side by side.
    property bool devWide: false
    // The panel is as wide as its page needs, and never narrower than the row of section buttons (Files, Music, Timer, Tasks,
    // Color, Sharing, Lyrics, Note, Add): with every button there, it grows (up to the window) instead of cutting them off.
    // Pages differ in size. Going to a smaller one used to pull the card away from under the pointer, and Notch closed. So while
    // it is open a change of page never makes the card smaller: it keeps the size it had as a floor, until it closes.
    property int floorW: 0
    property int floorH: 0
    function keepSize() {
        if (Qt.application.arguments.indexOf("--ui-check") >= 0)
            return // the check measures every page at its own size
        floorW = Math.max(floorW, Math.min(Math.round(island.width), width - 20))
        floorH = Math.max(floorH, Math.min(Math.round(island.height), height - floatTop))
    }
    readonly property int panelWidth: Math.max(floorW, lyricsSplit ? 780 : page === "settings" ? 720 : page === "dev" ? (devWide ? 980 : 720) : page === "tasks" ? 620 : page === "audio" || page === "docs" || page === "assistant" ? 760 : openWidth,
                                               Math.min(width - 20, Math.max(actionBarLoader.item && actionBarLoader.item.visible ? Math.ceil(actionBarLoader.item.implicitWidth) + 44 : 0,
                                                                              Math.ceil(headerRow.implicitWidth) + 36)))

    property bool pinned: false
    // The panel's place in the window, for the share dialog: it is centred inside the panel and dims only the panel, and the
    // panel is at least as tall as the dialog needs (so the dialog never hangs out of it onto the desktop).
    readonly property rect panelRect: Qt.rect(island.x, island.y, island.width, island.height)
    readonly property real shareNeed: shareLoader.item !== null && shareLoader.item.visible ? shareLoader.item.height + 40 : 0
    // This monitor's own choices (Settings → General → Monitors); 0 = as in the general settings. Reads `screens` so it follows changes.
    readonly property var screenOptions: { monitors.screens; return monitors.options(screenName) }
    // "Hide Notch when an app is full screen": the mode is Hidden for as long as it lasts, and what it was (this monitor's choice, or the general one) is back after
    readonly property string capsuleMode: gaming.soft ? "hidden" : screenOptions.mode === 1 ? "capsule" : screenOptions.mode === 2 ? "hidden" : activities.capsuleMode
    readonly property real capsuleScale: screenOptions.scale === 1 ? 0.85 : screenOptions.scale === 2 ? 1.0 : screenOptions.scale === 3 ? 1.15 : activities.capsuleScale
    onCapsuleModeChanged: {
        pinned = capsuleMode === "open" // "Always open" is a pin that stays
        updateMask()
    }
    Component.onCompleted: {
        if (capsuleMode === "open") pinned = true
        loadWidgetPos()
        applyGeometry()
        desktop.setClickThrough(root, gaming.strict)
        applyReserve()
    }

    // ---- Room at the top: other windows keep clear of the capsule (Settings → General) ----
    readonly property int barReservePx: (screenOptions.bar === 1 || (screenOptions.bar !== 2 && topbar.enabled)) && topbar.behavior === "always" && topbar.reserve && !gaming.active ? topbar.height : 0 // over a full-screen app nothing is kept free: the windows go back to their own places
    function applyReserve() { desktop.reserve(root, capsuleMode, activities.reserveSpace && !gaming.active, capsuleScale, barReservePx - (capsuleMode === "capsule" ? floatTop : 0)) } // the gap above a floating capsule is kept free too
    onFloatTopChanged: { applyReserve(); updateMask() }
    Connections { target: activities; function onSettingsChanged() { root.applyReserve() } }
    Connections { target: topbar; function onChanged() { root.applyReserve() } }
    onScreenOptionsChanged: applyReserve()

    // ---- Widget mode (beta): the notch as a floating card you drag anywhere ----
    // The window follows the card: a small one while it floats, the big one while its panel is open (the panel grows
    // from the card's spot); (widgetCx, widgetY) is the card's middle and top on this screen. `docked` is the island's
    // own place at the top centre (the stretch reminder).
    readonly property bool widgetMode: capsuleMode === "widget"
    property real widgetCx: 0
    property real widgetY: 14
    property rect winRect: Qt.rect(0, 0, 1040, 620)
    property bool geoWidget: false // the window is placed by the card (not at the top centre)
    // "Pill" capsule shape (Settings -> Appearance): the capsule is a fully rounded pill instead of the notch with concave
    // shoulders. It sits exactly where the notch does (on the top edge, same size), so the strip kept free for it and the
    // windows below are the same for both. The card of Widget mode is already round and floating, so it keeps its own look.
    readonly property bool pillLook: (activities.capsuleLook === "pill" || theme.onedesk) && !geoWidget
    // How big the island is drawn: the capsule by its size setting, the open panel by "Interface size" (and never wider than the
    // screen when enlarged).
    // The spring damping, as the Bounce setting wants it (Settings -> Appearance): Off lifts every spring to no overshoot.
    function damp(base) { return activities.damp(base, activities.bounceFactor) }
    readonly property real uiK: activities.uiScale > 1 ? Math.min(activities.uiScale, Math.max(1, (width - 20) / Math.max(1, panelWidth))) : activities.uiScale
    readonly property real islandK: mode === "idle" || floating ? capsuleScale : mode === "open" ? uiK : 1
    property bool dragging: false
    property string dragMask: ""
    readonly property bool docked: !widgetMode || mode === "prompt" || mode === "search" || mode === "hidden"
    readonly property bool floating: !docked && mode !== "open"
    readonly property string screenName: root.screen ? root.screen.name : ""
    function loadWidgetPos() {
        const size = desktop.screenSize(root)
        const p = activities.widgetPos(screenName, size.width, size.height)
        const q = desktop.snapWidget(p.x, p.y, 400, 38, root) // back on the screen if it changed size
        widgetCx = q.x === p.x ? p.x : Math.max(200, Math.min(size.width - 200, p.x))
        widgetY = Math.max(0, Math.min(size.height - 38, p.y))
    }
    function applyGeometry() {
        if (widgetMode && !docked) {
            // The card's window: elsewhere than Wayland it is the big one always. Switching from the small window to the big
            // one when the panel opens moves the window's top up (at the bottom of the screen) and the panel jumped there.
            winRect = desktop.placeWidget(root, dragging && desktop.layerShell ? 2 : (mode === "open" || !desktop.layerShell) ? 1 : 0, widgetCx, widgetY)
            geoWidget = true
        } else if (geoWidget) {
            geoWidget = false
            desktop.placeDocked(root)
        }
    }
    onWidgetModeChanged: { if (widgetMode) loadWidgetPos(); applyGeometry(); updateMask() }
    onDockedChanged: { applyGeometry(); updateMask() }
    // Wayland, while dragging: the window is the whole screen and the card moves inside it, nothing to place per step.
    // Windows and X11: the small window itself follows the pointer.
    property bool placingBatch: false // x and y are being set together: place the window once, when both are in
    onWidgetCxChanged: if (geoWidget && !placingBatch && !(dragging && desktop.layerShell)) applyGeometry()
    onWidgetYChanged: if (geoWidget && !placingBatch && !(dragging && desktop.layerShell)) applyGeometry()
    onDraggingChanged: { applyGeometry(); updateMask() }
    onWinRectChanged: updateMask()
    onGeoWidgetChanged: updateMask()
    onScreenChanged: { loadWidgetPos(); applyGeometry(); applyReserve() }
    Connections { target: activities; function onWidgetReset() { root.loadWidgetPos() } }
    // The same three steps for the card and for the open panel's title bar.
    property real dragStartCx: 0
    property real dragStartY: 0
    property point dragStartCursor
    function dragBegin() {
        dragStartCx = widgetCx
        dragStartY = widgetY
        dragStartCursor = desktop.cursorPos()
        dragPending = false
        dragging = true
    }
    // (lx, ly): how far the pointer is from where it was picked up, in the dragged item's own units (Wayland knows
    // nothing else); elsewhere the real pointer is read, so the window cannot run away from it.
    function dragMove(lx, ly, k) {
        if (desktop.layerShell) {
            dragStep(lx * k, ly * k)
            return
        }
        dragPending = true // the window is moved once per frame (dragFrame), not once per pointer event
    }
    property bool dragPending: false
    function dragFrame() {
        if (!dragPending)
            return
        dragPending = false
        const c = desktop.cursorPos()
        dragTo(c.x - dragStartCursor.x, c.y - dragStartCursor.y)
    }
    // Windows and X11: the real pointer is read, so the window cannot run away from it. Set from where the card was
    // picked up, x and y together, so the window is placed once per move (it used to go back to the start first).
    function dragTo(dx, dy) {
        const size = desktop.screenSize(root)
        const k = island.scale
        const w = island.targetWidth * k, h = island.targetHeight * k
        placingBatch = true
        widgetCx = Math.max(w / 2, Math.min(size.width - w / 2, dragStartCx + dx))
        widgetY = Math.max(0, Math.min(size.height - h, dragStartY + dy))
        placingBatch = false
        applyGeometry()
    }
    FrameAnimation { running: root.dragging && !desktop.layerShell; onTriggered: root.dragFrame() }
    function dragEnd() {
        dragFrame() // the last pointer move may not have had its frame yet
        dragging = false
        finishDrag()
    }
    function dragStep(dx, dy) { // the card moved by (dx, dy) screen pixels
        const size = desktop.screenSize(root)
        const k = island.scale
        const w = island.targetWidth * k, h = island.targetHeight * k
        widgetCx = Math.max(w / 2, Math.min(size.width - w / 2, widgetCx + dx))
        widgetY = Math.max(0, Math.min(size.height - h, widgetY + dy))
    }
    function finishDrag() {
        const k = island.scale
        const q = desktop.snapWidget(widgetCx, widgetY, island.targetWidth * k, island.targetHeight * k, root)
        widgetCx = q.x
        widgetY = q.y
        activities.setWidgetPos(screenName, widgetCx, widgetY)
    }
    property bool open: false
    property bool dwelled: false
    // Search from the notch (Shift + Space): the island turns into a search field with the matching apps under it.
    property bool searchOpen: false
    property bool searchFocused: false // the window has had the keys since the search opened
    function openSearch() {
        if (gaming.appFullScreen) // not over an app that fills the screen
            return
        open = false
        searchFocused = false
        searchOpen = true
        desktop.grabKeyboard(root, true) // exclusive for a moment, so the keys arrive without a click first
        searchGuard.restart()
        searchSettle.restart() // the window may already be "active": no change will tell us, so look again in a moment
    }
    // a result of the search box: the recording at that second, the file, the answers of a form, the task
    function openSearchResult(r) {
        closeSearch()
        if (r.kind === "recording") { audioOpen = { id: parseInt(r.ref), sec: r.startSec }; page = "audio" }
        else if (r.kind === "file") notch.open(r.ref)
        else if (r.kind === "form") { docsTab = "forms"; docsAction = "open-answers"; docsPick = r.ref; page = "docs" }
        else if (r.kind === "task") page = "tasks"
    }
    function closeSearch() {
        searchGuard.stop()
        searchOpen = false
        desktop.grabKeyboard(root, false)
        island.forceActiveFocus()
    }
    function debugSearch(text) { openSearch(); if (searchPanelLoader.item) searchPanelLoader.item.setQuery(text) } // `notch --shot-search fire`
    // Once the window has the keys it lets the exclusivity go: a click on another window then takes them, and that closes the search.
    onActiveChanged: {
        dbg("window active=" + active + " searchOpen=" + searchOpen)
        if (!searchOpen)
            return
        if (active) {
            searchFocused = true
            desktop.grabKeyboard(root, false)
        } else if (searchFocused) {
            closeSearch()
        }
    }
    Timer {
        id: searchSettle
        interval: 350
        onTriggered: if (root.searchOpen && root.active) { root.searchFocused = true; desktop.grabKeyboard(root, false) }
    }
    Timer { id: searchGuard; interval: 4000; onTriggered: if (root.searchOpen && !root.searchFocused) root.closeSearch() } // never got the keys: do not hang there
    property string page: "shelf" // shelf | preview | settings | note
    // Quick note being written/edited. The draft survives closing Notch until it is saved.
    property string noteId: ""       // empty = new note
    property string noteName: ""
    property string noteFormat: "txt"
    property string noteText: ""
    property var preview: ({})
    property string previewText: ""
    property var selection: []          // selected item ids
    property var cloudSelection: []
    property bool cloudSelectionMode: false
    property int selectionAnchor: -1    // view index Shift+click ranges start from
    property string editingCategory: "" // "" | "new" | category id being renamed
    property string editingName: ""
    property var pendingAssign: []      // ids to move into the category being created
    property bool chipDragOver: false
    // Set when a drag enters Notch, cleared on drop or when the pointer moves normally again. On
    // Wayland a DropArea can keep containsDrag after a drop that rebuilt the items under it
    // (e.g. a tile moved into a category), which would leave Notch stuck open.
    property bool dragLive: false
    property string infoText: ""        // short confirmation shown in the panel (saved, zip ready)
    Timer { id: infoTimer; interval: 3500; onTriggered: root.infoText = "" }
    // Single owner of the status banner timeout. Pages call shell.say(msg) or shell.say(msg, ttlMs).
    function say(msg, ttlMs) {
        infoText = msg
        if (ttlMs !== undefined && ttlMs > 0)
            infoTimer.interval = ttlMs
        else
            infoTimer.interval = 3500
        infoTimer.restart()
    }
    readonly property bool selecting: page === "shelf" && selection.length > 0
    readonly property bool inRemoved: notch.categoryFilter === "__removed__" // Recently removed view
    readonly property bool inCloud: notch.categoryFilter === "__cloud__"     // the cloud shelf (Settings → Files)
    onInCloudChanged: {
        cloudSelection = []
        cloudSelectionMode = false
    }
    property int dialogs: 0                                                  // file dialogs open now: the notch steps under the windows so they are not hidden by it
    onDialogsChanged: desktop.setBelowWindows(root, dialogs > 0)
    property var audioOpen: null                                              // {id, sec}: a recording to open, at that second (from an answer): the Audio page takes it
    property string docsAction: ""                                          // with docsTab "tools": the action to open ("mark", "stamp", "protect"…)
    property string cameraSection: "camera"                                // the Camera page: camera | record
    property string docsTab: ""                                             // with docsPick: the tab of the Documents page that takes the file ("" = study notes, "tools" = PDF tools)
    property string docsPick: ""                                            // a file of the shelf to summarize: the Documents page takes it when it opens
    property string cloudNote: ""                                           // the last thing that went wrong there, in the host's or the server's words
    // Dropdowns (AgentChoice) report here while their list is open: it hangs below the island, so without it the panel closes
    // when the pointer reaches the list and the part outside the island's shape is click-through.
    property int choicesOpen: 0
    readonly property bool anyMenu: choicesOpen > 0 || menu.visible || sendMenu.visible || assignMenu.visible || categoryMenu.visible || cloudMenu.visible || addMenu.visible || moreMenu.visible
                                    || toolsMenu.visible || extractPopup.visible || (settingsLoader.item !== null && settingsLoader.item.overlayOpen)
                                    || quickLookCard.visible || vaultPopup.visible || confirmDelete.visible || confirmClear.visible
                                    || (shareLoader.item !== null && shareLoader.item.visible) || incomingPopup.visible
                                    || removedMenu.visible || confirmCloudDelete.visible || (tasksPageLoader.item && tasksPageLoader.item.modalOpen)
                                    || (devPageLoader.item && devPageLoader.item.modalOpen)
                                    || (cameraPageLoader.item && cameraPageLoader.item.modalOpen)
                                    || removedChipMenu.visible
    readonly property bool dragOver: dragLive && (edgeDrop.containsDrag || islandDrop.containsDrag || chipDragOver)
    // Once it has started to open it stays open a moment, so a hover that blinks while the panel grows under a
    // still pointer (the input region changes with it) can't shut it again.
    Timer { id: holdTimer; interval: 450 }
    // `notch --debug-hover` prints what the pointer does at the top edge.
    readonly property bool debugHover: Qt.application.arguments.indexOf("--debug-hover") >= 0
    function dbg(what) { if (debugHover) console.log("hover", Date.now() % 100000, what, "mode=" + mode, "open=" + open, "dwelled=" + dwelled) }
    // With --debug-hover, frames that take longer than ~1.5 refreshes while the island moves.
    property double lastFrame: 0
    onFrameSwapped: {
        if (!debugHover)
            return
        const now = Date.now()
        if (lastFrame > 0 && now - lastFrame > 24 && (Math.abs(island.width - island.targetWidth) > 0.5 || Math.abs(island.height - island.targetHeight) > 0.5))
            dbg("slow frame " + (now - lastFrame) + " ms")
        if (dragging) // the time between frames while the card is being moved
            dbg("dragframe " + (lastFrame > 0 ? now - lastFrame : 0))
        lastFrame = now
    }
    readonly property bool engaged: !gaming.strict && (pinned || dwelled || holdTimer.running || (islandHover.hovered && mode !== "idle" && mode !== "prompt" && mode !== "search" && !floating)
                                    || dragOver || anyMenu || (dragging && mode === "open")
                                    // (the Dev hub closes like every page when the pointer leaves; a dialog or menu in it, or Pin, keeps it open)
                                    || dialogs > 0) // any file dialog, the ones of the pages too
    // hidden: only the top-edge strip is live. peek: copy in progress. open: full panel.
    // toast: a short system alert (charger, Bluetooth). Shown even while hidden, like Dynamic Island.
    property var toast: null // {kind, title, detail, icon, art, level, ms}
    // One place for what each kind of toast looks like: its colour and its glyph.
    function toastColorFor(kind, t) {
        switch (kind) {
        case "charging": case "battery": case "call": case "phone": case "wellbeing": return theme.success
        case "lowbattery": return theme.danger
        case "bluetooth": case "update": case "task": case "prayer": return accent
        case "timer": return theme.accent
        case "media": return theme.media
        case "file": case "desktop": return theme.info
        case "color": return t && t.detail ? t.detail : theme.textDim
        }
        return theme.textDim
    }
    function toastGlyphFor(kind) {
        switch (kind) {
        case "bluetooth": return "bluetooth"
        case "timer": return "timer"
        case "wellbeing": return "heart"
        case "call": case "phone": case "lowbattery": return "phone"
        case "task": return "check"
        case "update": return "download"
        case "media": return "music"
        case "file": return "folder"
        }
        return "notifications"
    }

    // ---- The toast on screen, the ones waiting, and how they change ----
    property var toastQueue: []          // waiting toasts (at most 5); a low battery or a missed call goes first
    property var shownToast: null        // what the card shows: it stays until the next one comes, so it does not blank while the island closes
    property bool toastShowing: false
    property real toastRoll: 0           // 0 at rest; 0 -> 1 the old toast going down; -1 -> 0 the new one coming from above
    property real toastLeft: 1           // 1 -> 0 over the toast's time: the line along the bottom of the card
    function startToast(t) {
        toast = t
        toastTimer.interval = t.ms
        toastTimer.restart()
        toastClock.stop()
        toastClock.duration = t.ms
        toastClock.start()
    }
    function pushToast(t, ms) {
        t.ms = ms || 3600
        if (gaming.active)
            return
        if (toast && toast.kind === t.kind && toast.title === t.title) { // the same news again: it replaces the one on screen
            startToast(t)
            return
        }
        if (toast) {
            const urgent = t.kind === "lowbattery" || t.kind === "call"
            const q = toastQueue.slice()
            const same = q.findIndex(x => x.kind === t.kind && x.title === t.title)
            if (same >= 0)
                q[same] = t
            else if (urgent)
                q.unshift(t)
            else
                q.push(t)
            if (q.length > 5)
                q.splice(urgent ? q.length - 1 : 0, 1) // the oldest waiting one goes (or the last, for an urgent newcomer)
            toastQueue = q
            return
        }
        startToast(t)
    }
    function nextToast() {
        if (toastQueue.length > 0) {
            const q = toastQueue.slice()
            const n = q.shift()
            toastQueue = q
            startToast(n)
        } else {
            toast = null
        }
    }
    NumberAnimation { id: toastClock; target: root; property: "toastLeft"; from: 1; to: 0; duration: 3200 }
    onToastChanged: {
        if (!toast) {
            toastShowing = false
            return
        }
        if (toastShowing && shownToast && shownToast.kind === toast.kind && shownToast.title === toast.title) {
            shownToast = toast // the same news again: no roll
        } else if (toastShowing) {
            if (activities.animations) {
                toastChange.restart()
            } else {
                shownToast = toast
                toastRoll = 0
            }
        } else {
            shownToast = toast
            toastShowing = true
            if (activities.animations)
                toastIn.restart()
            else
                toastRoll = 0
        }
    }
    NumberAnimation { id: toastIn; target: root; property: "toastRoll"; from: -1; to: 0; duration: 320; easing.type: Easing.OutCubic }
    SequentialAnimation {
        id: toastChange
        NumberAnimation { target: root; property: "toastRoll"; to: 1; duration: 130; easing.type: Easing.InQuad }
        ScriptAction { script: { root.shownToast = root.toast; root.toastRoll = -1 } }
        NumberAnimation { target: root; property: "toastRoll"; to: 0; duration: 260; easing.type: Easing.OutCubic }
    }
    // prompt: the stretch reminder asking. idle: the small clock pill when nothing else is going on.
    readonly property string mode: wellbeing.state === "reminding" || doomscroll.reminding ? "prompt" : searchOpen ? "search" : open ? "open" : toast && !gaming.active ? "toast"
                                 : live ? "peek" : idleShown ? "idle" : "hidden"

    // ---- Doomscrolling: quiet in a game or on a call ----
    Binding { target: doomscroll; property: "quiet"; value: gaming.active || root.call !== null }

    // ---- Tasks: a heads-up 15 minutes before a deadline and a note when it comes ----
    Connections {
        target: tasks
        function onTaskWarning(title) { root.showToast("task", title, "Due in 15 minutes", "check", 6000) }
        function onTaskDue(title) { root.showToast("task", title, "Deadline now", "check", 8000) }
    }

    // ---- Prayer times: a note when one comes, and a heads-up before ----
    Connections {
        target: prayer
        function onPrayerTime(name, time) { root.showToast("prayer", name, "It is time · " + time, "notifications", 9000); sounds.play("prayer") }
        function onPrayerSoon(name, minutes) { root.showToast("prayer", name, "In " + minutes + " minute" + (minutes === 1 ? "" : "s"), "notifications", 6000) }
        function onPlaceNote(text) { root.showToast("prayer", "Prayer times", text, "notifications", 7000) }
    }

    // ---- A new version: once, and not in the middle of a game, a call or a timer ----
    Binding { target: updates; property: "quiet"; value: gaming.active || root.call !== null || activities.timerKind !== "" }
    Connections {
        target: updates
        function onUpdateFound(version) {
            root.showToast("update", "Notch " + version + " is available", "Settings → About has the details", "download", 9000)
        }
    }

    // ---- Stretch reminder ----
    // A film, a call or a Pomodoro holds the reminder back (each can be switched off in Settings).
    Binding {
        target: wellbeing
        property: "busy"
        value: (wellbeing.pauseForMedia && media.playing)
               || (wellbeing.pauseForCalls && (root.call !== null || activities.micApps.length > 0 || activities.cameraApps.length > 0))
               || (wellbeing.pauseForPomodoro && activities.timerKind === "pomodoro")
               || gaming.active // never over a game
    }
    property double breakNow: Date.now()
    Timer {
        interval: 1000
        repeat: true
        running: wellbeing.state === "break"
        triggeredOnStart: true
        onTriggered: root.breakNow = Date.now()
    }
    readonly property double breakLeft: Math.max(0, wellbeing.breakEndsAt - breakNow)
    Connections {
        target: wellbeing
        function onBreakOver() { root.showToast("wellbeing", "Break's over", "Nicely done. Back to it", "chronometer", 5000) }
        function onEyeBreak() { root.showToast("wellbeing", "Rest your eyes", "Look at something far away for 20 seconds", "chronometer", 6000) }
    }

    // ---- Idle clock ----
    // Hidden while the window in front reaches this screen's top edge (a maximized browser's tabs, a title bar).
    readonly property bool idleCovered: dock.coveredScreen !== ""
                                        && (dock.coveredScreen === "*" || !root.screen || dock.coveredScreen === root.screen.name)
    // The capsule stays up whatever is in front (a maximised browser playing music used to hide it); only the
    // plain idle clock gives way to a window that reaches the top edge.
    readonly property bool idleShown: capsuleMode === "capsule" || capsuleMode === "widget" || (activities.idleClock && !idleCovered)
    readonly property bool taskShown: activities.taskInCapsule && tasks.hasNext
    // How many open deadlines feed the capsule ticker (0 = no task slate).
    readonly property int taskRadarCount: tasks.list.filter(t => t.hasDue && !t.done).length
    readonly property bool prayerShown: prayer.enabled && prayer.ready && prayer.inCapsule && prayer.hasNext
    property real idleNeed: 0 // the width the idle row asks for (see idleRow)
    readonly property bool infoShown: taskShown || prayerShown
    // With a task and a prayer both to show, the capsule says one, then the other, every 8 seconds.
    property int infoTurn: 0
    Timer { interval: 8000; repeat: true; running: root.taskShown && root.prayerShown && root.mode === "idle"; onTriggered: root.infoTurn++ }
    readonly property bool showPrayer: prayerShown && (!taskShown || infoTurn % 2 === 1)
    property date idleNow: new Date()
    Timer {
        interval: 5000
        repeat: true
        running: root.mode === "idle"
        triggeredOnStart: true
        onTriggered: root.idleNow = new Date()
    }

    // ---- Now playing in the capsule ----
    // The song takes the capsule over while it plays, and for 5 seconds after it stops or is paused (a change of song
    // or a short pause must not flash the clock); if nothing plays again by then, the idle capsule returns.
    property bool musicStale: false
    property bool musicGrace: false // the player went away a moment ago: the song stays a few seconds more
    Timer { id: graceTimer; interval: 5000; onTriggered: root.musicGrace = false }
    readonly property bool musicShown: (media.active && !musicStale) || musicGrace
    // The capsule has been showing music for a moment: from here a new song is a roll in the capsule, not a toast.
    property bool capSongSeen: false
    Timer { id: seenTimer; interval: 1500; onTriggered: root.capSongSeen = true }
    onMusicShownChanged: { if (musicShown) seenTimer.restart(); else { seenTimer.stop(); capSongSeen = false } }
    property real capPos: 0 // ms, read once a second while the capsule shows the song
    // What the capsule says: line 1 the sung line (else the title), line 2 the artist and album (else the song). A line
    // longer than the room glides sideways (MarqueeText); the capsule only widens for a sung line, up to nearly the window.
    readonly property bool capLyric: lyrics.enabled && lyrics.currentText !== "" // only a sung line widens the capsule; the song name stays at 400
    readonly property string capTitle: capLyric ? lyrics.currentText : media.title !== "" ? media.title : media.identity
    readonly property string capSub: capLyric ? (media.title !== "" ? media.title + (media.artist !== "" ? " · " + media.artist : "") : "")
        : [media.artist, media.album].filter(t => t !== "").join(" · ") || (media.title !== "" ? media.identity : "")
    readonly property string capTime: clock(capPos) + (media.lengthMs > 0 ? " / " + clock(media.lengthMs) : "")
    // which app is playing: what the second line says while the pointer rests on the capsule
    readonly property string capHover: media.identity
    TextMetrics { id: capLineSize; font.pixelSize: 13; font.weight: Font.DemiBold; text: root.capTitle }
    // margins + cover + wave + gaps + the microphone, camera, Discord and share icons, and a little spare
    TextMetrics { id: capTimeSize; font.pixelSize: 11; font.features: { "tnum": 1 }; text: root.capTime }
    readonly property real capOverhead: 2 * 24 + 30 + 26 + capTimeSize.advanceWidth + 4 * 10
                                        + (activities.micApps.length > 0 ? 25 : 0) + (activities.cameraApps.length > 0 ? 25 : 0) + (activities.discordState !== "off" ? 24 : 0) + (sharingNow ? 24 : 0) + 16
    readonly property real capMaxWidth: ((widgetMode ? 720 : root.width) - 40) / capsuleScale
    readonly property real capWidth: !capLyric ? 430 : Math.min(capMaxWidth, Math.max(430, capLineSize.advanceWidth + capOverhead))
    // the colour of the cover, for the wave and the progress line
    ArtColor { id: capColor; source: media.artUrl; fallback: theme.media }
    // A new song: the old one leaves downward and the new one comes in from above (the cover and both lines together).
    // What is shown is swapped at the middle of the roll; a sung line changing is not a new song and just fades.
    property real capRoll: 0 // 0 at rest; 0 -> 1 the old song going down; -1 -> 0 the new one arriving
    property bool capSwitching: false
    property string shownTitle: capTitle
    property string shownSub: capSub
    property url shownArt: media.artUrl
    onCapTitleChanged: if (!capSwitching && media.active) shownTitle = capTitle // when the player goes, the last song stays
    onCapSubChanged: if (!capSwitching && media.active) shownSub = capSub
    readonly property url artNow: media.artUrl
    onArtNowChanged: if (!capSwitching && media.active) shownArt = artNow
    // The song the capsule shows. A plain value on purpose: written as a binding it was already the new key when the handler below
    // compared it, so the roll never started. Title and artist only: the cover arrives a moment later and just swaps in.
    property string capLastKey: ""
    SequentialAnimation {
        id: capChange
        ScriptAction { script: root.capSwitching = true }
        NumberAnimation { target: root; property: "capRoll"; to: 1; duration: 150; easing.type: Easing.InQuad }
        ScriptAction { script: { root.shownTitle = root.capTitle; root.shownSub = root.capSub; root.shownArt = root.artNow; root.capRoll = -1 } }
        NumberAnimation { target: root; property: "capRoll"; to: 0; duration: 300; easing.type: Easing.OutCubic }
        ScriptAction { script: { root.capSwitching = false; root.shownArt = root.artNow } } // a cover that came during the roll
    }
    Timer { id: pauseTimer; interval: 5000; onTriggered: root.musicStale = true }
    Timer {
        interval: 1000
        repeat: true
        running: root.musicShown && root.mode === "idle"
        triggeredOnStart: true
        onTriggered: root.capPos = media.positionMs()
    }
    Connections {
        target: media
        function onChanged() {
            if (media.active) {
                root.musicGrace = false
                graceTimer.stop()
            } else if (!root.musicGrace && root.mode === "idle") {
                root.musicGrace = true // the song stays on the capsule for a moment
                graceTimer.restart()
            }
            if (media.playing || !media.active) {
                root.musicStale = false
                pauseTimer.stop()
            } else if (!pauseTimer.running && !root.musicStale) {
                pauseTimer.restart()
            }
            root.capPos = media.positionMs()
            const key = media.title + "|" + media.artist
            if (media.active && key !== root.capLastKey) {
                const firstSong = root.capLastKey === ""
                root.capLastKey = key
                if (!firstSong && activities.animations && root.mode === "idle" && root.musicShown)
                    capChange.restart()
                else {
                    root.shownTitle = root.capTitle; root.shownSub = root.capSub; root.shownArt = root.artNow
                }
            }
        }
        function onTrackChanged() { root.musicStale = false }
    }

    // ---- Lyrics follow the song ----
    // The player is read once a second; in between the clock runs on its own, so the lines change on time.
    property real lyricsRead: 0
    property double lyricsReadAt: 0
    Timer {
        interval: 250
        repeat: true
        triggeredOnStart: true
        running: lyrics.state === "synced" && media.active
                 && ((root.mode === "idle" && root.musicShown) || (root.mode === "open" && root.page === "music"))
        onTriggered: {
            const now = Date.now()
            if (!media.playing || now - root.lyricsReadAt > 1000) {
                root.lyricsRead = media.positionMs()
                root.lyricsReadAt = now
            }
            lyrics.setPosition(root.lyricsRead + (media.playing ? now - root.lyricsReadAt : 0))
        }
    }

    // ---- Live activities: what's going on, shown in the closed notch (most important first) ----
    property var call: null // {who, device} while the phone rings
    Timer { id: callTimer; interval: 45000; onTriggered: root.call = null }
    property double liveNow: 0
    Timer {
        interval: 500
        repeat: true
        running: activities.timerKind !== "" && !root.open
        triggeredOnStart: true
        onTriggered: root.liveNow = activities.timerMs()
    }
    function clock(ms) {
        const total = Math.round(ms / 1000)
        const h = Math.floor(total / 3600), m = Math.floor(total / 60) % 60, s = total % 60
        const two = n => (n < 10 ? "0" : "") + n
        return (h > 0 ? h + ":" + two(m) : two(m)) + ":" + two(s)
    }
    function formatBytes(b) {
        return b >= 1073741824 ? (b / 1073741824).toFixed(1) + " GB" : b >= 1048576 ? (b / 1048576).toFixed(1) + " MB"
             : Math.max(1, Math.round(b / 1024)) + " KB"
    }
    readonly property int shareSessions: share.activeCount + nearby.activeCount
    readonly property bool sharingNow: shareSessions > 0
    // {kind, title, detail, progress (0-1, -1 none), color}
    readonly property var live: {
        if (assistant.state !== "idle") // a voice command: listening, thinking, or what it did
            return { kind: "assistant", progress: -1, detail: "", color: assistant.state === "error" ? theme.warn : theme.accent,
                     title: assistant.state === "listening" ? "Say: “" + assistant.hint + "”" : assistant.state === "thinking" ? (assistant.heard !== "" ? assistant.heard : "Thinking…") : assistant.result }
        if (call)
            return { kind: "call", title: call.who, detail: "Calling", progress: -1, color: theme.success }
        if (recorder.picking) // the system's window asks what to record: the notch is out of its way
            return { kind: "record", title: "Choose what to share…", detail: "", progress: -1, color: theme.accent }
        if (recorder.phase === "countdown")
            return { kind: "record", title: "Recording starts", detail: String(recorder.countdown), progress: -1, color: theme.danger }
        if (recorder.phase === "finishing" || recorder.phase === "mixing")
            return { kind: "record", title: "Saving the recording…", detail: "", progress: -1, color: theme.accent }
        if (recorder.recording) // the screen recorder runs: the way back to it, also with the panel closed
            return { kind: "record", title: recorder.target !== "" ? "Recording " + recorder.target : "Recording screen", detail: clock(recorder.elapsed * 1000), progress: -1, color: theme.danger }
        if (wellbeing.state === "break") {
            const tips = wellbeing.tips
            const total = wellbeing.breakMinutes * 60000
            return { kind: "break", color: theme.success, detail: clock(breakLeft), progress: total > 0 ? 1 - breakLeft / total : -1,
                     title: wellbeing.userActive ? "Still on a break" : tips[Math.floor(breakNow / 20000) % tips.length] }
        }
        if (activities.timerKind !== "") {
            const total = activities.timerTotalMs
            return { kind: "timer", title: activities.timerLabel + (activities.timerRunning ? "" : " · paused"),
                     detail: clock(liveNow), progress: total > 0 ? 1 - liveNow / total : -1,
                     color: activities.timerLabel === "Break" ? theme.success : theme.accent }
        }
        const t = nearby.activity
        if (t && t.peer !== undefined)
            return { kind: "transfer", title: (t.direction === "out" ? "Sending to " : "Receiving from ") + t.peer,
                     detail: t.progress >= 0 ? Math.round(t.progress * 100) + "%" : "", progress: t.progress, color: theme.info }
        const downloads = activities.downloads
        if (downloads.length > 0) {
            const d = downloads[0]
            return { kind: "download", title: d.name, progress: -1, color: theme.info,
                     detail: formatBytes(d.bytes) + (d.speed > 1024 ? " · " + formatBytes(d.speed) + "/s" : "")
                             + (downloads.length > 1 ? " · +" + (downloads.length - 1) : "") }
        }
        // Something is being shared by QR or to a computer: the way back to it once the panel is closed. (Under a song the
        // capsule keeps its place and shows a small mark instead.)
        if (sharingNow && !musicShown)
            return { kind: "share", title: "Sharing " + shareSessions + (shareSessions === 1 ? " session" : " sessions"), detail: "tap to open", progress: -1, color: theme.accent }
        // Scrolling a short-form feed for a while (under a song the capsule keeps its place: the warning still comes)
        if (doomscroll.site !== "" && doomscroll.minutes >= 5 && !musicShown)
            return { kind: "doomscroll", title: "Scrolling " + doomscroll.siteName, detail: doomscroll.minutes + " min", progress: -1, color: theme.warn }
        if (notch.batchLabel !== "") // a big remove / restore / delete in steps
            return { kind: "copy", title: notch.batchLabel + "…", detail: String(notch.count), progress: -1, color: theme.accent }
        if (vision.busy) // the picture model is looking at a picture: it takes a while, and can be stopped
            return { kind: "copy", title: vision.status, detail: "", progress: -1, color: theme.accent, cancellable: true, vision: true }
        if (notch.copyLabel !== "") // a copy or zip with its progress, and a way to stop it
            return { kind: "copy", title: notch.copyLabel, detail: notch.copyDetail, progress: notch.copyFraction, color: theme.accent, cancellable: true }
        if (notch.copying > 0)
            return { kind: "copy", title: "Copying " + notch.copying + (notch.copying === 1 ? " file" : " files"),
                     detail: String(notch.count), progress: -1, color: theme.accent }
        return null
    }

    // Settings and the share window are built the first time they are needed, not at start-up (memory).
    function settingsPage() { settingsLoader.active = true; return settingsLoader.item }
    function sharePopup() { shareLoader.active = true; return shareLoader.item }
    // The open Files page is short; a panel that stays tall on it (seen only in real use) writes down what makes it tall, in height.log of the data folder.
    function heightReport() {
        const parts = []
        for (let i = 0; i < panel.children.length; ++i) {
            const c = panel.children[i]
            if (c.visible && c.height > 40)
                parts.push(i + ":" + String(c).split("(")[0] + " h=" + Math.round(c.height) + " ih=" + Math.round(c.implicitHeight))
        }
        return page + " island=" + Math.round(island.height) + " target=" + Math.round(island.targetHeight) + " panel=" + Math.round(panel.implicitHeight) + " share=" + Math.round(shareNeed)
               + " dialogs=" + dialogs + " win=" + Math.round(root.height) + " scale=" + island.scale.toFixed(2) + " transitioning=" + island.transitioning
               + " children{" + parts.join("; ") + "}"
    }
    Timer {
        id: tallWatch
        interval: 2500
        running: root.mode === "open" && root.page === "shelf" && !island.transitioning && island.height > 420
        repeat: true
        property int logged: 0
        onTriggered: if (logged++ < 3) notch.debugLog(root.heightReport())
        onRunningChanged: if (!running) logged = 0
    }
    // `notch --ui-check`: what must hold on every page once it has settled. Each rule comes from a layout bug that really happened.
    // -> a list of problems (empty: fine).
    function uiCheck() {
        const out = []
        const layers = [toastRow, liveRow, idleRow, capRow, searchLayer, promptLayer, openLayer]
        if (!island.transitioning) {
            const shown = layers.filter(l => l.visible && l.opacity > 0.02)
            if (shown.length > 1)
                out.push("several island layers are visible at once (" + shown.length + "): the old one did not fade out")
        }
        if (mode === "open" && !island.transitioning && panel.implicitHeight > island.height + 2)
            out.push("the page is taller than the island (" + Math.round(panel.implicitHeight) + " > " + Math.round(island.height) + "): part of it is cut off")
        if (mode === "open" && !island.transitioning && island.y + island.height * island.scale > root.height + 1)
            out.push("the open panel runs past the bottom of the window (" + Math.round(island.y + island.height * island.scale) + " > " + Math.round(root.height) + "): the lowest part is cut off")
        // A page that is not open must not stay loaded in the panel: it keeps its height, and the panel stays tall (a loader whose `active`
        // binding was broken by an assignment did exactly this with the Note page).
        const pageLoaders = {note: notePageLoader, timer: timerPageLoader, tasks: tasksPageLoader, dev: devPageLoader}
        for (const name in pageLoaders)
            if (page !== name && pageLoaders[name].active && pageLoaders[name].visible)
                out.push("the " + name + " page stays loaded and visible on the " + page + " page: it keeps the panel tall")
        let seen = 0
        const walk = (it, path) => {
            if (!it || !it.visible || seen > 4000)
                return
            ++seen
            const isLoader = it.sourceComponent !== undefined && it.status !== undefined
            if (isLoader && it.active === false && it.parent && it.parent.spacing !== undefined)
                out.push("a Loader that is not loaded is still visible inside a layout, so it takes room and spacing (y=" + Math.round(it.y) + ", in " + path + ")")
            if (isLoader && it.active === true && it.status === Loader.Ready && it.item && it.item.visible
                && it.item.implicitHeight <= 0 && it.item.height <= 0 && it.height <= 0)
                out.push("a loaded section has no height (y=" + Math.round(it.y) + ", in " + path + ")")
            for (let i = 0; i < it.children.length; ++i)
                walk(it.children[i], path + "/" + (it.children[i].objectName || it.children[i].toString().replace(/\(0x[0-9a-f]+\)/, "").replace(/_QML_\d+/, "")))
        }
        if (mode === "open")
            walk(panel, "panel")
        return out
    }

    function debugDev(section) {
        Qt.callLater(() => {
            if (!devPageLoader.item) return
            devPageLoader.item.tab = "agent"
            if (section === "agent-config")
                Qt.callLater(() => devPageLoader.item.debugAgentConfig())
        })
    }
    function debugSettings(section) { // "general" or "general:300" (scrolled down by that much)
        const parts = section.split(":")
        settingsPage().category = parts[0]
        if (parts.length > 1) settingsPage().scrollTo(Number(parts[1]))
    }
    function _unusedDebugSettings(section) { settingsPage().category = section } // `notch --shot-settings file.png <section>`
    // `notch --shot-page file.png share-ready|share-pin|share-many|share-list`: a note is shared on "This WiFi" and the dialog shown
    function debugShareReady(kind) {
        const count = kind === "many" || kind === "list" ? 3 : 1
        for (let i = 0; i < count; ++i)
            notch.addTextNote("A note to share through the QR code, number " + (i + 1) + ".\n")
        Qt.callLater(() => {
            const pop = sharePopup()
            const ids = notch.visibleIds()
            pop.openFor(ids.slice(0, count))
            pop.debugBegin(kind === "pin" ? "482193" : "", kind === "limits")
            if (kind === "list") {
                pop.openFor(ids.slice(0, 1)) // a second share
                pop.debugBegin("")
                pop.view = "sessions"
            }
        })
    }
    function debugShare() { const pop = sharePopup(); pop.openFor([]); pop.optionsOpen = true; pop.maxDownloads = 3; pop.maxPeople = 3 } // `notch --shot-page file.png share`: the share window, for a picture
    // `notch --shot-page x.png camera-record-test`: a camera-only recording of a few seconds, made and put together for real (main.cpp waits for it)
    function debugRecord(seconds, what) {
        const page = cameraPageLoader.item
        const view = page ? page.recordView() : null
        if (view) view.debugRun(seconds, what)
        return !!view
    }
    function stepAside() { // close to the capsule, whatever kept the panel open (the recorder calls it while the system asks what to share)
        pinned = false
        dwelled = false
        open = false
    }
    function showRecorder() { // Camera -> Record screen, with the recording on it
        cameraSection = "record"
        pinned = true
        page = "camera"
    }
    function showShares() {
        pinned = true // opens the panel and keeps it while the shares are looked at
        page = "shelf"
        Qt.callLater(() => sharePopup().openSessions())
    }

    // `notch --shot-page file.png toast-<kind>`: one toast of that kind (or "queue": three in a row), for a picture.
    function debugToast(kind, art) {
        const demo = {
            charging: { kind: "charging", title: "Charger connected", detail: "82% · charging", icon: "", level: 82 },
            lowbattery: { kind: "lowbattery", title: "Battery low", detail: "12% left", icon: "battery-low", level: 12 },
            bluetooth: { kind: "bluetooth", title: "WH-1000XM5", detail: "Connected", icon: "audio-headphones", level: 74 },
            media: { kind: "media", title: "Lebih Beruntung Sendiri", detail: "Pasha Dewangga", icon: "", level: -1, art: art },
            file: { kind: "file", title: "Added to the shelf", detail: "report.pdf", icon: "application-pdf", level: -1, art: "" },
            color: { kind: "color", title: "Color copied", detail: "#3FA7F5", icon: "color", level: -1 },
            timer: { kind: "timer", title: "Tea is ready", detail: "Timer finished", icon: "", level: -1 },
            call: { kind: "call", title: "Missed call", detail: "Ana", icon: "", level: -1 },
            task: { kind: "task", title: "Send the report", detail: "Due in 15 minutes", icon: "", level: -1 },
            prayer: { kind: "prayer", title: "Dhuhr · Zuhur", detail: "It is time · 11:39", icon: "", level: -1 },
            update: { kind: "update", title: "Notch 0.12.4 is available", detail: "Settings → About has the details", icon: "", level: -1 },
            wellbeing: { kind: "wellbeing", title: "Rest your eyes", detail: "Look at something far away for 20 seconds", icon: "", level: -1 },
            desktop: { kind: "desktop", title: "Notification from Thunderbird", detail: "Weekly planning", icon: "", level: -1 }
        }
        const list = kind === "queue" ? ["task", "charging", "lowbattery", "prayer"] : [kind]
        for (const k of list)
            if (demo[k])
                pushToast(Object.assign({ art: "" }, demo[k]), 30000)
    }

    // In the OneDesk look the desktop's own popups announce these (with their text, buttons and history), so the notch does not say
    // them a second time. It keeps what is live or its own: charger, Bluetooth, music, a ringing phone, timers, tasks.
    // ("call" is only the missed call here; a ringing one goes through callTimer.)
    readonly property var deskTells: theme.onedesk ? ["desktop", "phone", "call", "lowbattery"] : []
    function showToast(kind, title, detail, icon, ms) {
        if (deskTells.includes(kind))
            return
        if (root.open) {
            root.infoText = title + (detail ? " · " + detail : "")
            infoTimer.restart()
            return
        }
        root.pushToast({ kind: kind, title: title, detail: detail, icon: icon, art: "", level: -1 }, ms || 3600)
    }
    Connections {
        target: activities
        function onTimerFinished(title, detail) { root.showToast("timer", title, detail, "chronometer", 6000) }
    }
    property var phoneLowWarned: ({})
    Connections {
        target: kdeconnect
        function onPhoneCall(event, who, device) {
            if (!activities.phoneAlerts)
                return
            if (event === "ringing") {
                root.call = { who: who, device: device }
                callTimer.restart()
                return
            }
            root.call = null
            if (event === "missedCall")
                root.showToast("call", "Missed call", who, "smartphone", 6000)
        }
        // Just who it's from ("WhatsApp · Mom"): a whole message doesn't fit the notch and may be private.
        function onPhoneNotification(app, title, text, device) {
            if (!activities.phoneAlerts || !(app || title))
                return
            root.showToast("phone", app ? "Notification from " + app : "Notification", title || device, "smartphone", 4500)
        }
        function onPhoneBattery(charge, charging, device) {
            if (!activities.phoneAlerts)
                return
            const warned = root.phoneLowWarned
            if (charging || charge > 20) {
                warned[device] = false
            } else if (charge <= 15 && !warned[device]) {
                warned[device] = true
                root.showToast("lowbattery", device + " battery low", charge + "%", "smartphone", 5000)
                sounds.play("warning") // every screen's notch gets here: Sounds plays it once
            }
            root.phoneLowWarned = warned
        }
    }

    Connections {
        target: desktopNotifications
        // Other apps on this computer: who it's from and the title, like the phone's.
        function onNotification(app, title, icon) {
            root.showToast("desktop", app ? "Notification from " + app : "Notification", title, "notifications", 4500)
        }
    }

    Timer { id: toastTimer; interval: 3200; onTriggered: root.nextToast() }
    Connections {
        target: kdeconnect
        function onSent(count, deviceName, error) {
            root.infoText = error !== "" ? "Couldn't send to " + deviceName + ": " + error
                                         : "Sent " + count + (count === 1 ? " file to " : " files to ") + deviceName
            infoTimer.restart()
        }
    }
    Connections {
        target: notch
        function onNotice(title, detail, icon, art) {
            if (root.open) {
                root.infoText = title + (detail ? " · " + detail : "")
                infoTimer.restart()
                return
            }
            root.pushToast({ kind: icon === "color" ? "color" : "file", title: title, detail: detail, icon: icon, art: art, level: -1 }, 3200)
        }
    }
    Connections {
        target: media
        function onTrackChanged(title, artist, art) {
            if (!notch.alerts || root.open)
                return
            if (root.capSongSeen && root.mode === "idle" && root.capsuleMode !== "hidden")
                return // the capsule has been showing songs: it rolls to the new one itself, no second notice
            // (the first song after a silence is announced by the toast, and the capsule takes over from it)
            root.pushToast({ kind: "media", title: title, detail: artist, icon: "", art: art, level: -1 }, 3200)
        }
    }
    Connections {
        target: systemEvents
        function onAlert(kind, title, detail, icon, level) {
            if (!notch.alerts || root.deskTells.includes(kind))
                return
            root.pushToast({ kind: kind, title: title, detail: detail, icon: icon, art: "", level: level }, kind === "lowbattery" ? 5000 : 3200) // warnings stay a little longer
        }
    }

    onEngagedChanged: {
        dbg("engaged=" + engaged)
        if (engaged) {
            if (!open)
                holdTimer.restart()
            closeTimer.stop()
            if ((mode === "toast" && toast && toast.kind === "media") || (mode === "idle" && musicShown))
                page = "music" // pointing at the now-playing alert or the capsule opens just the player
            else if (mode === "toast" && toast && toast.kind === "task")
                page = "tasks" // pointing at a task reminder opens the list
            else if (mode === "peek" && live && live.kind === "timer")
                page = "timer" // and the running timer's pill opens the timer
            else if (mode === "peek" && live && live.kind === "record") {
                cameraSection = "record" // and the recording's pill opens the recorder
                page = "camera"
            }
            open = true
        } else {
            closeTimer.restart()
        }
    }
    onOpenChanged: {
        dbg("open=" + open)
        applyGeometry()
        if (open)
            return
        page = "shelf"
        floorW = floorH = 0 // the next opening starts at the size of its own page
        editingCategory = ""
        clearSelection()
        vaultLockTimer.restart()
    }
    // Locked categories close with Notch, after a short grace so a file just dragged out or opened
    // can still be read by the other app.
    Timer {
        id: vaultLockTimer
        interval: 5000
        onTriggered: if (!root.open) notch.lockVault()
    }
    Connections {
        target: media
        function onChanged() { if (!media.active && root.page === "music") root.page = "shelf" }
    }
    onDragOverChanged: if (dragOver) page = "shelf" // a file being dragged in: show where it lands
    onAnyMenuChanged: { updateMask(); if (anyMenu) desktop.raiseOnTop(root) } // a popup must not open under a peer window
    Timer { id: closeTimer; interval: 110; onTriggered: root.open = false }
    // Dwell before revealing, so flinging the mouse up to a tab doesn't pop the panel.
    Timer { id: dwellTimer; interval: 160; onTriggered: root.dwelled = true }

    // Windows + Low memory mode (software renderer): the window is layered and the shell hit-tests
    // by pixel alpha, not SetWindowRgn. A 1/255-alpha strip over the same live rect is invisible but
    // gives the pointer something to land on (HoverHandler on the 3px edge alone never fires).
    property rect liveHit: Qt.rect(0, 0, 0, 0)
    readonly property bool softHitTest: memtune.running && !desktop.layerShell
    Rectangle {
        id: softHit
        // Painted for the Windows layered hit-test (pixel alpha only); QML hover still goes to edge/island.
        enabled: false
        visible: root.softHitTest && root.liveHit.width > 0 && root.liveHit.height > 0
        x: root.liveHit.x
        y: root.liveHit.y
        width: root.liveHit.width
        height: root.liveHit.height
        color: Qt.rgba(0, 0, 0, 1 / 255)
    }

    // Everything outside the live area is click-through. Opening changes the mode and both target sizes in one go: the
    // mask is set once afterwards (on Windows each call is a synchronous SetWindowRgn that can hold up the first frame).
    function updateMask() { Qt.callLater(applyMask) }
    function applyMask() {
        // Gaming mode over a full-screen app: the notch stays on screen but nothing can be reached. On Wayland an empty input
        // region does it (one corner pixel stays, as an empty mask means none). Elsewhere (Windows) a mask also clips what is
        // drawn, so the mask stays the notch's own shape and the window is made click-through instead (setClickThrough).
        let live = Qt.rect(0, 0, width, height)
        if (gaming.strict && desktop.layerShell) {
            live = Qt.rect(0, height - 1, 1, 1)
            desktop.setInputRegion(root, live)
        } else if (anyMenu) {
            desktop.setInputRegion(root, live)
        } else if (geoWidget) { // the card (or its panel) in its own window
            if (dragging) { // once: a mask change at every step makes a Windows window flash
                if (dragMask !== width + "x" + height) {
                    dragMask = width + "x" + height
                    desktop.setInputRegion(root, live)
                }
            } else {
                dragMask = ""
                // Where the card is and where it is going (a panel opening at the bottom grows upward, so its top moves): the
                // mask covers both, with a margin, and stays inside the window.
                const slack = maskSettle.running ? 24 : 6
                const k = root.islandK
                const w = Math.min(width, Math.max(island.width, island.targetWidth) * k + 2 * slack)
                const goalTop = Math.max(0, Math.min(height - island.targetHeight * k - 2, widgetY - winRect.y))
                const top = Math.max(0, Math.min(island.y, goalTop) - slack)
                const bottom = Math.min(height, Math.max(island.y + island.height * k, goalTop + island.targetHeight * k) + slack)
                const mid = Math.max(w / 2, Math.min(width - w / 2, widgetCx - winRect.x))
                live = Qt.rect(mid - w / 2, top, w, bottom - top)
                desktop.setInputRegion(root, live)
            }
        } else if (mode === "hidden" || (mode === "idle" && capsuleMode !== "capsule")) { // the idle clock is see-through for clicks; the top edge opens Notch (the capsule itself can be pointed at)
            live = Qt.rect(edge.x, 0, edge.width, 3)
            desktop.setInputRegion(root, live)
        } else {
            // Covers where the island is going, not where it is this frame: a native mask change per animation
            // frame is what made opening lag on Windows. A little slack while it moves, so the spring's overshoot
            // is not clipped; maskSettle tightens it once the island has come to rest.
            const slack = maskSettle.running ? 24 : 0
            const k = root.mode === "idle" || root.mode === "open" ? root.islandK : 1
            const w = Math.max(island.width, island.targetWidth) * k + 2 * slack
            const h = Math.max(island.height, island.targetHeight, edge.height) * k + slack + floatTop
            live = Qt.rect((width - w) / 2, 0, w, h)
            desktop.setInputRegion(root, live)
        }
        // Same rect for the software hit-test strip (empty when GPU / Wayland use setMask).
        root.liveHit = root.softHitTest ? live : Qt.rect(0, 0, 0, 0)
    }
    // Glass: the desktop blurs what is behind the island (KWin; nothing where it cannot) while the island is see-through.
    property bool blurOn: false // the desktop has been asked to blur behind this window
    function updateBlur() {
        if (!activities.glass || !desktop.canBlur || island.height < 4 || mode === "hidden") {
            if (blurOn) { // only undo what was asked: with Glass off the window is never touched
                blurOn = false
                desktop.setBlurRegion(root, Qt.rect(0, 0, 0, 0), 0)
            }
            return
        }
        blurOn = true
        // The island as it is now (not where it is going), so the blur never shows past its edge; the edge look's concave
        // shoulders are left out.
        const k = root.islandK
        const inset = island.roundShape ? 0 : island.shoulder * k
        const w = island.width * k - 2 * inset, h = island.height * k
        desktop.setBlurRegion(root, Qt.rect(island.x + (island.width * (1 - k)) / 2 + inset, island.y, w, h), island.roundShape ? island.roundRadius : Math.min(24, h / 2))
    }
    // While the island springs to its size the blur follows it, a few times a second at most.
    Timer { id: blurFollow; interval: 40; onTriggered: root.updateBlur() }
    // ...and once more when it has stopped, so the blur is never left at an in-between size (a bigger rectangle than the island,
    // seen after changing page) when the last change fell while blurFollow was still counting.
    Timer { id: blurSettle; interval: 120; onTriggered: root.updateBlur() }
    Connections {
        target: island
        function onWidthChanged() { if (activities.glass) { if (!blurFollow.running) blurFollow.start(); blurSettle.restart() } }
        function onHeightChanged() { if (activities.glass) { if (!blurFollow.running) blurFollow.start(); blurSettle.restart() } }
    }
    Connections { target: activities; function onSettingsChanged() { root.updateBlur() } }
    function maskMoving() {
        maskSettle.restart()
        updateMask()
    }
    Timer { id: maskSettle; interval: 350; onTriggered: { root.updateMask(); root.updateBlur() } }
    onVisibleChanged: { updateMask(); applyReserve() }
    onModeChanged: { stir(); applyGeometry(); updateMask(); updateBlur(); memtune.setPanelIdle(mode === "idle" || mode === "hidden"); if (mode === "idle" || mode === "hidden") trimTimer.restart() }
    Connections { target: codingAgent; function onBusyChanged() { memtune.setBusy(codingAgent.busy) } }
    // A little after the panel has closed, freed memory goes back to the system.
    Timer { id: trimTimer; interval: 15000; onTriggered: { if (codingAgent.busy) restart(); else { if (memtune.freeWhenIdle) codingAgent.releaseIdle(); memtune.trim() } } }

    // ---- The cat: what it shows, from what is going on (the most pressing first) ----
    readonly property bool mascotOn: activities.mascot && !gaming.active
    property string flashMood: ""   // a reaction that passes: the agent finished, a voice command worked
    property bool catAsleep: false
    property double lastStir: Date.now()
    function stir() { lastStir = Date.now(); catAsleep = false }
    function flash(m) { flashMood = m; flashTimer.restart(); stir() }
    function toastMood(kind) {
        switch (kind) {
        case "charging": case "bluetooth": case "file": return "happy"
        case "lowbattery": return "worried"
        case "media": return "music"
        case "color": case "update": return "surprised"
        case "timer": case "task": return "excited"
        case "call": return "sad" // a missed one
        case "wellbeing": return "love"
        default: return "calm"
        }
    }
    function liveMood(kind) {
        switch (kind) {
        case "assistant": return assistant.state === "listening" ? "listening" : assistant.state === "thinking" ? "thinking" : assistant.state === "error" ? "confused" : "happy"
        case "call": return "excited"
        case "break": return "love"
        case "transfer": case "download": case "copy": return "munch"
        case "share": return "happy"
        case "doomscroll": return "worried"
        default: return "calm"
        }
    }
    readonly property string mascotMood: {
        if (assistant.state === "listening") return "listening"
        if (assistant.state === "thinking") return "thinking"
        if (assistant.state === "error") return "confused"
        if (codingAgent.busy) return "thinking"
        if (flashMood !== "") return flashMood
        if (live) return liveMood(live.kind)
        if (media.playing) return "music"
        return catAsleep ? "sleepy" : "calm"
    }
    Timer { id: flashTimer; interval: 3500; onTriggered: root.flashMood = "" }
    Timer { // after a while with nothing happening the cat dozes off; any news wakes it
        interval: 15000
        repeat: true
        running: root.mascotOn && root.mode === "idle" && !root.catAsleep
        onTriggered: if (Date.now() - root.lastStir > 90000) root.catAsleep = true
    }
    onLiveChanged: stir()
    onShownToastChanged: stir()
    Connections {
        target: codingAgent
        function onBusyChanged() { if (!codingAgent.busy) root.flash(codingAgent.lastError !== "" ? "worried" : "happy") }
    }
    Connections {
        target: assistant
        function onStateChanged() { if (assistant.state === "done") root.flash("happy") }
    }
    // The agent finished while the panel was closed: what its work built up goes back too.
    Connections {
        target: codingAgent
        function onBusyChanged() { if (!codingAgent.busy && (root.mode === "idle" || root.mode === "hidden")) trimTimer.restart() }
    }
    // Settings and the share dialog are built when first wanted; a minute or two after they are closed they go again (they are
    // some 20 MB), and are built anew the next time.
    property string settingsCategory: "general" // which Settings section was open, kept while the page is unloaded
    Timer {
        interval: 60000
        repeat: true
        running: settingsLoader.active || shareLoader.active
        onTriggered: {
            if (settingsLoader.active && root.page !== "settings" && !(settingsLoader.item && settingsLoader.item.overlayOpen))
                settingsLoader.active = false
            if (shareLoader.active && !(shareLoader.item && shareLoader.item.visible))
                shareLoader.active = false
            trimTimer.restart()
        }
    }
    Connections {
        target: gaming
        function onChanged() {
            desktop.setClickThrough(root, gaming.strict)
            root.applyReserve() // the room kept at the top is given back while a full-screen app is in front, and kept again after
            root.updateMask()
            if (gaming.active) { // a full-screen app arrived: let go of the pointer and close
                root.toastQueue = []
                root.toast = null
                toastTimer.stop()
                root.dwelled = false
                root.open = false
            }
        }
    }

    // Files or text from outside Notch; drags of Notch's own tiles/chips carry a source and are ignored.
    function isFileDrop(drag) {
        return (drag.hasUrls || drag.hasText) && !drag.source
    }

    function acceptDrop(d) {
        dragLive = false
        if (!d.source && !d.hasUrls && d.hasText) { // a text selection, not a file
            notch.addTextNote(d.text, notch.categoryFilter)
            d.acceptProposedAction()
        } else if (isFileDrop(d)) {
            // A picture with a blob: address cannot be fetched from outside its tab; when the browser also hands over the picture itself, that is kept.
            const blob = d.hasUrls && d.urls.some(u => String(u).indexOf("blob:") === 0)
            const image = blob ? d.formats.find(f => String(f).indexOf("image/") === 0) : undefined
            if (image !== undefined)
                notch.addDroppedImage(image, d.getDataAsArrayBuffer(image), notch.categoryFilter)
            else
                notch.addDrop(d.urls, d.html, notch.categoryFilter) // into the category being viewed
            d.acceptProposedAction()
        }
    }

    function select(index, id, mode) {
        const sel = selection.slice()
        if (mode === "range" && selectionAnchor >= 0 && index >= 0) {
            const ids = notch.visibleIds()
            for (let i = Math.min(selectionAnchor, index); i <= Math.max(selectionAnchor, index); ++i)
                if (sel.indexOf(ids[i]) < 0)
                    sel.push(ids[i])
        } else {
            const at = sel.indexOf(id)
            if (at >= 0)
                sel.splice(at, 1)
            else
                sel.push(id)
            selectionAnchor = index
        }
        selection = sel
    }

    function clearSelection() {
        selection = []
        selectionAnchor = -1
    }

    function openTools(ids) {
        toolsMenu.targets = ids
        toolsMenu.mimes = notch.mimeTypes(ids)
        const rows = []
        let group = ""
        for (const t of notch.convertTargets(ids)) { // a heading above each group of formats
            if (t.group !== group) { rows.push({ header: true, name: t.group }); group = t.group }
            rows.push(t)
        }
        toolsMenu.convertRows = rows
        toolsMenu.popup()
    }

    Connections { // the picture model could not read a picture: say why
        target: vision
        function onChanged() {
            if (vision.lastError !== "") {
                notch.announce("The picture was not read", vision.lastError, "dialog-error")
                vision.clearError()
            }
        }
    }

    function runTool(kind, option) {
        notch.runTool(kind, toolsMenu.targets, option || "")
        clearSelection()
    }

    function categoryName(id) {
        for (const c of notch.categories)
            if (c.id === id)
                return c.name
        return ""
    }

    function shareFiles(ids) {
        sharePopup().openFor(ids)
        clearSelection()
    }

    // Files in a locked category are deleted for good (no Recently removed): ask first.
    function removeWithConfirm(ids) {
        if (ids.some(id => notch.itemInfo(id).vault)) {
            confirmDelete.ids = ids.slice()
            confirmDelete.open()
        } else {
            notch.removeItems(ids)
        }
    }

    readonly property bool lockedClosed: !notch.vaultUnlocked
        && notch.categories.some(c => c.id === notch.categoryFilter && c.locked)

    // Unlock (or create the vault first), then run `then`, e.g. locking a category.
    function askPassword(mode, then) {
        vaultPopup.mode = mode
        vaultPopup.then = then || null
        vaultPopup.open()
    }

    function saveFiles(ids) {
        saveDialog.targetIds = ids
        saveDialog.open()
    }

    function moveTo(ids, categoryId) {
        notch.setCategory(ids, categoryId)
        clearSelection()
    }

    function beginCategoryEdit(target, name, ids) {
        page = "shelf"
        editingName = name
        pendingAssign = ids
        editingCategory = target
    }

    function commitCategory(text) {
        if (editingCategory === "new") {
            const id = notch.createCategory(text)
            if (id !== "" && pendingAssign.length > 0)
                moveTo(pendingAssign, id)
        } else if (editingCategory !== "") {
            notch.renameCategory(editingCategory, text)
        }
        editingCategory = ""
        pendingAssign = []
    }

    Connections {
        target: notch
        function onCountChanged() {
            const ids = notch.visibleIds()
            root.selection = root.selection.filter(id => ids.indexOf(id) >= 0)
            if (root.inRemoved && notch.removedCount === 0) // Recently removed just emptied
                notch.categoryFilter = ""
        }
        function onCategoryFilterChanged() { root.clearSelection() }
        function onFilterChanged() { root.clearSelection() }
    }

    // Called by DesktopIntegration for tray actions.
    function toggleFromTray(target) {
        if (typeof target === "string" && target.indexOf("settings") === 0) {
            page = "settings"
            pinned = true
            const parts = target.split(":")
            if (parts.length > 1)
                settingsPage().category = parts[1]
            return
        }
        pinned = capsuleMode === "open" || !pinned
    }

    // Text files open straight in the note editor; everything else in the preview.
    function isEditable(item) {
        return item.isText && item.mimeType !== "application/x-desktop" && item.sizeBytes <= 1048576
    }

    function newNote() {
        if (noteId !== "") { // leaving an edit: start a fresh draft
            noteId = ""
            noteName = ""
            noteText = ""
        }
        page = "note"
    }

    function editNote(item) {
        noteId = item.id
        noteName = item.name
        noteText = notch.readText(item.id)
        page = "note"
    }

    function noteFileName() {
        const base = noteName.trim() || "Note " + Qt.formatDateTime(new Date(), "yyyy-MM-dd HH.mm")
        return /\.[A-Za-z0-9]{1,8}$/.test(base) ? base : base + "." + noteFormat
    }

    function saveNote() {
        if (!notch.saveNote(noteId, noteFileName(), noteText))
            return
        noteId = ""
        noteName = ""
        noteText = ""
        page = "shelf"
    }

    onPageChanged: {
        if (open)
            keepSize()
        memtune.setContext(page)
        if (page === "note") {
            // (the loader's own `active: page === "note"` loads it: assigning `active` here broke that binding, and the Note page then stayed in the panel, keeping it tall)
            if (notePageLoader.item)
                notePageLoader.item.load()
        } else if (page === "settings")
            settingsLoader.active = true
    }
    function restartInfo() { infoTimer.restart() }

    function showPreview(item) {
        if (isEditable(item)) {
            editNote(item)
            return
        }
        preview = item
        previewText = item.isText ? notch.previewText(item.id) : ""
        page = "preview"
    }











    Item {
        id: island
        // Widget mode: inside the window by its drawn (scaled) size with a 2 px margin (WidgetModel::WinMargin), so the edge line is
        // never cut off at the bottom or the sides, and a growing panel at the bottom grows upward from the bottom edge.
        x: root.geoWidget ? Math.max(width * scale / 2, Math.min(root.width - width * scale / 2 - 2, root.widgetCx - root.winRect.x)) - width / 2 : (root.width - width) / 2
        y: root.geoWidget ? Math.max(0, Math.min(root.height - height * scale - 2, root.widgetY - root.winRect.y)) : root.floatTop
        // Where the island is heading; width and height follow it with the springs below.
        readonly property real targetWidth: root.mode === "open" ? root.panelWidth : root.mode === "search" ? 560 : root.mode === "prompt" ? 440 : root.mode === "toast" ? 400
             : root.mode === "peek" ? (root.live && root.live.kind === "share" ? 400 : root.live && root.live.kind !== "copy" ? 320 : root.live && root.live.cancellable ? 380 : 230)
             : root.mode === "idle" ? (root.musicShown ? root.capWidth
                                       : theme.onedesk ? Math.max(270, Math.min(360, root.idleNeed + 2 * (shoulder + 14)))
                                       : root.infoShown ? (root.taskRadarCount > 1 ? 460 : 390) // room for the 3-deadline ticker
                                       : Math.max(systemEvents.batteryLevel >= 0 ? 230 : 180, root.idleNeed + 2 * (shoulder + 14) + 8)) : 150 // the cat, "⚡", the microphone and the camera need their room: it was cut off while charging
        readonly property real targetHeight: root.mode === "open" ? Math.max(root.floorH, panel.implicitHeight + (root.dragOver ? 8 : 0), root.shareNeed)
              : root.mode === "search" ? (searchPanelLoader.item ? searchPanelLoader.item.wantedHeight : 0) : root.mode === "prompt" ? 92 : root.mode === "toast" ? 56 : root.mode === "peek" ? 36 : root.mode === "idle" ? 48 : 0
        width: targetWidth
        height: targetHeight
        focus: true
        // The capsule's size is the person's choice (Settings); everything in it scales together, glued to the top edge.
        scale: root.islandK
        transformOrigin: Item.Top
        Behavior on scale { enabled: activities.animations; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        readonly property real shoulder: Math.min(10, Math.max(0, height) / 3)
        readonly property real corner: Math.min(24 * theme.cornerScale, Math.max(0, height - shoulder))
        readonly property bool closing: root.mode === "hidden"
        // How far the background is from its target size. The open panel's content appears only once the
        // background is nearly full (revealed), so it is never seen outside it; moving to another page of the
        // open panel resizes it again without hiding the content.
        readonly property real progress: Math.max(0, Math.min(1, Math.min(targetWidth > 0 ? width / targetWidth : 1,
                                                                          targetHeight > 0 ? height / targetHeight : 1)))
        property bool revealed: false
        Component.onCompleted: { revealed = root.mode === "open"; curMode = root.mode }
        readonly property real revealAt: 0.7 // share of the target size at which the content appears
        onProgressChanged: if (root.mode === "open" && progress >= revealAt) revealed = true
        onRevealedChanged: root.dbg("revealed=" + revealed) // --debug-hover: pointer arrives -> content shown, for timing the opening
        Connections {
            target: root
            function onModeChanged() {
                island.revealed = root.mode === "open" && island.progress >= island.revealAt
                island.prevMode = island.curMode // the layer that is going away, and where the island was when it began
                island.curMode = root.mode
                island.fromW = island.width
                island.fromH = island.height
                island.transitioning = true
                transitionEnd.restart()
            }
        }
        // Content and background move together: while the island changes from one mode to another, the layer that is leaving fades out as
        // the background starts to move and the one that arrives fades in as it gets there, both following the background's own size
        // (not a timer), so no item is ever seen before or after the shape it belongs to.
        property string curMode: ""
        property string prevMode: ""
        property real fromW: 0
        property real fromH: 0
        property bool transitioning: false
        Timer { id: transitionEnd; interval: 900; onTriggered: island.transitioning = false }
        // How much of the way from the old size to the new one the background has gone, 0..1 (by each side, and by the slower of the two).
        readonly property real coveredH: Math.abs(targetHeight - fromH) < 2 ? 1 : Math.max(0, Math.min(1, (height - fromH) / (targetHeight - fromH)))
        readonly property real coveredW: Math.abs(targetWidth - fromW) < 2 ? 1 : Math.max(0, Math.min(1, (width - fromW) / (targetWidth - fromW)))
        readonly property real covered: Math.min(coveredH, coveredW) // both axes there, so content never shows outside the shape
        function fade(mode) {
            if (!transitioning)
                return root.mode === mode ? 1 : 0
            if (root.mode === mode) {
                // The open panel is clipped to the island and the island grows over it, so it can show as soon as the island starts to open (by whichever side is further), not
                // when the slower side is there: a tall empty box waiting for its width was the delay that was seen.
                if (mode === "open")
                    return Math.max(0, Math.min(1, (Math.max(coveredH, coveredW) - 0.06) / 0.25))
                return Math.max(0, Math.min(1, (covered - 0.4) / 0.4))
            }
            return prevMode === mode ? Math.max(0, 1 - covered * 2.4) : 0
        }

        // Height is stiffer than width: the drop falls first, then spreads and settles. The same on every platform (an extra
        // Windows-only damping did not make it faster, only less even); the floating pill settles without a bounce. Timed with
        // --debug-hover on Windows, pointer arriving -> content shown: 424 ms with width spring 3.4 and reveal at 85 %, 324 ms
        // with 4.8 and 70 % (160 ms of it is the dwell on the hidden edge). epsilon 0.4 ends the tail of the animation earlier
        // (invisible at that size).
        Behavior on height { enabled: activities.animations; SpringAnimation { spring: island.closing ? 7 : 5.5; damping: root.damp(island.closing ? 0.9 : root.mode === "idle" ? 0.8 : root.pillLook ? 0.6 : 0.32); epsilon: 0.4 } }
        Behavior on width { enabled: activities.animations; SpringAnimation { spring: island.closing ? 6 : 4.8; damping: root.damp(island.closing ? 0.9 : root.mode === "idle" ? 0.8 : root.pillLook ? 0.6 : 0.3); epsilon: 0.4 } }
        // A panel that stays taller than its page needs (it was seen after a long job, with the old page's height) is brought back to its size: the
        // height is set to the target once more, and bound again.
        Timer {
            id: heal
            interval: 1500
            running: root.mode === "open" && !island.transitioning && island.height > island.targetHeight + 16
            onTriggered: {
                island.height = island.targetHeight
                island.height = Qt.binding(() => island.targetHeight)
            }
        }
        onTargetWidthChanged: root.maskMoving()
        onTargetHeightChanged: root.maskMoving()
        Connections { target: activities; function onSettingsChanged() { root.maskMoving() } }

        Keys.onReleased: (e) => {
            if (e.key === Qt.Key_Space && !e.isAutoRepeat && quickLookCard.visible) {
                quickLookCard.hide()
                e.accepted = true
            }
        }
        Keys.onPressed: (e) => {
            if (e.key === Qt.Key_A && (e.modifiers & Qt.ControlModifier) && root.page === "shelf") {
                root.selection = notch.visibleIds()
                e.accepted = true
            } else if (e.key === Qt.Key_V && (e.modifiers & Qt.ControlModifier)) {
                notch.pasteClipboard(notch.categoryFilter)
                e.accepted = true
            } else if (e.key === Qt.Key_C && (e.modifiers & Qt.ControlModifier) && root.selecting) {
                notch.copyFiles(root.selection)
                e.accepted = true
            } else if (e.key === Qt.Key_Z && (e.modifiers & Qt.ControlModifier) && notch.undoCount > 0) {
                notch.undoRemove()
                e.accepted = true
            } else if (e.key === Qt.Key_F2 && root.selection.length === 1) {
                list.renamingId = root.selection[0]
                e.accepted = true
            } else if (e.key === Qt.Key_Delete && root.selecting && !root.inRemoved) {
                root.removeWithConfirm(root.selection)
                root.clearSelection()
                e.accepted = true
            } else if (e.key === Qt.Key_Space && list.hoveredId !== "" && root.page === "shelf") {
                if (!e.isAutoRepeat)
                    quickLookCard.show(list.hoveredId) // held Space: Quick Look until released
                e.accepted = true
            } else if (e.key === Qt.Key_Space || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                // Enter in a text field (a name, a path, a filter) reaches this handler too, because a text field does not keep
                // it: that used to pin the panel without anyone asking, so it never closed when the pointer left. Typing is not a pin.
                const f = root.activeFocusItem
                if (f && f.cursorPosition !== undefined) { e.accepted = false; return }
                root.pinned = root.capsuleMode === "open" || !root.pinned
                e.accepted = true
            } else if (e.key === Qt.Key_Escape) {
                if (root.selecting) {
                    root.clearSelection()
                } else if (root.page !== "shelf") {
                    root.page = "shelf"
                } else {
                    if (root.capsuleMode !== "open") { // "Always open" stays
                        root.pinned = false
                        root.open = false
                    }
                }
                e.accepted = true
            }
        }

        // Declared first so it sits underneath: category chips get first pick of a drop.
        DropArea {
            id: islandDrop
            anchors.fill: parent
            enabled: root.mode !== "hidden"
            onEntered: (drag) => {
                drag.accepted = root.isFileDrop(drag)
                root.dragLive = root.dragLive || drag.accepted
            }
            onDropped: (d) => root.acceptDrop(d)
        }

        // Liquid silhouette: flat top fused to the screen edge, concave shoulders, round bottom.
        // The pill and the Widget card are plain rounded shapes, with no shadow; the notch is the silhouette below.
        readonly property bool roundShape: root.geoWidget || root.pillLook
        readonly property real roundRadius: root.pillLook ? Math.min((theme.onedesk ? 24 : 28) * theme.cornerScale, Math.max(0, height) / 2) : Math.min(20 * theme.cornerScale, Math.max(0, height) / 2)
        // The edge of the capsule and the card: the system accent (Windows / KDE) if chosen in Settings, else the pill's soft
        // outline or the look's own outline.
        readonly property color edgeColor: root.dragOver ? root.accent
            : activities.borderMatchesSystem ? theme.systemAccent
            : root.pillLook ? (theme.dark ? Qt.rgba(1, 1, 1, 0.09) : Qt.rgba(0, 0, 0, 0.09)) : theme.outline
        Rectangle {
            anchors.fill: parent
            visible: island.roundShape && island.height > 0.5
            radius: island.roundRadius
            color: root.pillLook && theme.dark && !theme.glass && !theme.onedesk ? "#0a0a0a" : theme.island
            border.width: 1
            border.color: island.edgeColor
        }
        GlassLayer {
            anchors.fill: parent
            visible: theme.glass && island.roundShape && island.height > 0.5
            radius: island.roundRadius
        }
        Shape {
            anchors.fill: parent
            visible: island.height > 0.5 && !island.roundShape
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                id: sp
                readonly property real s: island.shoulder
                readonly property real r: island.corner
                readonly property real w: island.width
                readonly property real h: Math.max(0, island.height)
                fillColor: theme.island
                strokeColor: island.edgeColor
                strokeWidth: 1
                startX: 0
                startY: 0
                PathQuad { x: sp.s; y: sp.s; controlX: sp.s; controlY: 0 }
                PathLine { x: sp.s; y: sp.h - sp.r }
                PathQuad { x: sp.s + sp.r; y: sp.h; controlX: sp.s; controlY: sp.h }
                PathLine { x: sp.w - sp.s - sp.r; y: sp.h }
                PathQuad { x: sp.w - sp.s; y: sp.h - sp.r; controlX: sp.w - sp.s; controlY: sp.h }
                PathLine { x: sp.w - sp.s; y: sp.s }
                PathQuad { x: sp.w; y: 0; controlX: sp.w - sp.s; controlY: 0 }
                PathLine { x: 0; y: 0 }
            }
            ShapePath { // Glass: the same silhouette with the sheen falling from the top
                id: sheenPath
                fillGradient: LinearGradient {
                    x1: 0; y1: 0; x2: 0; y2: Math.max(1, sp.h)
                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, theme.glassSheen) }
                    GradientStop { position: 0.55; color: Qt.rgba(1, 1, 1, 0) }
                }
                strokeColor: "transparent"
                startX: 0
                startY: 0
                PathQuad { x: sp.s; y: sp.s; controlX: sp.s; controlY: 0 }
                PathLine { x: sp.s; y: sp.h - sp.r }
                PathQuad { x: sp.s + sp.r; y: sp.h; controlX: sp.s; controlY: sp.h }
                PathLine { x: sp.w - sp.s - sp.r; y: sp.h }
                PathQuad { x: sp.w - sp.s; y: sp.h - sp.r; controlX: sp.w - sp.s; controlY: sp.h }
                PathLine { x: sp.w - sp.s; y: sp.s }
                PathQuad { x: sp.w; y: 0; controlX: sp.w - sp.s; controlY: 0 }
                PathLine { x: 0; y: 0 }
            }
        }

        // Toast: a two-line card. A chip in the colour of the kind (the battery, a device, a cover or a swatch where there is
        // one), the title and a dimmer line under it, a thin line along the bottom that runs out with the toast's time.
        Item {
            id: toastRow
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Math.min(parent.height, 56) // its own height: while the island opens into a panel it stays at the top and fades, not drifting down with the middle
            opacity: island.fade("toast")
            visible: opacity > 0
            readonly property var t: root.shownToast || ({ kind: "", title: "", detail: "", icon: "", art: "", level: -1 })
            readonly property bool isPower: t.kind === "charging" || t.kind === "battery"
                                            || (t.kind === "lowbattery" && t.icon === "battery-low")
            readonly property bool isCover: t.kind === "media" || t.kind === "file"
            readonly property color tint: root.toastColorFor(t.kind, t)
            readonly property bool deviceIcon: t.kind === "bluetooth" && t.icon !== ""

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: island.shoulder + 14
                anchors.rightMargin: island.shoulder + 16
                anchors.topMargin: 2
                anchors.bottomMargin: 8
                spacing: 12
                opacity: 1 - Math.abs(root.toastRoll)
                transform: Translate { y: root.toastRoll * 12 }

                Mascot {
                    visible: root.mascotOn
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34
                    size: 34
                    mood: root.toastMood(toastRow.t.kind)
                    animated: activities.animations
                    lively: activities.animations && toastRow.visible && !memtune.running
                }
                Item { // the chip
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    Layout.alignment: Qt.AlignVCenter
                    Rectangle {
                        anchors.fill: parent
                        radius: 11
                        visible: !toastRow.isCover && toastRow.t.kind !== "color"
                        color: Qt.alpha(toastRow.tint, 0.18)
                    }
                    // The drawn battery: it fills to the level, a charging one glows
                Item {
                    visible: toastRow.isPower
                    anchors.centerIn: parent
                    width: 30
                    height: 14
                    Rectangle {
                        id: shell
                        width: 27
                        height: 14
                        radius: 4
                        color: "transparent"
                        border.width: 1.5
                        border.color: theme.textDim
                        Rectangle {
                            x: 2
                            y: 2
                            height: parent.height - 4
                            radius: 2
                            color: toastRow.t.kind === "charging" ? theme.success : toastRow.t.level <= 20 ? theme.danger : theme.text
                            // Starts empty each time the toast appears and fills to the level.
                            width: toastRow.visible ? Math.max(2, (shell.width - 4) * Math.max(0, toastRow.t.level) / 100) : 0
                            Behavior on width { enabled: activities.animations; NumberAnimation { duration: 700; easing.type: Easing.OutCubic } }
                        }
                    }
                    Rectangle { x: 28; y: 4; width: 2; height: 6; radius: 1; color: theme.textDim }
                    Text {
                        anchors.centerIn: shell
                        visible: toastRow.t.kind === "charging"
                        text: "⚡"
                        color: "white"
                        font.pixelSize: 11
                        style: Text.Outline
                        styleColor: "black"
                        SequentialAnimation on scale {
                            running: toastRow.visible && toastRow.t.kind === "charging" && activities.animations
                            loops: Animation.Infinite
                            NumberAnimation { to: 1.25; duration: 450; easing.type: Easing.OutQuad }
                            NumberAnimation { to: 1; duration: 450; easing.type: Easing.InQuad }
                        }
                    }
                }

                    Image { // a Bluetooth device's own icon, white
                        visible: toastRow.deviceIcon && !toastRow.isPower
                        anchors.centerIn: parent
                        width: 22
                        height: 22
                        source: toastRow.t.icon ? "image://mime/" + toastRow.t.icon : ""
                        sourceSize: Qt.size(44, 44)
                        // Device icons are monochrome theme icons drawn for light backgrounds: render them white.
                        // Software mode cannot tint (no shader): show the icon as it is, better visible than gone.
                        layer.enabled: visible && !memtune.running
                        layer.effect: MultiEffect { brightness: theme.dark ? 1.0 : -1.0 } // white on dark, black on light
                    }
                    LineIcon {
                        visible: !toastRow.isPower && !toastRow.isCover && !toastRow.deviceIcon && toastRow.t.kind !== "color"
                        anchors.centerIn: parent
                        glyph: root.toastGlyphFor(toastRow.t.kind)
                        sourceSize: Qt.size(18, 18)
                        color: toastRow.tint
                    }
                    CoverArt { // the cover of a new song, or the thumbnail of a file
                        visible: toastRow.isCover
                        anchors.fill: parent
                        radius: 11
                        source: toastRow.t.art || (toastRow.t.icon ? "image://mime/" + toastRow.t.icon : toastRow.t.kind === "media" ? "image://mime/audio-x-generic" : "")
                    }
                    Rectangle { // a picked colour
                        visible: toastRow.t.kind === "color"
                        anchors.fill: parent
                        radius: 11
                        color: toastRow.t.kind === "color" ? toastRow.t.detail : "transparent"
                        border.width: 1.5
                        border.color: theme.outline
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 1
                    Text {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText // a name can look like markup
                        text: toastRow.t.title
                        color: root.textPrimary
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: text !== ""
                        text: toastRow.t.kind === "color" ? "" : toastRow.t.kind === "bluetooth" && toastRow.t.level >= 0
                              ? toastRow.t.detail + " · " + toastRow.t.level + "%" : toastRow.t.detail
                        color: toastRow.t.kind === "charging" ? theme.success
                             : toastRow.t.kind === "lowbattery" ? theme.danger
                             : toastRow.t.kind === "bluetooth" && toastRow.t.detail !== "Disconnected" ? root.accent
                             : root.textSecondary
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                }
                Equalizer {
                    visible: toastRow.t.kind === "media"
                    Layout.alignment: Qt.AlignVCenter
                    color: toastRow.tint
                    maxHeight: 16
                }
                Rectangle { // more are waiting
                    visible: root.toastQueue.length > 0
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: moreText.implicitWidth + 12
                    implicitHeight: 18
                    radius: 9
                    color: Qt.rgba(1, 1, 1, 0.12)
                    Text {
                        id: moreText
                        anchors.centerIn: parent
                        text: "+" + root.toastQueue.length
                        color: root.textSecondary
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
            }
            Rectangle { // how long it stays
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: island.shoulder + 16
                anchors.rightMargin: island.shoulder + 16
                anchors.bottomMargin: 5
                height: 2
                radius: 1
                color: Qt.rgba(1, 1, 1, 0.1)
                Rectangle {
                    width: parent.width * root.toastLeft
                    height: parent.height
                    radius: 1
                    color: toastRow.tint
                }
            }
        }

        // Peek: the live activity (call, timer, transfer, download, copy) as a compact pill.
        RowLayout {
            id: liveRow
            readonly property var l: root.live || ({ kind: "", title: "", detail: "", progress: -1, color: theme.accent })
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Math.min(parent.height, 36) - (liveRow.l.progress >= 0 ? 4 : 0)
            anchors.leftMargin: island.shoulder + 16
            anchors.rightMargin: island.shoulder + 16
            spacing: 8
            opacity: island.fade("peek")
            visible: opacity > 0
            Mascot {
                visible: root.mascotOn
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                size: 22
                mood: root.liveMood(liveRow.l.kind)
                animated: activities.animations
                lively: activities.animations && liveRow.visible && !memtune.running
            }
            PulseDot {
                visible: liveRow.l.kind === "copy" || liveRow.l.kind === "call" || liveRow.l.kind === "record"
                color: liveRow.l.color
            }
            LineIcon {
                visible: liveRow.l.kind === "share"
                glyph: "share"
                sourceSize: Qt.size(14, 14)
                color: liveRow.l.color
            }
            LineIcon {
                visible: !(liveRow.l.kind === "copy" || liveRow.l.kind === "call" || liveRow.l.kind === "share" || liveRow.l.kind === "record")
                glyph: liveRow.l.kind === "assistant" ? (assistant.state === "error" ? "mic-off" : "mic") : liveRow.l.kind === "timer" ? "timer" : liveRow.l.kind === "doomscroll" ? "phone" : liveRow.l.kind === "break" ? "heart" : liveRow.l.kind === "download" ? "download" : "share"
                sourceSize: Qt.size(14, 14)
                color: liveRow.l.color
            }
            Row { // the voice, while listening
                visible: liveRow.l.kind === "assistant" && assistant.state === "listening"
                height: 16
                spacing: 2
                Repeater {
                    model: 4
                    Rectangle {
                        required property int index
                        y: (parent.height - height) / 2
                        width: 3
                        radius: 1.5
                        height: 4 + 12 * Math.min(1, assistant.level * (0.7 + 0.25 * index))
                        color: liveRow.l.color
                        Behavior on height { enabled: activities.animations; NumberAnimation { duration: 70 } }
                    }
                }
            }
            Text {
                Layout.fillWidth: true
                text: liveRow.l.title
                color: root.textPrimary
                font.pixelSize: 12
                font.weight: Font.Medium
                elide: Text.ElideRight
            }
            Text {
                textFormat: Text.PlainText // a name can look like markup
                text: liveRow.l.detail
                elide: Text.ElideRight
                Layout.maximumWidth: 190
                readonly property bool clockLike: liveRow.l.kind === "timer" || liveRow.l.kind === "break" || liveRow.l.kind === "record"
                color: clockLike || liveRow.l.kind === "call" ? liveRow.l.color : root.textSecondary
                font.pixelSize: 12
                font.weight: clockLike ? Font.DemiBold : Font.Normal
                font.features: { "tnum": 1 } // digits of one width in the text font: the time does not jump, and is not typewriter type
            }
            Rectangle { // stop the copy or the zip
                id: cancelCopyButton
                visible: liveRow.l.cancellable === true
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 20
                Layout.preferredHeight: 20
                radius: 10
                color: cancelCopyArea.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.12)
                Accessible.role: Accessible.Button
                Accessible.name: "Cancel the copy"
                LineIcon { anchors.centerIn: parent; glyph: "close"; sourceSize: Qt.size(10, 10); color: root.textPrimary }
                MouseArea {
                    id: cancelCopyArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: liveRow.l.vision === true ? vision.cancel() : notch.cancelCopies()
                }
            }
        }
        // Its progress, as a hairline along the bottom of the pill.
        // The fraction is animated, not the width: a width animating while the notch shrinks from the panel
        // to the pill ran past the end of the track and out of the notch.
        Rectangle {
            id: liveTrack
            property real shown: Math.max(0, Math.min(1, liveRow.l.progress))
            Behavior on shown { enabled: activities.animations; NumberAnimation { duration: 400 } }
            visible: root.mode === "peek" && island.height > 24 && liveRow.l.progress >= 0
            x: island.shoulder + 18
            y: island.height - 6
            width: Math.max(0, island.width - 2 * (island.shoulder + 18))
            height: 2
            radius: 1
            clip: true
            color: theme.surface
            Rectangle {
                width: liveTrack.width * liveTrack.shown
                height: parent.height
                radius: 1
                color: liveRow.l.color
            }
        }

        // Idle: the time, the microphone and the battery, while nothing else is going on.
        RowLayout {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Math.min(parent.height, 48) // the idle bar's own height: it fades at the top while the panel opens
            anchors.leftMargin: island.shoulder + 14
            anchors.rightMargin: island.shoulder + 14
            spacing: 8
            id: idleRow
            // what the row needs, remembered while it is shown: hidden, a layout needs nothing, and the island's width (which decides whether it
            // is shown) asking it again was a binding loop
            // (set a moment later, not inside the change itself: the island's width is being worked out right then)
            function noteNeed() { if (visible && implicitWidth > 0 && Math.abs(root.idleNeed - implicitWidth) > 0.5) root.idleNeed = implicitWidth }
            onImplicitWidthChanged: Qt.callLater(noteNeed)
            onVisibleChanged: Qt.callLater(noteNeed)
            opacity: root.musicShown ? 0 : island.fade("idle")
            visible: opacity > 0
            Behavior on opacity { enabled: activities.animations && !island.transitioning; NumberAnimation { duration: 140 } }
            Mascot {
                visible: root.mascotOn
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                size: 26
                mood: root.mascotMood
                animated: activities.animations
                lively: activities.animations && idleRow.visible && !memtune.running
            }
            Text {
                visible: !theme.onedesk // its panel has the clock and the battery already
                text: Qt.formatTime(root.idleNow, Qt.locale().timeFormat(Locale.ShortFormat))
                color: activities.clockAccent ? theme.accent : root.textPrimary
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
            Text { // OneDesk: the next task or prayer, and when; else what is on the shelf
                visible: theme.onedesk
                Layout.fillWidth: true
                text: root.showPrayer ? prayer.nextName : root.taskShown ? tasks.nextTitle
                    : notch.count === 0 ? "Drop files here" : notch.count + (notch.count === 1 ? " file" : " files")
                textFormat: Text.PlainText
                color: root.infoShown ? root.textPrimary : root.textSecondary
                font.pixelSize: 13
                font.weight: root.infoShown ? Font.DemiBold : Font.Normal
                elide: Text.ElideRight
            }
            Text {
                visible: theme.onedesk && root.infoShown
                text: root.showPrayer ? prayer.nextTime : tasks.nextRemaining
                color: !root.showPrayer && (tasks.nextState === "overdue" || tasks.nextState === "critical") ? theme.danger : theme.accentText
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
            Text { // the next tasks as a one-line radar (up to 3), or the next prayer
                visible: root.infoShown && !theme.onedesk
                Layout.fillWidth: true
                Layout.leftMargin: 6
                text: {
                    if (root.showPrayer)
                        return prayer.nextName + " " + prayer.nextTime + " · " + prayer.nextRemaining
                    const radar = tasks.list.filter(t => t.hasDue && !t.done).slice(0, 3)
                    if (radar.length === 0)
                        return "• " + tasks.nextTitle + " · " + tasks.nextRemaining
                    return radar.map(t => (t.course ? t.course + " " : "") + t.title + " · " + t.remaining).join("  ·  ")
                }
                color: root.showPrayer ? (prayer.soon ? theme.accent : root.textSecondary)
                       : tasks.nextState === "overdue" || tasks.nextState === "critical" ? theme.danger
                       : tasks.nextState === "soon" ? theme.accent : root.textSecondary
                font.pixelSize: 11
                elide: Text.ElideRight
            }
            Item { Layout.fillWidth: true; visible: !root.infoShown && !theme.onedesk }
            DiscordBadge { Layout.alignment: Qt.AlignVCenter }
            // Microphone: orange while recording, red and struck through while muted.
            LineIcon {
                visible: activities.micMuted >= 0
                glyph: activities.micMuted === 1 ? "mic-off" : "mic"
                sourceSize: Qt.size(14, 14)
                color: activities.micMuted === 1 ? theme.danger : activities.micSpeaking ? theme.success : activities.micApps.length > 0 ? theme.warn : root.textSecondary
                scale: activities.micSpeaking ? 1.25 : 1
                Behavior on scale { enabled: activities.animations; NumberAnimation { duration: 120 } }
            }
            LineIcon { // a camera is on
                visible: activities.privacyIndicators && activities.cameraApps.length > 0
                glyph: "camera"
                sourceSize: Qt.size(14, 14)
                color: theme.success
            }
            // Battery
            Item {
                visible: systemEvents.batteryLevel >= 0 && !theme.onedesk
                implicitWidth: 22
                implicitHeight: 11
                Rectangle {
                    id: idleBattery
                    width: 20
                    height: 11
                    radius: 3
                    color: "transparent"
                    border.width: 1.2
                    border.color: root.textSecondary
                    Rectangle {
                        x: 2; y: 2
                        height: parent.height - 4
                        radius: 1.5
                        width: Math.max(1.5, (parent.width - 4) * systemEvents.batteryLevel / 100)
                        color: systemEvents.batteryCharging ? theme.success : systemEvents.batteryLevel <= 20 ? theme.danger : root.textPrimary
                    }
                }
                Rectangle { x: 20.5; y: 3.5; width: 1.5; height: 4; radius: 0.75; color: root.textSecondary }
            }
            Text {
                visible: systemEvents.batteryLevel >= 0 && !theme.onedesk
                text: (systemEvents.batteryCharging ? "⚡" : "") + systemEvents.batteryLevel + "%"
                color: root.textSecondary
                font.pixelSize: 11
            }
        }

        // Idle with music: the cover, the song on two lines, the wave and a thin progress line, instead of the clock.
        RowLayout {
            id: capRow
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Math.min(parent.height, 48) - 12 // the progress line runs below (9 px) and a little room above (3 px)
            anchors.leftMargin: island.shoulder + 14
            anchors.rightMargin: island.shoulder + 14
            anchors.topMargin: 3
            spacing: 10
            opacity: root.musicShown ? island.fade("idle") : 0
            visible: opacity > 0
            Behavior on opacity { enabled: activities.animations && !island.transitioning; NumberAnimation { duration: 140 } }
            CoverArt {
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                Layout.alignment: Qt.AlignVCenter
                source: root.shownArt
                radius: theme.radiusSm
                opacity: 1 - Math.abs(root.capRoll)
                transform: Translate { y: root.capRoll * 12 }
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 0
                opacity: 1 - Math.abs(root.capRoll)
                transform: Translate { y: root.capRoll * 12 }
                MarqueeText {
                    Layout.fillWidth: true
                    text: root.shownTitle
                    color: root.textPrimary
                    pixelSize: 13
                    weight: Font.DemiBold
                    running: capRow.visible
                }
                MarqueeText {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: islandHover.hovered ? root.capHover : root.shownSub
                    color: root.textSecondary
                    pixelSize: 11
                    running: capRow.visible && !islandHover.hovered
                }
            }
            Text { // where it is in the song
                visible: media.lengthMs > 0
                text: root.capTime
                color: root.textSecondary
                font.pixelSize: 11
                font.features: { "tnum": 1 }
                Layout.alignment: Qt.AlignVCenter
            }
            Equalizer {
                barWidth: 2.5
                maxHeight: 18
                color: capColor.color
                Layout.alignment: Qt.AlignVCenter
            }
            Mascot { // nods to the song
                visible: root.mascotOn
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                size: 26
                mood: root.mascotMood
                animated: activities.animations
                lively: activities.animations && capRow.visible && !memtune.running && media.playing
            }
            DiscordBadge { Layout.alignment: Qt.AlignVCenter }
            LineIcon { // something is being shared
                visible: root.sharingNow
                glyph: "share"
                sourceSize: Qt.size(14, 14)
                color: theme.accent
            }
            LineIcon {
                visible: activities.privacyIndicators && activities.cameraApps.length > 0
                glyph: "camera"
                sourceSize: Qt.size(14, 14)
                color: theme.success
            }
            LineIcon {
                visible: activities.micApps.length > 0
                glyph: "mic"
                sourceSize: Qt.size(14, 14)
                color: activities.micSpeaking ? theme.success : theme.warn
                scale: activities.micSpeaking ? 1.25 : 1
                Behavior on scale { enabled: activities.animations; NumberAnimation { duration: 120 } }
            }
        }
        Rectangle { // how far into the song: a thin line along the bottom edge
            visible: capRow.visible && media.lengthMs > 0
            opacity: capRow.opacity
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: island.shoulder + 16
            anchors.rightMargin: island.shoulder + 16
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 4
            height: 2
            radius: 1
            color: Qt.rgba(1, 1, 1, 0.14)
            Rectangle {
                // straight to the value, never animated: a width that lags behind a capsule that is changing size would stick out of it
                width: Math.min(parent.width, parent.width * Math.max(0, root.capPos / Math.max(1, media.lengthMs)))
                height: parent.height
                radius: 1
                color: capColor.color
            }
        }

        // Search: Shift + Space. Apps matching what is typed, under the field; Enter opens one.
        Item { // the panel keeps its full size; the island's growing edge uncovers it, so rows and background arrive together
            anchors.fill: parent
            anchors.leftMargin: island.shoulder + 16
            anchors.rightMargin: island.shoulder + 16
            anchors.topMargin: 12
            anchors.bottomMargin: 12
            clip: true
            id: searchLayer
            opacity: island.fade("search")
            visible: opacity > 0
            Loader {
                id: searchPanelLoader
                active: root.searchOpen || root.mode === "search"
                width: parent.width
                height: item ? item.wantedHeight - 24 : 0
                sourceComponent: SearchPanel {
                    id: searchPanel
                    width: parent.width
                    active: root.searchOpen
                    onCloseRequested: root.closeSearch()
                    onOpenResult: (r) => root.openSearchResult(r)
                }
            }
        }

        // Prompt: the stretch reminder. The person chooses; nothing happens until they do (or a minute passes = later).
        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: island.shoulder + 16
            anchors.rightMargin: island.shoulder + 16
            anchors.topMargin: 10
            anchors.bottomMargin: 12
            spacing: 8
            id: promptLayer
            opacity: island.fade("prompt")
            visible: opacity > 0
            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                LineIcon { glyph: doomscroll.reminding ? "phone" : "heart"; sourceSize: Qt.size(22, 22); color: theme.accent }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Text {
                        text: doomscroll.reminding ? "Still scrolling?" : "Time to stretch"
                        color: root.textPrimary
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    Text {
                        Layout.fillWidth: true
                        text: doomscroll.reminding ? doomscroll.message + " Time for something else?" : "You've worked for " + Math.round(wellbeing.workedMs / 60000) + " min. A short break helps."
                        color: root.textSecondary
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                Item { Layout.fillWidth: true }
                PillButton { text: doomscroll.reminding ? "5 more min" : "Later (" + wellbeing.snoozeMinutes + " min)"; onClicked: doomscroll.reminding ? doomscroll.snooze(5) : wellbeing.later() }
                PillButton { text: doomscroll.reminding ? "Not today" : "Skip"; onClicked: doomscroll.reminding ? doomscroll.stopToday() : wellbeing.skip() }
                PillButton {
                    text: doomscroll.reminding ? "Take a break" : "Start break"
                    primary: true
                    onClicked: { if (doomscroll.reminding) doomscroll.dismiss(); wellbeing.startBreak() }
                }
            }
        }

        // Open: full panel. Fixed width, centered and clipped so it doesn't reflow mid-spring.
        Item {
            x: island.shoulder
            width: Math.max(0, island.width - 2 * island.shoulder)
            height: Math.max(0, island.height)
            clip: true
            id: openLayer
            opacity: island.fade("open")
            visible: opacity > 0

            ColumnLayout {
                id: panel
                x: (parent.width - width) / 2
                width: root.panelWidth - 20
                spacing: 12

                RowLayout {
                    id: headerRow
                    Layout.fillWidth: true
                    Layout.topMargin: theme.onedesk ? 14 : 12
                    Layout.leftMargin: root.searchOnTop ? 8 : root.page === "shelf" ? 14 : 8
                    Layout.rightMargin: root.searchOnTop ? 8 : 12
                    spacing: 8

                    // Widget mode: the open panel is moved by its title bar too (the buttons keep their clicks).
                    DragHandler {
                        enabled: root.geoWidget && root.mode === "open"
                        target: null
                        acceptedButtons: Qt.LeftButton
                        dragThreshold: 8
                        onActiveChanged: if (active) root.dragBegin(); else root.dragEnd()
                        onCentroidChanged: if (active) root.dragMove(centroid.position.x - centroid.pressPosition.x,
                                                                      centroid.position.y - centroid.pressPosition.y, 1)
                    }

                    IconButton {
                        visible: root.page !== "shelf"
                        iconName: "back"
                        Accessible.name: "Back"
                        onClicked: root.page = "shelf"
                    }
                    ShelfSearch {
                        id: topSearch
                        visible: root.searchOnTop
                        Layout.fillWidth: true
                        implicitHeight: 40
                        leftPadding: 38
                        font.pixelSize: 13
                        placeholderText: "Search files and notes"
                        onLeave: island.forceActiveFocus()
                        LineIcon { x: 13; anchors.verticalCenter: parent.verticalCenter; glyph: "search"; color: theme.textDim }
                    }
                    IconButton {
                        visible: root.searchOnTop && topSearch.text.trim() !== ""
                        enabled: !knowledge.smartBusy
                        implicitWidth: 40
                        implicitHeight: 40
                        iconName: "ai"
                        Accessible.name: "Smart search: describe what you are looking for in a sentence"
                        onClicked: knowledge.smartSearch(topSearch.text)
                    }
                    AbstractButton { // files, a note or a category
                        id: addButton
                        visible: root.searchOnTop
                        implicitWidth: 40
                        implicitHeight: 40
                        Accessible.name: "Add"
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                        onClicked: addMenu.popup(addButton, addButton.width - addMenu.width, addButton.height + 6)
                        background: Rectangle {
                            radius: theme.radiusSm
                            color: addButton.down ? Qt.darker(root.accent, 1.2) : addButton.hovered ? Qt.darker(root.accent, 1.08) : root.accent
                            border.width: addButton.visualFocus ? 2 : 0
                            border.color: theme.text
                        }
                        contentItem: Item { LineIcon { anchors.centerIn: parent; glyph: "plus"; sourceSize: Qt.size(18, 18); color: theme.onColor(root.accent) } }
                    }
                    Mascot {
                        visible: root.mascotOn && !root.selecting && !root.searchOnTop
                        Layout.alignment: Qt.AlignVCenter
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        size: 24
                        mood: root.mascotMood === "sleepy" ? "calm" : root.mascotMood // awake: the panel is open
                        animated: activities.animations
                        lively: activities.animations && root.mode === "open" && !memtune.running
                    }
                    Text {
                        visible: !root.searchOnTop
                        Layout.maximumWidth: 300
                        text: root.selecting ? root.selection.length + " selected"
                            : root.page === "settings" ? "Settings" : root.page === "preview" ? root.preview.name
                            : root.page === "note" ? (root.noteId !== "" ? "Edit note" : "New note")
                            : root.page === "timer" ? "Timer" : root.page === "tasks" ? "Tasks" : root.page === "music" ? "Now playing" : root.page === "color" ? "Color picker" : root.page === "clipboard" ? "Clipboard" : root.page === "audio" ? "Audio" : root.page === "docs" ? "Documents" : root.page === "assistant" ? "Assistant" : root.page === "camera" ? "Camera" : root.page === "dev" ? "Dev" : "Olyzano Notch"
                        color: root.textPrimary
                        font.family: theme.displayFont !== "" ? theme.displayFont : Qt.application.font.family
                        font.pixelSize: 17
                        font.weight: Font.DemiBold
                        elide: Text.ElideMiddle
                    }
                    Text { // washi: 通知 ("notice"), a quiet subtitle
                        visible: theme.washi && root.page === "shelf" && !root.selecting
                        text: "通知"
                        color: theme.textFaint
                        font.family: theme.displayFont
                        font.pixelSize: 11
                    }
                    Rectangle {
                        visible: root.page === "shelf" && !root.selecting && !root.searchOnTop
                        implicitWidth: Math.max(20, countLabel.implicitWidth + 12)
                        implicitHeight: 20
                        radius: theme.washi ? 3 : 10 // washi: a small vermilion hanko seal
                        color: theme.washi ? theme.accent : theme.surface
                        rotation: theme.washi ? -4 : 0
                        Text {
                            id: countLabel
                            anchors.centerIn: parent
                            text: notch.count
                            color: theme.washi ? "white" : root.textSecondary
                            font.pixelSize: 11
                            font.weight: Font.Medium
                        }
                    }
                    Item { Layout.fillWidth: true; visible: !root.searchOnTop }
                    PulseDot { visible: root.page === "shelf" && (notch.copying > 0 || notch.batchLabel !== "") }
                    PillButton {
                        visible: root.page === "preview"
                        text: "Open"
                        onClicked: notch.open(root.preview.id)
                    }
                    PillButton {
                        visible: root.selecting && root.inRemoved
                        text: "Restore"
                        onClicked: {
                            notch.restoreItems(root.selection)
                            root.clearSelection()
                        }
                    }
                    PillButton {
                        visible: root.selecting && root.inRemoved
                        text: "Delete now"
                        onClicked: {
                            notch.deleteForever(root.selection)
                            root.clearSelection()
                        }
                    }
                    PillButton {
                        visible: root.selecting && !root.inRemoved
                        text: "Move to…"
                        onClicked: {
                            assignMenu.targetIds = root.selection
                            assignMenu.popup()
                        }
                    }
                    PillButton {
                        visible: root.selecting && !root.inRemoved
                        text: "Tools"
                        onClicked: root.openTools(root.selection)
                    }
                    PillButton {
                        visible: root.selecting && !root.inRemoved
                        text: "Save…"
                        onClicked: root.saveFiles(root.selection)
                    }
                    PillButton {
                        visible: root.selecting && !root.inRemoved
                        text: "Share"
                        onClicked: root.shareFiles(root.selection)
                    }
                    PillButton {
                        visible: root.selecting && !root.inRemoved
                        text: "Remove"
                        onClicked: {
                            root.removeWithConfirm(root.selection)
                            root.clearSelection()
                        }
                    }
                    IconButton {
                        visible: root.selecting
                        iconName: "close"
                        Accessible.name: "Clear selection"
                        onClicked: root.clearSelection()
                    }
                    PillButton {
                        visible: root.page === "note"
                        text: "Save"
                        primary: true
                        Accessible.name: "Save note"
                        onClicked: root.saveNote()
                    }
                    IconButton {
                        visible: root.page === "shelf" && !root.selecting && notch.vaultUnlocked
                        iconName: "unlock"
                        Accessible.name: "Lock locked categories now"
                        onClicked: notch.lockVault()
                    }
                    // Recently removed: a header button (with count) rather than a chip at the far end.
                    IconButton {
                        id: trashButton
                        visible: root.page === "shelf" && !root.selecting && !theme.onedesk && (notch.removedCount > 0 || root.inRemoved)
                        iconName: "trash"
                        checked: root.inRemoved
                        Accessible.name: "Recently removed"
                        onClicked: notch.categoryFilter = root.inRemoved ? "" : "__removed__"
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: removedChipMenu.popup()
                        }
                        Rectangle {
                            visible: notch.removedCount > 0
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: -4
                            width: Math.max(16, trashCount.implicitWidth + 8)
                            height: 16
                            radius: theme.radiusSm
                            color: theme.danger
                            Text {
                                id: trashCount
                                anchors.centerIn: parent
                                text: notch.removedCount
                                color: "white"
                                font.pixelSize: 9
                                font.bold: true
                            }
                        }
                        // Drop tiles on it to remove them.
                        DropArea {
                            anchors.fill: parent
                            onEntered: (drag) => { drag.accepted = drag.source && drag.source.draggedIds !== undefined }
                            onDropped: (d) => root.removeWithConfirm(d.source.draggedIds)
                        }
                    }
                    IconButton {
                        visible: assistant.available && assistant.enabled && assistant.modelState === "ready" && !root.selecting
                        iconName: "mic"
                        checked: assistant.state === "listening" || assistant.state === "thinking"
                        Accessible.name: "Voice command"
                        ToolTip.visible: hovered
                        ToolTip.delay: 500
                        ToolTip.text: "Say a command: open an app, search, volume, timer…"
                        onClicked: assistant.start()
                    }
                    IconButton {
                        visible: root.navShown && !theme.onedesk
                        iconName: "gear"
                        Accessible.name: "Settings"
                        onClicked: root.page = "settings"
                    }
                    PillButton {
                        visible: !root.selecting && !theme.onedesk && root.capsuleMode !== "open" // room for the selection actions
                        text: root.pinned ? "Pinned" : "Pin"
                        checked: root.pinned
                        onClicked: root.pinned = !root.pinned
                        Accessible.name: "Keep Olyzano Notch open"
                    }
                }

                // What to look at: one section at a time. Dropping files is an action too (Add).
                // Loader: not built while Settings/theme is in use — fewer live theme bindings on a swatch click.
                Loader {
                    id: actionBarLoader
                    visible: active
                    active: root.navShown && !theme.onedesk
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: ActionBar {
                        page: root.page
                        musicAvailable: media.active
                        shareAvailable: share.count + nearby.count > 0
                        shareBusy: share.activeCount + nearby.activeCount > 0
                        tasksBadge: tasks.overdueCount
                        onPick: (target) => root.page = target
                        colorAvailable: colorPicker.supported || notch.recentColors.length > 0
                        onAddFiles: addDialog.open()
                        onNewNote: root.newNote()
                        onOpenShares: {
                            const s = root.sharePopup()
                            if (s.visible && s.view === "sessions")
                                s.close()
                            else
                                s.openSessions()
                        }
                    }
                }

                // Music: the player, and (when lyrics are on) the words beside it, half and half.
                RowLayout {
                    visible: root.page === "music" && media.active
                    Layout.fillWidth: true
                    Layout.leftMargin: 12 // the same edges as the action bar above
                    Layout.rightMargin: 12
                    spacing: 12
                    // Both halves are the same size and height, so the two cards line up.
                    MediaCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        Layout.minimumHeight: 206
                    }
                    LyricsPanel {
                        visible: lyrics.enabled
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        Layout.minimumHeight: 206
                    }
                }

                Rectangle {
                    visible: notch.errorMessage !== ""
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    implicitHeight: errorText.implicitHeight + 16
                    radius: theme.radiusMd
                    color: theme.dangerBg
                    Text {
                        id: errorText
                        anchors.fill: parent
                        anchors.margins: 8
                        anchors.rightMargin: 28
                        text: notch.errorMessage
                        color: theme.danger
                        font.pixelSize: 12
                        wrapMode: Text.Wrap
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.rightMargin: 10
                        text: "✕"
                        color: theme.danger
                        font.pixelSize: 11
                    }
                    TapHandler { onTapped: notch.clearError() }
                }

                // Washi: a hairline under the header, like a brush rule.
                Rectangle {
                    visible: theme.washi && root.page === "shelf"
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    implicitHeight: 1
                    color: theme.outline
                }

                // ---- Categories ----
                RowLayout {
                    visible: root.page === "shelf" && (notch.count > 0 || notch.categories.length > 0)
                    Layout.fillWidth: true
                    Layout.leftMargin: 10
                    Layout.rightMargin: 10
                    spacing: 6

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        clip: true

                        ListView {
                            id: chips
                            orientation: ListView.Horizontal
                            spacing: 6
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            // One list that is edited in place: a count that changes does not rebuild the chips (a rebuild per file of a
                            // drop of a thousand was most of what made the panel lag).
                            model: ListModel {
                                id: chipModel
                                function sync() {
                                    const rows = [{ cid: "", cname: "All", ccount: notch.count, cspecial: "", clocked: false }]
                                    if (cloud.enabled)
                                        rows.push({ cid: "__cloud__", cname: "Cloud", ccount: cloud.count, cspecial: "cloud", clocked: false })
                                    for (const c of notch.categories)
                                        rows.push({ cid: c.id, cname: c.name, ccount: c.count, cspecial: c.special || "", clocked: c.locked || false })
                                    let same = rows.length === count
                                    for (let i = 0; same && i < rows.length; ++i)
                                        same = get(i).cid === rows[i].cid
                                    if (!same) {
                                        clear()
                                        for (const r of rows) append(r)
                                        return
                                    }
                                    for (let i = 0; i < rows.length; ++i) {
                                        const r = rows[i], o = get(i)
                                        if (o.cname !== r.cname) setProperty(i, "cname", r.cname)
                                        if (o.ccount !== r.ccount) setProperty(i, "ccount", r.ccount)
                                        if (o.cspecial !== r.cspecial) setProperty(i, "cspecial", r.cspecial)
                                        if (o.clocked !== r.clocked) setProperty(i, "clocked", r.clocked)
                                    }
                                }
                                Component.onCompleted: sync()
                            }
                            Connections {
                                target: notch
                                function onCategoriesChanged() { chipModel.sync() }
                                function onCountChanged() { chipModel.sync() }
                            }
                            Connections {
                                target: cloud
                                function onChanged() {
                                    chipModel.sync()
                                    if (!cloud.enabled && root.inCloud)
                                        notch.categoryFilter = ""
                                }
                                function onFailed(message) { root.cloudNote = message }
                                function onReadyToShare(itemId) {
                                    if (itemId)
                                        root.shareFiles([itemId])
                                }
                            }
                            delegate: Chip {
                                required property string cid
                                required property string cname
                                required property int ccount
                                required property string cspecial
                                required property bool clocked
                                catId: cid
                                text: cname
                                itemCount: ccount
                                special: cspecial
                                locked: clocked
                                onDropDone: root.dragLive = false
                                onDropHoverChanged: {
                                    root.chipDragOver = dropHover
                                    if (dropHover)
                                        root.dragLive = true
                                }
                                // The chip row is rebuilt whenever categories change (e.g. right after a
                                // drop); a chip destroyed mid-hover would otherwise leave Notch stuck open.
                                Component.onDestruction: if (dropHover) root.chipDragOver = false
                                onMenuRequested: {
                                    categoryMenu.catId = catId
                                    categoryMenu.catName = text
                                    categoryMenu.popup()
                                }
                            }
                            anchors.fill: parent
                            WheelScroller { flickable: chips }
                            // Keep the chosen category in view.
                            Connections {
                                target: notch
                                function onCategoryFilterChanged() {
                                    const all = [""].concat(notch.categories.map(c => c.id))
                                    chips.positionViewAtIndex(Math.max(0, all.indexOf(notch.categoryFilter)), ListView.Contain)
                                }
                            }
                        }

                        // Fades hint at chips hidden off either edge.
                        Rectangle {
                            visible: chips.contentX > chips.originX + 1
                            anchors.left: parent.left
                            width: 28
                            height: parent.height
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: theme.island }
                                GradientStop { position: 1; color: "transparent" }
                            }
                        }
                        Rectangle {
                            visible: chips.contentX + chips.width < chips.originX + chips.contentWidth - 1
                            anchors.right: parent.right
                            width: 28
                            height: parent.height
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: "transparent" }
                                GradientStop { position: 1; color: theme.island }
                            }
                        }
                    }

                    TextField {
                        id: categoryField
                        visible: root.editingCategory !== ""
                        Layout.preferredWidth: 150
                        Layout.preferredHeight: 26
                        leftPadding: 12
                        rightPadding: 12
                        topPadding: 0
                        bottomPadding: 0
                        verticalAlignment: TextInput.AlignVCenter
                        placeholderText: "Category name"
                        placeholderTextColor: theme.placeholder
                        color: root.textPrimary
                        selectionColor: root.accent
                        font.pixelSize: 12
                        maximumLength: 60
                        background: Rectangle { radius: 13; color: theme.surface; border.width: 1; border.color: root.accent }
                        onVisibleChanged: {
                            if (!visible)
                                return
                            text = root.editingName
                            selectAll()
                            forceActiveFocus()
                        }
                        onAccepted: root.commitCategory(text)
                        onActiveFocusChanged: if (!activeFocus && visible) root.editingCategory = ""
                        Keys.onEscapePressed: root.editingCategory = ""
                    }
                    IconButton {
                        visible: root.editingCategory === "" && !theme.onedesk // OneDesk: in the Add menu
                        iconName: "plus"
                        Accessible.name: "New category"
                        onClicked: root.beginCategoryEdit("new", "", [])
                    }
                    AgentChoice {
                        visible: root.searchOnTop
                        quiet: true
                        Layout.preferredWidth: 96
                        implicitHeight: 28
                        font.pixelSize: 12
                        model: ["Date", "Name", "Size", "Type", "Expiring"]
                        currentIndex: ["date", "name", "size", "type", "expiring"].indexOf(notch.sortMode)
                        onActivated: notch.sortMode = ["date", "name", "size", "type", "expiring"][currentIndex]
                    }

                }

                RowLayout {
                    visible: root.page === "shelf" && !theme.onedesk && !root.inCloud && !root.lockedClosed && !root.selecting
                             && (notch.count > 0 || notch.categories.length > 0 || root.inRemoved)
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    spacing: 8
                    ShelfSearch {
                        id: shelfSearch
                        Layout.fillWidth: true
                        onLeave: island.forceActiveFocus()
                    }
                    IconButton {
                        iconName: "ai"
                        Accessible.name: "Smart search: describe what you are looking for in a sentence"
                        enabled: shelfSearch.text.trim() !== "" && !knowledge.smartBusy
                        onClicked: knowledge.smartSearch(shelfSearch.text)
                    }
                    AgentChoice {
                        Layout.preferredWidth: 124
                        model: ["Date", "Name", "Size", "Type", "Expiring"]
                        currentIndex: ["date", "name", "size", "type", "expiring"].indexOf(notch.sortMode)
                        onActivated: notch.sortMode = ["date", "name", "size", "type", "expiring"][currentIndex]
                    }
                    PillButton {
                        visible: list.count > 0
                        enabled: notch.batchLabel === ""
                        text: notch.batchLabel !== "" ? notch.batchLabel + "…" : root.inRemoved ? "Empty" : "Clear all"
                        iconName: "trash"
                        onClicked: {
                            confirmClear.count = notch.visibleIds().length // all of them, not just the page on the grid
                            confirmClear.open()
                        }
                    }
                }

                SmartChips {
                    visible: root.page === "shelf" && !root.inCloud && (knowledge.smartBusy || notch.smartActive || (knowledge.smart.error !== undefined && knowledge.smart.error !== ""))
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                }

                // ---- Clipboard: what was copied lately ----
                Loader {
                    active: root.page === "clipboard"
                    visible: active // an idle Loader is still a layout item: its spacing left a gap above the page
                    Layout.fillWidth: true
                    Layout.maximumWidth: 100000
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: ClipboardPage { shell: root }
                }

                // ---- Audio: record or import, transcript and notes ----
                Loader {
                    active: root.page === "audio"
                    visible: active
                    Layout.fillWidth: true
                    Layout.maximumWidth: 100000
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: AudioPage { shell: root }
                }

                // ---- Documents: study notes from a PDF ----
                Loader {
                    active: root.page === "docs"
                    visible: active
                    Layout.fillWidth: true
                    Layout.maximumWidth: 100000
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: DocsPage { shell: root }
                }

                // ---- Assistant: talk to Notch ----
                Loader {
                    active: root.page === "assistant"
                    visible: active
                    Layout.fillWidth: true
                    Layout.maximumWidth: 100000
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: AssistantPage { shell: root }
                }

                // ---- Camera: a mirror, and a photo booth ----
                Loader {
                    id: cameraPageLoader
                    active: root.page === "camera" || recorder.engaged // while a recording or a preview runs the page stays, out of sight, also when the notch is closed
                    visible: root.page === "camera" // an idle Loader is still a layout item: its spacing left a gap above the page
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: CameraPage { shell: root }
                }

                // ---- Color: pick one from the screen, and the ones picked before ----
                Loader {
                    active: root.page === "color"
                    visible: active // an idle Loader is still a layout item: its spacing left a gap above the page
                    Layout.fillWidth: true
                    Layout.maximumWidth: 100000
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: ColorPage { shell: root }
                }

                // ---- Dev hub: API tester, SSH manager, database browser ----
                Loader {
                    id: devPageLoader
                    active: root.page === "dev"
                    visible: active
                    Layout.fillWidth: true
                    Layout.maximumWidth: 100000
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    Layout.minimumHeight: 360
                    sourceComponent: DevPage { shell: root }
                }

                // ---- Locked category, vault closed ----
                Item {
                    visible: root.page === "shelf" && root.lockedClosed
                    Layout.fillWidth: true
                    Layout.preferredHeight: 144
                    Column {
                        anchors.centerIn: parent
                        spacing: 8
                        LineIcon { anchors.horizontalCenter: parent.horizontalCenter; glyph: "lock"; sourceSize: Qt.size(28, 28); color: theme.textDim }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "This category is locked"
                            color: root.textSecondary
                            font.pixelSize: 13
                        }
                        PillButton {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Unlock…"
                            primary: true
                            onClicked: root.askPassword("unlock")
                        }
                    }
                }

                // ---- Cloud shelf: what the members of the Share server keep together, encrypted on its storage ----
                ColumnLayout {
                    id: cloudView
                    visible: root.page === "shelf" && root.inCloud
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    spacing: 8
                    onVisibleChanged: if (visible) { root.cloudNote = ""; cloud.syncNow() }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            color: root.textSecondary
                            font.pixelSize: 12
                            text: cloud.usable ? (cloud.state === "syncing" ? "Syncing…" : "Using " + root.formatBytes(cloud.used)
                                                + (cloud.quota > 0 ? " of " + root.formatBytes(cloud.quota) + " · " + root.formatBytes(Math.max(0, cloud.quota - cloud.used)) + " available"
                                                                   : " · No quota limit"))
                                               : cloud.stateMessage !== "" ? cloud.stateMessage : "Not connected"
                        }
                        PillButton { text: "Sync"; enabled: cloud.usable; onClicked: cloud.syncNow() }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        TextField {
                            Layout.fillWidth: true
                            implicitHeight: 30
                            leftPadding: 12
                            rightPadding: 12
                            placeholderText: "Search cloud files"
                            placeholderTextColor: theme.placeholder
                            color: root.textPrimary
                            selectionColor: root.accent
                            font.pixelSize: 12
                            text: cloud.searchText
                            onTextEdited: text === "" ? applyFilter() : searchDebounce.restart()
                            function applyFilter() {
                                searchDebounce.stop()
                                cloud.searchText = text
                            }
                            Timer {
                                id: searchDebounce
                                interval: 250
                                onTriggered: parent.applyFilter()
                            }
                            background: Rectangle {
                                radius: theme.radiusSm
                                color: theme.well
                                border.width: 1
                                border.color: parent.activeFocus ? root.accent : theme.hairline
                            }
                        }
                        AgentChoice {
                            Layout.preferredWidth: 124
                            model: ["Newest", "Oldest", "Name", "Largest"]
                            currentIndex: ["newest", "oldest", "name", "size"].indexOf(cloud.sortMode)
                            onActivated: cloud.sortMode = ["newest", "oldest", "name", "size"][currentIndex]
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Text {
                            Layout.fillWidth: true
                            text: cloudSelectionMode ? cloudSelection.length + " selected" : cloud.count + " files"
                            color: root.textSecondary
                            font.pixelSize: 11
                        }
                        PillButton {
                            visible: cloudSelectionMode && cloudSelection.length > 0
                            enabled: cloud.canRemoveItems(cloudSelection)
                            text: "Remove"
                            onClicked: {
                                confirmCloudDelete.ids = cloudSelection.slice()
                                confirmCloudDelete.clearing = false
                                confirmCloudDelete.open()
                            }
                        }
                        PillButton {
                            visible: cloud.removableIds().length > 0
                            enabled: cloud.canRemoveItems(cloud.removableIds())
                            text: cloud.isHost ? "Clear all" : "Clear my files"
                            onClicked: {
                                confirmCloudDelete.ids = cloud.removableIds()
                                confirmCloudDelete.clearing = true
                                confirmCloudDelete.open()
                            }
                        }
                        PillButton {
                            visible: cloud.count > 0
                            text: cloudSelectionMode ? "Cancel" : "Select"
                            onClicked: {
                                cloudSelectionMode = !cloudSelectionMode
                                if (!cloudSelectionMode)
                                    cloudSelection = []
                            }
                        }
                    }
                    Rectangle {
                        visible: cloud.uploadsPending > 0
                        Layout.fillWidth: true
                        implicitHeight: uploadStatus.implicitHeight + 16
                        radius: theme.radiusMd
                        color: theme.accentFaint
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 8
                            BusyIndicator {
                                visible: cloud.uploadsPending > 0
                                running: visible
                                Layout.preferredWidth: 18
                                Layout.preferredHeight: 18
                            }
                            Text {
                                id: uploadStatus
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                color: root.textPrimary
                                font.pixelSize: 12
                                text: cloud.uploadsPending === 1 ? "Uploading 1 file to the cloud shelf…"
                                    : "Uploading " + cloud.uploadsPending + " files to the cloud shelf…"
                            }
                        }
                    }
                    ListView {
                        visible: count > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(contentHeight, 3 * 58)
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        model: cloud.uploads
                        delegate: Rectangle {
                            required property string uploadId
                            required property string fileName
                            required property string status
                            required property string error
                            required property int progress
                            width: ListView.view.width
                            height: error !== "" ? 66 : 48
                            color: "transparent"
                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 2
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        Layout.fillWidth: true
                                        text: fileName
                                        color: root.textPrimary
                                        font.pixelSize: 11
                                        elide: Text.ElideMiddle
                                    }
                                    Text {
                                        text: status === "Uploading" && progress >= 0 ? progress + "%" : status
                                        color: status === "Failed" ? theme.danger : status === "Complete" ? theme.success : root.textSecondary
                                        font.pixelSize: 11
                                    }
                                    PillButton {
                                        visible: status === "Failed"
                                        enabled: cloud.usable
                                        text: "Retry"
                                        onClicked: cloud.retryUpload(uploadId)
                                    }
                                }
                                Rectangle {
                                    visible: status === "Uploading" && progress >= 0
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 3
                                    radius: 2
                                    color: theme.surfacePressed
                                    Rectangle {
                                        width: parent.width * progress / 100
                                        height: parent.height
                                        radius: parent.radius
                                        color: theme.accent
                                    }
                                }
                                Text {
                                    visible: error !== ""
                                    Layout.fillWidth: true
                                    text: error
                                    color: theme.danger
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                    Rectangle { // paused or removed by the host (with their reason), or something wrong with the connection
                        visible: !cloud.usable || root.cloudNote !== ""
                        Layout.fillWidth: true
                        implicitHeight: bannerText.implicitHeight + 16
                        radius: theme.radiusMd
                        color: theme.dangerBg
                        Text {
                            id: bannerText
                            anchors.fill: parent
                            anchors.margins: 8
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText // the host's reason is theirs to word
                            color: theme.danger
                            font.pixelSize: 12
                            text: root.cloudNote !== "" ? root.cloudNote
                                : cloud.state === "disabled" || cloud.state === "removed" ? cloud.stateMessage
                                : cloud.state === "offline" ? "Cannot reach the server. Your files here will come back when it does."
                                : cloud.stateMessage !== "" ? cloud.stateMessage : "The cloud shelf is not ready."
                        }
                    }
                    Text {
                        visible: cloud.usable && cloud.count === 0 && cloud.uploadsPending === 0 && cloud.searchText === ""
                        Layout.fillWidth: true
                        Layout.preferredHeight: 110
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        wrapMode: Text.Wrap
                        text: "Nothing on the cloud shelf yet. Drop files on the Cloud chip, or right-click a file → Send to cloud shelf."
                        color: root.textSecondary
                        font.pixelSize: 13
                    }
                    GridView {
                        id: cloudGrid
                        visible: count > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: count > 0 ? Math.max(132, Math.min(contentHeight, 3 * cellHeight)) : 0
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        model: cloud.entries
                        property var selectedIds: root.cloudSelection
                        property bool selectionMode: root.cloudSelectionMode
                        function toggleSelection(id) {
                            const ids = root.cloudSelection.slice()
                            const index = ids.indexOf(id)
                            if (index >= 0)
                                ids.splice(index, 1)
                            else
                                ids.push(id)
                            root.cloudSelection = ids
                        }
                        readonly property real usable: Math.max(96, width - 10)
                        readonly property int perRow: Math.max(1, Math.floor(usable / 100))
                        cellWidth: usable / perRow
                        cellHeight: 132
                        function showFirstRow() {
                            Qt.callLater(() => contentY = originY)
                        }
                        Connections {
                            target: cloud
                            function onSearchTextChanged() { cloudGrid.showFirstRow() }
                            function onSortModeChanged() { cloudGrid.showFirstRow() }
                        }
                        WheelHandler {
                            target: null
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: (e) => {
                                const d = e.pixelDelta.y !== 0 ? e.pixelDelta.y : e.angleDelta.y / 120 * cloudGrid.cellHeight / 2
                                cloudGrid.contentY = Math.max(0, Math.min(Math.max(0, cloudGrid.contentHeight - cloudGrid.height), cloudGrid.contentY - d))
                            }
                        }
                        interactive: false
                        ScrollBar.vertical: ScrollBar {
                            id: cloudTileBar
                            policy: cloudGrid.contentHeight > cloudGrid.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                            padding: 2
                            contentItem: Rectangle {
                                implicitWidth: cloudTileBar.hovered || cloudTileBar.pressed ? 8 : 5
                                radius: width / 2
                                color: cloudTileBar.pressed ? theme.textDim : theme.textFaint
                                Behavior on implicitWidth { enabled: activities.animations; NumberAnimation { duration: 120 } }
                            }
                            background: null
                        }
                        delegate: CloudTile {
                            selected: cloudGrid.selectedIds.indexOf(cloudId) >= 0
                            selectionMode: cloudGrid.selectionMode
                            onOpenRequested: cloud.download(cloudId)
                            onSelectionRequested: cloudGrid.toggleSelection(cloudId)
                            onMenuRequested: {
                                cloudMenu.cid = cloudId
                                cloudMenu.mine = mine
                                cloudMenu.locked = locked
                                cloudMenu.busy = busy
                                cloudMenu.popup()
                            }
                        }
                    }
                    Text {
                        visible: cloud.count > 0 && cloudGrid.count === 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: 72
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: "No cloud files match your search."
                        color: root.textSecondary
                        font.pixelSize: 13
                    }
                }

                // ---- Shelf ----
                Item {
                    id: emptyState
                    visible: root.page === "shelf" && notch.count === 0 && !root.lockedClosed && !root.inCloud && !root.inRemoved
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    Layout.preferredHeight: 104
                    Shape {
                        anchors.fill: parent
                        layer.enabled: true
                        layer.samples: 4
                        ShapePath {
                            strokeColor: root.dragOver ? root.accent : theme.surfacePressed
                            strokeWidth: 1.5
                            strokeStyle: ShapePath.DashLine
                            dashPattern: [4, 4]
                            fillColor: root.dragOver ? theme.accentFaint : "transparent"
                            PathRectangle {
                                x: 1
                                y: 1
                                width: emptyState.width - 2
                                height: emptyState.height - 2
                                radius: theme.radiusLg
                            }
                        }
                    }
                    MouseArea { // the empty shelf opens the file picker: a drop target is also a button
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: addDialog.open()
                        Accessible.role: Accessible.Button
                        Accessible.name: "Add files"
                        Accessible.onPressAction: addDialog.open()
                    }
                    Column {
                        anchors.centerIn: parent
                        spacing: 5
                        Mascot {
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: root.mascotOn
                            size: 36
                            mood: root.dragOver ? "excited" : root.catAsleep ? "sleepy" : "calm"
                            animated: activities.animations
                            lively: activities.animations && emptyState.visible && !memtune.running
                        }
                        LineIcon {
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: !root.mascotOn
                            glyph: "download"
                            sourceSize: Qt.size(24, 24)
                            color: root.dragOver ? root.accent : root.textSecondary
                            scale: root.dragOver ? 1.15 : 1
                            Behavior on scale { enabled: activities.animations; NumberAnimation { duration: 140; easing.type: Easing.OutBack } }
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.dragOver ? "Release to add" : "Drop files here"
                            color: root.dragOver ? root.accent : root.textPrimary
                            font.pixelSize: 14
                            font.weight: Font.Medium
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "or click to browse · Ctrl+V to paste · kept for " + notch.retentionDays
                                  + (notch.retentionDays === 1 ? " day" : " days")
                            color: root.textSecondary
                            font.pixelSize: 11
                        }
                    }
                }

                Text {
                    visible: root.page === "shelf" && list.count === 0 && !root.lockedClosed && !root.inCloud
                             && (root.inRemoved ? notch.removedCount > 0 || notch.filter !== "" : notch.count > 0)
                    Layout.fillWidth: true
                    Layout.preferredHeight: 144
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: notch.filter !== "" ? "No files match “" + notch.filter + "”"
                        : root.inRemoved ? "Nothing here. Removed files stay for 24 hours."
                        : "No files in this category yet. Drop some here."
                    color: root.textSecondary
                    font.pixelSize: 13
                }

                // The files, as many rows as there are: the grid grows to three rows, then scrolls up and down.
                GridView {
                    id: list
                    visible: root.page === "shelf" && !root.inCloud && count > 0
                    enabled: root.mode === "open" // the panel is closed: its tiles are not kept up to date for nobody
                    Layout.fillWidth: true
                    Layout.leftMargin: 6
                    Layout.rightMargin: 6
                    readonly property int maxRows: 3
                    // What is left of the window under the top of the grid. Three full rows plus the header, chips and search above them are
                    // taller than the window: the island ran past its bottom edge and the last row was cut off.
                    // Under the grid come the break bar and the microphone/camera line when they show (each with its spacing), then the bottom padding.
                    readonly property real belowGrid: 20 + (breakBar.visible ? breakBar.implicitHeight + panel.spacing : 0)
                                                      + (privacyLine.visible ? privacyLine.implicitHeight + panel.spacing : 0)
                                                      + (nav.visible ? nav.implicitHeight + panel.spacing : 0)
                    readonly property real roomBelow: (root.height - 2) / island.scale - root.floatTop - y - belowGrid
                    Layout.preferredHeight: Math.max(cellHeight, Math.min(Math.ceil(count / tilesPerRow) * cellHeight, maxRows * cellHeight, roomBelow))
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    reuseItems: true // scrolling hands a tile that left on one side another file on the other, instead of building a new one
                    cacheBuffer: 0
                    model: notch.pagedItems // a page of 16 at a time; the next one is added when the grid is scrolled to its end
                    property var selectedIds: root.selection
                    // While files are being put on the shelf, tiles do not animate in and out (a thousand animations at once)
                    readonly property bool busyIngest: notch.copyLabel !== "" || notch.batchLabel !== ""
                    // A category, search or sort change removes and adds many tiles in one go. Tiles caught in add/remove/displaced
                    // animations at that moment keep a stale x/y (the grid jumbled after Cloud -> All, and Recently removed overlapped),
                    // so those animations stay off until the change has settled.
                    property bool settling: false
                    readonly property bool animateTiles: !busyIngest && !settling
                    function settle() {
                        settling = true
                        settleTimer.restart()
                    }
                    // Tiles share the row exactly: as many whole tiles (>= 96 px) as fit, never a cut-off one.
                    readonly property real gap: 4
                    // The row is always this much narrower than the grid (room for the scrollbar, shown or not), so the cells
                    // add up to less than the width and GridView never fits one column fewer than meant (which left a gap).
                    readonly property real usable: Math.max(96, width - 10)
                    readonly property int tilesPerRow: Math.max(1, Math.floor((usable + gap) / (96 + gap)))
                    cellWidth: usable / tilesPerRow
                    readonly property real tileWidth: cellWidth - gap
                    cellHeight: 132
                    property bool firstRowPending: false
                    function showFirstRow() {
                        firstRowPending = true
                        firstRowTimer.restart()
                    }
                    onVisibleChanged: if (visible) showFirstRow()
                    onWidthChanged: showFirstRow()
                    onCellWidthChanged: showFirstRow()
                    onCellHeightChanged: showFirstRow()
                    // At the end of the grid (or its tiles do not even fill it): ask for the next 16, if there are any. Nothing more: it stops.
                    function loadMoreAtEnd() {
                        if (visible && !firstRowPending && contentY + height >= originY + contentHeight - cellHeight / 2)
                            notch.loadMore()
                    }
                    onContentYChanged: loadMoreAtEnd()
                    onCountChanged: { if (firstRowPending) firstRowTimer.restart(); else loadMoreAtEnd() }
                    onContentHeightChanged: { if (firstRowPending) firstRowTimer.restart(); else loadMoreAtEnd() }
                    Timer {
                        id: settleTimer
                        interval: 500
                        repeat: false
                        onTriggered: {
                            list.settling = false
                            if (list.visible)
                                list.forceLayout()
                        }
                    }
                    Timer {
                        id: firstRowTimer
                        interval: 60
                        repeat: false
                        onTriggered: {
                            if (!list.visible)
                                return
                            list.forceLayout()
                            list.positionViewAtBeginning()
                            list.contentY = list.originY
                            list.firstRowPending = false
                            list.loadMoreAtEnd()
                        }
                    }
                    Connections {
                        target: notch
                        function onCategoryFilterChanged() { list.settle(); list.showFirstRow() }
                        function onFilterChanged() { list.settle(); list.showFirstRow() }
                        function onSortModeChanged() { list.settle(); list.showFirstRow() }
                    }
                    property string hoveredId: ""
                    function quickLook(id) { quickLookCard.show(id) }
                    function endQuickLook() { quickLookCard.hide() }
                    property string renamingId: ""
                    function commitRename(id, name) {
                        renamingId = ""
                        notch.renameItem(id, name)
                        island.forceActiveFocus()
                    }
                    function requestRemove(ids) { root.removeWithConfirm(ids) }
                    function dragIds(id) { return root.selection.indexOf(id) >= 0 ? root.selection : [id] }
                    // Flick-dragging would fight the tiles' drag-out, so scrolling is wheel/touchpad + scrollbar.
                    interactive: false
                    WheelHandler {
                        target: null
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: (e) => {
                            const d = e.pixelDelta.y !== 0 ? e.pixelDelta.y : e.angleDelta.y / 120 * list.cellHeight / 2
                            list.contentY = Math.max(list.originY, Math.min(Math.max(list.originY, list.originY + list.contentHeight - list.height), list.contentY - d))
                        }
                    }
                    ScrollBar.vertical: ScrollBar {
                        id: tileBar
                        policy: list.contentHeight > list.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                        padding: 2
                        contentItem: Rectangle {
                            implicitWidth: tileBar.hovered || tileBar.pressed ? 8 : 5
                            radius: width / 2
                            color: tileBar.pressed ? theme.textDim : theme.textFaint
                            Behavior on implicitWidth { enabled: activities.animations; NumberAnimation { duration: 120 } }
                        }
                        background: null
                    }
                    delegate: FileItemDelegate {
                        onPreviewRequested: (item) => root.showPreview(item)
                        onSelectRequested: (index, id, mode) => root.select(index, id, mode)
                        onContextMenuRequested: (info) => {
                            menu.itemId = info.id
                            menu.itemName = info.name
                            menu.sourcePath = info.source
                            menu.itemPinned = info.pinned
                            menu.itemIsText = info.isText
                            if (root.inRemoved)
                                removedMenu.popup()
                            else
                                menu.popup()
                        }
                    }
                    add: Transition {
                        enabled: list.animateTiles
                        NumberAnimation { property: "scale"; from: 0.4; to: 1; duration: 420; easing.type: Easing.OutBack; easing.overshoot: 2 }
                        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 200 }
                    }
                    remove: Transition {
                        enabled: list.animateTiles
                        NumberAnimation { property: "scale"; to: 0.4; duration: 180; easing.type: Easing.InCubic }
                        NumberAnimation { property: "opacity"; to: 0; duration: 180 }
                    }
                    displaced: Transition {
                        enabled: list.animateTiles && list.count < 24
                        NumberAnimation { properties: "x,y"; duration: 280; easing.type: Easing.OutCubic }
                    }
                }

                // ---- Preview ----
                Rectangle {
                    id: previewFrame
                    readonly property bool hasImage: root.preview.isImage === true
                    readonly property bool hasText: !hasImage && root.previewText !== ""
                    visible: root.page === "preview"
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    Layout.preferredHeight: hasImage || hasText ? 320 : 150
                    radius: theme.radiusLg
                    color: theme.well
                    clip: true

                    Image {
                        anchors.fill: parent
                        anchors.margins: 8
                        visible: previewFrame.hasImage
                        source: visible ? root.preview.url : ""
                        sourceSize.width: 1200
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                    }

                    ScrollView {
                        id: textScroll
                        anchors.fill: parent
                        anchors.margins: 12
                        visible: previewFrame.hasText
                        contentWidth: availableWidth
                        TextEdit {
                            width: textScroll.availableWidth
                            readOnly: true
                            selectByMouse: true
                            textFormat: TextEdit.PlainText
                            text: root.previewText
                            color: theme.textSoft
                            selectionColor: root.accent
                            font.family: "monospace"
                            font.pixelSize: 11
                            wrapMode: TextEdit.WrapAnywhere
                        }
                    }

                    Column {
                        anchors.centerIn: parent
                        visible: !previewFrame.hasImage && !previewFrame.hasText
                        spacing: 10
                        Image {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 64
                            height: 64
                            source: root.page === "preview" ? "image://mime/" + root.preview.iconName : ""
                            sourceSize: Qt.size(128, 128)
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "No preview for this file type"
                            color: root.textSecondary
                            font.pixelSize: 12
                        }
                    }
                }

                Text {
                    visible: root.page === "preview"
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    text: (root.preview.sizeText || "") + " · added " + (root.preview.addedText || "") + " · "
                          + (root.preview.expiresText || "")
                          + (root.preview.sourcePath ? "\nFrom " + root.preview.sourcePath : "")
                    color: root.textSecondary
                    font.pixelSize: 11
                    elide: Text.ElideMiddle
                    maximumLineCount: 2
                }

                Loader {
                    id: timerPageLoader
                    active: root.page === "timer"
                    visible: active // an idle Loader is still a layout item: its spacing left a gap above the page
                    Layout.fillWidth: true
                    Layout.maximumWidth: 100000
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    sourceComponent: TimerPage { shell: root }
                }

                Loader {
                    id: tasksPageLoader
                    active: root.page === "tasks"
                    visible: root.page === "tasks" // an idle Loader still keeps its minimum height, which left a gap above the other pages
                    Layout.fillWidth: true
                    Layout.leftMargin: 14
                    Layout.rightMargin: 14
                    Layout.minimumHeight: 300
                    sourceComponent: TasksPage { shell: root }
                }

                // On a break: how long is left, and a way to end it early.
                Rectangle {
                    id: breakBar
                    visible: root.page === "shelf" && wellbeing.state === "break"
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    implicitHeight: 36
                    radius: theme.radiusMd
                    color: theme.surface
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 5
                        Text {
                            Layout.fillWidth: true
                            text: "On a break · " + root.clock(root.breakLeft) + " left"
                            color: root.textPrimary
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                        PillButton { text: "End break"; onClicked: wellbeing.endBreak() }
                    }
                }

                // Who is using the microphone or a camera right now (the dots by the closed notch, spelled out).
                Text {
                    id: privacyLine
                    visible: root.page === "shelf" && activities.privacyIndicators
                             && (activities.micApps.length > 0 || activities.cameraApps.length > 0)
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    text: (activities.cameraApps.length > 0 ? "● Camera: " + activities.cameraApps.join(", ") : "")
                          + (activities.cameraApps.length > 0 && activities.micApps.length > 0 ? "    " : "")
                          + (activities.micApps.length > 0 ? "● Microphone: " + activities.micApps.join(", ") : "")
                    color: activities.cameraApps.length > 0 ? theme.success : theme.warn
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }

                Loader {
                    id: notePageLoader
                    active: root.page === "note"
                    visible: active // an idle Loader is still a layout item: its spacing left a gap above the page
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    sourceComponent: NotePage { shell: root }
                    onLoaded: item.load()
                }

                Loader {
                    id: settingsLoader
                    active: false // switched on the first time Settings is opened, then kept
                    visible: root.page === "settings"
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    Layout.preferredHeight: 480
                    sourceComponent: SettingsPage { shell: root }
                }

                IslandNav {
                    id: nav
                    visible: theme.onedesk && root.navShown
                    Layout.fillWidth: true
                    Layout.leftMargin: 8
                    Layout.rightMargin: 8
                    // at the bottom of the card, also when the card is taller than this page needs (floorH)
                    transform: Translate { y: Math.max(0, root.floorH - panel.implicitHeight) }
                    page: root.page
                    tasksBadge: tasks.overdueCount
                    moreOpen: moreMenu.visible
                    onPick: (target) => root.page = target
                    onMore: (from) => moreMenu.openOver(from)
                }

                Item { Layout.preferredHeight: 4 }
            }

            // Sticky toasts at the bottom of the open panel — always in the same place,
            // not pushed around by how tall the page content is.
            Column {
                id: panelToasts
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                anchors.bottomMargin: nav.visible ? nav.height + 24 : 8 // above the dock
                spacing: 6
                z: 10

                Rectangle {
                    visible: notch.undoCount > 0 && root.page === "shelf"
                    width: parent.width
                    height: 36
                    radius: theme.radiusMd
                    color: theme.surface
                    border.width: 1
                    border.color: theme.hairline
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 5
                        Text {
                            Layout.fillWidth: true
                            text: notch.undoCount + (notch.undoCount === 1 ? " file" : " files") + " moved to Recently removed"
                            color: root.textPrimary
                            font.pixelSize: 12
                        }
                        PillButton { text: "Undo"; primary: true; onClicked: notch.undoRemove() }
                    }
                }

                Rectangle {
                    visible: root.infoText !== ""
                    width: parent.width
                    height: 34
                    radius: theme.radiusMd
                    color: theme.infoBg
                    Text {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        verticalAlignment: Text.AlignVCenter
                        readonly property bool warning: root.infoText.startsWith("⚠")
                        text: (warning ? "" : "✓  ") + root.infoText
                        color: warning ? theme.warn : theme.info
                        font.pixelSize: 12
                        elide: Text.ElideMiddle
                    }
                }
            }
        }

        // A click on the "Sharing" pill opens the panel on the running shares, however long ago it was closed.
        TapHandler {
            enabled: root.mode === "peek" && root.live && root.live.kind === "share"
            onTapped: root.showShares()
        }

        // A click on the "Recording" pill opens the recorder, however long ago the panel was closed.
        TapHandler {
            enabled: root.mode === "peek" && root.live && root.live.kind === "record"
            onTapped: root.showRecorder()
        }

        // A click on the capsule while music plays goes straight to the player (without waiting for the dwell).
        TapHandler {
            enabled: root.mode === "idle" && root.musicShown
            onTapped: {
                root.page = "music"
                root.dwelled = true
            }
        }

        // Widget mode: a click opens the panel beside the card, a drag moves the card.
        TapHandler {
            enabled: root.floating && !root.dragging
            onTapped: {
                if (root.musicShown) root.page = "music"
                else if (root.live && root.live.kind === "timer") root.page = "timer"
                else if (root.live && root.live.kind === "record") { root.cameraSection = "record"; root.page = "camera" }
                else if (root.taskShown && !root.showPrayer) root.page = "tasks"
                root.dwelled = true
            }
        }
        DragHandler {
            id: widgetDrag
            enabled: root.floating
            target: null
            acceptedButtons: Qt.LeftButton
            dragThreshold: 8
            onActiveChanged: if (active) root.dragBegin(); else root.dragEnd()
            onCentroidChanged: if (active) root.dragMove(centroid.position.x - centroid.pressPosition.x,
                                                         centroid.position.y - centroid.pressPosition.y, island.scale)
        }

        // Real pointer motion means no drag is in progress (a drag delivers drag events instead).
        // Synthetic hovers (sent while animating) repeat the last position, so they don't count.
        HoverHandler {
            id: islandHover
            property point last
            onHoveredChanged: {
                root.dbg("island hovered=" + hovered)
                if (hovered && root.mode === "idle") {
                    if (root.widgetMode) {
                        // the card opens on a click: pointing at it is how it is picked up to be moved
                    } else if (root.capsuleMode === "capsule") { // the capsule is there to be pointed at: open at once
                        dwellTimer.stop()
                        root.dwelled = true
                    } else {
                        dwellTimer.restart()
                    }
                } else if (!hovered && !edgeHover.hovered) {
                    dwellTimer.stop()
                    root.dwelled = false
                }
            }
            onPointChanged: {
                const p = point.position
                if (p.x !== last.x || p.y !== last.y) {
                    last = p
                    root.dragLive = false
                }
            }
        }
    }

    // Privacy dot, like iOS / macOS: green while a camera is on. Beside the notch at the top edge, shown even
    // while it's closed. Visual only. (The microphone has no dot: apps often keep it open, and the idle clock's
    // mic icon already turns orange.)
    Rectangle {
        visible: activities.privacyIndicators && root.mode !== "open" && activities.cameraApps.length > 0
        x: (root.geoWidget ? island.x + island.width / 2 : root.width / 2) + Math.max(island.width, 44) / 2 + 6
        y: root.geoWidget ? island.y + 3 : 3
        width: 7; height: 7; radius: 3.5
        color: "#30d158"
    }

    // Black handle hinting where Notch lives; red when there's an unread error. Visual only.
    Rectangle {
        x: (root.width - width) / 2
        y: 0
        width: 44
        height: 3
        radius: 1.5
        color: notch.errorMessage !== "" ? theme.danger : "#000000"
        // A hair of light around the black, so it still shows on a dark wallpaper.
        border.width: 0.5
        border.color: notch.errorMessage !== "" ? "transparent" : Qt.rgba(1, 1, 1, 0.22)
        opacity: root.mode !== "hidden" ? 0 : edgeHover.hovered ? 1 : 0.9
        Behavior on opacity { enabled: activities.animations; NumberAnimation { duration: 200 } }
    }

    // The only live area while hidden: a thin strip on the top edge.
    Item {
        id: edge
        enabled: !root.widgetMode // widget mode: pointing at the top edge opens nothing, the card is what you click
        visible: !root.widgetMode
        x: (root.width - width) / 2
        width: root.floatTop > 0 ? Math.max(300, island.width * island.scale) : 300
        height: Math.max(3, root.floatTop) // also the gap above a floating capsule, so crossing it is not leaving
        HoverHandler {
            id: edgeHover
            onHoveredChanged: {
                root.dbg("edge hovered=" + hovered)
                if (hovered) {
                    dwellTimer.restart()
                } else if (!islandHover.hovered) { // sliding down from the strip into the capsule is not leaving
                    dwellTimer.stop()
                    root.dwelled = false
                }
            }
        }
        DropArea {
            id: edgeDrop
            anchors.fill: parent
            onEntered: (drag) => {
                drag.accepted = root.isFileDrop(drag)
                root.dragLive = root.dragLive || drag.accepted
            }
            onDropped: (d) => root.acceptDrop(d)
        }
    }

    DarkMenu {
        id: menu
        property string itemId
        property string sourcePath
        property string itemName
        property bool itemPinned
        property bool itemIsText
        // Acts on the whole selection when the clicked tile is part of it.
        readonly property var targets: root.selection.indexOf(itemId) >= 0 ? root.selection : [itemId]
        onAboutToShow: sendMenu.devices = kdeconnect.devices()
        Action { text: "Open"; onTriggered: notch.open(menu.itemId) }
        Action {
            text: root.selection.indexOf(menu.itemId) >= 0 ? "Deselect" : "Select"
            onTriggered: root.select(-1, menu.itemId, "toggle")
        }
        Action { text: menu.targets.length > 1 ? "Copy " + menu.targets.length + " files" : "Copy"; onTriggered: notch.copyFiles(menu.targets) }
        Action {
            text: "Copy contents"
            enabled: menu.itemIsText && menu.targets.length === 1
            onTriggered: notch.copyContents(menu.itemId)
        }
        Action { text: menu.targets.length > 1 ? "Copy paths" : "Copy path"; onTriggered: notch.copyPaths(menu.targets) }
        DarkSeparator {}
        Action {
            text: "Edit"
            enabled: menu.itemIsText && menu.targets.length === 1
            onTriggered: root.editNote({ id: menu.itemId, name: menu.itemName })
        }
        Action {
            text: "Rename…"
            enabled: menu.targets.length === 1
            onTriggered: list.renamingId = menu.itemId
        }
        Action { text: "Save to…"; onTriggered: root.saveFiles(menu.targets) }
        Action { text: "Share via QR…"; onTriggered: root.shareFiles(menu.targets) }
        DarkMenu {
            id: sendMenu
            property var devices: []
            title: "Send to device  ▸"
            Instantiator {
                model: sendMenu.devices
                delegate: Action {
                    required property var modelData
                    text: modelData.name
                    onTriggered: kdeconnect.send(modelData.id, modelData.name, notch.fileUrls(menu.targets))
                }
                onObjectAdded: (index, object) => sendMenu.insertAction(index, object)
                onObjectRemoved: (index, object) => sendMenu.removeAction(object)
            }
            MenuItem {
                id: noDevice
                visible: sendMenu.devices.length === 0
                height: visible ? implicitHeight : 0
                implicitHeight: 30
                enabled: false
                contentItem: Text {
                    text: "No KDE Connect device nearby"
                    color: theme.textDim
                    font.pixelSize: 12
                    verticalAlignment: Text.AlignVCenter
                    leftPadding: 4
                }
                background: null
            }
        }
        Action { text: "Tools…"; onTriggered: root.openTools(menu.targets) }
        Action { text: "Send to cloud shelf"; enabled: cloud.usable; onTriggered: cloud.uploadItems(menu.targets) }
        Action {
            text: menu.itemPinned ? "Allow auto-delete" : "Keep (never auto-delete)"
            onTriggered: notch.setPinned(menu.targets, !menu.itemPinned)
        }
        Action {
            text: "Move to category…"
            onTriggered: {
                assignMenu.targetIds = menu.targets
                assignMenu.popup()
            }
        }
        Action {
            text: menu.targets.length > 1 ? "Remove " + menu.targets.length + " files" : "Remove from Olyzano Notch"
            onTriggered: {
                root.removeWithConfirm(menu.targets)
                root.clearSelection()
            }
        }
        DarkSeparator {}
        Action { enabled: false; text: "From: " + (menu.sourcePath || "unknown") }
    }

    // Quick Look: a large preview over the island while Space / the mouse button is held.
    Rectangle {
        id: quickLookCard
        property string itemId
        property var info: ({})
        property string picture: ""
        property string text: ""
        function show(id) {
            info = notch.itemInfo(id)
            itemId = id
            picture = notch.quickLookImage(id)
            text = picture === "" && info.isText ? notch.previewText(id) : ""
            visible = true
        }
        function hide() { visible = false }
        visible: false
        z: 100
        x: (root.width - width) / 2
        y: 8
        width: Math.min(root.width - 40, 640)
        height: root.height - 24
        radius: 22
        color: theme.card
        border.color: theme.outline
        scale: visible ? 1 : 0.92
        opacity: visible ? 1 : 0
        Behavior on scale { enabled: activities.animations; SpringAnimation { spring: 5; damping: root.damp(0.4) } }
        Behavior on opacity { enabled: activities.animations; NumberAnimation { duration: 120 } }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Image {
                    anchors.fill: parent
                    visible: quickLookCard.picture !== ""
                    source: quickLookCard.picture
                    fillMode: Image.PreserveAspectFit
                    sourceSize.width: 1280
                    asynchronous: true
                    cache: false
                }
                Text {
                    anchors.fill: parent
                    visible: quickLookCard.text !== ""
                    text: quickLookCard.text
                    color: theme.textSoft
                    font.family: "monospace"
                    font.pixelSize: 12
                    wrapMode: Text.WrapAnywhere
                    clip: true
                }
                Image {
                    anchors.centerIn: parent
                    visible: quickLookCard.picture === "" && quickLookCard.text === ""
                    width: 128
                    height: 128
                    source: quickLookCard.visible && quickLookCard.info.iconName ? "image://mime/" + quickLookCard.info.iconName : ""
                    sourceSize: Qt.size(256, 256)
                }
            }
            Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText // a name can look like markup
                text: (quickLookCard.info.name || "") + "  ·  " + (quickLookCard.info.sizeText || "") + "  ·  "
                      + (quickLookCard.info.addedText || "")
                color: theme.textDim
                font.pixelSize: 12
                elide: Text.ElideMiddle
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }

    // Tools for the selected files, in groups. A group is open only for the files it applies to; order = selection order.
    DarkMenu {
        id: toolsMenu
        property var targets: []
        property var mimes: []
        property var convertRows: [] // [{header, name | id, label, available, hint}], from notch.convertTargets
        readonly property int n: mimes.length
        readonly property bool allPdf: n > 0 && mimes.every(m => m === "application/pdf")
        readonly property bool allImages: n > 0 && mimes.every(m => m.startsWith("image/"))
        readonly property bool oneWord: n === 1 && /wordprocessingml|opendocument\.text|msword|rtf/.test(mimes[0])

        DarkMenu {
            id: convertMenu
            title: "Convert to"
            width: 240
            implicitWidth: 240
            enabled: toolsMenu.convertRows.length > 0
            Instantiator {
                model: toolsMenu.convertRows
                delegate: DarkMenuItem {
                    required property var modelData
                    heading: !!modelData.header
                    disabledByCaller: !modelData.header && !modelData.available
                    text: modelData.header ? modelData.name.toUpperCase() : modelData.label + (modelData.available ? "" : "  ·  " + modelData.hint)
                    onTriggered: root.runTool("convert", modelData.id)
                }
                onObjectAdded: (index, object) => convertMenu.insertItem(index, object)
                onObjectRemoved: (index, object) => convertMenu.removeItem(object)
            }
        }
        Action { text: "PDF with watermark…"; enabled: toolsMenu.oneWord; onTriggered: { root.docsAction = "mark"; root.docsTab = "tools"; root.docsPick = toolsMenu.targets[0]; root.page = "docs" } }
        DarkMenu {
            title: "PDF tools"
            enabled: toolsMenu.allPdf
            Action { text: "Merge PDFs"; enabled: toolsMenu.n >= 2; onTriggered: root.runTool("merge") }
            DarkMenu {
                title: "Compress PDF"
                Action { text: "Low (best quality)"; onTriggered: root.runTool("compress", "low") }
                Action { text: "Medium"; onTriggered: root.runTool("compress", "medium") }
                Action { text: "Max (smallest file)"; onTriggered: root.runTool("compress", "max") }
            }
            Action { text: "Split into pages"; enabled: toolsMenu.n === 1; onTriggered: root.runTool("split") }
            Action { text: "Summarize as study notes…"; enabled: toolsMenu.n === 1; onTriggered: { root.docsTab = ""; root.docsPick = toolsMenu.targets[0]; root.page = "docs" } }
            Action { text: "Add watermark…"; enabled: toolsMenu.n === 1; onTriggered: { root.docsAction = "mark"; root.docsTab = "tools"; root.docsPick = toolsMenu.targets[0]; root.page = "docs" } }
            Action { text: "Add stamp or signature…"; enabled: toolsMenu.n === 1; onTriggered: { root.docsAction = "stamp"; root.docsTab = "tools"; root.docsPick = toolsMenu.targets[0]; root.page = "docs" } }
            Action { text: "Lock or unlock with a password…"; enabled: toolsMenu.n === 1; onTriggered: { root.docsAction = "protect"; root.docsTab = "tools"; root.docsPick = toolsMenu.targets[0]; root.page = "docs" } }
            Action {
                text: "Extract pages…"
                enabled: toolsMenu.n === 1
                onTriggered: {
                    extractPopup.itemId = toolsMenu.targets[0]
                    extractPopup.pages = notch.pageCount(extractPopup.itemId)
                    extractPopup.open()
                }
            }
        }
        DarkMenu {
            title: "Images"
            enabled: toolsMenu.allImages
            Action { text: "Images → one PDF"; onTriggered: root.runTool("images-pdf") }
            DarkMenu {
                title: "Compress image"
                Action { text: "Low (best quality)"; onTriggered: root.runTool("compress-image", "low") }
                Action { text: "Medium"; onTriggered: root.runTool("compress-image", "medium") }
                Action { text: "Max (smallest file)"; onTriggered: root.runTool("compress-image", "max") }
            }
            Action { text: "Resize to 1920 px wide"; onTriggered: root.runTool("resize", "1920") }
            Action { text: "Resize to 1280 px wide"; onTriggered: root.runTool("resize", "1280") }
            Action { text: "Resize to 800 px wide"; onTriggered: root.runTool("resize", "800") }
            Action { text: "Remove background…"; enabled: toolsMenu.n === 1; onTriggered: { root.docsAction = "bg"; root.docsTab = "tools"; root.docsPick = toolsMenu.targets[0]; root.page = "docs" } }
        }
        DarkMenu {
            title: "Archives"
            enabled: toolsMenu.n > 0 && toolsMenu.mimes.every(m => notch.typeGroup(m) === "archive")
            Action { text: "Extract files"; onTriggered: root.runTool("unzip") }
        }
        DarkMenu {
            title: vision.ready ? "Image (AI)" : "Image (AI): download the picture model in Settings → AI"
            enabled: toolsMenu.n === 1 && toolsMenu.allImages && vision.ready
            Action { text: "Describe image (copy)"; enabled: vision.ready && !vision.busy; onTriggered: { vision.run("describe-copy", toolsMenu.targets[0]); root.clearSelection() } }
            Action { text: "Describe image (to note)"; enabled: vision.ready && !vision.busy; onTriggered: { vision.run("describe-note", toolsMenu.targets[0]); root.clearSelection() } }
            Action { text: "Read text (copy)"; enabled: vision.ready && !vision.busy; onTriggered: { vision.run("read-copy", toolsMenu.targets[0]); root.clearSelection() } }
            Action { text: "Read text (to note)"; enabled: vision.ready && !vision.busy; onTriggered: { vision.run("read-note", toolsMenu.targets[0]); root.clearSelection() } }
            Action { text: "Find tasks"; enabled: vision.ready && !vision.busy && !taskSuggest.busy; onTriggered: { vision.run("tasks", toolsMenu.targets[0]); root.clearSelection() } }
        }
        DarkMenu {
            title: "Text (OCR)"
            enabled: toolsMenu.n === 1 && (toolsMenu.allImages || toolsMenu.allPdf)
            Action { text: "Copy text"; onTriggered: root.runTool("ocr-copy") }
            Action { text: "Text to note"; onTriggered: root.runTool("ocr-note") }
        }
        DarkSeparator {}
        Action {
            text: "Compress to .zip"
            onTriggered: {
                notch.zipItems(toolsMenu.targets)
                root.clearSelection()
            }
        }
    }

    Popup {
        id: extractPopup
        property string itemId
        property int pages: 0
        x: (root.width - width) / 2
        y: 90
        width: 320
        padding: 16
        focus: true
        function go() {
            notch.runTool("extract", [itemId], rangeField.text)
            close()
        }
        onOpened: {
            rangeField.text = ""
            rangeField.forceActiveFocus()
        }
        background: Rectangle { radius: 16; color: theme.surface; border.color: theme.outline }
        contentItem: ColumnLayout {
            spacing: 10
            SectionLabel { text: "Extract pages" }
            Caption {
                Layout.fillWidth: true
                text: (extractPopup.pages > 0 ? "This PDF has " + extractPopup.pages + " pages. " : "")
                      + "Example: 1-3, 5, 8-"
            }
            TextField {
                id: rangeField
                Layout.fillWidth: true
                implicitHeight: 30
                leftPadding: 12
                placeholderText: "Pages"
                placeholderTextColor: theme.placeholder
                color: theme.text
                selectionColor: theme.accent
                font.pixelSize: 13
                background: Rectangle { radius: 15; color: theme.well; border.width: 1; border.color: theme.accent }
                onAccepted: extractPopup.go()
                Keys.onEscapePressed: extractPopup.close()
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PillButton { text: "Cancel"; onClicked: extractPopup.close() }
                PillButton { text: "Extract"; primary: true; onClicked: extractPopup.go() }
            }
        }
    }

    Loader {
        id: shareLoader
        active: false // built the first time something is shared, then kept
        sourceComponent: SharePopup { shell: root }
    }

    IncomingPopup {
        id: incomingPopup
        shell: root
    }
    Connections {
        target: nearby
        function onIncomingRequest(id, from, files, total, code, lowDisk) {
            root.pinned = true // a request must not hide behind other windows
            incomingPopup.ask(id, from, files, total, code, lowDisk)
        }
    }

    // Vault password: create (typed twice, with the no-recovery warning) or unlock.
    Popup {
        id: vaultPopup
        property string mode: "unlock" // "create" | "unlock"
        property var then: null
        property string error: ""
        x: (root.width - width) / 2
        y: 64
        width: 340
        padding: 16
        focus: true
        function go() {
            if (mode === "create" && pass1.text !== pass2.text) {
                error = "The passwords don't match"
                return
            }
            // ponytail: gocryptfs runs synchronously (~1 s of key stretching); move to a worker if it ever feels stuck.
            let err = mode === "create" ? notch.createVault(pass1.text) : ""
            if (err === "")
                err = notch.unlockVault(pass1.text)
            if (err !== "") {
                error = err.charAt(0).toUpperCase() + err.slice(1)
                pass1.selectAll()
                return
            }
            const next = then
            close()
            if (next)
                next()
        }
        onOpened: {
            error = ""
            pass1.forceActiveFocus()
        }
        onClosed: {
            pass1.clear()
            pass2.clear()
            then = null
        }
        background: Rectangle { radius: 16; color: theme.surface; border.color: theme.outline }
        contentItem: ColumnLayout {
            spacing: 10
            SectionLabel { text: vaultPopup.mode === "create" ? "Lock with a password" : "Unlock locked categories" }
            Caption {
                Layout.fillWidth: true
                visible: vaultPopup.mode === "create"
                text: "Files here are encrypted with this password (at least 8 characters). Forget it and nobody can recover them."
            }
            TextField {
                id: pass1
                Layout.fillWidth: true
                implicitHeight: 30
                leftPadding: 12
                echoMode: TextInput.Password
                placeholderText: "Password"
                placeholderTextColor: theme.placeholder
                color: theme.text
                selectionColor: theme.accent
                font.pixelSize: 13
                background: Rectangle { radius: 15; color: theme.well; border.width: 1; border.color: theme.accent }
                onAccepted: vaultPopup.mode === "create" ? pass2.forceActiveFocus() : vaultPopup.go()
                Keys.onEscapePressed: vaultPopup.close()
            }
            TextField {
                id: pass2
                visible: vaultPopup.mode === "create"
                Layout.fillWidth: true
                implicitHeight: 30
                leftPadding: 12
                echoMode: TextInput.Password
                placeholderText: "Repeat password"
                placeholderTextColor: theme.placeholder
                color: theme.text
                selectionColor: theme.accent
                font.pixelSize: 13
                background: Rectangle { radius: 15; color: theme.well; border.width: 1; border.color: theme.accent }
                onAccepted: vaultPopup.go()
                Keys.onEscapePressed: vaultPopup.close()
            }
            Caption { Layout.fillWidth: true; visible: vaultPopup.error !== ""; color: theme.danger; text: vaultPopup.error }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PillButton { text: "Cancel"; onClicked: vaultPopup.close() }
                PillButton { text: vaultPopup.mode === "create" ? "Lock" : "Unlock"; primary: true; onClicked: vaultPopup.go() }
            }
        }
    }

    ConfirmDialog {
        id: confirmClear
        property int count: 0
        title: root.inRemoved ? "Delete everything removed?" : "Clear all " + count + (count === 1 ? " file?" : " files?")
        body: root.inRemoved ? "These " + count + " files are deleted for good."
              : "They move to Recently removed and can be restored for 24 hours. Locked files are deleted for good. Only what this view shows is cleared."
        confirmText: root.inRemoved ? "Delete" : "Clear all"
        onConfirmed: root.inRemoved ? notch.emptyRecentlyRemoved() : notch.removeItems(notch.visibleIds())
    }

    ConfirmDialog {
        id: confirmDelete
        property var ids: []
        title: "Delete permanently?"
        body: "Locked files skip Recently removed, so this can't be undone."
        confirmText: "Delete"
        onConfirmed: notch.removeItems(confirmDelete.ids)
    }

    ConfirmDialog {
        id: confirmCloudDelete
        property var ids: []
        property bool clearing: false
        title: clearing ? (cloud.isHost ? "Clear the cloud shelf?" : "Remove all your cloud files?")
                        : "Remove " + ids.length + (ids.length === 1 ? " file from the cloud shelf?" : " files from the cloud shelf?")
        body: clearing && cloud.isHost ? "This removes every file from the shared cloud shelf for all members. This cannot be undone."
             : "The selected files will be removed from the cloud shelf for everyone. This cannot be undone."
        confirmText: clearing ? "Clear" : "Remove"
        onConfirmed: {
            cloud.removeItems(ids)
            root.cloudSelection = []
            root.cloudSelectionMode = false
        }
        onClosed: {
            ids = []
            clearing = false
        }
    }

    DarkMenu {
        id: removedMenu
        readonly property var targets: menu.targets
        Action { text: "Restore"; onTriggered: { notch.restoreItems(removedMenu.targets); root.clearSelection() } }
        Action { text: "Open"; onTriggered: notch.open(menu.itemId) }
        DarkSeparator {}
        Action { text: "Delete now"; onTriggered: { notch.deleteForever(removedMenu.targets); root.clearSelection() } }
    }

    DarkMenu {
        id: cloudMenu
        property string cid: ""
        property bool mine: false
        property bool locked: false // needs the shelf key: cannot be read here
        property bool busy: false   // already being fetched or sent
        readonly property bool canFetch: cloud.usable && !locked && !busy
        Action { text: "Download to my files"; enabled: cloudMenu.canFetch; onTriggered: cloud.download(cloudMenu.cid) }
        Action {
            text: "Share via QR…"
            enabled: cloudMenu.canFetch
            onTriggered: cloud.download(cloudMenu.cid, true) // fetch, then open the share dialog
        }
        DarkSeparator {}
        Action { text: "Remove from the cloud shelf"; enabled: cloud.isHost || cloudMenu.mine; onTriggered: cloud.remove(cloudMenu.cid) }
    }

    DarkMenu {
        id: removedChipMenu
        Action { text: "Restore all"; onTriggered: notch.restoreItems(notch.visibleIds()) }
        Action { text: "Empty Recently removed"; onTriggered: notch.emptyRecentlyRemoved() }
    }

    DarkMenu {
        id: assignMenu
        property var targetIds: []
        Instantiator {
            model: notch.categories
            delegate: Action {
                required property var modelData
                text: modelData.name
                onTriggered: root.moveTo(assignMenu.targetIds, modelData.id)
            }
            onObjectAdded: (index, object) => assignMenu.insertAction(index, object)
            onObjectRemoved: (index, object) => assignMenu.removeAction(object)
        }
        Action { text: "No category"; onTriggered: root.moveTo(assignMenu.targetIds, "") }
        DarkSeparator {}
        Action { text: "New category…"; onTriggered: root.beginCategoryEdit("new", "", assignMenu.targetIds) }
    }

    DarkMenu { // OneDesk look: the + button
        id: addMenu
        Action { text: "Add files…"; onTriggered: addDialog.open() }
        Action { text: "New note"; onTriggered: root.newNote() }
        Action { text: "New category…"; onTriggered: root.beginCategoryEdit("new", "", []) }
    }

    DarkMenu { // OneDesk look: More, in the dock of pages. A row that has nothing to show is left out.
        id: moreMenu
        width: 210
        // Its height is only known once it is open, so its place follows it.
        x: parent ? parent.width - width : 0
        y: -height - 8
        function openOver(item) { parent = item; open() }
        component MoreRow: DarkMenuItem { height: visible ? implicitHeight : 0 }
        MoreRow { text: "Music"; visible: media.active; onTriggered: root.page = "music" }
        MoreRow { text: "Timer"; onTriggered: root.page = "timer" }
        MoreRow { text: "Clipboard"; onTriggered: root.page = "clipboard" }
        MoreRow { text: "Color picker"; visible: colorPicker.supported || notch.recentColors.length > 0; onTriggered: root.page = "color" }
        MoreRow { text: "Camera"; onTriggered: root.page = "camera" }
        MoreRow { text: "Dev"; onTriggered: root.page = "dev" }
        DarkSeparator {}
        MoreRow { text: "Sharing…"; visible: share.count + nearby.count > 0; onTriggered: root.sharePopup().openSessions() }
        MoreRow { text: "Recently removed (" + notch.removedCount + ")"; visible: notch.removedCount > 0; onTriggered: { root.page = "shelf"; notch.categoryFilter = "__removed__" } }
        MoreRow {
            text: root.inRemoved ? "Empty recently removed…" : "Clear all files…"
            visible: root.page === "shelf" && list.count > 0 && notch.batchLabel === ""
            onTriggered: { confirmClear.count = notch.visibleIds().length; confirmClear.open() }
        }
        MoreRow { text: root.pinned ? "Unpin" : "Keep open"; visible: root.capsuleMode !== "open"; onTriggered: root.pinned = !root.pinned }
        MoreRow { text: "Settings"; onTriggered: root.page = "settings" }
    }

    DarkMenu {
        id: categoryMenu
        property string catId
        property string catName
        Action { text: "Rename…"; onTriggered: root.beginCategoryEdit(categoryMenu.catId, categoryMenu.catName, []) }
        Action { text: "Save category to…"; onTriggered: root.saveFiles(notch.categoryItemIds(categoryMenu.catId)) }
        Action { text: "Zip category"; onTriggered: notch.zipItems(notch.categoryItemIds(categoryMenu.catId)) }
        Action {
            readonly property bool locked: notch.categories.some(c => c.id === categoryMenu.catId && c.locked)
            enabled: notch.vaultSupported
            text: !notch.vaultSupported ? "Lock with password… (not available here)"
                  : locked ? (notch.vaultUnlocked ? "Lock now" : "Unlock…") : "Lock with password…"
            onTriggered: {
                const id = categoryMenu.catId
                if (locked)
                    return notch.vaultUnlocked ? notch.lockVault() : root.askPassword("unlock")
                const lockIt = () => notch.setCategoryLocked(id, true)
                if (!notch.vaultExists)
                    root.askPassword("create", lockIt)
                else if (!notch.vaultUnlocked)
                    root.askPassword("unlock", lockIt)
                else
                    lockIt()
            }
        }
        Action {
            enabled: notch.vaultUnlocked && notch.categories.some(c => c.id === categoryMenu.catId && c.locked)
            text: "Remove lock"
            onTriggered: notch.setCategoryLocked(categoryMenu.catId, false)
        }
        Action {
            enabled: !notch.categories.some(c => c.id === categoryMenu.catId && c.locked) // remove the lock first
            text: "Delete category"
            onTriggered: notch.deleteCategory(categoryMenu.catId)
        }
        DarkSeparator {}
        Action { enabled: false; text: "Its files stay in Olyzano Notch" }
    }

    FileDialog {
        id: addDialog
        onVisibleChanged: root.dialogs += visible ? 1 : -1
        Component.onDestruction: if (visible) root.dialogs -= 1 // a page closed under an open dialog must not leave the notch below the windows
        title: "Add files"
        fileMode: FileDialog.OpenFiles
        currentFolder: StandardPaths.writableLocation(StandardPaths.HomeLocation)
        onAccepted: notch.addDrop(selectedFiles, "", notch.categoryFilter)
    }
    FolderDialog {
        id: saveDialog
        onVisibleChanged: root.dialogs += visible ? 1 : -1
        Component.onDestruction: if (visible) root.dialogs -= 1 // a page closed under an open dialog must not leave the notch below the windows
        property var targetIds: []
        title: "Save to folder"
        currentFolder: StandardPaths.writableLocation(StandardPaths.DownloadLocation)
        onAccepted: notch.saveTo(targetIds, selectedFolder)
    }
}
