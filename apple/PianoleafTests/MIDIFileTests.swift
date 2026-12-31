import Foundation
import Testing

@testable import Pianoleaf

struct MIDIFileTests {
    private struct Entry: Decodable {
        let file: String
        var sections: [SongSection]?
    }

    private static let songs = Bundle.main.resourceURL!.appendingPathComponent("Songs")

    private func load(_ file: String) throws -> ParsedSong {
        try MIDIFile.load(Self.songs.appendingPathComponent(file))
    }

    /// A format 0 file at 96 ticks a quarter note, holding one track of these events.
    private func file(_ events: [UInt8]) -> Data {
        let track = events + [0, 0xFF, 0x2F, 0]
        return Data(
            Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 0, 96] + Array("MTrk".utf8) + [0, 0, 0, UInt8(track.count)]
                + track)
    }

    @Test func everyIncludedSongPlays() throws {
        let entries = try JSONDecoder().decode(
            [Entry].self, from: Data(contentsOf: Self.songs.appendingPathComponent("songs.json")))
        #expect(entries.count == 42)
        for entry in entries {
            let song = try load(entry.file).retimed(entry.sections ?? [])
            #expect(song.notes.count > 20, "\(entry.file)")
            #expect(song.notes.allSatisfy { $0.duration > 0 && $0.velocity > 0 && $0.velocity <= 1 }, "\(entry.file)")
            #expect(song.notes.allSatisfy { song.parts.indices.contains($0.part) }, "\(entry.file)")
            #expect(zip(song.notes, song.notes.dropFirst()).allSatisfy { $0.start <= $1.start }, "\(entry.file)")
        }
    }

    @Test func readsNotesAndTiming() throws {
        // C4 for a quarter note, then E4 for a half note, at 120 beats a minute.
        let song = try MIDIFile.parse(
            file([0, 0x90, 60, 100, 96, 0x80, 60, 0, 0, 0x90, 64, 50, 0x81, 0x40, 0x80, 64, 0]))
        #expect(song.notes.map(\.midi) == [60, 64])
        #expect(song.notes.map(\.start) == [0, 0.5])
        #expect(song.notes.map(\.duration) == [0.5, 1])
        #expect(song.beat == 0.5)
    }

    @Test func pedalHoldsNotes() throws {
        // The key is let go after a quarter note, but the pedal stays down for another.
        let song = try MIDIFile.parse(file([0, 0xB0, 64, 127, 0, 0x90, 60, 100, 96, 0x80, 60, 0, 96, 0xB0, 64, 0]))
        #expect(song.notes.map(\.duration) == [1])
    }

    @Test func rejectsFilesItCannotPlay() {
        #expect(throws: MIDIFile.Failure.notMIDI) { try MIDIFile.parse(Data([1, 2, 3])) }
        #expect(throws: MIDIFile.Failure.noNotes) { try MIDIFile.parse(file([])) }
    }

    @Test func findsWordsInSongsThatHaveThem() throws {
        #expect(try load("happy_birthday.mid").notes.compactMap(\.lyric).count > 10)
        #expect(try load("fur_elise.mid").notes.compactMap(\.lyric).isEmpty)
    }

    @Test func retimingChangesSpeedFromThatSecond() throws {
        let song = try load("fur_elise.mid")
        let faster = song.retimed([SongSection(from: 0, speed: 1), SongSection(from: 10, speed: 2)])
        #expect(abs(faster.duration - (10 + (song.duration - 10) / 2)) < 0.001)
        #expect(faster.tempo(at: 11) == 2 * song.tempo(at: 12))
    }
}
