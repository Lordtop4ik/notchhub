import Foundation
import Testing
@testable import NotchHub

@MainActor
struct DropTests {
    @Test func airDropSurvivesMouseUpBeforeAppKitDrop() {
        let state = NotchState()
        state.openDropPopup()
        let destination = DropDestination(dualZone: state.isDropPopupActive)
        state.closeDropPopup()
        #expect(destination.zone(at: 480, midpoint: 320) == .airdrop)
        #expect(destination.zone(at: 160, midpoint: 320) == .tray)
        #expect(DropDestination().zone(at: 480, midpoint: 320) == .tray)
    }

    @Test func imageForAirDropDoesNotEnterTray() throws {
        let tray = FileTrayManager()
        let original = tray.items
        let data = Data([1, 2, 3])
        let url = try #require(tray.saveImageData(data, addToTray: false))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(tray.items == original)
        #expect(url.deletingLastPathComponent().path != tray.dropStorageDirectory.path)
        #expect(try Data(contentsOf: url) == data)
    }
}
