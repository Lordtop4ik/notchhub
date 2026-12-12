import Foundation

struct DownloadEstimate: Equatable {
    let fraction: Double
    let percent: Int
    let remaining: String?

    init?(bytes: Int64, total: Int64?, speed: Double) {
        guard let total, total > 0, bytes >= 0, bytes <= total else { return nil }
        fraction = Double(bytes) / Double(total)
        percent = min(bytes == total ? 100 : 99, Int(fraction * 100))
        let seconds = (Double(total - bytes) / speed).rounded(.up)
        if speed > 0, seconds.isFinite, seconds > 0, seconds < Double(Int.max) {
            let time = Int(seconds)
            remaining = time >= 3600
                ? String(format: "%d:%02d:%02d", time / 3600, time / 60 % 60, time % 60)
                : String(format: "%d:%02d", time / 60, time % 60)
        } else {
            remaining = nil
        }
    }
}

/// Subscribe only to files already detected in the user's Downloads folder.
@MainActor
final class FileTransferProgress {
    private var token: Any?
    private var published: Progress?
    private(set) var knownSize: Int64?

    init(url: URL) {
        token = Progress.addSubscriber(forFileURL: url) { [weak self] progress in
            Task { @MainActor in
                guard progress.kind == .file else { return }
                self?.published = progress
            }
            return nil
        }
    }

    func stop() {
        if let token { Progress.removeSubscriber(token) }
        token = nil
    }

    var cancelled: Bool { published?.isCancelled == true }

    func size(for bytes: Int64) -> Int64? {
        guard let progress = published, !cancelled else { return nil }
        let total = progress.totalUnitCount
        let completed = progress.completedUnitCount
        // Reject arbitrary work units. File and publisher samples may be slightly apart.
        guard total > 0, completed > 0, completed <= total, bytes <= total,
              abs(Double(completed) - Double(bytes)) <= max(1, Double(bytes) * 0.1) else { return nil }
        knownSize = total
        return total
    }

    func confirmsCompletion(bytes: Int64) -> Bool {
        !cancelled && published?.isFinished == true && knownSize == bytes
    }
}
