import Testing

@testable import Pianoleaf

struct MusicTheoryTests {
    @Test func theKeyboardHas61Keys() {
        #expect(MusicTheory.whiteKeys.count == 36)
        #expect(MusicTheory.whiteKeys.first == MusicTheory.lowestKey)
        #expect(MusicTheory.whiteKeys.last == MusicTheory.highestKey)
    }

    @Test func namesNotes() {
        #expect(MusicTheory.name(60) == "C4")
        #expect(MusicTheory.name(61) == "C♯4")
        #expect(MusicTheory.isBlack(61))
        #expect(MusicTheory.staffStep(60) == 28)
        #expect(MusicTheory.staffStep(61) == 28)
    }

    @Test func choosesNoteValuesByLength() {
        #expect(NoteValue(beats: 0.5) == .eighth)
        #expect(NoteValue(beats: 1) == .quarter)
        #expect(NoteValue(beats: 2).isHollow)
        #expect(!NoteValue(beats: 4).hasStem)
    }
}
