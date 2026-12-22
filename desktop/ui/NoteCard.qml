import QtQuick
import QtQuick.Controls

Card {
    id: card
    width: 228
    property int current: 0
    property var record: profile.notes[current] || ({})
    property color tint: record.color || "#f5c542"
    color: Qt.alpha(tint, 0.13)
    border.color: Qt.alpha(tint, 0.25)
    title: ru ? "Заметки" : "Notes"
    function save() {
        if (edit.text !== (record.text || "")) {
            if (!profile.notes.length) profile.addNote()
            profile.editNote(current,"text",edit.text)
        }
    }
    function choose(i) {
        save()
        current = i
        edit.text = record.text || ""
    }
    onActiveChanged: if (!active && edit) save()
    // The widget may be unloaded or the application closed before the 260 ms
    // debounce has fired. Panel tears down the scene while Profile is alive.
    Component.onDestruction: if (edit && profile) save()
    Row {
        anchors.right: parent.right
        spacing: 1
        ActionButton { width: 19; height: 22; iconName: "left"; enabled: card.current > 0; onClicked: card.choose(card.current-1) }
        Text {
            height: 22; verticalAlignment: Text.AlignVCenter
            text: (card.current+1) + "/" + Math.max(1,profile.notes.length)
            font.pixelSize: 10; color: "#bbb"
        }
        ActionButton { width: 19; height: 22; iconName: "right"; enabled: card.current+1 < profile.notes.length; onClicked: card.choose(card.current+1) }
        ActionButton {
            width: 20; height: 22; iconName: "plus"; ink: card.tint
            onClicked: {
                card.save()
                card.current = Math.max(0,profile.addNote())
                edit.text = card.record.text || ""
                edit.forceActiveFocus()
            }
        }
        ActionButton {
            width: 20; height: 22; iconName: "remove"; iconSize: 14
            enabled: profile.notes.length > 0
            onClicked: {
                flush.stop()
                profile.removeNote(card.current)
                card.current = Math.max(0,card.current-1)
                edit.text = card.record.text || ""
            }
        }
    }
    ScrollView {
        y: 25; width: parent.width; height: parent.height - 47
        clip: true
        TextArea {
            id: edit
            objectName: "noteEditor"
            color: "#f7f7f9"; placeholderTextColor: "#88888d"
            placeholderText: card.ru ? "Новая заметка" : "Write a note"
            font.pixelSize: 12
            font.bold: Boolean(card.record.bold)
            font.italic: Boolean(card.record.italic)
            font.underline: Boolean(card.record.underline)
            padding: 1; wrapMode: TextEdit.Wrap; selectByMouse: true
            textFormat: TextEdit.PlainText
            background: Item {}
            Component.onCompleted: text = card.record.text || ""
            onTextChanged: if (activeFocus) flush.restart()
            onActiveFocusChanged: if (!activeFocus) card.save()
        }
    }
    Timer { id: flush; interval: 260; onTriggered: card.save() }
    Row {
        anchors.bottom: parent.bottom
        spacing: 3
        Repeater {
            model: ["bold", "italic", "underline"]
            ActionButton {
                required property string modelData
                required property int index
                text: ["B","I","U"][index]
                width: 20; height: 20; fontSize: 12
                backgroundColor: card.record[modelData] ? "#55ffffff" : "#10ffffff"
                onClicked: {
                    card.save()
                    if (!profile.notes.length) profile.addNote()
                    profile.editNote(card.current,modelData,!card.record[modelData])
                }
            }
        }
    }
    Row {
        anchors.bottom: parent.bottom; anchors.bottomMargin: 3
        anchors.right: parent.right; spacing: 6
        Repeater {
            model: ["#f5c542", "#5ac8fa", "#ff6b6b", "#51cf66", "#cc88ff"]
            Rectangle {
                required property string modelData
                height: 13; width: 13; radius: 7; color: modelData
                border.color: card.tint == color ? "white" : "transparent"
                TapHandler {
                    onTapped: {
                        card.save()
                        if (!profile.notes.length) profile.addNote()
                        profile.editNote(card.current,"color",parent.modelData)
                    }
                }
            }
        }
    }
}
