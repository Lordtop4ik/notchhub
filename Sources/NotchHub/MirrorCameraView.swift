import AVFoundation
import AppKit
import SwiftUI

struct InlineMirrorCircleWidget: View {
    let isNotchExpanded: Bool
    @State private var isCameraOn = false
    @State private var isHovered = false
    @State private var authStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        Button {
            toggleCamera()
        } label: {
            ZStack {
                Circle()
                    .fill(Color(white: isHovered ? 0.16 : 0.12))

                if isCameraOn && isNotchExpanded && authStatus == .authorized {
                    CameraPreviewRepresentable()
                        .clipShape(Circle())
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: authStatus == .denied ? "video.slash.fill" : "web.camera")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(authStatus == .denied ? "Denied" : "Mirror")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .frame(width: 114, height: 114)
            .scaleEffect(isHovered && !isCameraOn ? 1.03 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.78), value: isCameraOn)
            .animation(.easeOut(duration: 0.15), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .onChange(of: isNotchExpanded) { _, expanded in
            if !expanded && isCameraOn {
                isCameraOn = false
            }
        }
        .help(isCameraOn ? "Click to turn off camera" : "Quick check before a call")
    }

    private func toggleCamera() {
        if isCameraOn {
            isCameraOn = false
            return
        }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        authStatus = status
        switch status {
        case .authorized:
            isCameraOn = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    authStatus = granted ? .authorized : .denied
                    if granted {
                        isCameraOn = true
                    }
                }
            }
        default:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}

private struct CameraPreviewRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> CameraPreviewNSView {
        let view = CameraPreviewNSView()
        view.startSession()
        return view
    }

    func updateNSView(_ nsView: CameraPreviewNSView, context: Context) {}

    static func dismantleNSView(_ nsView: CameraPreviewNSView, coordinator: ()) {
        nsView.stopSession()
    }
}

private final class CameraSessionController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "NotchHub.CameraSessionQueue")
    private var isConfigured = false

    func start() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .medium
                if let device = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                self.session.commitConfiguration()
                self.isConfigured = true
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }
}

private final class CameraPreviewNSView: NSView {
    private let controller = CameraSessionController()
    private let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        previewLayer.session = controller.session
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        layer?.addSublayer(previewLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        previewLayer.frame = bounds
    }

    func startSession() {
        controller.start()
    }

    func stopSession() {
        controller.stop()
    }
}
