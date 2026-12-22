import QtQuick
import QtMultimedia

Item {
    id: live
    signal unavailable()
    MediaDevices { id: devices }
    CaptureSession {
        camera: Camera {
            id: cam
            onErrorOccurred: live.unavailable()
        }
        videoOutput: sink
    }
    VideoOutput {
        id: sink
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
        transform: Scale { xScale: -1; origin.x: sink.width/2 }
    }
    Component.onCompleted: Qt.callLater(function() {
        if (!cam) return
        if (!devices.videoInputs.length) live.unavailable()
        else cam.start()
    })
    Component.onDestruction: cam.stop()
}
