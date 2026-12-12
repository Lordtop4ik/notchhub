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
    private(set) var expectedBytes: Int64?
    @ObservationIgnored private var transfers: [String: FileTransferProgress] = [:]

    var estimate: DownloadEstimate? {
        DownloadEstimate(bytes: totalBytesDownloaded, total: expectedBytes, speed: totalBytesPerSecond)
    }

    var sizeText: String {
        let size = Self.formatSize(totalBytesDownloaded)
        return expectedBytes.map { size + " / " + Self.formatSize($0) } ?? size
    }

    var speedText: String {
        var parts = [Self.formatSpeed(totalBytesPerSecond)]
        if let estimate {
            parts.insert("\(estimate.percent)%", at: 0)
            if let time = estimate.remaining { parts.append("~" + time + " left") }
        }
        return parts.joined(separator: " · ")
    }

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

    private var monitorTask: Task<Void, Never>?
    private var completedClearTask: Task<Void, Never>?
    private var session = UUID()

    func stopMonitoring() {
        session = UUID()
        monitorTask?.cancel()
        monitorTask = nil
        completedClearTask?.cancel()
        transfers.values.forEach { $0.stop() }
        transfers.removeAll()
        expectedBytes = nil
        activeDownloads = []
        recentCompletedFile = nil
    }

    func startMonitoring(in folder: URL = .downloadsDirectory, onFailure: @escaping @MainActor () -> Void) {
        stopMonitoring()
        let current = session
        monitorTask = Task.detached(priority: .utility) { [weak self] in
            // Match FSEvents and directory listings even for symlinks such as /var.
            let directory = realpath(folder.path, nil).map { buffer in
                defer { free(buffer) }
                return URL(filePath: String(cString: buffer), directoryHint: .isDirectory)
            } ?? folder
            guard let source = DownloadEvents(directory: directory) else {
                await MainActor.run { if self?.session == current { onFailure() } }
                return
            }
            var scanner = Scanner()
            var tick: Task<Void, Never>?
            defer { tick?.cancel(); withExtendedLifetime(source) {} }
            for await event in source.events {
                guard !Task.isCancelled else { break }
                let changes: Set<String>?
                switch event {
                case .rescan: changes = nil
                case .changed(let paths): changes = paths
                case .sample: changes = []
                }
                guard let snapshot = scanner.scan(at: directory, now: Date(), changes: changes) else {
                    await MainActor.run { if self?.session == current { onFailure() } }
                    return
                }
                await MainActor.run {
                    guard let self, self.session == current else { return }
                    self.apply(snapshot.active, completed: snapshot.completed, source: snapshot.source,
                               finalSize: snapshot.finalSize)
                }
                tick?.cancel()
                if !snapshot.active.isEmpty || scanner.hasPendingSamples {
                    tick = Task { [continuation = source.continuation] in
                        try? await Task.sleep(for: .milliseconds(600))
                        if !Task.isCancelled { continuation.yield(.sample) }
                    }
                }
            }
        }
    }

    private func apply(_ active: [ActiveDownload], completed: URL?, source: String?, finalSize: Int64?) {
        let keys = Set(active.map(\.id))
        if let completed, let source {
            let transfer = transfers[source]
            if transfer?.cancelled != true && (transfer?.knownSize == nil || transfer?.knownSize == finalSize) {
                markCompleted(completed)
            }
        }
        for item in activeDownloads where !keys.contains(item.id) {
            let transfer = transfers.removeValue(forKey: item.id)
            if source != item.id, transfer?.confirmsCompletion(bytes: item.bytesDownloaded) == true,
               FileManager.default.fileExists(atPath: item.url.path),
               !Self.inProgressExtensions.contains(item.url.pathExtension.lowercased()) {
                markCompleted(item.url)
            }
            transfer?.stop()
        }
        var total: Int64? = active.isEmpty ? nil : 0
        for item in active {
            if transfers[item.id] == nil { transfers[item.id] = FileTransferProgress(url: item.url) }
            if let sum = total, let size = transfers[item.id]?.size(for: item.bytesDownloaded),
               size <= Int64.max - sum { total = sum + size } else { total = nil }
        }
        if activeDownloads.isEmpty && !active.isEmpty { recentCompletedFile = nil }
        if expectedBytes != total { expectedBytes = total }
        if activeDownloads != active { activeDownloads = active }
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
            let fileID: (any NSObjectProtocol)?
            var size: Int64
            var date: Date
            var lastGrowth: Date?
            var speed: Double
        }

        private var samples: [String: Sample] = [:]
        // Briefly sample newly observed files even if the writer keeps its handle
        // open and the filesystem coalesces subsequent write notifications.
        private(set) var hasPendingSamples = false
        private let idleTimeout: TimeInterval = 5

        // A nil change set means initial discovery or recovery after dropped events.
        // Otherwise only touch changed top-level items and active downloads.
        mutating func scan(at directory: URL, now: Date, changes: Set<String>? = nil)
            -> (active: [ActiveDownload], completed: URL?, source: String?, finalSize: Int64?)? {
            let entries: [URL]
            var next: [String: Sample] = [:]
            if let changes, !changes.contains(directory.path) {
                let prefix = directory.path + "/"
                var candidates = Set<String>(samples.compactMap { key, sample in
                    guard let growth = sample.lastGrowth else {
                        return inProgressExtensions.contains((key as NSString).pathExtension.lowercased()) ? nil : key
                    }
                    return sample.date.timeIntervalSince(growth) < idleTimeout ? key : nil
                })
                for path in changes where path.hasPrefix(prefix) {
                    guard let name = path.dropFirst(prefix.count).split(separator: "/").first,
                          !name.hasPrefix(".") else { continue }
                    let key = prefix + name
                    candidates.insert(key)
                    if key.hasSuffix(".aria2") { candidates.insert(String(key.dropLast(6))) }
                    if samples[key + ".aria2"] != nil { candidates.insert(key + ".aria2") }
                }
                for key in candidates where inProgressExtensions.contains((key as NSString).pathExtension.lowercased()) {
                    candidates.insert((key as NSString).deletingPathExtension)
                }
                next = samples.filter { !candidates.contains($0.key) &&
                    ($0.value.lastGrowth != nil || now.timeIntervalSince($0.value.date) < idleTimeout) }
                entries = candidates.compactMap { path in
                    FileManager.default.fileExists(atPath: path) ? URL(filePath: path, directoryHint: .inferFromPath) : nil
                }
            } else {
                guard let all = try? FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey, .fileResourceIdentifierKey],
                    options: [.skipsHiddenFiles]
                ) else { return nil }
                entries = all.map { directory.appending(path: $0.lastPathComponent, directoryHint: .inferFromPath) }
            }

            hasPendingSamples = false
            var active: [ActiveDownload] = []
            var completed: URL?
            var source: String?
            var finalSize: Int64?
            let paths = Set(entries.map(\.path))
            for url in entries {
                let key = url.path
                let ext = url.pathExtension.lowercased()
                let temporary = inProgressExtensions.contains(ext)
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey, .fileResourceIdentifierKey]),
                      values.isDirectory != true || ext == "download" else { continue }
                let modified = values.contentModificationDate ?? .distantPast
                let previous = samples[key]
                let recent = abs(now.timeIntervalSince(modified)) < idleTimeout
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
                // A stalled writer can be paused or cancelled. Silence is not success.
                if !temporary && !visible && growth != nil { continue }
                if growth == nil && recent { hasPendingSamples = true }
                next[key] = Sample(fileID: values.fileResourceIdentifier, size: size, date: now,
                                   lastGrowth: growth, speed: visible ? speed : 0)
                if visible {
                    active.append(ActiveDownload(id: key, url: url, displayName: cleanDisplayName(for: url),
                                                 bytesDownloaded: size, bytesPerSecond: speed))
                }
            }

            // Only a matching final file counts as completion. Deleting a partial file is cancellation.
            for (key, sample) in samples where sample.lastGrowth != nil && next[key] == nil && !paths.contains(key) {
                let partial = URL(fileURLWithPath: key)
                let final = partial.deletingPathExtension()
                if inProgressExtensions.contains(partial.pathExtension.lowercased()), paths.contains(final.path),
                   let size = try? final.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0,
                   (Int64(size) >= sample.size || partial.pathExtension.lowercased() == "download") {
                    completed = final
                    source = key
                    finalSize = Int64(size)
                    next.removeValue(forKey: final.path)
                    active.removeAll { $0.id == final.path }
                    continue
                }
                // Follow renames by file identity. Some clients instead replace an
                // empty sibling with a copy, changing both identity and extension.
                let matches = next.filter { path, candidate in
                    guard paths.contains(path), candidate.size >= sample.size, candidate.size > 0 else { return false }
                    if let id = sample.fileID, let other = candidate.fileID, id.isEqual(other) { return true }
                    return (path as NSString).deletingPathExtension == final.path
                        && samples[path]?.size == 0
                }
                if matches.count == 1, let destination = matches.first?.key {
                    source = key
                    finalSize = next[destination]?.size
                    completed = URL(fileURLWithPath: destination)
                    next.removeValue(forKey: destination)
                    active.removeAll { $0.id == destination }
                }
            }
            samples = next
            active.sort { $0.bytesPerSecond > $1.bytesPerSecond }
            return (active, completed, source, finalSize)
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
