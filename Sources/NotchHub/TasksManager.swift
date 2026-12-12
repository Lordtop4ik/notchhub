import Foundation
import Observation

struct QuickTask: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var isCompleted: Bool

    init(id: UUID = UUID(), title: String, isCompleted: Bool = false) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
    }
}

@MainActor
@Observable
final class TasksManager {
    var tasks: [QuickTask] = []

    private let storageKey = "nh.quickTasks.v1"

    init() {
        load()
    }

    func addTask(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tasks.insert(QuickTask(title: trimmed), at: 0)
        save()
    }

    func toggle(_ task: QuickTask) {
        guard let idx = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        tasks[idx].isCompleted.toggle()
        save()
    }

    func remove(_ task: QuickTask) {
        tasks.removeAll { $0.id == task.id }
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([QuickTask].self, from: data) else {
            return
        }
        tasks = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tasks) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}
