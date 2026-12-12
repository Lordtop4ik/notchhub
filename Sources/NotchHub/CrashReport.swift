import Foundation

enum CrashReport {
    typealias Object = [String: Any]

    // Apple IPS files contain two JSON documents. Rebuild only the faulting stack.
    static func sanitize(_ data: Data, pid: Int, crumbs: [String], date: Date) -> Data? {
        guard let newline = data.firstIndex(of: 10),
              let report = try? JSONSerialization.jsonObject(with: data.suffix(from: newline + 1)) as? Object,
              report["pid"] as? Int == pid, report["procName"] as? String == "NotchHub",
              let bundle = report["bundleInfo"] as? Object, bundle["CFBundleIdentifier"] as? String == "local.notchhub.app",
              let version = bundle["CFBundleShortVersionString"] as? String, version.wholeMatch(of: /[0-9.]+/) != nil,
              let build = bundle["CFBundleVersion"] as? String, build.wholeMatch(of: /[0-9]+/) != nil,
              let threads = report["threads"] as? [Object],
              let fault = threads.first(where: { $0["triggered"] as? Bool == true }),
              let frames = fault["frames"] as? [Object], let images = report["usedImages"] as? [Object] else { return nil }

        var debug = [Int: Object]()
        let stack: [Object] = frames.reversed().compactMap { frame in
            guard let index = frame["imageIndex"] as? Int, images.indices.contains(index),
                  let offset = frame["imageOffset"] as? UInt64, let base = images[index]["base"] as? UInt64,
                  let size = images[index]["size"] as? UInt64, offset < size, base <= UInt64.max - offset,
                  let uuid = images[index]["uuid"] as? String, UUID(uuidString: uuid) != nil else { return nil }
            let app = images[index]["name"] as? String == "NotchHub"
            let module = app ? "NotchHub" : "external"
            debug[index] = ["type": "macho", "debug_id": uuid, "code_file": module,
                            "image_addr": String(format: "0x%llx", base), "image_size": size]
            return ["instruction_addr": String(format: "0x%llx", base + offset), "package": module, "in_app": app]
        }
        guard !stack.isEmpty else { return nil }
        let kind = (report["exception"] as? Object)?["type"] as? String ?? ""
        let type = kind.wholeMatch(of: /EXC_[A-Z_]+/) == nil ? "NativeCrash" : kind
        let arch = report["cpuType"] as? String == "ARM-64" ? "arm64" : "x86_64"
        let os = (report["osVersion"] as? Object)?["train"] as? String ?? ""
        let event: Object = [
            "platform": "cocoa", "level": "fatal", "release": "notchhub@\(version)", "dist": build,
            "timestamp": date.timeIntervalSince1970,
            "contexts": ["os": ["name": "macOS", "version": os.firstMatch(of: /[0-9]+(\.[0-9]+)+/).map { String($0.0) } ?? ""],
                         "device": ["arch": arch]],
            "exception": ["values": [["type": type, "stacktrace": ["frames": stack],
                                       "mechanism": ["type": "mach", "handled": false]]]],
            "debug_meta": ["images": Array(debug.values)],
            "breadcrumbs": ["values": crumbs.compactMap(AppEvent.init(rawValue:)).map {
                ["category": "app", "message": $0.rawValue]
            }]
        ]
        return try? JSONSerialization.data(withJSONObject: event)
    }
}
