import QtQuick

Rectangle {
    id: card
    property string title
    property bool ru: profile.values.language === "ru"
    property color accent
    property bool active
    default property alias elements: body.data
    height: 128
    radius: 19
    color: "#171719"
    border.color: "#222224"
    Item {
        id: body
        anchors.fill: parent
        anchors.leftMargin: 13; anchors.rightMargin: 13
        anchors.topMargin: 9; anchors.bottomMargin: 9
        Text {
            text: card.title
            color: "#ededf2"; font.pixelSize: 13; font.weight: Font.DemiBold
            height: 22; verticalAlignment: Text.AlignVCenter
        }
    }
}
