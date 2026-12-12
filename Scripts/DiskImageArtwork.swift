import SwiftUI

@main
struct DiskImageArtwork {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let view = ZStack {
            MidnightBackdrop()
            VStack(spacing: 5) {
                Text("NotchHub").font(.system(size: 34, weight: .bold, design: .rounded))
                Text("Drag NotchHub to Applications")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(.white.opacity(0.75))
            }.position(x: 320, y: 105)
            ForEach([160, 480], id: \.self) { x in
                Capsule().fill(.white.opacity(0.82))
                    .frame(width: 142, height: 27)
                    .position(x: CGFloat(x), y: 294)
            }
            HStack(spacing: 12) {
                ForEach(1...3, id: \.self) { i in
                    Circle().fill(.mint.opacity(Double(i) / 4)).frame(width: 5, height: 5)
                }
                Image(systemName: "arrow.right").font(.system(size: 26, weight: .semibold)).foregroundStyle(.mint)
            }.position(x: 320, y: 225)
            Text("Перетащите NotchHub в папку «Программы»")
                .font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.68))
                .position(x: 320, y: 346)
        }
        .foregroundStyle(.white)
        .frame(width: 640, height: 400)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = NSBitmapImageRep(cgImage: renderer.cgImage!)
        image.size = NSSize(width: 640, height: 400)
        try image.tiffRepresentation!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
