import Foundation
import Observation

@MainActor
@Observable
final class ShortcutsManager {
    var shortcuts: [String] = []
    var runningName: String?

    init() {
        reload()
    }

    func reload() {
        Task.detached(priority: .utility) { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                guard let output = String(data: data, encoding: .utf8) else { return }
                let names = output
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                await MainActor.run {
                    self?.shortcuts = Array(names.prefix(12))
                }
            } catch {
                // Shortcuts CLI unavailable
            }
        }
    }

    func runShortcut(_ name: String) {
        runningName = name
        Task.detached(priority: .userInitiated) { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
            await MainActor.run {
                if self?.runningName == name {
                    self?.runningName = nil
                }
            }
        }
    }
}
