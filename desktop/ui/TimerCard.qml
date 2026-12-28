import QtQuick
import QtQuick.Controls

Card {
    id: card
    title: ru ? "Таймер" : "Timer"
    width: 228
    property bool picker: true
    readonly property bool choosing: picker || widgets.timers.length === 0
    ActionButton {
        visible: widgets.timers.length > 0
        text: card.choosing ? (card.ru ? "Все" : "Show all") : "+"
        anchors.right: parent.right
        height: 22; ink: card.accent; fontSize: 12
        onClicked: card.picker = !card.picker
    }
    component Dial: Tumbler {
        id: dial
        width: 39; height: 72
        visibleItemCount: 3
        delegate: Component {
            Text {
                required property int index
                text: String(index).padStart(2,"0")
                horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                color: "white"; font.pixelSize: 17; font.weight: Font.DemiBold
                opacity: Math.max(0.2,1-Math.abs(Tumbler.displacement)*0.7)
            }
        }
        WheelHandler {
            onWheel: function(e) {
                dial.currentIndex = (dial.currentIndex + dial.count + (e.angleDelta.y > 0 ? 1 : -1)) % dial.count
                e.accepted = true
            }
        }
    }
    Row {
        y: 28; height: 72; spacing: 3; visible: card.choosing
        Dial { id: hours; model: 24 }
        Dial { id: minutes; objectName: "minutesDial"; model: 60; currentIndex: 5 }
        Dial { id: seconds; model: 60 }
        ActionButton {
            objectName: "startTimer"
            anchors.verticalCenter: parent.verticalCenter
            width: 62; height: 32; fontSize: 12
            text: card.ru ? "Старт" : "Start"; backgroundColor: card.accent
            enabled: hours.currentIndex + minutes.currentIndex + seconds.currentIndex > 0
            onClicked: {
                widgets.startTimer(hours.currentIndex * 3600 + minutes.currentIndex * 60 + seconds.currentIndex)
                card.picker = false
            }
        }
    }
    ListView {
        id: timers
        y: 25; width: parent.width; height: parent.height-25
        clip: true; visible: !card.choosing; model: widgets.timers
        delegate: Row {
            required property int index
            required property var modelData
            height: 33; spacing: 8
            Text { text: modelData.time; color: "white"; font.pixelSize: 18; width: 121 }
            ActionButton { iconName: modelData.running ? "pause" : "play"; ink: card.accent; onClicked: widgets.toggle(index) }
            ActionButton { iconName: "close"; onClicked: widgets.cancel(index) }
        }
    }
}
