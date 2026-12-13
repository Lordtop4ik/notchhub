import Testing
@testable import NotchHub

@Test func vinylExchangeClearsArmBeforeChangingCover() {
    let playing = VinylChange(elapsed: 0)
    #expect(playing.lift == 0 && playing.offset == 0 && !playing.incoming)
    let leaving = VinylChange(elapsed: 0.6)
    #expect(leaving.lift == 1 && leaving.offset > 0 && !leaving.incoming)
    let swap = VinylChange(elapsed: 0.84)
    #expect(swap.incoming && swap.offset == -1 && swap.lift == 1)
    let arriving = VinylChange(elapsed: 1.1)
    #expect(arriving.incoming && arriving.offset < 0 && arriving.lift == 1)
    let settled = VinylChange(elapsed: 1.7)
    #expect(settled.incoming && settled.offset == 0 && settled.lift == 0)
}

@Test func vinylPreviousMirrorsNextAndRapidSkipsKeepOutgoingDirection() {
    for time in [0.6, 1.1] {
        let forward = VinylChange(elapsed: time)
        let backward = VinylChange(elapsed: time, direction: .backward)
        #expect(backward.offset == -forward.offset)
        #expect(backward.lift == forward.lift)
    }
    #expect(VinylChange(elapsed: 0.6, incomingDirection: .backward).offset > 0)
    #expect(VinylChange(elapsed: 1.1, incomingDirection: .backward).offset > 0)
}

@Test func vinylPreviousDoesNotReverseLaterAutomaticChanges() {
    let skip = VinylSkip(direction: .backward, fromTrack: "A")
    #expect(skip.direction(leaving: "A", at: skip.issued) == .backward)
    #expect(skip.direction(leaving: "B", at: skip.issued) == .forward)
    #expect(skip.direction(leaving: "A", at: skip.issued.addingTimeInterval(6)) == .forward)
}
