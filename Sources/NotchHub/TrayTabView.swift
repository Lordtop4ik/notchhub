import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TrayOutline: View {
    let accent: Color
    let targeted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        shape.fill(accent.opacity(targeted ? 0.16 : 0))
            .overlay {
                if targeted && !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                        let phase = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                        border(shape, phase: phase * 18)
                    }
                } else {
                    border(shape, phase: 0)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: targeted)
            .allowsHitTesting(false)
    }

    private func border(_ shape: RoundedRectangle, phase: CGFloat) -> some View {
        shape.strokeBorder(targeted ? accent : Color(white: 0.095),
                           style: StrokeStyle(lineWidth: 2.8, lineCap: .round, dash: [6, 12], dashPhase: phase))
    }
}

struct TrayHeaderActions: View {
    let tray: FileTrayManager
    let accent: Color

    var body: some View {
        if !tray.selectedIDs.isEmpty {
            ViewThatFits(in: .horizontal) {
                controls(count: "\(tray.selectedIDs.count) selected")
                controls(count: "\(tray.selectedIDs.count)")
                controls(count: nil)
                    .help("\(tray.selectedIDs.count) selected")
            }
        } else if let status = tray.statusMessage {
            Text(status)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .help(status)
        }
    }

    private func controls(count: String?) -> some View {
        HStack(spacing: 1) {
            if let count {
                Text(count)
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 5)
            }
            action("doc.on.doc", "Copy (⌘C)") { tray.copySelectedToPasteboard() }
            action("airplayaudio", "AirDrop selected", tint: accent) { share() }
            action("trash", "Remove (⌫)") { tray.removeSelected() }
        }
        .padding(.horizontal, 4)
        .frame(height: 26)
        .background(Color(white: 0.13), in: Capsule())
        .fixedSize()
    }

    private func share() {
        tray.shareViaAirDrop(tray.selectedItems.map(\.url))
    }

    private func action(_ symbol: String, _ label: String, tint: Color = .white,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct TrayTabView: View {
    let tray: FileTrayManager
    let accent: Color
    @Binding var isDraggingOver: Bool
    @Binding var isDraggingOut: Bool

    let isExpanded: Bool

    var body: some View {
        Group {
            if tray.items.isEmpty {
                emptyDropZone
            } else {
                populatedTray
            }
        }
        .background(TrayOutline(accent: accent, targeted: isDraggingOver))
        .task(id: isExpanded) {
            if isExpanded { await tray.refreshMissingFiles() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyDropZone: some View {
        VStack(spacing: 5) {
            Image(systemName: isDraggingOver ? "arrow.down.doc.fill" : "tray.and.arrow.down")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(isDraggingOver ? accent : .white.opacity(0.45))
            Text(isDraggingOver ? "Release to save into Tray" : "Drop files or screenshots here")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var populatedTray: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tray.items) { item in
                        TrayFileCard(
                            item: item,
                            isSelected: tray.selectedIDs.contains(item.id),
                            tray: tray,
                            accent: accent,
                            isDraggingOut: $isDraggingOut
                        )
                        .id(item.id)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .onChange(of: isExpanded, initial: true) { _, open in
                if open, let id = tray.selectionFocusID ?? tray.items.last?.id {
                    proxy.scrollTo(id)
                }
            }
            .onChange(of: tray.selectionFocusID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: tray.items.last?.id) { _, newLastID in
                if let newLastID {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(newLastID, anchor: .trailing)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            tray.clearSelection()
        }
    }
}

private struct TrayFileCard: View {
    let item: TrayFileItem
    let isSelected: Bool
    let tray: FileTrayManager
    let accent: Color
    @Binding var isDraggingOut: Bool
    @State private var isHovered = false
    @State private var thumbnail: NSImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 5) {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(2)
                            .background(.white)
                            .frame(width: 46, height: 36)
                    } else {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 40, height: 36)
                    }
                }
                .frame(height: 38)

                Text(item.name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(isSelected ? 1 : 0.88))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: 76)
            }
            .frame(width: 84, height: 74)
            .background {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.18) : .clear)
                    .strokeBorder(isSelected ? accent.opacity(0.78) : .clear, lineWidth: 1)
            }
            .help(item.name)
            .overlay(
                MultiFileDragRepresentable(
                    item: item,
                    tray: tray,
                    thumbnail: thumbnail,
                    onDragOutChanged: { dragging in
                        isDraggingOut = dragging
                    }
                )
            )

            if isHovered {
                Button {
                    tray.remove(item)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.92))
                        .background(Circle().fill(Color.black.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .offset(x: 2, y: -2)
            }
        }
        .contentShape(Rectangle())
        .onAppear {
            loadThumbnailIfNeeded()
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func loadThumbnailIfNeeded() {
        guard item.isImage, thumbnail == nil else { return }
        let url = item.url
        Task.detached(priority: .utility) {
            guard let img = NSImage(contentsOf: url) else { return }
            await MainActor.run {
                self.thumbnail = img
            }
        }
    }
}

private struct MultiFileDragRepresentable: NSViewRepresentable {
    let item: TrayFileItem
    let tray: FileTrayManager
    let thumbnail: NSImage?
    let onDragOutChanged: (Bool) -> Void

    func makeNSView(context: Context) -> MultiFileDragNSView {
        let view = MultiFileDragNSView()
        view.item = item
        view.tray = tray
        view.thumbnail = thumbnail
        view.onDragOutChanged = onDragOutChanged
        return view
    }

    func updateNSView(_ nsView: MultiFileDragNSView, context: Context) {
        nsView.item = item
        nsView.tray = tray
        nsView.thumbnail = thumbnail
        nsView.onDragOutChanged = onDragOutChanged
    }
}

private final class MultiFileDragNSView: NSView, NSDraggingSource {
    var item: TrayFileItem?
    var tray: FileTrayManager?
    var thumbnail: NSImage?
    var onDragOutChanged: ((Bool) -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard let item, let tray, let window else { return }
        let startPoint = event.locationInWindow
        var didStartDrag = false

        // Track locally so SwiftUI ScrollView / tap gestures cannot swallow mouseDragged
        while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if nextEvent.type == .leftMouseUp {
                if !didStartDrag {
                    if event.clickCount == 2 {
                        tray.openFile(item)
                    } else {
                        tray.handleClick(on: item, modifiers: nextEvent.modifierFlags)
                    }
                }
                break
            }

            if nextEvent.type == .leftMouseDragged {
                let current = nextEvent.locationInWindow
                let dx = current.x - startPoint.x
                let dy = current.y - startPoint.y
                if hypot(dx, dy) >= 4.0 {
                    didStartDrag = true
                    startDragSession(for: item, in: tray, mouseDownEvent: event)
                    break
                }
            }
        }
    }

    private func startDragSession(
        for item: TrayFileItem,
        in tray: FileTrayManager,
        mouseDownEvent: NSEvent
    ) {
        // Drag ALL selected files if the dragged card is part of the current selection
        let urls: [URL]
        if tray.selectedIDs.contains(item.id) && !tray.selectedItems.isEmpty {
            urls = tray.selectedItems.map(\.url)
        } else {
            urls = [item.url]
        }

        let existingURLs = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existingURLs.isEmpty else { return }

        let localCursor = convert(mouseDownEvent.locationInWindow, from: nil)
        let draggingItems: [NSDraggingItem] = existingURLs.enumerated().map { index, url in
            let dragItem = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon: NSImage
            if index == 0, let thumbnail {
                icon = thumbnail
            } else {
                icon = NSWorkspace.shared.icon(forFile: url.path)
            }
            let size = NSSize(width: 48, height: 48)
            let offset = CGFloat(min(index, 5)) * 5.0
            let frame = NSRect(
                x: localCursor.x - size.width / 2 + offset,
                y: localCursor.y - size.height / 2 - offset,
                width: size.width,
                height: size.height
            )
            dragItem.setDraggingFrame(frame, contents: icon)
            return dragItem
        }

        onDragOutChanged?(true)
        beginDraggingSession(with: draggingItems, event: mouseDownEvent, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        onDragOutChanged?(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let item, let tray else { return }
        let menu = NSMenu()
        let isSelected = tray.selectedIDs.contains(item.id)

        let copyItem = NSMenuItem(title: "Copy", action: #selector(handleCopy), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let openItem = NSMenuItem(title: "Open", action: #selector(handleOpen), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let finderItem = NSMenuItem(title: "Show in Finder", action: #selector(handleFinder), keyEquivalent: "")
        finderItem.target = self
        menu.addItem(finderItem)

        let airDropItem = NSMenuItem(title: "Share via AirDrop", action: #selector(handleAirDrop), keyEquivalent: "")
        airDropItem.target = self
        menu.addItem(airDropItem)

        menu.addItem(.separator())

        let removeTitle = (isSelected && tray.selectedIDs.count > 1)
            ? "Remove \(tray.selectedIDs.count) Files"
            : "Remove from Tray"
        let removeItem = NSMenuItem(title: removeTitle, action: #selector(handleRemove), keyEquivalent: "")
        removeItem.target = self
        menu.addItem(removeItem)

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func handleCopy() {
        guard let item, let tray else { return }
        if !tray.selectedIDs.contains(item.id) {
            tray.handleClick(on: item, modifiers: [])
        }
        tray.copySelectedToPasteboard()
    }

    @objc private func handleOpen() {
        guard let item, let tray else { return }
        tray.openFile(item)
    }

    @objc private func handleFinder() {
        guard let item, let tray else { return }
        tray.openInFinder(item)
    }

    @objc private func handleAirDrop() {
        guard let item, let tray else { return }
        let urls = tray.selectedIDs.contains(item.id) ? tray.selectedItems.map(\.url) : [item.url]
        tray.shareViaAirDrop(urls)
    }

    @objc private func handleRemove() {
        guard let item, let tray else { return }
        if tray.selectedIDs.contains(item.id) && tray.selectedIDs.count > 1 {
            tray.removeSelected()
        } else {
            tray.remove(item)
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        [.copy, .move]
    }
}
