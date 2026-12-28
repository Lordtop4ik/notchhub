import QtQuick
import QtQuick.Controls

Item {
    id: nook
    property bool active
    signal showTray()
    readonly property bool playerVisible: profile.values.widget_music && viewport.contentX < 228
    readonly property var cardsModel: [
        {key:"mirror", source:"Mirror.qml", width:120},
        {key:"calendar", source:"DayCard.qml", width:216},
        {key:"notes", source:"NoteCard.qml", width:228},
        {key:"timer", source:"TimerCard.qml", width:228},
        {key:"tasks", source:"TasksCard.qml", width:198},
        {key:"clipboard", source:"HistoryCard.qml", width:206},
        {key:"actions", source:"ActionsCard.qml", width:196}
    ]
    property bool ru
    property color accent
    readonly property real natural: cards.implicitWidth + profile.values.content_padding * 2 + 44
    Flickable {
        id: viewport
        clip: true
        anchors.fill: parent
        contentWidth: Math.max(width, cards.implicitWidth)
        contentHeight: height
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.HorizontalFlick
        objectName: "widgetScroll"
        ScrollBar.horizontal: ScrollBar { height: 4 }
        WheelHandler {
            enabled: viewport.contentWidth > viewport.width
            onWheel: function(e) {
                if (Math.abs(e.angleDelta.x) > Math.abs(e.angleDelta.y)) return
                viewport.contentX = Math.max(0,Math.min(viewport.contentWidth-viewport.width,viewport.contentX-e.angleDelta.y))
                e.accepted = true
            }
        }
        Row {
            id: cards
            height: parent.height
            x: Math.max(0, (viewport.width - width) / 2)
            spacing: 20
            Player {
                width: 228; height: parent.height
                visible: profile.values.widget_music
                active: nook.active && nook.playerVisible && visible
                ru: nook.ru
                accent: nook.accent
            }
            Repeater {
                model: nook.cardsModel
                Loader {
                    id: loader
                    required property var modelData
                    visible: active
                    active: Boolean(profile.values["widget_" + modelData.key])
                    width: modelData.width
                    anchors.verticalCenter: parent.verticalCenter
                    source: modelData.source
                    readonly property bool inView: nook.active && active &&
                        x + width > viewport.contentX && x < viewport.contentX + viewport.width
                    onLoaded: {
                        item.accent = Qt.binding(() => nook.accent)
                        item.active = Qt.binding(() => loader.inView)
                        if (modelData.key === "actions") item.showTray.connect(nook.showTray)
                    }
                }
            }
        }
        Text {
            visible: !cards.implicitWidth
            anchors.centerIn: parent
            text: nook.ru ? "Выберите виджеты в настройках" : "Choose widgets in Settings"
            color: "#aaaaae"; font.pixelSize: 13
        }
    }

    Repeater {
        model: 2
        Rectangle {
            id: fade
            required property int index
            height: nook.height; width: 18
            x: index ? nook.width - width : 0
            visible: index ? !viewport.atXEnd : !viewport.atXBeginning
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: fade.index ? "transparent" : "black" }
                GradientStop { position: 1; color: fade.index ? "black" : "transparent" }
            }
        }
    }
}
