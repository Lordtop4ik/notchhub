import QtQuick

Item {
    id: closed
    property color accent
    property string activity
    property string summary
    property bool peek
    readonly property var hud: systemState.hud
    readonly property bool vinyl: profile.values.player_style === "vinyl"
    readonly property bool music: activity === "music"
    readonly property bool artworkHovered: music && media.track.toggle && hover.hovered
    function hitsArtwork(point) {
        return music && media.track.toggle && art.contains(art.mapFromItem(parent,point))
    }
    Text {
        id: time
        visible: !closed.activity && profile.values.show_idle_clock
        anchors.centerIn: parent
        color: "white"; font.pixelSize: 13; font.weight: Font.DemiBold
        function updateClock() {
            const now = new Date()
            text = Qt.formatTime(now,"hh:mm")
            nextMinute.interval = 60010 - (now.getSeconds() * 1000 + now.getMilliseconds())
            if (visible) nextMinute.restart()
        }
        Timer { id: nextMinute; onTriggered: time.updateClock() }
        onVisibleChanged: if (visible) updateClock(); else nextMinute.stop()
        Component.onCompleted: if (visible) updateClock()
    }
    Item {
        id: art
        objectName: "compactArtwork"
        x: 13; y: 3; width: closed.vinyl ? 29 : 21; height: 26
        scale: closed.artworkHovered && !closed.vinyl ? 1.1 : 1
        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutQuad } }
        HoverHandler {
            id: hover
            enabled: closed.music && media.track.toggle && closed.enabled
            cursorShape: Qt.PointingHandCursor
        }
        Image {
            anchors.verticalCenter: parent.verticalCenter
            width: closed.vinyl ? 38 : 34; height: width
            x: (closed.vinyl ? 12 : 10.5) - width/2
            asynchronous: true
            source: profile.values.ambient_glow && closed.visible && closed.music && media.track.playing && media.cover
                    ? media.cover + "/glow/" + (closed.vinyl ? "vinyl" : "classic") : ""
        }
        Vinyl {
            anchors.verticalCenter: parent.verticalCenter
            width: 29; height: 24
            visible: closed.music && closed.vinyl
            accent: closed.accent
        }
        Rectangle {
            visible: closed.music && !closed.vinyl
            anchors.verticalCenter: parent.verticalCenter
            width: 21; height: 21
            radius: profile.values.artwork_corner_radius
            color: closed.accent
            Glyph { visible: !media.cover; name: "note"; anchors.centerIn: parent; width: 13 }
            Image {
                anchors.fill: parent
                source: media.cover ? media.cover + "/" + (parent.radius/21) : ""
                mipmap: true
            }
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            visible: closed.music && media.track.toggle && (closed.artworkHovered || !media.track.playing)
            width: closed.vinyl ? 24 : 21; height: width
            radius: closed.vinyl ? 12 : profile.values.artwork_corner_radius
            color: closed.artworkHovered ? "#99000000" : "#52000000"
            Glyph {
                anchors.centerIn: parent
                name: media.track.playing ? "pause" : "play"
                width: closed.artworkHovered ? 11 : 9
            }
        }
        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            visible: !closed.music
            name: closed.hud.muted ? "mute" : closed.activity === "message" ? "check" : closed.activity
            width: 18
            ink: closed.activity === "battery" ? "#57d486" : "white"
        }
    }
    Bars {
        visible: closed.music
        anchors.right: parent.right; anchors.rightMargin: 13
        y: 5; width: 27; height: 22
        accent: closed.accent
    }
    Rectangle {
        anchors.right: parent.right; anchors.rightMargin: 14
        visible: closed.activity === "volume" || closed.activity === "brightness"
        width: 62; height: 5; y: 13; radius: 3
        color: "#505050"
        Rectangle {
            width: parent.width * (closed.hud.muted ? 0 : Math.min(1, (closed.hud.value || 0) / 100))
            height: 5; radius: 3; color: "white"
        }
    }
    Text {
        anchors.right: parent.right; anchors.rightMargin: 14
        height: 32; width: parent.width - 54
        verticalAlignment: Text.AlignVCenter
        horizontalAlignment: Text.AlignRight
        color: "white"; font.pixelSize: 12; font.weight: Font.DemiBold
        text: closed.summary; textFormat: Text.PlainText
        elide: Text.ElideRight
    }
    Text {
        visible: closed.music && closed.peek
        x: 18; y: 31; width: parent.width - 36; height: 19
        color: "white"; font.pixelSize: 12
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        text: media.track.title + (media.track.artist ? "  ·  " + media.track.artist : "")
        textFormat: Text.PlainText
    }
}
