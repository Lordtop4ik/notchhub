import QtQuick
import QtQuick.Shapes

Item {
    id: zone
    property color accent
    property bool hot
    property bool filled
    property string label
    property string symbol
    Rectangle {
        anchors.fill: parent
        color: zone.hot ? Qt.alpha(zone.accent,0.17) : "transparent"
        radius: 25
    }
    Shape {
        anchors.fill: parent
        ShapePath {
            strokeStyle: ShapePath.DashLine
            dashPattern: [3,4]
            capStyle: ShapePath.RoundCap
            strokeColor: zone.hot ? zone.accent : "#343436"
            strokeWidth: 1.8
            fillColor: "transparent"
            startX: 26; startY: 2
            PathLine { x: zone.width - 26; y: 2 }
            PathQuad { x: zone.width - 2; y: 26; controlX: zone.width - 2; controlY: 2 }
            PathLine { x: zone.width - 2; y: zone.height - 26 }
            PathQuad { x: zone.width - 26; y: zone.height - 2; controlX: zone.width - 2; controlY: zone.height - 2 }
            PathLine { x: 26; y: zone.height - 2 }
            PathQuad { x: 2; y: zone.height - 26; controlX: 2; controlY: zone.height - 2 }
            PathLine { x: 2; y: 26 }
            PathQuad { x: 26; y: 2; controlX: 2; controlY: 2 }
        }
    }
    Column {
        visible: !zone.filled
        anchors.centerIn: parent; spacing: 7
        Glyph {
            anchors.horizontalCenter: parent.horizontalCenter
            name: zone.symbol; width: 23
            ink: zone.hot ? zone.accent : "#888889"
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: zone.label; font.pixelSize: 12; color: "#cccccf"
        }
    }
}
