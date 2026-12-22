import AppKit
import SwiftUI

enum AppEvent: String, CaseIterable {
    case launch, updated, onboarding_completed, update_check, settings_opened, crash_detected
    case tray_add, vinyl_enabled
    case media, mirror, calendar, notes, timer, tasks, clipboard, shortcuts, downloads
}

@MainActor
final class Diagnostics {
    static let shared = Diagnostics()
    private let defaults: UserDefaults
    private var installationID: String {
        if let saved = defaults.string(forKey: "nh.installID"), let id = UUID(uuidString: saved) {
            return id.uuidString
        }
        let id = UUID().uuidString
        defaults.set(id, forKey: "nh.installID")
        return id
    }

    init(defaults: UserDefaults = .standard, config: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        self.defaults = defaults
        self.config = config
    }
    private let folder = URL.applicationSupportDirectory.appending(path: "NotchHub/Reports")
    private let config: [String: Any]
    private var started = false
    private var tasks: [Bool: [UUID: URLSessionDataTask]] = [:]
    private let session = URLSession(configuration: .ephemeral)

    func enabled(_ key: String) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    func start() {
        guard !started else { return }
        defaults.register(defaults: [
            "nh.crashes": true, "nh.analytics": true, "SUEnableAutomaticChecks": true
        ])
        if !enabled("nh.analytics") { defaults.removeObject(forKey: "nh.installID") }
        started = true
        if enabled("nh.crashes") {
            importPreviousCrash()
            beginSession()
        }
        let version = config["CFBundleVersion"] as? String ?? ""
        if let prior = defaults.string(forKey: "nh.lastBuild"), prior != version { record(.updated) }
        defaults.set(version, forKey: "nh.lastBuild")
        record(.launch)
    }

    static func notice(_ lang: AppLanguage) -> String {
        lang.t("Crash reports stay on this Mac unless Sentry is configured. PostHog counts launches, updates and feature use with a random installation ID, reset when analytics is off. With both options enabled it also counts crashes. No file paths or content are sent.",
               "Отчёты остаются на Mac, пока не подключён Sentry. PostHog учитывает запуски, обновления и использование функций со случайным ID установки, который сбрасывается при отключении аналитики. Если включены обе опции, учитываются и сбои. Пути и содержимое файлов не отправляются.")
    }

    private func beginSession() {
        defaults.set(Date(), forKey: "nh.crashStart")
        defaults.set(Int(ProcessInfo.processInfo.processIdentifier), forKey: "nh.crashPID")
        defaults.removeObject(forKey: "nh.crumbs")
    }

    func set(_ on: Bool, crash: Bool) {
        defaults.set(on, forKey: crash ? "nh.crashes" : "nh.analytics")
        if on {
            if crash { beginSession() }
            return
        }
        tasks.removeValue(forKey: crash)?.values.forEach { $0.cancel() }
        if crash {
            for key in ["nh.crashStart", "nh.crashPID", "nh.crumbs"] { defaults.removeObject(forKey: key) }
            try? FileManager.default.removeItem(at: folder)
        } else {
            defaults.removeObject(forKey: "nh.installID")
        }
    }

    func record(_ event: AppEvent) {
        guard started else { return }
        if enabled("nh.crashes") && event != .crash_detected {
            var crumbs = defaults.stringArray(forKey: "nh.crumbs") ?? []
            crumbs.append(event.rawValue)
            defaults.set(Array(crumbs.suffix(16)), forKey: "nh.crumbs")
        }
        guard let data = analyticsPayload(event) else { return }
        let region = config["PostHogRegion"] as? String == "us" ? "us" : "eu"
        send("https://\(region).i.posthog.com/i/v0/e/", data, crash: false)
    }

    func analyticsPayload(_ event: AppEvent) -> Data? {
        guard event != .crash_detected || enabled("nh.crashes") else { return nil }
        guard enabled("nh.analytics"), let key = config["PostHogKey"] as? String,
              key.hasPrefix("phc_") else { return nil }
        let properties: [String: Any] = ["distinct_id": installationID,
            "id_scope": "installation", "is_owner": defaults.bool(forKey: "nh.analyticsOwner"), "$process_person_profile": false,
            "$geoip_disable": true, "$ip": "0.0.0.0", "platform": "macOS",
            "version": config["CFBundleShortVersionString"] as? String ?? "",
            "build": config["CFBundleVersion"] as? String ?? ""]
        return try? JSONSerialization.data(withJSONObject: [
            "api_key": key, "event": event.rawValue, "properties": properties
        ])
    }

    private func send(_ address: String, _ body: Data, crash: Bool) {
        guard let url = URL(string: address) else { return }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(crash ? "application/x-sentry-envelope" : "application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("NotchHub", forHTTPHeaderField: "User-Agent")
        let id = UUID()
        let task = session.dataTask(with: request) { [weak self] _, _, _ in
            Task { @MainActor in self?.tasks[crash]?[id] = nil }
        }
        tasks[crash, default: [:]][id] = task
        task.resume()
    }

    private func importPreviousCrash() {
        let fm = FileManager.default
        let reports = fm.homeDirectoryForCurrentUser.appending(path: "Library/Logs/DiagnosticReports")
        guard let start = defaults.object(forKey: "nh.crashStart") as? Date,
              let urls = try? fm.contentsOfDirectory(at: reports, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for url in urls where url.lastPathComponent.hasPrefix("NotchHub-") && url.pathExtension == "ips" {
            guard let attrs = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let date = attrs.contentModificationDate, date >= start, (attrs.fileSize ?? 0) < 16_000_000,
                  let raw = try? Data(contentsOf: url),
                  let data = CrashReport.sanitize(raw, pid: defaults.integer(forKey: "nh.crashPID"),
                      crumbs: defaults.stringArray(forKey: "nh.crumbs") ?? [], date: date) else { continue }
            let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? data.write(to: folder.appending(path: id + ".json"), options: .atomic)
            record(.crash_detected)
            if let dsn = config["SentryDSN"] as? String, let url = URL(string: dsn),
               let host = url.host, let key = url.user {
                let header = "{\"event_id\":\"\(id)\",\"dsn\":\"\(dsn)\"}\n{\"type\":\"event\"}\n"
                send("https://\(host)/api/\(url.lastPathComponent)/envelope/?sentry_key=\(key)&sentry_version=7",
                     Data(header.utf8) + data, crash: true)
            }
            break
        }
    }
}

struct PrivacySettings: View {
    let lang: AppLanguage
    @AppStorage("nh.crashes") private var crashes = true
    @AppStorage("nh.analytics") private var analytics = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(lang.t("Crash reports", "Отчёты о сбоях"), isOn: $crashes)
                .onChange(of: crashes) { _, value in Diagnostics.shared.set(value, crash: true) }
            Toggle(lang.t("Usage analytics", "Статистика использования"), isOn: $analytics)
                .onChange(of: analytics) { _, value in Diagnostics.shared.set(value, crash: false) }
            Text(Diagnostics.notice(lang)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.toggleStyle(.switch).controlSize(.small)
    }
}
