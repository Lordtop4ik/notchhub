import QtQuick

Item {
    id: glyph
    property string name
    property color ink: "white"
    property real weight: 1.8
    implicitWidth: 18
    implicitHeight: width
    readonly property bool solid: ["play", "pause", "previous", "next", "tray", "note", "volume", "folder"].indexOf(name) >= 0
    readonly property string drawing: {
        switch (name) {
        case "nook": return "M4 21H18 M10 21L6 13L13 6 M6 13L4 11 M9 4L15 10L20 4Z M15 10L18 13 M12 7L10 9 M17 6L20 9"
        case "tray": return "M2 12L6 5H18L22 12V19H2Z M5 11H9L10 14H14L15 11H19L17 7H7Z"
        case "play": return "M5 2L22 12L5 22Z"
        case "waveform": return "M3 9V15 M7.5 5V19 M12 2V22 M16.5 7V17 M21 9V15"
        case "globe": return "M22 12A10 10 0 1 1 2 12A10 10 0 1 1 22 12 M2 12H22 M12 2C6 6 6 18 12 22C18 18 18 6 12 2Z"
        case "spark": return "M12 2V22 M2 12H22 M5 5L19 19 M5 19L19 5"
        case "pause": return "M5 3H10V21H5Z M14 3H19V21H14Z"
        case "previous": return "M12 5V19L1 12Z M23 5V19L12 12Z"
        case "next": return "M12 5V19L23 12Z M1 5V19L12 12Z"
        case "lock": return "M5 10H19V21H5Z M8 10V7A4 4 0 0 1 16 7V10 M12 15V17"
        case "unlock": return "M5 10H19V21H5Z M8 10V7A4 4 0 0 1 16 7 M12 15V17"
        case "settings": return "M10 2H14L15 5L17 6L20 5L22 9L20 11V13L22 15L20 19L17 18L15 19L14 22H10L9 19L7 18L4 19L2 15L4 13V11L2 9L4 5L7 6L9 5Z M15.5 12A3.5 3.5 0 1 1 8.5 12A3.5 3.5 0 1 1 15.5 12"
        case "note": return "M9 5L21 2V16C21 20 14 21 14 17C14 14 18 14 19 14V7L11 9V19C11 23 3 24 3 20C3 17 7 17 9 17Z"
        case "volume": return "M2 9H6L12 4V20L6 15H2Z M15 8Q20 12 15 16L14 14Q17 12 14 10Z M18 5Q26 12 18 19L17 17Q23 12 17 7Z"
        case "mute": return "M2 9H6L12 4V20L6 15H2Z M16 9L22 15M22 9L16 15"
        case "brightness": return "M17 12A5 5 0 1 1 7 12A5 5 0 1 1 17 12 M12 1V4M12 20V23M1 12H4M20 12H23M4 4L6 6M18 18L20 20M4 20L6 18M18 6L20 4"
        case "battery": return "M2 6H19V18H2Z M22 10V14 M12 8L9 12H13L11 16"
        case "timer": return "M20 14A8 8 0 1 1 4 14A8 8 0 1 1 20 14M10 2H14M12 2V6M12 10V14L15 16M18 7L20 5"
        case "download": return "M12 2V15M7 10L12 15L17 10 M4 11L2 16V21H22V16L20 11 M2 16H8L10 18H14L16 16H22"
        case "copy": return "M9 8H20V22H9Z M6 16H4V2H15V5"
        case "share": return "M12 15V2M7 7L12 2L17 7M7 10H4V22H20V10H17"
        case "remove": return "M3 6H21M9 6V3H15V6 M6 6L7 21H17L18 6 M10 10V17M14 10V17"
        case "file": return "M5 2H14L20 8V22H5Z M14 2V8H20M8 13H16M8 17H14"
        case "folder": return "M2 4H10L13 7H22V20H2Z"
        case "camera": return "M2 7H7L9 4H15L17 7H22V20H2ZM16 13A4 4 0 1 1 8 13A4 4 0 1 1 16 13"
        case "plus": return "M12 5V19M5 12H19"
        case "check": return "M4 12L10 18L20 6"
        case "close": return "M6 6L18 18M18 6L6 18"
        case "left": return "M15 5L8 12L15 19"
        case "right": return "M9 5L16 12L9 19"
        default: return ""
        }
    }
    // Let Qt cache the rasterized SVG like the file icons. Unlike a transformed
    // Shape layer this respects both parent clipping and the software renderer's
    // device pixel ratio.
    Image {
        anchors.fill: parent
        opacity: glyph.ink.a
        sourceSize: Qt.size(48,48)
        source: {
            if (!glyph.drawing) return ""
            const color = Qt.rgba(glyph.ink.r,glyph.ink.g,glyph.ink.b,1).toString()
            const style = glyph.solid ? 'fill="' + color + '" fill-rule="evenodd"'
                        : 'fill="none" stroke="' + color + '" stroke-width="' + glyph.weight +
                          '" stroke-linecap="round" stroke-linejoin="round"'
            return "data:image/svg+xml," + encodeURIComponent(
                '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">' +
                '<path d="' + glyph.drawing + '" ' + style + '/></svg>')
        }
    }
}
