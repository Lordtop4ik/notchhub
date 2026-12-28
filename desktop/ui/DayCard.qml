import QtQuick
import QtQuick.Controls

Card {
    id: card
    width: 216
    property date today: new Date()
    property date selected: today
    readonly property var locale: Qt.locale(ru ? "ru_RU" : "en_US")
    title: locale.toString(selected,"MMM d")
    function day(i) {
        let d = new Date(selected)
        d.setDate(d.getDate() - ((d.getDay()+6) % 7) + i)
        return d
    }
    function choose(date) {
        selected = date
        if (active) widgets.loadDay(selected)
    }
    onActiveChanged: if (active) {
        const d = new Date()
        if (d.toDateString() !== today.toDateString()) selected = d
        today = d
        widgets.loadDay(selected)
    }
    Row {
        anchors.right: parent.right
        ActionButton { width: 21; height: 22; iconName: "left"; onClicked: card.choose(card.day(-7)) }
        ActionButton { height: 22; text: card.ru ? "Сегодня" : "Today"; ink: card.accent; fontSize: 11; onClicked: card.choose(new Date()) }
        ActionButton { width: 21; height: 22; iconName: "right"; onClicked: card.choose(card.day(7)) }
    }
    Row {
        y: 25; spacing: 2
        Repeater {
            model: 7
            Rectangle {
                id: cell
                required property int index
                property date date: card.day(index)
                readonly property bool current: date.toDateString() === card.selected.toDateString()
                width: 25; height: 36; radius: 8
                color: current ? Qt.alpha(card.accent,0.28) : "transparent"
                Column {
                    anchors.centerIn: parent
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        font.pixelSize: 9; color: "#b1b1b5"
                        text: card.locale.toString(cell.date, "ddd").slice(0,2)
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        font.pixelSize: 13; font.weight: Font.DemiBold
                        color: cell.current ? "white" : (cell.date.toDateString() === card.today.toDateString() ? card.accent : "#c0c0c6")
                        text: cell.date.getDate()
                    }
                }
                TapHandler { onTapped: card.choose(cell.date) }
            }
        }
    }
    Flickable {
        y: 68; width: parent.width; height: parent.height-y
        clip: true; contentHeight: agenda.height
        Text {
            id: agenda
            width: parent.width; wrapMode: Text.Wrap
            textFormat: Text.PlainText
            color: "#b9b9be"; font.pixelSize: 11
            text: !widgets.calendarAvailable ? (card.ru ? "Нет доступа к календарю" : "Calendar unavailable")
                 : widgets.agenda || (card.ru ? "Нет событий" : "No events")
        }
    }
}
