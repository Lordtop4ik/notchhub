import QtQuick

Card {
    id: card
    title: ru ? "Буфер" : "Clipboard"
    width: 206
    ActionButton {
        anchors.right: parent.right
        height: 22; text: card.ru ? "Очистить" : "Clear"; ink: card.accent; fontSize: 11
        enabled: widgets.history.length > 0
        onClicked: widgets.clearHistory()
    }
    ListView {
        id: list
        y: 27; width: parent.width; height: parent.height - y; clip: true
        model: widgets.history; spacing: 4
        delegate: Rectangle {
            required property string modelData
            required property int index
            height: 25; radius: 7; color: "#2b2b2f"; width: list.width
            Text {
                anchors.centerIn: parent; width: parent.width - 12
                text: parent.modelData.replace(/\s+/g," "); textFormat: Text.PlainText
                elide: Text.ElideRight; font.pixelSize: 11; color: "#e5e5e9"
            }
            TapHandler { onTapped: widgets.copyHistory(parent.index) }
        }
        Text {
            visible: !list.count; width: parent.width; anchors.centerIn: parent
            text: card.ru ? "Скопируйте текст, чтобы он появился здесь" : "Copy text to see it here"
            wrapMode: Text.WordWrap; horizontalAlignment: Text.AlignHCenter
            color: "#949499"; font.pixelSize: 12
        }
    }
}
