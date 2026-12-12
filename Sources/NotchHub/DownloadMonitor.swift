import AppKit
import Foundation
import Observation

struct ActiveDownload: Identifiable, Sendable, Equatable {
    let id: String
    let url: URL
    let displayName: String
    let bytesDownloaded: Int64
    let bytesPerSecond: Double
}

@MainActor
@Observable
final class DownloadMonitor {
    var activeDownloads: [ActiveDownload] = []
    var recentCompletedFile: URL?

    var primaryDownload: ActiveDownload? {
        activeDownloads.first
    }

    var totalBytesDownloaded: Int64 {
        activeDownloads.reduce(0) { $0 + $1.bytesDownloaded }
    }

    var totalBytesPerSecond: Double {
        activeDownloads.reduce(0) { $0 + $1.bytesPerSecond }
    }

    var isDownloading: Bool {
        !activeDownloads.isEmpty
    }

    private var pollTask: Task<Void, Never>?
    private var completedClearTask: Task<Void, Never>?

    init() {
        startMonitoring()
    }

    func startMonitoring() {
        pollTask?.cancel()
        let downloadsURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")

        pollTask = Task.detached(priority: .utility) { [weak self] in
            var scanner = Scanner()
            while !Task.isCancelled {
                if let snapshot = scanner.scan(at: downloadsURL, now: Date()) {
                    await MainActor.run { [weak self] in
                        guard let self, !Task.isCancelled else { return }
                        if self.activeDownloads != snapshot.active {
                            self.activeDownloads = snapshot.active
                        }
                        if let file = snapshot.completed { self.markCompleted(file) }
                    }
                }
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
    }

    private func markCompleted(_ url: URL) {
        recentCompletedFile = url
        completedClearTask?.cancel()
        completedClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.recentCompletedFile = nil
        }
    }

    func revealActiveDownloads() {
        NSWorkspace.shared.activateFileViewerSelecting(activeDownloads.map(\.url))
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond >= 1_048_576 {
            return String(format: "%.1f MB/s", bytesPerSecond / 1_048_576)
        } else if bytesPerSecond >= 1024 {
            return String(format: "%.0f KB/s", bytesPerSecond / 1024)
        } else if bytesPerSecond > 0 {
            return String(format: "%.0f B/s", bytesPerSecond)
        } else {
            return "0 KB/s"
        }
    }

    static func formatSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: bytes)
    }

    // MARK: - Background Scanner

    private nonisolated static let inProgressExtensions: Set<String> = [
        "crdownload", "download", "part", "opdownload", "tmp", "incomplete", "aria2"
    ]

    struct Scanner {
        private struct Sample {
            var size: Int64
            var date: Date
            var lastGrowth: Date?
            var speed: Double
        }

        private var samples: [String: Sample] = [:]
        private let idleTimeout: TimeInterval = 5

        mutating func scan(at directory: URL, now: Date) -> (active: [ActiveDownload], completed: URL?)? {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return nil }

            var active: [ActiveDownload] = []
            var next: [String: Sample] = [:]
            var completed: URL?
            let paths = Set(entries.map(\.path))
            for url in entries {
                let key = url.path
                let ext = url.pathExtension.lowercased()
                let temporary = inProgressExtensions.contains(ext)
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]),
                      values.isDirectory != true || ext == "download" else { continue }
                let modified = values.contentModificationDate ?? .distantPast
                let previous = samples[key]
                let recent = now.timeIntervalSince(modified) < idleTimeout
                // aria2 stores transfer metadata in a sidecar, not the downloaded bytes.
                if paths.contains(key + ".aria2") { continue }
                guard temporary || recent || previous?.lastGrowth != nil else { continue }

                let size: Int64
                if values.isDirectory == true {
                    size = directorySize(at: url)
                } else if ext == "aria2" {
                    size = Int64((try? url.deletingPathExtension().resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                } else {
                    size = Int64(values.fileSize ?? 0)
                }
                var growth = previous?.lastGrowth
                var speed: Double = 0
                if let previous {
                    let elapsed = now.timeIntervalSince(previous.date)
                    let delta = size - previous.size
                    if delta > 0 { growth = now }
                    if elapsed > 0 && delta >= 0 {
                        let instant = Double(delta) / elapsed
                        speed = previous.speed > 0 ? previous.speed * 0.45 + instant * 0.55 : instant
                    }
                } else if temporary && recent {
                    growth = modified
                }

                // Keep tracking an idle partial file for a later rename, but hide its indicator.
                let visible = growth.map { now.timeIntervalSince($0) < idleTimeout } ?? false
                if !temporary && !visible && growth != nil {
                    completed = url
                    continue
                }
                next[key] = Sample(size: size, date: now, lastGrowth: growth, speed: visible ? speed : 0)
                if visible {
                    active.append(ActiveDownload(id: key, url: url, displayName: cleanDisplayName(for: url),
                                                 bytesDownloaded: size, bytesPerSecond: speed))
                }
            }

            // Only a matching final file counts as completion. Deleting a partial file is cancellation.
            for (key, sample) in samples where sample.lastGrowth != nil && !paths.contains(key) {
                let partial = URL(fileURLWithPath: key)
                guard inProgressExtensions.contains(partial.pathExtension.lowercased()) else { continue }
                let final = partial.deletingPathExtension()
                if paths.contains(final.path) { completed = final }
            }
            samples = next
            active.sort { $0.bytesPerSecond > $1.bytesPerSecond }
            return (active, completed)
        }
    }

    private nonisolated static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: []
        ) else { return 0 }
        return children.reduce(0) { total, item in
            let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return total + Int64(size)
        }
    }

    private nonisolated static func cleanDisplayName(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if inProgressExtensions.contains(ext) {
            let stripped = url.deletingPathExtension().lastPathComponent
            return stripped.isEmpty ? url.lastPathComponent : stripped
        }
        return url.lastPathComponent
    }
}
