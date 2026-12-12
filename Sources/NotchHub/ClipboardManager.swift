import AppKit
import Foundation
import Observation

struct ClipboardEntry: Identifiable, Equatable {
    let id: UUID
    let text: String
    let date: Date

    init(text: String) {
        self.id = UUID()
        self.text = text
        self.date = Date()
    }
}

@MainActor
@Observable
final class ClipboardManager {
    var entries: [ClipboardEntry] = []
    var lastCopiedID: UUID?

    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var pollTimer: Timer?
    private let maxEntries = 15

    init() {
        captureCurrentIfText()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPasteboard()
            }
        }
    }

    private func checkPasteboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastChangeCount else { return }
        lastChangeCount = pb.changeCount
        captureCurrentIfText()
    }

    private func captureCurrentIfText() {
        let pb = NSPasteboard.general
        guard let raw = pb.string(forType: .string) else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4000 else { return }

        entries.removeAll { $0.text == trimmed }
        entries.insert(ClipboardEntry(text: trimmed), at: 0)
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
    }

    func copyEntry(_ entry: ClipboardEntry) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(entry.text, forType: .string)
        lastChangeCount = pb.changeCount
        lastCopiedID = entry.id
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if self?.lastCopiedID == entry.id {
                self?.lastCopiedID = nil
            }
        }
    }

    func clear() {
        entries.removeAll()
    }
}
