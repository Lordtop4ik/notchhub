import SwiftUI

extension View {
    /// Diffuse only the visible edge of the aspect-filled cover. The centre
    /// stays out of the glow even when it contains bright text or a logo.
    func artworkGlow(_ artwork: NSImage?, cornerRadius: CGFloat, enabled: Bool, settled: Bool = true) -> some View {
        artworkGlow(cornerRadius: cornerRadius, enabled: enabled && artwork != nil, settled: settled) {
            if let artwork { Image(nsImage: artwork).resizable().scaledToFill() }
        }
    }

    func artworkGlow(cornerRadius: CGFloat, enabled: Bool, settled: Bool = true, @ViewBuilder source: @escaping () -> some View) -> some View {
        background {
            if enabled {
                GeometryReader { bounds in
                    let size = bounds.size
                    let blur = min(size.width, size.height) * 0.095
                    let outline = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    source()
                        .frame(width: size.width, height: size.height)
                        .mask(outline.strokeBorder(lineWidth: blur * 1.65))
                        .saturation(1.15)
                        .scaleEffect(1.08)
                        .blur(radius: blur)
                        .padding(blur * 3)
                        .drawingGroup()
                        .position(x: size.width / 2, y: size.height / 2)
                }
                .opacity(settled ? 1 : 0)
                .animation(settled ? .easeIn(duration: 0.18) : nil, value: settled)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
