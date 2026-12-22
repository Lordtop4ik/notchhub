import QtQuick
import QtQuick.Controls

Card {
    id: card
    width: 198
    title: ru ? "Задачи" : "Tasks"
    function add() {
        if (entry.text.trim()) {
            profile.addTask(entry.text)
            entry.text = ""
            list.positionViewAtEnd()
        }
    }
    ListView {
        id: list
        y: 24; height: parent.height-52; width: parent.width
        clip: true; model: profile.tasks
        boundsBehavior: Flickable.StopAtBounds
        delegate: Item {
            id: task
            required property int index
            required property var modelData
            width: list.width; height: 26
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 15; height: 15; radius: 8
                border.color: card.accent; color: task.modelData.done ? card.accent : "transparent"
                Glyph { anchors.centerIn: parent; visible: Boolean(task.modelData.done); width: 13; name: "check" }
            }
            Text {
                x: 21; anchors.verticalCenter: parent.verticalCenter
                width: parent.width-46; elide: Text.ElideRight
                font.pixelSize: 12; font.strikeout: Boolean(task.modelData.done)
                color: task.modelData.done ? "#77777a" : "white"
                text: task.modelData.title; textFormat: Text.PlainText
            }
            MouseArea { width: parent.width-23; height: parent.height; onClicked: profile.toggleTask(task.index) }
            ActionButton {
                anchors.right: parent.right; width: 22; height: 22; ink: "#aaa"
                iconName: "close"; onClicked: profile.removeTask(task.index)
            }
        }
        Text {
            visible: !list.count; anchors.centerIn: parent
            text: card.ru ? "Нет задач" : "No tasks"; color: "#949499"; font.pixelSize: 12
        }
    }
    TextField {
        id: entry
        objectName: "taskInput"
        anchors.bottom: parent.bottom
        width: parent.width-26; height: 25
        color: "white"; placeholderTextColor: "#949499"; font.pixelSize: 12
        placeholderText: card.ru ? "Новая задача" : "New task"
        background: Rectangle { radius: 7; color: "#2b2b2f" }
        onAccepted: card.add()
    }
    ActionButton {
        anchors.right: parent.right; anchors.bottom: parent.bottom
        width: 24; height: 24; iconName: "plus"; ink: card.accent
        onClicked: card.add()
    }
}
