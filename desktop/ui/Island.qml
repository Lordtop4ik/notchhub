import QtQuick
import QtQuick.Shapes

Item {
    id: root
    property bool expanded: false
    property bool tray: false
    property bool pinned: false
    property bool dropping: false
    property bool dual: false
    property bool sendZone: false
    readonly property bool retain: pinned || shelfView.dialog || shelfView.previewVisible
    onRetainChanged: if (!retain && !hover.hovered) closeTimer.restart()
    onDroppingChanged: if (!dropping && !retain && !hover.hovered) closeTimer.restart()
    Connections {
        target: files
        function onStateChanged() {
            if (files.offer || files.sharing || files.error ||
                    (files.busy && root.prefs.auto_open_tray_on_files))
                root.openTab(true)
        }
        function onAdded() {
            if (root.prefs.auto_open_tray_on_files) {
                root.openTab(true)
                if (!hover.hovered) closeTimer.restart()
            }
        }
        function onCopied() { systemState.notify(root.ru ? "Скопировано" : "Copied") }
    }
    readonly property bool open: expanded || dropping
    readonly property bool shelf: tray || dropping
    readonly property real topRadius: motion.frame.z
    readonly property real bottomRadius: motion.frame.w
    readonly property rect islandRect: Qt.rect(body.x, 0, body.width, body.height)
    readonly property var prefs: profile.values
    readonly property bool ru: prefs.language === "ru"
    readonly property color accent: ({Blue:"#0a84ff", Indigo:"#5e5ce6", Purple:"#bf5af2",
                                      Pink:"#ff375f", Mint:"#63e6e2", Amber:"#ff9f0a"})[prefs.accent_theme] || "#0a84ff"
    readonly property color musicColor: media.track.owner.toLowerCase().includes("spotify") ? "#30d158"
                                        : media.track.owner.toLowerCase().includes("youtube") ? "#ff453a" : accent
    readonly property bool peeking: !open && peekTimer.running && prefs.song_preview
    readonly property var runningTimer: widgets.timers.find(t => t.running)
    readonly property var transfer: downloads.status
    readonly property bool downloading: Boolean(transfer.name)
    readonly property string activity: systemState.hud.kind || (downloading ? "download" : prefs.live_music && media.live && peeking ? "music"
        : prefs.live_timer && runningTimer ? "timer" : prefs.live_music && media.live ? "music"
        : prefs.live_tray_badge && files.items.length ? "tray" : "")
    readonly property real wing: ({volume:74, brightness:74, battery:58, download:72, music:46, message:56, tray:46, timer:56})[activity] || 0
    readonly property real closedWidth: Math.max(140,200 + prefs.width_offset) + (wing ? (wing + 12) * 2 : 0)
    readonly property bool playing: visible && host.presented && media.track.playing
    readonly property bool playRecord: playing && prefs.player_style === "vinyl" &&
                                       (open ? (!shelf && nook.playerVisible) : activity === "music")
    readonly property bool playBars: playing && !open && activity === "music"
    function syncClock() { cadence.configure(playRecord, playBars) }
    onPlayRecordChanged: syncClock()
    onPlayBarsChanged: syncClock()
    Connections {
        target: media
        function onTrackChanged() { if (!root.open && media.live) peekTimer.restart() }
    }
    Timer { id: peekTimer; interval: 2800 }
    readonly property real expandedWidth: shelf ? 640 : Math.min(940, Math.max(580, nook.natural))
    readonly property bool banner: downloading && !dropping
    readonly property real expandedHeight: shelf ? (banner ? 186 : 156) : (banner ? 214 : 186)
    property bool animations: false
    // Prime the translucent and opaque graphics pipelines once, above the
    // clipped island. Otherwise a cold OpenGL driver can compile both during
    // the first spring. Never wait for these frames when the user opens it.
    property int warmPhase: 0
    readonly property bool preparing: warmPhase < 2 && !open && GraphicsInfo.api !== GraphicsInfo.Software
    Connections {
        target: host
        enabled: root.warmPhase < 2
        function onFrameSwapped() { root.warmPhase = root.preparing ? root.warmPhase + 1 : 2 }
    }
    readonly property vector4d goal: Qt.vector4d(
        Math.min(root.width || closedWidth, open ? expandedWidth : closedWidth),
        open ? expandedHeight : (peeking && activity === "music" ? 56 : 32),
        open ? (shelf ? 26 : 18) : 6, open ? (shelf ? 44 : 28) : 10)
    onGoalChanged: motion.moveTo(goal,open,prefs.snappy,animations)
    Component.onCompleted: {
        tray = !prefs.enable_nook
        if (files.offer || files.error) openTab(true)
        motion.moveTo(goal,open,prefs.snappy,false)
        animations = true
        syncClock()
    }
    Shortcut { sequence: "Escape"; enabled: root.open; onActivated: root.close() }
    function close() {
        expanded = false
        pinned = false
    }
    function openTab(isTray) {
        tray = isTray
        expanded = true
    }
    function openDefaultTab() {
        openTab(!prefs.enable_nook || (prefs.auto_open_tray_on_files && files.items.length > 0) || shelfView.dialog)
    }
    Timer {
        id: openTimer
        interval: root.prefs.hover_open_delay_ms
        onTriggered: if (hover.hovered && !root.dropping && !closed.artworkHovered) root.openDefaultTab()
    }
    Timer {
        id: closeTimer
        interval: 220
        onTriggered: if (!hover.hovered && !root.retain && !root.dropping) root.close()
    }
    Item {
        id: body
        objectName: "island"
        clip: true
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(root.width, motion.frame.x)
        height: motion.frame.y
        Shape {
            id: outline
            anchors.fill: parent
            // Qt 6.6+ can antialias the quadratic contour directly on the
            // GPU. On older Qt, multisample just this layer, never the player.
            readonly property bool curves: "preferredRendererType" in outline
            Component.onCompleted: if (curves) outline.preferredRendererType = Shape.CurveRenderer
            layer.enabled: !curves && GraphicsInfo.api !== GraphicsInfo.Software
            layer.samples: 4
            ShapePath {
                id: path
                readonly property real t: Math.min(root.topRadius, body.width / 4, body.height / 2)
                readonly property real b: Math.min(root.bottomRadius, body.width / 2, body.height / 2)
                strokeWidth: -1
                fillColor: Qt.rgba(0, 0, 0, root.prefs.glass_opacity)
                startX: 0; startY: 0
                PathQuad { x: path.t; y: path.t; controlX: path.t; controlY: 0 }
                PathLine { x: path.t; y: body.height - path.b }
                PathQuad { x: path.t + path.b; y: body.height; controlX: path.t; controlY: body.height }
                PathLine { x: body.width - path.t - path.b; y: body.height }
                PathQuad { x: body.width - path.t; y: body.height - path.b; controlX: body.width - path.t; controlY: body.height }
                PathLine { x: body.width - path.t; y: path.t }
                PathQuad { x: body.width; y: 0; controlX: body.width - path.t; controlY: 0 }
                PathLine { x: 0; y: 0 }
            }
        }
        HoverHandler {
            id: hover
            onHoveredChanged: {
                if (hovered) {
                    closeTimer.stop()
                    if (!root.open && root.prefs.hover_to_open) openTimer.restart()
                } else {
                    openTimer.stop()
                    closeTimer.restart()
                }
            }
        }
        TapHandler {
            onTapped: function(point) {
                if (root.open) return
                if (closed.hitsArtwork(point.position)) media.control("toggle")
                else root.openDefaultTab()
            }
        }
        WheelHandler {
            acceptedModifiers: Qt.KeyboardModifierMask
            enabled: !root.open
            onWheel: function(event) {
                systemState.adjust(Boolean(event.modifiers & Qt.ShiftModifier), event.angleDelta.y / 120,
                                   Boolean(event.modifiers & Qt.ControlModifier))
                event.accepted = true
            }
        }
        Closed {
            id: closed
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(root.closedWidth,Math.max(0,body.width-2*root.topRadius+12))
            height: root.peeking ? 56 : 32
            visible: opacity > 0
            enabled: !root.open
            opacity: root.open ? 0 : 1
            scale: 0.92 + opacity*0.08
            transformOrigin: Item.Top
            Behavior on opacity {
                enabled: root.animations
                NumberAnimation { duration: 140; easing.type: Easing.OutQuad }
            }
            onArtworkHoveredChanged: {
                if (artworkHovered) openTimer.stop()
                else if (hover.hovered && !root.open && root.prefs.hover_to_open) openTimer.restart()
            }
            activity: root.activity
            accent: root.musicColor
            peek: root.peeking
            summary: activity === "download" ? (root.transfer.done ? "✓" : root.transfer.speed + "/s") :
                     activity === "battery" ? systemState.charge + "%" :
                     activity === "tray" ? String(files.items.length) : activity === "timer" ? root.runningTimer.time : systemState.hud.text || ""
        }
        Item {
            id: contentClip
            // Halfway along each quadratic bottom corner, both insets are
            // one quarter of its radius. This scissor stays inside the shape
            // throughout a spring without allocating an offscreen mask.
            x: path.t + path.b / 4
            width: Math.max(0, body.width - 2 * x)
            height: Math.max(0, body.height - path.b / 4)
            clip: true
        }
        Item {
            id: content
            parent: contentClip
            // Lay out the contents at their final size. Only the surrounding
            // island changes geometry while the spring is running.
            width: Math.min(root.width,root.expandedWidth)
            height: root.expandedHeight
            y: root.preparing ? -height - 1 : 0
            anchors.horizontalCenter: parent.horizontalCenter
            visible: opacity > 0
            enabled: root.open
            property real reveal: root.open ? 1 : 0
            Behavior on reveal {
                enabled: root.animations
                NumberAnimation { duration: root.open ? 240 : 140; easing.type: Easing.OutQuad }
            }
            transformOrigin: Item.Top
            scale: root.preparing ? 1 : 0.88 + 0.12 * reveal
            opacity: root.preparing ? (root.warmPhase === 0 ? 0.6 : 1)
                     : reveal * Math.max(0, Math.min(1,(body.height - 42) / 84,
                                        1 - (width - body.width) / 235))
            Row {
                id: tabs
                x: root.shelf ? 43 : 26
                y: 3; spacing: 2
                ActionButton {
                    objectName: "nookTab"
                    visible: root.prefs.enable_nook
                    text: "Nook"; iconName: "nook"; iconSize: 15
                    backgroundColor: !root.shelf ? "#242424" : "transparent"
                    onClicked: root.openTab(false)
                }
                ActionButton {
                    objectName: "trayTab"
                    text: "Tray"; iconName: "tray"; iconSize: 15
                    backgroundColor: root.shelf ? "#242424" : "transparent"
                    onClicked: root.openTab(true)
                }
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: root.shelf ? 43 : 26
                y: 3
                Rectangle {
                    visible: root.shelf && !root.dropping && files.selected.length > 0
                    color: "#252527"; radius: 13; height: 26; width: selection.width + 12
                    Row {
                        id: selection
                        anchors.centerIn: parent
                        Text {
                            height: 26; color: "white"; font.pixelSize: 11
                            verticalAlignment: Text.AlignVCenter
                            text: root.ru ? "Выбрано " + files.selected.length : files.selected.length + " selected"
                        }
                        ActionButton { iconName: "copy"; iconSize: 14; onClicked: files.copySelected(); hint: root.ru ? "Копировать" : "Copy" }
                        ActionButton { iconName: "share"; iconSize: 14; ink: root.accent; onClicked: files.shareSelected(); hint: root.ru ? "Поделиться" : "Share" }
                        ActionButton { iconName: "remove"; iconSize: 14; onClicked: files.removeSelected(); hint: root.ru ? "Убрать из Tray" : "Remove from Tray" }
                    }
                }
                ActionButton {
                    iconName: root.pinned ? "lock" : "unlock"; iconSize: 14
                    visible: !root.shelf || root.pinned
                    ink: root.pinned ? "#ffd45b" : "#aaaaaa"
                    hint: root.ru ? "Закрепить" : "Pin"
                    onClicked: root.pinned = !root.pinned
                }
                ActionButton {
                    objectName: "settingsButton"
                    iconName: "settings"; ink: "#d0d0d0"
                    hint: root.ru ? "Настройки" : "Settings"
                    onClicked: root.settingsRequested()
                }
            }
            Shelf {
                id: shelfView
                x: 43; y: root.banner ? 69 : 39; width: Math.max(0, parent.width - 86)
                height: Math.max(0, parent.height - y - 17)
                visible: root.shelf
                active: host.presented && root.open && visible
                ru: root.ru; accent: root.accent; dropping: root.dropping
                dual: root.dual; sendZone: root.sendZone
            }
            Rectangle {
                visible: root.banner
                x: root.shelf ? 43 : 27; y: 35; width: Math.max(0, parent.width-x*2); height: 24
                radius: 11; color: "#222225"
                Glyph { name: root.transfer.done ? "check" : "download"; ink: root.accent; width: 15; x: 10; y: 4 }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 32; width: Math.max(0,parent.width - 170)
                    text: root.transfer.count > 1 ? root.transfer.count + (root.ru ? " загрузки" : " downloads") : root.transfer.name || ""
                    font.pixelSize: 12; color: "white"; elide: Text.ElideMiddle; textFormat: Text.PlainText
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right; anchors.rightMargin: 12
                    text: root.transfer.done ? (root.ru ? "Готово" : "Done") : root.downloading ? root.transfer.size + "  ·  " + root.transfer.speed + "/s" : ""
                    font.pixelSize: 11; color: "#c5c5ca"
                }
                TapHandler { onTapped: downloads.reveal() }
            }
            Nook {
                id: nook
                onShowTray: root.openTab(true)
                x: root.prefs.content_padding + 17
                y: root.banner ? 64 : 36; width: Math.max(0, parent.width - x * 2); height: Math.max(0, parent.height - y - 14)
                visible: !root.shelf
                active: host.presented && root.open && visible
                ru: root.ru
                accent: root.musicColor
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 8
                width: Math.max(0, parent.width - 440)
                visible: root.open && systemState.hud.kind === "message"
                color: "#e5e5ea"; font.pixelSize: 12
                horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                text: systemState.hud.text || ""; textFormat: Text.PlainText
            }
        }
    }
    signal settingsRequested()
    onSettingsRequested: {
        preferences.active = true
        if (preferences.item) preferences.item.present()
    }
    Shortcut { sequence: "Ctrl+,"; onActivated: root.settingsRequested() }
    Loader {
        id: preferences
        active: false
        sourceComponent: Preferences {
            accent: root.accent
            onMigrateTray: { files.prompt(); root.openTab(true) }
        }
    }
    Connections {
        target: profile
        function onOptionChanged(key) {
            if (key === "enable_nook") root.tray = !root.prefs.enable_nook
        }
    }
}
