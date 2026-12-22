import Foundation
import Testing
@testable import NotchHub

@MainActor
struct DropTests {
    @Test func airDropSurvivesMouseUpBeforeAppKitDrop() {
        let state = NotchState()
        state.updateDropTarget(.airdrop, dualZone: true)
        let destination = DropDestination(dualZone: state.isDropPopupActive)
        state.closeDropPopup()
        #expect(destination.zone(at: 480, midpoint: 320) == .airdrop)
        #expect(destination.zone(at: 160, midpoint: 320) == .tray)
        #expect(DropDestination().zone(at: 480, midpoint: 320) == .tray)
    }

    @Test func singleFeedbackAcrossDragAndDrop() {
        let state = NotchState()
        var pulses = 0
        state.onExpand = { pulses += 1 }
        state.onDragFeedback = state.onExpand
        state.updateDropTarget(.tray, dualZone: true)
        state.updateDropTarget(.tray, dualZone: true)
        #expect(state.isDropPopupActive && state.hoveredDropZone == .tray)
        state.updateDropTarget(.airdrop, dualZone: true)
        #expect(state.hoveredDropZone == .airdrop)
        state.updateDropTarget(.tray, dualZone: true)
        state.closeDropPopup()
        state.updateDropTarget(.tray, dualZone: true)
        state.closeDropPopup()
        state.finishDrag()
        state.revealTrayForDrop()
        #expect(pulses == 1)
        state.updateDropTarget(.tray, dualZone: false)
        state.finishDrag()
        #expect(pulses == 2)
        state.collapseImmediately()
        state.updateDropTarget(.tray, dualZone: false)
        #expect(state.isExpanded && pulses == 3)
        state.finishDrag()
        state.isDraggingOut = true
        state.updateDropTarget(.tray, dualZone: true)
        #expect(!state.isDraggingOver && pulses == 4)
    }

    @Test func imageForAirDropDoesNotEnterTray() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tray = FileTrayManager(defaults: defaults, storageDirectory: dir)
        let original = tray.items
        let data = Data([1, 2, 3])
        let url = try #require(tray.saveImageData(data, addToTray: false))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(tray.items == original)
        #expect(url.deletingLastPathComponent().path != tray.dropStorageDirectory.path)
        #expect(try Data(contentsOf: url) == data)
    }
}
