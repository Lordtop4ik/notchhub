import Foundation
import Testing
@testable import NotchHub

@MainActor
struct TrayTests {
    @Test func selectionAndRestoration() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = ["A", "B", "C"].map { dir.appendingPathComponent($0) }
        for url in urls { try Data().write(to: url) }
        defaults.set(urls.reversed().map(\.path), forKey: "nh.trayFilePaths.v1")
        let tray = FileTrayManager(defaults: defaults)
        #expect(tray.items.map(\.name) == ["A", "B", "C"])
        tray.moveSelection(offset: 1, extending: false)
        tray.moveSelection(offset: 1, extending: true)
        tray.moveSelection(offset: 1, extending: true)
        tray.moveSelection(offset: -1, extending: true)
        #expect(tray.selectedItems.map(\.name) == ["A", "B"])
        tray.moveSelection(offset: -1, extending: true)
        #expect(tray.selectedItems.map(\.name) == ["A"])
        try FileManager.default.removeItem(at: urls[0])
        await tray.refreshMissingFiles()
        #expect(tray.selectedIDs.isEmpty)
        #expect(tray.selectionFocusID == nil)
        let reopened = FileTrayManager(defaults: defaults)
        #expect(reopened.items.map(\.name) == ["B", "C"])
        reopened.addFiles([urls[1]])
        #expect(reopened.items.map(\.name) == ["C", "B"])
    }

    @Test func promisedFilesAreDeliveredTogetherInDragOrder() {
        var deliveries = [[URL]]()
        let drop = PromisedDrop(count: 2) { deliveries.append($0) }
        drop.expectFiles(2)
        drop.expectFiles(1)
        let first = URL(fileURLWithPath: "/tmp/first")
        let second = URL(fileURLWithPath: "/tmp/second")
        drop.received(second, from: 1)
        drop.received(nil, from: 0)
        #expect(deliveries.isEmpty)
        drop.received(first, from: 0)
        #expect(deliveries == [[first, second]])
    }
}
