import SwiftUI
import Testing
@testable import NotchHub

@MainActor
struct TrayRenderTests {
    @Test func scrollsToNewestAndFollowsKeyboard() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tray = FileTrayManager(defaults: defaults, storageDirectory: dir.appendingPathComponent("TrayFiles"))
        tray.items = try (0..<12).map { index in
            let url = dir.appendingPathComponent("File-\(index).txt")
            try Data().write(to: url)
            return TrayFileItem(url: url)
        }

        let root = TrayTabView(tray: tray, accent: .mint, isDraggingOver: .constant(false),
                               isDraggingOut: .constant(false), isExpanded: true)
            .frame(width: 554, height: 100)
        let view = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 554, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()

        func findScrollView(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = findScrollView(child) { return scroll }
            }
            return nil
        }

        func checkEdge(right: Bool) async throws {
            for _ in 0..<50 {
                if let scroll = findScrollView(view), let document = scroll.documentView,
                   document.bounds.width > scroll.documentVisibleRect.width {
                    let visible = scroll.documentVisibleRect
                    if right ? visible.maxX >= document.bounds.maxX - 1 : visible.minX <= 1 { return }
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("Tray did not reveal the \(right ? "last" : "first") file")
        }

        try await checkEdge(right: true)
        tray.moveSelection(offset: 1, extending: false)
        try await checkEdge(right: false)
        for _ in 1..<tray.items.count { tray.moveSelection(offset: 1, extending: false) }
        try await checkEdge(right: true)
    }
}
