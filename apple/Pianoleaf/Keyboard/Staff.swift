import Foundation
import Observation

/// One note that sounded, kept so the staff can draw it scrolling past.
struct PlayedNote: Identifiable {
    let id: Int
    let midi: Int
    let start: TimeInterval
    var end: TimeInterval?
    /// Seconds per beat when the note was played; decides which note value is drawn.
    let beat: TimeInterval
    /// True when the song player played it rather than the person at the keys.
    let fromSong: Bool
    /// The word or syllable sung on this note, for songs with lyrics.
    var lyric: String?
}

/// The notes written on the staff, by the person and by the song player.
@Observable
final class Staff {
    /// Notes that ended this many seconds ago have scrolled off.
    private static let memory: TimeInterval = 25

    /// Oldest first.
    private(set) var notes: [PlayedNote] = []
    @ObservationIgnored private var nextID = 0

    private var now: TimeInterval { Date.timeIntervalSinceReferenceDate }

    /// Writes a note that has just begun, and returns its ID for `end(id:)`.
    @discardableResult
    func begin(_ midi: Int, beat: TimeInterval, fromSong: Bool, lyric: String? = nil) -> Int {
        let now = now
        notes.removeAll { ($0.end ?? now) < now - Self.memory }
        nextID += 1
        notes.append(
            PlayedNote(id: nextID, midi: midi, start: now, end: nil, beat: beat, fromSong: fromSong, lyric: lyric))
        return nextID
    }

    func end(id: Int) {
        if let index = notes.lastIndex(where: { $0.id == id }) { notes[index].end = now }
    }

    /// Ends the note the person is holding on a key.
    func endHeld(_ midi: Int) {
        if let index = notes.lastIndex(where: { $0.midi == midi && $0.end == nil && !$0.fromSong }) {
            notes[index].end = now
        }
    }
}
