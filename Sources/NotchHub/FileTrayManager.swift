import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct TrayFileItem: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let name: String
    let dateAdded: Date
    let isManagedCopy: Bool

    init(url: URL, isManagedCopy: Bool = false) {
        self.id = UUID()
        self.url = url
        self.name = url.lastPathComponent
        self.dateAdded = Date()
        self.isManagedCopy = isManagedCopy
    }

    var isImage: Bool {
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "gif"].contains(ext)
    }
}

@MainActor
@Observable
final class FileTrayManager {
    var items: [TrayFileItem] = []
    var selectedIDs: Set<UUID> = []
    private var selectionAnchorID: UUID?
    private(set) var selectionFocusID: UUID?
    var statusMessage: String?
    var recentDropPulse: Bool = false

    let dropStorageDirectory: URL
    private let defaults: UserDefaults
    private let persistenceKey = "nh.trayFilePaths.v2"
    private var statusClearTask: Task<Void, Never>?
    private var pulseClearTask: Task<Void, Never>?

    private struct TraySnapshot: Codable {
        let revision: Int
        let paths: [String]
        let dismissed: Set<String>
    }

    private let snapshotKey = "nh.traySnapshot.v3"
    private var snapshotURL: URL { dropStorageDirectory.appendingPathComponent(".tray-v3.plist") }
    private var dismissed = Set<String>()
    private var revision = 0
    private var storageReady = false

    init(defaults: UserDefaults = .standard, storageDirectory: URL? = nil) {
        self.defaults = defaults
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = storageDirectory ?? appSupport
            .appendingPathComponent("NotchHub", isDirectory: true)
            .appendingPathComponent("TrayFiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.dropStorageDirectory = dir.standardizedFileURL
        restorePersistedItems()
    }

    var selectedItems: [TrayFileItem] {
        items.filter { selectedIDs.contains($0.id) }
    }

    var targetItemsForAction: [TrayFileItem] {
        let selected = selectedItems
        return selected.isEmpty ? items : selected
    }

    func addFiles(_ urls: [URL], isManagedCopy: Bool = false) {
        var addedCount = 0
        var movedCount = 0
        for url in urls {
            let standardized = url.standardizedFileURL
            if let existingIndex = items.firstIndex(where: { $0.url.standardizedFileURL == standardized }) {
                if existingIndex != items.count - 1 {
                    let existing = items.remove(at: existingIndex)
                    items.append(existing)
                    movedCount += 1
                }
            } else {
                items.append(TrayFileItem(url: standardized, isManagedCopy: isManagedCopy))
                addedCount += 1
            }
        }
        if addedCount > 0 || movedCount > 0 {
            persistItems()
            Diagnostics.shared.record(.tray_add)
            triggerDropPulse()
            if addedCount > 0 {
                showStatus(addedCount == 1 ? "Saved 1 file" : "Saved \(addedCount) files")
            }
        }
    }

    @discardableResult
    func saveImageData(_ data: Data, preferredExtension: String = "png", addToTray: Bool = true) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let filename = "Screenshot_\(formatter.string(from: Date())).\(preferredExtension)"
        let directory = addToTray ? dropStorageDirectory : FileManager.default.temporaryDirectory
        let destination = directory.appendingPathComponent(filename)
        do {
            try data.write(to: destination, options: .atomic)
            if addToTray { addFiles([destination], isManagedCopy: true) }
            return destination
        } catch {
            return nil
        }
    }

    // MARK: - Selection

    func handleClick(on item: TrayFileItem, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift),
           let anchorID = selectionAnchorID,
           let anchorIndex = items.firstIndex(where: { $0.id == anchorID }),
           let clickedIndex = items.firstIndex(where: { $0.id == item.id }) {
            let lower = min(anchorIndex, clickedIndex)
            let upper = max(anchorIndex, clickedIndex)
            let rangeIDs = Set(items[lower...upper].map(\.id))
            if modifiers.contains(.command) {
                selectedIDs.formUnion(rangeIDs)
            } else {
                selectedIDs = rangeIDs
            }
            selectionFocusID = item.id
        } else if modifiers.contains(.command) {
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
            selectionAnchorID = selectedIDs.contains(item.id) ? item.id : selectedItems.last?.id
            selectionFocusID = selectionAnchorID
        } else {
            if selectedIDs == [item.id] {
                clearSelection()
            } else {
                selectedIDs = [item.id]
                selectionAnchorID = item.id
                selectionFocusID = item.id
            }
        }
    }

    func selectAll() {
        selectedIDs = Set(items.map(\.id))
        if selectionAnchorID == nil {
            selectionAnchorID = items.first?.id
        }
        selectionFocusID = selectionAnchorID
        if !items.isEmpty {
            showStatus("Selected \(items.count)")
        }
    }

    func clearSelection() {
        selectedIDs.removeAll()
        selectionAnchorID = nil
        selectionFocusID = nil
    }

    func moveSelection(offset: Int, extending: Bool) {
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectionFocusID }
            ?? items.firstIndex { selectedIDs.contains($0.id) }
        let next = current.map { max(0, min(items.count - 1, $0 + offset)) }
            ?? (offset >= 0 ? 0 : items.count - 1)
        selectionFocusID = items[next].id
        if extending, let anchor = items.firstIndex(where: { $0.id == selectionAnchorID }) {
            selectedIDs = Set(items[min(anchor, next)...max(anchor, next)].map(\.id))
        } else {
            selectionAnchorID = items[next].id
            selectedIDs = [items[next].id]
        }
    }

    // MARK: - Clipboard

    func copySelectedToPasteboard() {
        let targets = targetItemsForAction
        guard !targets.isEmpty else { return }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let nsURLs = targets.map { $0.url as NSURL }
        pasteboard.writeObjects(nsURLs)

        if targets.count == 1, targets[0].isImage, let image = NSImage(contentsOf: targets[0].url) {
            if let tiff = image.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
        }

        showStatus(targets.count == 1 ? "Copied 1 file" : "Copied \(targets.count) files")
    }

    func pasteFromPasteboard() -> Bool {
        let pasteboard = NSPasteboard.general

        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            addFiles(urls, isManagedCopy: false)
            return true
        }

        if let pngData = pasteboard.data(forType: .png) {
            return saveImageData(pngData, preferredExtension: "png") != nil
        }

        if let tiffData = pasteboard.data(forType: .tiff),
           let bitmap = NSBitmapImageRep(data: tiffData),
           let pngData = bitmap.representation(using: .png, properties: [:]) {
            return saveImageData(pngData, preferredExtension: "png") != nil
        }

        return false
    }

    // MARK: - File Actions

    func remove(_ item: TrayFileItem) {
        removeItems([item.id])
    }

    private func removeItems(_ ids: Set<UUID>) {
        for item in items where ids.contains(item.id) && isStoredCopy(item.url) {
            dismissed.insert(item.url.lastPathComponent)
        }
        items.removeAll { ids.contains($0.id) }
        selectedIDs.subtract(ids)
        if let focus = selectionFocusID, ids.contains(focus) {
            selectionFocusID = selectedItems.first?.id
        }
        if let anchor = selectionAnchorID, ids.contains(anchor) {
            selectionAnchorID = selectionFocusID
        }
        persistItems()
    }

    // Only check external paths when Tray is opened. Keep inaccessible files.
    func refreshMissingFiles() async {
        let snapshot = items
        let missing = await Task.detached(priority: .utility) {
            Set(snapshot.compactMap { item -> UUID? in
                guard !item.url.path.hasPrefix("/Volumes/") else { return nil }
                var info = stat()
                return lstat(item.url.path, &info) == -1 && errno == ENOENT ? item.id : nil
            })
        }.value
        if !Task.isCancelled, !missing.isEmpty { removeItems(missing) }
    }

    func removeSelected() {
        guard !selectedIDs.isEmpty else { return }
        let count = selectedIDs.count
        removeItems(selectedIDs)
        clearSelection()
        showStatus("Removed \(count)")
    }

    func clearAll() {
        removeItems(Set(items.map(\.id)))
        clearSelection()
    }

    func openInFinder(_ item: TrayFileItem) {
        let targets = selectedIDs.contains(item.id) ? selectedItems : [item]
        NSWorkspace.shared.activateFileViewerSelecting(targets.map(\.url))
    }

    func openFile(_ item: TrayFileItem) {
        let targets = selectedIDs.contains(item.id) ? selectedItems : [item]
        for file in targets {
            NSWorkspace.shared.open(file.url)
        }
    }

    func openStorageFolder() {
        NSWorkspace.shared.open(dropStorageDirectory)
    }

    private let airDrop = AirDropPresenter()

    func shareViaAirDrop(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        // Let AppKit finish the drag and dismiss the drop panel before presenting.
        DispatchQueue.main.async { [airDrop] in
            airDrop.present(urls)
        }
    }

    func showStatus(_ message: String) {
        statusClearTask?.cancel()
        statusMessage = message
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    private func triggerDropPulse() {
        pulseClearTask?.cancel()
        recentDropPulse = true
        pulseClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.recentDropPulse = false
        }
    }

    // MARK: - Persistence

    private func isStoredCopy(_ url: URL) -> Bool {
        url.deletingLastPathComponent().path == dropStorageDirectory.path
    }

    private func persistItems() {
        let paths = items.map { $0.url.path }
        guard storageReady else {
            defaults.set(paths, forKey: persistenceKey)
            return
        }
        for item in items where isStoredCopy(item.url) {
            dismissed.remove(item.url.lastPathComponent)
        }
        revision += 1
        let snapshot = TraySnapshot(revision: revision, paths: paths, dismissed: dismissed)
        defaults.set(paths, forKey: persistenceKey)
        guard let data = try? PropertyListEncoder().encode(snapshot) else { return }
        do {
            try data.write(to: snapshotURL, options: .atomic)
        } catch {
            NotchLogger.log("Tray", "Could not save Tray snapshot")
            showStatus("Could not save Tray")
        }
        defaults.set(data, forKey: snapshotKey)
    }

    private func restorePersistedItems() {
        let fm = FileManager.default
        let decoder = PropertyListDecoder()
        let disk = try? decoder.decode(TraySnapshot.self, from: Data(contentsOf: snapshotURL))
        let backup = defaults.data(forKey: snapshotKey).flatMap {
            try? decoder.decode(TraySnapshot.self, from: $0)
        }
        // A crash can interrupt the second write, or the disk may have been unavailable.
        let snapshot = [disk, backup].compactMap { $0 }.max { $0.revision < $1.revision }
        revision = snapshot?.revision ?? 0
        dismissed = snapshot?.dismissed ?? []
        storageReady = snapshot != nil
        // Previous versions stored the newest drop first.
        let paths = snapshot?.paths ?? defaults.stringArray(forKey: persistenceKey)
            ?? defaults.stringArray(forKey: "nh.trayFilePaths.v1").map { Array($0.reversed()) } ?? []
        items = paths.map { path in
            let url = URL(filePath: path, directoryHint: .inferFromPath)
            return TrayFileItem(url: url, isManagedCopy: isStoredCopy(url))
        }
        guard let contents = try? fm.contentsOfDirectory(at: dropStorageDirectory,
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
        storageReady = true
        // Directory enumeration can resolve /var to /private/var. Keep one spelling for stored URLs.
        let active = Set(items.filter { isStoredCopy($0.url) }.map(\.name))
        let unlisted = contents.map(\.lastPathComponent).filter { !active.contains($0) }
        guard let snapshot else {
            // Establish the baseline before accepting drops. Old removals also leave files on disk.
            dismissed = Set(unlisted)
            persistItems()
            return
        }

        dismissed = snapshot.dismissed.intersection(contents.map(\.lastPathComponent))
        let recovered = unlisted.filter { !dismissed.contains($0) }.sorted()
        for name in recovered {
            let url = dropStorageDirectory.appendingPathComponent(name)
            items.append(TrayFileItem(url: url, isManagedCopy: true))
        }
        if disk?.revision != revision || backup?.revision != revision ||
            !recovered.isEmpty || dismissed != snapshot.dismissed {
            persistItems()
        }
    }
}

@MainActor
private final class AirDropPresenter: NSObject, NSSharingServiceDelegate {
    private var active: [NSSharingService] = []

    func present(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else {
            NSSound.beep()
            NotchLogger.log("AirDrop", "Service unavailable for selected files")
            return
        }
        active.append(service)
        service.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) {
        active.removeAll { $0 === service }
    }

    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        active.removeAll { $0 === service }
        NotchLogger.log("AirDrop", "Sharing ended with code \((error as NSError).code)")
    }
}
