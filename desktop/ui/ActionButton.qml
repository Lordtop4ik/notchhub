import QtQuick
import QtQuick.Controls

AbstractButton {
    id: control
    property string iconName
    property string hint: ""
    property color ink: "white"
    property color backgroundColor: "transparent"
    property real iconSize: 16
    property int fontSize: 13
    implicitWidth: text ? label.implicitWidth + 20 : 26
    implicitHeight: 26
    hoverEnabled: true
    padding: 0
    opacity: enabled ? (down ? 0.6 : 1) : 0.36
    Accessible.name: hint || text
    ToolTip.visible: hovered && hint.length > 0
    ToolTip.delay: 700
    ToolTip.text: hint
    background: Rectangle {
        radius: height / 2
        color: control.hovered && control.backgroundColor == "transparent" ? "#25ffffff" : control.backgroundColor
        border.color: control.visualFocus ? "#80ffffff" : "transparent"
    }
    contentItem: Item {
        Row {
            id: label
            spacing: 5
            anchors.centerIn: parent
            Glyph {
                anchors.verticalCenter: parent.verticalCenter
                visible: control.iconName.length > 0
                name: control.iconName
                ink: control.ink
                width: control.iconSize
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: text.length > 0
                color: control.ink
                text: control.text
                font.pixelSize: control.fontSize
                font.weight: Font.DemiBold
            }
        }
    }
}
