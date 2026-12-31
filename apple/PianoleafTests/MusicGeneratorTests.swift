import Testing

@testable import Pianoleaf

struct MusicGeneratorTests {
    @Test(arguments: MusicStyle.allCases, MusicMood.allCases)
    func writesAPlayablePiece(style: MusicStyle, mood: MusicMood) throws {
        let piece = MusicGenerator.generate(style: style, mood: mood)
        #expect(!piece.title.isEmpty)
        let song = try MIDIFile.parse(piece.midi)
        #expect(song.notes.count > 40)
        #expect(song.parts.count >= 2)
        #expect(song.duration > 20)
    }
}
