import Foundation
import Observation
import SwiftUI

enum NoteColorTag: String, CaseIterable, Codable {
    case blue, yellow, pink, green, purple

    var color: Color {
        switch self {
        case .blue: return .blue
        case .yellow: return .yellow
        case .pink: return .pink
        case .green: return .green
        case .purple: return .purple
        }
    }
}

struct QuickNote: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    var colorTag: NoteColorTag
    var isBold: Bool
    var isItalic: Bool
    var isUnderlined: Bool

    init(
        id: UUID = UUID(),
        text: String = "",
        colorTag: NoteColorTag = .blue,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUnderlined: Bool = false
    ) {
        self.id = id
        self.text = text
        self.colorTag = colorTag
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderlined = isUnderlined
    }
}

@MainActor
@Observable
final class NotesManager {
    var notes: [QuickNote] = []
    var currentIndex: Int = 0

    private let storageKey = "nh.quickNotes.v1"

    init() {
        load()
        if notes.isEmpty {
            notes = [QuickNote(text: "")]
        }
    }

    var currentNote: QuickNote {
        get {
            guard notes.indices.contains(currentIndex) else {
                return QuickNote()
            }
            return notes[currentIndex]
        }
        set {
            guard notes.indices.contains(currentIndex) else { return }
            notes[currentIndex] = newValue
            save()
        }
    }

    func cycleColor() {
        let all = NoteColorTag.allCases
        if let idx = all.firstIndex(of: currentNote.colorTag) {
            var updated = currentNote
            updated.colorTag = all[(idx + 1) % all.count]
            currentNote = updated
        }
    }

    func toggleBold() {
        var updated = currentNote
        updated.isBold.toggle()
        currentNote = updated
    }

    func toggleItalic() {
        var updated = currentNote
        updated.isItalic.toggle()
        currentNote = updated
    }

    func toggleUnderline() {
        var updated = currentNote
        updated.isUnderlined.toggle()
        currentNote = updated
    }

    func nextNote() {
        if currentIndex + 1 < notes.count {
            currentIndex += 1
        } else {
            // Create a fresh note if the current one isn't empty
            if !currentNote.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                notes.append(QuickNote())
                currentIndex = notes.count - 1
                save()
            }
        }
    }

    func previousNote() {
        if currentIndex > 0 {
            currentIndex -= 1
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([QuickNote].self, from: data),
              !decoded.isEmpty else {
            return
        }
        notes = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(notes) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
