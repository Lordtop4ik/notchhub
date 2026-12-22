import QtQuick

Item {
    id: icon
    required property bool folder
    required property string filename
    required property url thumbnail
    readonly property string suffix: filename.split(".").pop().toLowerCase()
    width: 46; height: 38
    Image {
        anchors.centerIn: parent
        width: 40; height: 36
        sourceSize: Qt.size(80,72)
        visible: photo.status !== Image.Ready
        source: icon.folder ? "folder.svg" : "document.svg"
        Column {
            visible: !icon.folder && ["txt","md","log","rtf","csv"].indexOf(icon.suffix) >= 0
            x: 12; y: 13; spacing: 2
            Repeater {
                model: 6
                Rectangle {
                    required property int index
                    width: index === 5 ? 10 : 16; height: 1
                    color: index === 0 ? "#96989e" : "#b8babf"
                }
            }
        }
        Column {
            visible: !icon.folder && ["zip","7z","rar","gz","tar"].indexOf(icon.suffix) >= 0
            x: 16; y: 2; spacing: 0
            Repeater {
                model: 9
                Rectangle {
                    required property int index
                    x: index % 2 * 2; height: 2; width: 3
                    color: "#909298"
                }
            }
            Rectangle { width: 5; height: 8; color: "#b1b2b6"; radius: 1; border.color: "#8f9196" }
        }
        Glyph {
            visible: !icon.folder && ["mp3","flac","m4a","ogg","wav"].indexOf(icon.suffix) >= 0
            width: 14; x: 13; y: 13; name: "note"; ink: "#f34768"
        }
    }
    Rectangle {
        anchors.centerIn: parent
        visible: photo.status === Image.Ready
        width: photo.paintedWidth + 4; height: photo.paintedHeight + 4
        color: "white"; radius: 1
    }
    Image {
        id: photo
        objectName: "trayThumbnail"
        anchors.centerIn: parent
        width: 42; height: 32
        sourceSize: Qt.size(126,96)
        source: icon.thumbnail
        autoTransform: true
        asynchronous: true
        cache: false
        fillMode: Image.PreserveAspectFit
    }
}
