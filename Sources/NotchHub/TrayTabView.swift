import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TrayOutline: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 30, style: .continuous)
            .stroke(Color(white: 0.095), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, dash: [6, 12]))
    }
}

struct TrayTabView: View {
    let tray: FileTrayManager
    let accent: Color
    @Binding var isDraggingOver: Bool
    @Binding var isDraggingOut: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if tray.items.isEmpty {
                emptyDropZone
            } else {
                populatedTray
            }

            if let status = tray.statusMessage {
                Text(status)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color(white: 0.16).opacity(0.95))
                            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.75))
                    )
                    .padding(10)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else if !tray.selectedIDs.isEmpty {
                HStack(spacing: 6) {
                    Text("\(tray.selectedIDs.count) selected")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.leading, 4)

                    Button {
                        tray.copySelectedToPasteboard()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("Copy (⌘C)")

                    Button {
                        tray.shareViaAirDrop(tray.selectedItems.map(\.url))
                    } label: {
                        Image(systemName: "airplayaudio")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(accent.opacity(0.75)))
                    }
                    .buttonStyle(.plain)
                    .help("AirDrop selected")

                    Button {
                        tray.removeSelected()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .help("Remove (⌫)")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color(white: 0.14).opacity(0.95))
                        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 0.75))
                )
                .padding(8)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(.easeOut(duration: 0.16), value: tray.statusMessage)
        .animation(.easeOut(duration: 0.16), value: tray.selectedIDs.isEmpty)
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
        .background(TrayOutline())
    }

    private var populatedTray: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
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
                .padding(.horizontal, 10)
                .padding(.top, 18)
            }
            .onChange(of: tray.items.first?.id) { _, newFirstID in
                if let newFirstID {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(newFirstID, anchor: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture {
            tray.clearSelection()
        }
        .background(TrayOutline())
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
                .padding(1)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? accent.opacity(0.28) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? accent : Color.clear, lineWidth: 1.5)
                )

                Text(item.name)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isSelected ? accent : Color.clear)
                    )
                    .frame(width: 64)
            }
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
