import QtQuick

Rectangle {
    id: mirror
    property bool ru: profile.values.language === "ru"
    property bool active
    property color accent
    property bool requested: false
    property bool denied: false
    width: 120; height: 120
    radius: 24; color: "#16161a"
    onActiveChanged: if (!active) requested = false
    Column {
        visible: camera.status !== Loader.Ready
        anchors.centerIn: parent
        spacing: 7
        Glyph { anchors.horizontalCenter: parent.horizontalCenter; name: "camera"; width: 27; ink: mirror.accent }
        Text {
            width: 106; wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter; color: "#d0d0d3"; font.pixelSize: 11
            text: mirror.denied ? (mirror.ru ? "Камера недоступна" : "Camera unavailable") : (mirror.ru ? "Зеркало" : "Mirror")
        }
    }
    Loader {
        id: camera
        anchors.fill: parent
        active: mirror.active && mirror.requested
        source: "CameraView.qml"
        onStatusChanged: if (status === Loader.Error) mirror.denied = true
    }
    Connections {
        target: camera.item
        function onUnavailable() {
            mirror.denied = true
            mirror.requested = false
        }
    }
    TapHandler { onTapped: { mirror.denied = false; mirror.requested = !mirror.requested } }
}
