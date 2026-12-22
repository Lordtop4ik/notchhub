import QtQuick

Item {
    id: bars
    property color accent
    property string style: profile.values.visualizer_style
    property bool playing: media.track.playing
    readonly property bool circle: style === "circle"
    readonly property real phase: cadence.beat * 6
    Repeater {
        model: bars.circle ? 14 : 7
        Rectangle {
            required property int index
            readonly property real amplitude: 0.5 + 0.5 * Math.sin(bars.phase + index * 1.7)
            width: bars.circle ? 1.7 : 2.4
            height: bars.playing ? (bars.circle ? 2 + 4 * amplitude
                                      : bars.style === "wave" ? 5 : 4 + 12 * amplitude) : 3
            x: bars.circle ? bars.width / 2 - 1 : index * 4
            y: bars.circle ? 0 : (bars.height - height) / 2 + (bars.style === "wave" ? (amplitude - 0.5) * 10 : 0)
            transform: Rotation {
                origin.x: 1; origin.y: bars.height / 2
                angle: bars.circle ? index * 360 / 14 : 0
            }
            radius: 2
            color: profile.values.colored_visualizer ? bars.accent : "white"
            opacity: bars.style === "spectrograph" ? 0.5 + amplitude / 2 : 1
        }
    }
}
