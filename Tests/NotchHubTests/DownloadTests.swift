import Foundation
import Testing
@testable import NotchHub

struct DownloadTests {
    private func withDirectory(_ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(directory)
    }

    @Test func simultaneousTransfersAndRename() throws {
        try withDirectory { dir in
            var scanner = DownloadMonitor.Scanner()
            let file = dir.appendingPathComponent("movie.mp4.crdownload")
            let bundle = dir.appendingPathComponent("notes.zip.download")
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
            let payload = bundle.appendingPathComponent("notes.zip")
            try Data().write(to: file)
            try Data().write(to: payload)
            let start = Date()
            _ = scanner.scan(at: dir, now: start)
            try Data(count: 4096).write(to: file)
            try Data(count: 2048).write(to: payload)
            let resultSnapshot = scanner.scan(at: dir, now: start.addingTimeInterval(1))
            let result = try #require(resultSnapshot)
            #expect(result.active.map(\.displayName) == ["movie.mp4", "notes.zip"])
            #expect(result.active.map(\.bytesPerSecond) == [4096, 2048])
            #expect(result.active.map(\.bytesDownloaded) == [4096, 2048])
            let final = file.deletingPathExtension()
            try FileManager.default.moveItem(at: file, to: final)
            let nextSnapshot = scanner.scan(at: dir, now: start.addingTimeInterval(2))
            let next = try #require(nextSnapshot)
            #expect(next.completed?.standardizedFileURL == final.standardizedFileURL)
            #expect(next.active.count == 1)
        }
    }

    @Test func stalledPartialCanResumeWithoutFalseCompletion() throws {
        try withDirectory { dir in
            var scanner = DownloadMonitor.Scanner()
            let file = dir.appendingPathComponent("video.part")
            try Data(count: 10).write(to: file)
            let start = Date().addingTimeInterval(60)
            #expect(scanner.scan(at: dir, now: start)?.active.isEmpty == true)
            for offset in [1.0, 10.0] {
                try Data(count: Int(offset) * 100).write(to: file)
                let activeSnapshot = scanner.scan(at: dir, now: start.addingTimeInterval(offset))
                let active = try #require(activeSnapshot)
                #expect(active.active.count == 1)
                let stalledSnapshot = scanner.scan(at: dir, now: start.addingTimeInterval(offset + 6))
                let stalled = try #require(stalledSnapshot)
                #expect(stalled.active.isEmpty && stalled.completed == nil)
            }
            try FileManager.default.removeItem(at: file)
            #expect(scanner.scan(at: dir, now: start.addingTimeInterval(20))?.completed == nil)
        }
    }

    @Test func growingFileFinishesWithoutRename() throws {
        try withDirectory { dir in
            var scanner = DownloadMonitor.Scanner()
            let file = dir.appendingPathComponent("report.pdf")
            try Data(count: 20).write(to: file)
            let start = Date()
            _ = scanner.scan(at: dir, now: start)
            try Data(count: 1024).write(to: file)
            #expect(scanner.scan(at: dir, now: start.addingTimeInterval(1))?.active.count == 1)
            #expect(scanner.scan(at: dir, now: start.addingTimeInterval(7))?.completed?.standardizedFileURL == file.standardizedFileURL)
            #expect(scanner.scan(at: dir, now: start.addingTimeInterval(8))?.completed == nil)
        }
    }

    @Test func idleSamplesWaitForEventsAndResumeAfterGrowth() throws {
        try withDirectory { dir in
            var scanner = DownloadMonitor.Scanner()
            let file = dir.appendingPathComponent("song.part")
            try Data(count: 12).write(to: file)
            let start = Date()
            _ = scanner.scan(at: dir, now: start)
            let paused = scanner.scan(at: dir, now: start.addingTimeInterval(6), changes: [])
            #expect(paused?.active.isEmpty == true)
            try Data(count: 100).write(to: file)
            let idle = scanner.scan(at: dir, now: start.addingTimeInterval(7), changes: [])
            #expect(idle?.active.isEmpty == true)
            let resumed = scanner.scan(at: dir, now: start.addingTimeInterval(8), changes: [file.path])
            #expect(resumed?.active.first?.bytesDownloaded == 100)
        }
    }

    @Test @MainActor func hoverExpandsOutwardAndClearsOnOpen() {
        let state = NotchState()
        let closed = state.downloadFrame(notchWidth: 316)
        state.isHoveringDownload = true
        let hovered = state.downloadFrame(notchWidth: 316)
        #expect(closed.width == closed.height && closed.minX > 158)
        #expect(hovered.minX == closed.minX && hovered.contains(closed))
        state.expand()
        #expect(!state.isHoveringDownload)
    }
}

@MainActor
struct DownloadMonitoringTests {
    @Test func legacyFlagDoesNotStartMonitoringAndResetStopsIt() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!SettingsStore(defaults: defaults).liveDownloads)
        defaults.set(true, forKey: "nh.liveDownloads")
        let settings = SettingsStore(defaults: defaults)
        #expect(!settings.liveDownloads)
        var transitions: [Bool] = []
        settings.onDownloadsChanged = { transitions.append($0) }
        settings.liveDownloads = true
        #expect(SettingsStore(defaults: defaults).liveDownloads)
        settings.resetAllSettings()
        #expect(transitions == [true, false])
        #expect(!SettingsStore(defaults: defaults).liveDownloads)
    }

    @Test func eventStreamDetectsNewFilesAndStops() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let monitor = DownloadMonitor()
        defer {
            monitor.stopMonitoring()
            try? FileManager.default.removeItem(at: dir)
        }
        let first = dir.appendingPathComponent("first.part")
        try Data(count: 12).write(to: first)
        monitor.startMonitoring(in: dir) { Issue.record("Could not monitor temporary folder") }
        for _ in 0..<40 where monitor.activeDownloads.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(monitor.activeDownloads.count == 1)
        let second = dir.appendingPathComponent("second.part")
        try Data(count: 30).write(to: second)
        for _ in 0..<40 where monitor.activeDownloads.count < 2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(monitor.activeDownloads.count == 2)
        try FileManager.default.moveItem(at: first, to: first.deletingPathExtension())
        for _ in 0..<40 where monitor.recentCompletedFile == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(monitor.recentCompletedFile?.lastPathComponent == "first")
        monitor.stopMonitoring()
        try Data(count: 64).write(to: second)
        try await Task.sleep(for: .milliseconds(800))
        #expect(!monitor.isDownloading && monitor.recentCompletedFile == nil)
    }
}
