import Testing
@testable import NotchHub

@Test func coverFlipsOncePerResolvedTrack() {
    var sequence = CoverSequence()
    sequence.accept("Artist First")
    for _ in 0..<20 { sequence.accept("  artist   FIRST  ") }
    #expect(sequence.token == 0)
    sequence.accept("Artist Second")
    sequence.accept("")
    sequence.accept("Artist Second")
    #expect(sequence.token == 1)
    sequence.accept("Artist First")
    #expect(sequence.token == 2)
}
