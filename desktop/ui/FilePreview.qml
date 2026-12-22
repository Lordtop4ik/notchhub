import QtQuick
import QtQuick.Controls
import QtQuick.Window

Window {
    id: preview
    objectName: "filePreview"
    property bool ru
    readonly property var info: files.previewInfo
    property int index: -1
    width: Math.min(640, Screen.width - 60)
    height: Math.min(460, Screen.height - 80)
    flags: Qt.Dialog | Qt.WindowTitleHint | Qt.WindowCloseButtonHint | Qt.WindowStaysOnTopHint
    color: "#17171b"
    title: info.name || "Tray"
    function display(i) {
        if (i < 0 || i >= files.items.length) return
        index = i
        files.requestPreview(i)
        show()
        requestActivate()
    }
    function step(delta) {
        const choices = files.selected
        if (choices.length > 1) {
            let pos = choices.indexOf(index)
            display(choices[(pos + choices.length + delta) % choices.length])
        } else {
            const i = index + delta
            if (i < 0 || i >= files.items.length) return
            files.select(i,0)
            display(i)
        }
    }
    Shortcut { sequence: "Space"; onActivated: preview.hide() }
    Shortcut { sequence: "Escape"; onActivated: preview.hide() }
    Shortcut { sequence: "Left"; onActivated: preview.step(-1) }
    Shortcut { sequence: "Right"; onActivated: preview.step(1) }
    onVisibleChanged: if (!visible) { files.closePreview(); index = -1 }
    Image {
        id: image
        anchors.fill: parent; anchors.margins: 12
        sourceSize: Qt.size(1200,900)
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        source: preview.info.image && !preview.info.missing ? preview.info.url : ""
    }
    ScrollView {
        anchors.fill: parent; anchors.margins: 16
        visible: preview.info.content !== undefined
        TextArea {
            text: preview.info.content || ""
            color: "#f7f7fa"; readOnly: true; textFormat: TextEdit.PlainText
            wrapMode: TextEdit.Wrap; font.pixelSize: 14; selectByMouse: true
        }
    }
    Column {
        anchors.centerIn: parent
        visible: (!preview.info.image || image.status === Image.Error) && preview.info.content === undefined
        spacing: 12
        Glyph { anchors.horizontalCenter: parent.horizontalCenter; name: preview.info.folder ? "folder" : "file"; width: 66; ink: "#75c8ff" }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter; color: "white"; font.pixelSize: 16
            text: preview.info.name || ""; textFormat: Text.PlainText
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter; color: "#b3b3b8"; font.pixelSize: 13
            text: preview.info.loading ? "…" :
                  preview.info.missing ? (preview.ru ? "Файл недоступен" : "File unavailable") : preview.info.size || ""
        }
    }
}
