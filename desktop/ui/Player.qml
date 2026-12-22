import QtQuick
import QtQuick.Controls

Item {
    id: player
    property bool ru
    property bool active
    property color accent
    readonly property var track: media.track
    readonly property string source: track.owner.toLowerCase()
    readonly property bool vinyl: profile.values.player_style === "vinyl"
    property real position: 0
    readonly property real fraction: track.duration > 0 ? position / track.duration : 0
    function time(ms) {
        const sec = Math.max(0, Math.floor(ms / 1000))
        return Math.floor(sec / 60) + ":" + String(sec % 60).padStart(2, "0")
    }
    Timer {
        interval: 250
        repeat: true
        running: player.active && player.track.playing && player.track.duration > 0 &&
                 (player.vinyl || profile.values.show_track_progress)
        onTriggered: player.position = media.position()
    }
    Connections {
        target: media
        function onChanged() { player.position = media.position() }
    }
    Component.onCompleted: position = media.position()
    onActiveChanged: if (active) position = media.position()
    Column {
        anchors.centerIn: parent
        width: parent.width
        spacing: 0
        Row {
            spacing: 11
            width: parent.width
            height: 74
            Item {
                id: cover
                width: player.vinyl ? 88 : 64
                height: parent.height
                Image {
                    anchors.verticalCenter: parent.verticalCenter
                    x: (player.vinyl ? 36 : 32) - width/2
                    width: player.vinyl ? 117 : 104; height: width
                    asynchronous: true
                    source: profile.values.ambient_glow && player.active && player.track.playing && media.cover
                            ? media.cover + "/glow/" + (player.vinyl ? "vinyl" : "classic") : ""
                    opacity: player.vinyl && Math.abs(turntable.travel) > 0.001 ? 0 : 1
                }
                Vinyl {
                    id: turntable
                    objectName: "vinyl"
                    width: 88; height: 74
                    active: player.active && visible
                    visible: player.vinyl
                    progress: player.fraction
                    accent: player.accent
                }
                Rectangle {
                    visible: !player.vinyl
                    anchors.centerIn: parent
                    width: 64; height: 64; radius: 13
                    gradient: Gradient {
                        GradientStop { position: 0; color: player.accent }
                        GradientStop { position: 1; color: "#292933" }
                    }
                    Glyph { visible: !media.cover; anchors.centerIn: parent; width: 26; name: player.source.includes("youtube") ? "play" : "note" }
                    Image {
                        anchors.fill: parent
                        source: media.cover ? media.cover + "/0.203125" : ""
                        mipmap: true
                    }
                    transform: Rotation {
                        id: flip; origin.x: 32; origin.y: 32
                        axis.x: 0; axis.y: 1; axis.z: 0
                    }
                    NumberAnimation { id: turn; target: flip; property: "angle"; from: 90; to: 0; duration: 360; easing.type: Easing.OutCubic }
                    Connections {
                        target: media
                        function onCoverChanged() {
                            if (player.active && !player.vinyl && media.cover) turn.restart()
                        }
                    }
                }
                Rectangle {
                    visible: !!player.source
                    anchors.right: parent.right; anchors.rightMargin: -4
                    anchors.bottom: parent.bottom; anchors.bottomMargin: player.vinyl ? -4 : 1
                    width: 18; height: 18; radius: 5
                    readonly property bool yandex: player.source.includes("yandex")
                    readonly property bool browser: /firefox|chrome|chromium|msedge|brave|vivaldi|opera/.test(player.source)
                    color: yandex ? "#facc1e" : player.source.includes("spotify") ? "#1cba54"
                           : player.source.includes("youtube") ? "#ff3333" : browser ? "#0a84ff" : player.accent
                    Glyph {
                        anchors.centerIn: parent
                        width: 11; weight: 2.7
                        ink: parent.yandex ? "black" : "white"
                        name: parent.yandex ? "spark" : player.source.includes("spotify") ? "waveform"
                              : player.source.includes("youtube") ? "play" : parent.browser ? "globe" : "volume"
                    }
                }
                TapHandler { onTapped: media.control("raise") }
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                width: parent.width - cover.width - 11
                Text {
                    text: player.track.title || (player.ru ? "Нет музыки" : "Not Playing")
                    font.pixelSize: 13; font.weight: Font.DemiBold
                    color: "white"; width: parent.width; elide: Text.ElideRight
                    maximumLineCount: 2; wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
                Text {
                    text: player.track.artist || (player.track.owner ? "" : (player.ru ? "Откройте плеер" : "Start a player"))
                    font.pixelSize: 11; color: "#909095"
                    width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText
                }
                Row {
                    spacing: 11
                    ActionButton {
                        width: 21; height: 21; iconName: "previous"; iconSize: 20
                        hint: player.ru ? "Назад" : "Previous"
                        enabled: player.track.previous
                        onClicked: media.control("previous")
                    }
                    ActionButton {
                        objectName: "playPause"
                        width: 21; height: 21; iconName: player.track.playing ? "pause" : "play"; iconSize: 17
                        hint: player.ru ? "Пуск / пауза" : "Play / pause"
                        enabled: player.track.toggle
                        onClicked: media.control("toggle")
                    }
                    ActionButton {
                        width: 21; height: 21; iconName: "next"; iconSize: 20
                        hint: player.ru ? "Вперёд" : "Next"
                        enabled: player.track.next
                        onClicked: media.control("next")
                    }
                }
            }
        }
        Item { visible: scrub.visible; width: 1; height: 11 }
        Slider {
            id: scrub
            objectName: "trackSlider"
            width: parent.width; height: 18
            padding: 0
            visible: profile.values.show_track_progress
            enabled: player.track.seek
            value: player.fraction
            onPressedChanged: if (!pressed && enabled) media.control("seek", value)
            handle: Rectangle {
                width: 11; height: 11; radius: 6
                visible: scrub.hovered || scrub.pressed
                color: "white"; x: scrub.visualPosition*(scrub.width-width)
                anchors.verticalCenter: parent.verticalCenter
            }
            background: Rectangle {
                height: scrub.hovered ? 6 : 4
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                radius: 4; color: "#404042"
                Rectangle { width: scrub.position * parent.width; height: parent.height; radius: 4; color: "white" }
            }
        }
        Item {
            visible: scrub.visible
            width: parent.width; height: 13
            component Timestamp: Text {
                color: "#77ffffff"; font.pixelSize: 10; font.weight: Font.Medium
            }
            Timestamp { text: player.time(scrub.pressed ? scrub.value * player.track.duration : player.position) }
            Timestamp { anchors.right: parent.right; text: player.time(player.track.duration) }
        }
    }
}
