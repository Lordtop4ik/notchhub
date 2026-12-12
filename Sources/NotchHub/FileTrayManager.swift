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
    var selectionAnchorID: UUID?
    var statusMessage: String?
    var recentDropPulse: Bool = false

    let dropStorageDirectory: URL
    private let persistenceKey = "nh.trayFilePaths.v1"
    private var statusClearTask: Task<Void, Never>?
    private var pulseClearTask: Task<Void, Never>?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport
            .appendingPathComponent("NotchHub", isDirectory: true)
            .appendingPathComponent("TrayFiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.dropStorageDirectory = dir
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
        for url in urls.reversed() {
            let standardized = url.standardizedFileURL
            if let existingIndex = items.firstIndex(where: { $0.url.standardizedFileURL == standardized }) {
                if existingIndex != 0 {
                    let existing = items.remove(at: existingIndex)
                    items.insert(existing, at: 0)
                    movedCount += 1
                }
            } else {
                items.insert(TrayFileItem(url: standardized, isManagedCopy: isManagedCopy), at: 0)
                addedCount += 1
            }
        }
        if addedCount > 0 || movedCount > 0 {
            persistItems()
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
        } else if modifiers.contains(.command) {
            if selectedIDs.contains(item.id) {
                selectedIDs.remove(item.id)
            } else {
                selectedIDs.insert(item.id)
            }
            selectionAnchorID = item.id
        } else {
            if selectedIDs == [item.id] {
                selectedIDs.removeAll()
                selectionAnchorID = nil
            } else {
                selectedIDs = [item.id]
                selectionAnchorID = item.id
            }
        }
    }

    func selectAll() {
        selectedIDs = Set(items.map(\.id))
        if selectionAnchorID == nil {
            selectionAnchorID = items.first?.id
        }
        if !items.isEmpty {
            showStatus("Selected \(items.count)")
        }
    }

    func clearSelection() {
        selectedIDs.removeAll()
        selectionAnchorID = nil
    }

    func moveSelection(offset: Int, extending: Bool) {
        guard !items.isEmpty else { return }
        let currentIndex: Int
        if let anchor = selectionAnchorID, let idx = items.firstIndex(where: { $0.id == anchor }) {
            currentIndex = idx
        } else if let firstSelected = items.firstIndex(where: { selectedIDs.contains($0.id) }) {
            currentIndex = firstSelected
        } else {
            let target = offset >= 0 ? 0 : (items.count - 1)
            selectedIDs = [items[target].id]
            selectionAnchorID = items[target].id
            return
        }

        let nextIndex = max(0, min(items.count - 1, currentIndex + offset))
        let nextItem = items[nextIndex]
        if extending {
            selectedIDs.insert(nextItem.id)
        } else {
            selectedIDs = [nextItem.id]
        }
        selectionAnchorID = nextItem.id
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
        items.removeAll { $0.id == item.id }
        selectedIDs.remove(item.id)
        if selectionAnchorID == item.id {
            selectionAnchorID = nil
        }
        persistItems()
    }

    func removeSelected() {
        guard !selectedIDs.isEmpty else { return }
        let count = selectedIDs.count
        items.removeAll { selectedIDs.contains($0.id) }
        selectedIDs.removeAll()
        selectionAnchorID = nil
        persistItems()
        showStatus("Removed \(count)")
    }

    func clearAll() {
        items.removeAll()
        selectedIDs.removeAll()
        selectionAnchorID = nil
        persistItems()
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

    private func persistItems() {
        let paths = items.map { $0.url.path }
        UserDefaults.standard.set(paths, forKey: persistenceKey)
    }

    private func restorePersistedItems() {
        guard let paths = UserDefaults.standard.stringArray(forKey: persistenceKey) else { return }
        let fm = FileManager.default
        let valid = paths.compactMap { path -> TrayFileItem? in
            // Restoring an external reference must not probe a protected folder at launch.
            let isManaged = path.hasPrefix(dropStorageDirectory.path + "/")
            guard !isManaged || fm.fileExists(atPath: path) else { return nil }
            let url = URL(filePath: path, directoryHint: .inferFromPath)
            return TrayFileItem(url: url, isManagedCopy: isManaged)
        }
        items = valid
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
