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
        let tray = FileTrayManager(defaults: defaults, storageDirectory: dir.appendingPathComponent("TrayFiles"))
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
        let reopened = FileTrayManager(defaults: defaults, storageDirectory: dir.appendingPathComponent("TrayFiles"))
        #expect(reopened.items.map(\.name) == ["B", "C"])
        reopened.addFiles([urls[1]])
        #expect(reopened.items.map(\.name) == ["C", "B"])
    }

    @Test func recoversOnlyNewCopiesAndPreservesRemovals() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        func reopen() -> FileTrayManager {
            FileTrayManager(defaults: defaults, storageDirectory: dir)
        }

        let old = dir.appendingPathComponent("old.png")
        let kept = dir.appendingPathComponent("kept.png")
        let interrupted = dir.appendingPathComponent("interrupted.png")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: old)
        try bytes.write(to: kept)
        defaults.set([kept.path], forKey: "nh.trayFilePaths.v2")
        #expect(reopen().items.map(\.url) == [kept])

        // AppKit wrote the file, but the process died before the callback.
        try bytes.write(to: interrupted)
        defaults.removePersistentDomain(forName: suite)
        let recovered = reopen()
        #expect(recovered.items.map(\.url) == [kept, interrupted])
        #expect(recovered.items.allSatisfy { $0.isManagedCopy })
        #expect(reopen().items.count == 2)
        recovered.remove(try #require(recovered.items.last))
        // A damaged primary index must not resurrect deliberately removed copies.
        try Data("invalid".utf8).write(to: dir.appendingPathComponent(".tray-v3.plist"))
        let afterRemoval = reopen()
        #expect(afterRemoval.items.map(\.url) == [kept])
        afterRemoval.clearAll()
        #expect(reopen().items.isEmpty)
        for url in [old, kept, interrupted] {
            #expect(try Data(contentsOf: url) == bytes)
        }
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
