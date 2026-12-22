import QtQuick

Item {
    id: player
    property color accent
    property real progress: 0
    property bool playing: media.track.playing
    property bool active: visible
    property string lastCover: media.cover
    property string outgoing: ""
    property string lastKey: media.track.key
    property real elapsed: 2
    property int direction: 1
    property int incomingDirection: 1
    readonly property bool incoming: elapsed >= 0.84
    readonly property real lift: ease(elapsed / 0.42) - ease((elapsed - 1.22) / 0.46)
    readonly property real travel: incoming ? (ease((elapsed - 0.84) / 0.45) - 1) * incomingDirection
                                            : ease((elapsed - 0.37) / 0.47) * direction
    function ease(t) {
        let v = Math.max(0, Math.min(1, t))
        return v * v * (3 - 2 * v)
    }
    Component.onCompleted: {
        lastCover = media.cover
        lastKey = media.track.key
    }
    onActiveChanged: if (!active) { slide.stop(); elapsed = 2 }
    Connections {
        target: media
        function onCoverChanged() {
            if (media.cover.length) player.lastCover = media.cover
        }
        function onTrackChanged(previous) {
            const nextKey = media.track.key
            if (player.active && nextKey && player.lastKey) {
                player.incomingDirection = previous ? -1 : 1
                if (player.incoming) {
                    player.direction = player.incomingDirection
                    player.outgoing = player.lastCover
                    slide.restart()
                }
            } else {
                slide.stop()
                player.elapsed = 2
            }
            player.lastKey = nextKey
            player.lastCover = media.cover
        }
    }
    NumberAnimation on elapsed {
        id: slide
        running: false
        from: 0; to: 1.68; duration: 1680
    }
    Item {
        width: 90; height: 76
        transformOrigin: Item.TopLeft
        scale: player.height / 76
        Rectangle {
            y: 1; width: 74; height: 74
            color: "#171717"; radius: 37
            border.color: "#383838"
            clip: true
            Rectangle { anchors.centerIn: parent; width: 4; height: 4; radius: 2; color: "gray" }
            Item {
                width: 74; height: 74
                y: player.travel * 78
                Image {
                    anchors.fill: parent
                    source: "image://artwork/grooves"
                    rotation: cadence.angle
                    smooth: true; mipmap: true
                }
                Rectangle {
                    anchors.centerIn: parent
                    width: 53; height: 53; radius: width / 2
                    border.color: "#70ffffff"; color: "#090909"
                    Rectangle {
                        anchors.centerIn: parent
                        width: 50; height: 50; radius: width / 2
                        color: player.accent
                        Glyph { visible: !label.art; anchors.centerIn: parent; width: 23; name: "note" }
                        Image {
                            id: label
                            property string art: player.incoming ? media.cover : player.outgoing
                            anchors.fill: parent
                            source: art ? art + "/0.5" : ""
                            mipmap: true
                        }
                    }
                }
            }
        }
        Item {
            id: tonearm; x: 73; y: 4; width: 16; height: 55
            property real rest: player.playing ? 0 : 1
            Behavior on rest { NumberAnimation { duration: 380; easing.type: Easing.InOutQuad } }
            transform: Rotation {
                origin.x: 8; origin.y: 11
                angle: 12.89 + player.progress * 4.87 - 22.35 * Math.max(player.lift, tonearm.rest)
            }
            component Metal: Rectangle {
                radius: 1.5
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "#535357" }
                    GradientStop { position: 0.4; color: "#eeeeee" }
                    GradientStop { position: 1; color: "#454548" }
                }
            }
            Metal { x: 6.5; y: 7; width: 3; height: 33 }
            Metal { x: 4; y: 37; width: 3; height: 11; rotation: 29 }
            Metal { x: 5; y: 0; width: 6; height: 9 }
            Metal {
                x: 1.5; y: 4.5; width: 13; height: 13; radius: 7
                border.color: "black"
                Rectangle { anchors.centerIn: parent; width: 8; height: 8; radius: 4; color: "#222" }
                Rectangle { anchors.centerIn: parent; width: 2; height: 2; radius: 1; color: "white" }
            }
            Metal {
                x: 0; y: 43; width: 5; height: 10; rotation: 29
                Rectangle { width: 5; height: 3; y: 7; color: "#ff6140" }
            }
        }
    }
}
