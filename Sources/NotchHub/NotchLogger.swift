import Foundation

enum NotchLogger {
    private static let queue = DispatchQueue(label: "local.notchhub.logger", qos: .utility)
    private static let maxBytes: UInt64 = 256 * 1024

    static let logFileURL: URL = {
        let logsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        return logsDir.appendingPathComponent("NotchHub.log")
    }()

    static func log(_ category: String, _ message: String) {
        let ts = Date().ISO8601Format()
        let line = "[\(ts)] [\(category)] \(message)\n"
        queue.async {
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: logFileURL.path),
               let size = attrs[.size] as? UInt64,
               size > maxBytes {
                try? "".write(to: logFileURL, atomically: true, encoding: .utf8)
            }
            guard let data = line.data(using: .utf8) else { return }
            if fm.fileExists(atPath: logFileURL.path),
               let handle = try? FileHandle(forWritingTo: logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: logFileURL, options: .atomic)
            }
        }
    }
}
