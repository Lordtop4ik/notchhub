import Testing
@testable import NotchHub

@Test func systemTransportRequiresKnownOwner() {
    #expect(PlaybackFocus.canSendSystemCommand(to: "player", client: "player", parent: nil))
    #expect(!PlaybackFocus.canSendSystemCommand(to: "player", client: nil, parent: nil))
    #expect(!PlaybackFocus.canSendSystemCommand(to: "player", client: "other", parent: nil))
    #expect(!PlaybackFocus.canSendSystemCommand(to: "", client: "", parent: nil))
}

@Test func webKitSessionBelongsToHost() {
    let helper = "com.apple.WebKit.GPU"
    #expect(PlaybackFocus.canSendSystemCommand(to: "browser", client: helper, parent: "browser"))
    #expect(!PlaybackFocus.canSendSystemCommand(to: "player", client: helper, parent: "browser"))
    #expect(!PlaybackFocus.canSendSystemCommand(to: helper, client: helper, parent: "browser"))
}

@Test func hardwareTrackKeysUsePlayerCommands() {
    typealias Command = MediaRemoteBridge.Command
    #expect(Command(mediaKey: 16) == .togglePlayPause)
    for key in [17, 19] { #expect(Command(mediaKey: key) == .next) }
    for key in [18, 20] { #expect(Command(mediaKey: key) == .previous) }
    #expect(Command(mediaKey: 0) == nil)
}
