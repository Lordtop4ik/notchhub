import QtQuick

Card {
    id: card
    width: 196
    title: ru ? "Быстрые действия" : "Quick actions"
    signal showTray()
    Column {
        width: parent.width; y: 26; spacing: 3
        ActionButton {
            width: parent.width; height: 25; fontSize: 12; iconSize: 14
            text: card.ru ? "Скриншот" : "Screenshot"; iconName: "camera"
            backgroundColor: "#29292d"; onClicked: widgets.screenshot()
        }
        ActionButton {
            width: parent.width; height: 25; fontSize: 12; iconSize: 14
            text: card.ru ? "Загрузки" : "Downloads"; iconName: "folder"
            backgroundColor: "#29292d"; onClicked: widgets.openDownloads()
        }
        ActionButton {
            width: parent.width; height: 25; fontSize: 12; iconSize: 14
            text: card.ru ? "Открыть Tray" : "Open Tray"; iconName: "tray"
            backgroundColor: "#29292d"; onClicked: card.showTray()
        }
    }
}
