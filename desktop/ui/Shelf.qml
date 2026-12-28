import QtQuick
import QtQuick.Controls

Item {
    id: shelf
    property bool ru
    property bool dropping
    property bool dual
    property bool sendZone
    property color accent
    property bool active
    readonly property bool dialog: files.offer || files.sharing || files.error.length > 0 || files.busy
    readonly property bool previewVisible: preview.visible
    readonly property bool interactive: active && !dialog && !dropping && !previewVisible
    FilePreview { id: preview; ru: shelf.ru }
    function previewFocused() {
        let i = files.focusIndex
        if (files.selected.indexOf(i) < 0) i = files.selected[0]
        if (i !== undefined) preview.display(i)
    }
    Shortcut { sequence: "Space"; enabled: shelf.interactive; onActivated: shelf.previewFocused() }
    Shortcut { sequence: "Ctrl+A"; enabled: shelf.interactive; onActivated: files.selectAll() }
    Shortcut { sequence: "Ctrl+C"; enabled: shelf.interactive; onActivated: files.copySelected() }
    Shortcut { sequence: "Delete"; enabled: shelf.interactive; onActivated: files.removeSelected() }
    Shortcut { sequence: "Backspace"; enabled: shelf.interactive; onActivated: files.removeSelected() }
    Shortcut { sequence: "Left"; enabled: shelf.interactive; onActivated: files.step(-1,false) }
    Shortcut { sequence: "Right"; enabled: shelf.interactive; onActivated: files.step(1,false) }
    Shortcut { sequence: "Shift+Left"; enabled: shelf.interactive; onActivated: files.step(-1,true) }
    Shortcut { sequence: "Shift+Right"; enabled: shelf.interactive; onActivated: files.step(1,true) }
    Row {
        anchors.fill: parent; spacing: 10
        visible: !shelf.dialog
        DropZone {
            visible: shelf.dropping && shelf.dual
            width: parent.width / 2 - 5; height: parent.height
            accent: shelf.accent; hot: shelf.sendZone
            symbol: "share"; label: shelf.ru ? "Поделиться" : "Share"
        }
        DropZone {
            width: shelf.dropping && shelf.dual ? parent.width / 2 - 5 : parent.width
            height: parent.height
            accent: shelf.accent; hot: shelf.dropping && !shelf.sendZone
            filled: !shelf.dropping && files.items.length > 0
            symbol: "download"
            label: shelf.dropping ? (shelf.ru ? "Отпустите для добавления в Tray" : "Release to save into Tray")
                                  : (shelf.ru ? "Перетащите файлы или скриншоты" : "Drop files or screenshots here")
        }
    }
    ListView {
        id: list
        objectName: "trayFiles"
        anchors.fill: parent; anchors.margins: 9
        visible: !shelf.dialog && !shelf.dropping
        orientation: ListView.Horizontal
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        spacing: 5
        model: files.items
        currentIndex: files.focusIndex
        onCountChanged: Qt.callLater(positionViewAtEnd)
        onVisibleChanged: if (visible && files.focusIndex < 0) Qt.callLater(positionViewAtEnd)
        function revealSelection() {
            if (files.focusIndex === 0) positionViewAtBeginning()
            else if (files.focusIndex >= 0) positionViewAtIndex(files.focusIndex,ListView.Contain)
        }
        Connections {
            target: files
            function onSelectionChanged() { Qt.callLater(list.revealSelection) }
        }
        WheelHandler {
            enabled: shelf.interactive && list.contentWidth > list.width
            onWheel: function(e) {
                if (Math.abs(e.angleDelta.x) > Math.abs(e.angleDelta.y)) return
                list.contentX = Math.max(list.originX,Math.min(list.originX + list.contentWidth - list.width,
                                                               list.contentX - e.angleDelta.y))
                e.accepted = true
            }
        }
        ScrollBar.horizontal: ScrollBar { height: 4 }
        delegate: Rectangle {
            id: entry
            required property var modelData
            required property int index
            readonly property bool selected: files.selected.indexOf(index) >= 0
            width: 84; height: Math.min(74,Math.max(0,list.height - 6))
            y: 1; radius: 13
            color: selected ? Qt.alpha(shelf.accent,0.18) : (area.containsMouse ? "#1bffffff" : "transparent")
            border.color: selected ? Qt.alpha(shelf.accent,0.78) : "transparent"
            Column {
                anchors.centerIn: parent
                spacing: 5
                TrayIcon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    folder: entry.modelData.folder
                    filename: entry.modelData.name
                    thumbnail: shelf.active && list.visible ? files.thumbnail(entry.index) : ""
                }
                Text {
                    width: 76; color: entry.selected ? "white" : "#e0e0e0"
                    font.pixelSize: 10; font.weight: Font.Medium
                    horizontalAlignment: Text.AlignHCenter; text: entry.modelData.name
                    textFormat: Text.PlainText; elide: Text.ElideMiddle
                }
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                property point origin
                property bool dragging
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onPressed: function(event) {
                    origin = Qt.point(event.x,event.y)
                    dragging = false
                    if (event.button === Qt.RightButton) {
                        if (!entry.selected) files.select(entry.index,0)
                        actions.popup()
                    }
                }
                onClicked: function(event) {
                    if (!dragging && event.button === Qt.LeftButton)
                        files.select(entry.index,event.modifiers)
                }
                onDoubleClicked: files.open(entry.index)
                onPositionChanged: function(event) {
                    if (pressed && !dragging && (event.buttons & Qt.LeftButton) &&
                        Math.hypot(event.x-origin.x,event.y-origin.y) > 8) {
                        dragging = true
                        files.drag(entry.index)
                    }
                }
            }
        }
    }
    Menu {
        id: actions
        MenuItem { text: shelf.ru ? "Предпросмотр" : "Preview"; onTriggered: shelf.previewFocused() }
        MenuItem { text: shelf.ru ? "Копировать" : "Copy"; onTriggered: files.copySelected() }
        MenuItem { text: shelf.ru ? "Поделиться" : "Share"; onTriggered: files.shareSelected() }
        MenuItem { text: shelf.ru ? "Убрать из Tray" : "Remove from Tray"; onTriggered: files.removeSelected() }
    }
    Column {
        visible: shelf.dialog
        width: parent.width
        anchors.centerIn: parent
        spacing: 9
        Text {
            width: parent.width; horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap; color: "white"; font.pixelSize: 13
            text: {
                if (files.error === "space") return shelf.ru ? "Недостаточно места для копирования" : "Not enough space to copy files"
                if (files.error === "missing") return shelf.ru ? "Файл недоступен" : "File unavailable"
                if (files.error) return shelf.ru ? "Не удалось прочитать или сохранить Tray. Исходные файлы сохранены." : "Could not read or save Tray. Original files are safe."
                if (files.busy) return shelf.ru ? "Добавляем файлы…" : "Adding files…"
                if (files.sharing) return shelf.ru ? "Меню отправки недоступно. Скопировать файлы в буфер?" : "Sharing unavailable. Copy files to the clipboard?"
                if (files.offer) return (shelf.ru ? "Перенести прежний Tray (" : "Import your old Tray (") + files.legacySize + ")?" +
                    (files.missing ? (shelf.ru ? " Недоступно файлов: " : " Missing files: ") + files.missing : "")
                return ""
            }
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 10
            visible: !files.busy
            ActionButton {
                objectName: "trayDialogCancel"
                visible: !files.error
                text: files.sharing ? (shelf.ru ? "Отменить" : "Cancel") : (shelf.ru ? "Позже" : "Later")
                backgroundColor: "#2b2b2e"
                onClicked: files.sharing ? files.confirmCopy(false) : files.postpone()
            }
            ActionButton {
                objectName: "trayDialogAccept"
                text: files.error ? "OK" : (files.sharing ? (shelf.ru ? "Копировать" : "Copy") : (shelf.ru ? "Перенести" : "Import"))
                backgroundColor: shelf.accent
                onClicked: files.error ? files.dismissError() : (files.sharing ? files.confirmCopy(true) : files.migrate())
            }
        }
    }
}
