import Foundation

/// A song the app can play: a Standard MIDI File, bundled or imported.
struct Song: Identifiable, Hashable {
    let id: String
    let title: String
    /// Composer and credit line, shown under the title.
    let detail: String
    let url: URL
    /// Stretches of the file to play faster or slower than it is written; empty plays it as written.
    var sections: [SongSection] = []
    /// Quarter notes a minute at the start, once `sections` are applied; nil when not known yet.
    var tempo: Int? = nil
    /// Instruments for parts whose file names the wrong one, by part name in lower case.
    var instruments: [String: String] = [:]
}

/// From `from` seconds into the file (as written) until the next section, play at `speed` times the written tempo.
struct SongSection: Hashable, Decodable {
    let from: Double
    let speed: Double
}

struct TempoMark {
    /// Seconds from the start of the song.
    let time: Double
    /// Quarter notes a minute from here on.
    let qpm: Double
}

struct SongNote {
    /// The word or syllable sung on this note, when the file has lyrics.
    var lyric: String? = nil
    let midi: Int
    /// Seconds from the start of the song.
    let start: Double
    let duration: Double
    /// 0...1
    let velocity: Float
    /// Which of the song's parts plays this note: an index into `ParsedSong.parts`.
    var part = 0
    /// For a note that follows straight on from another in the same part, with no gap and nothing else sounding in that
    /// part: the pitch of that earlier note. A string or wind player joins such notes in one bow or one breath.
    var glideFrom: Int? = nil
}

/// One instrument's line in a song: a track and channel of the MIDI file.
struct SongPart {
    /// The track's name in the file, or "Part 1", "Part 2", ...
    let name: String
    /// The General MIDI instrument number (0...127) the file asks for, if it names one.
    let program: Int?
}

struct ParsedSong {
    let notes: [SongNote]
    let duration: Double
    /// Seconds per quarter note at the start of the song.
    let beat: Double
    /// Every tempo in the song, in order; the first is at time 0.
    let tempos: [TempoMark]
    /// The instruments' lines, in the order they first play.
    var parts: [SongPart] = []

    /// Quarter notes a minute at `time` seconds into the song.
    func tempo(at time: Double) -> Double {
        tempos.last(where: { $0.time <= time })?.qpm ?? tempos.first?.qpm ?? 120
    }

    /// The song with stretches of it played faster or slower.
    func retimed(_ sections: [SongSection]) -> ParsedSong {
        let sections = sections.filter { $0.speed > 0 }.sorted { $0.from < $1.from }
        guard let opening = sections.first else { return self }

        func speed(at time: Double) -> Double {
            sections.last(where: { $0.from <= time })?.speed ?? opening.speed
        }
        /// Where a moment of the written song falls once each section runs at its own speed.
        func warp(_ time: Double) -> Double {
            var result = 0.0
            var cursor = 0.0
            var current = opening.speed
            for section in sections where section.from > 0 {
                if section.from >= time { break }
                result += (section.from - cursor) / current
                cursor = section.from
                current = section.speed
            }
            return result + (time - cursor) / current
        }

        let newNotes = notes.map { note -> SongNote in
            let start = warp(note.start)
            return SongNote(
                lyric: note.lyric, midi: note.midi, start: start,
                duration: max(0.05, warp(note.start + note.duration) - start),
                velocity: note.velocity, part: note.part, glideFrom: note.glideFrom)
        }
        // A new tempo applies wherever the file changes tempo or a section begins.
        var moments = Set(tempos.map { $0.time })
        moments.insert(0)
        for section in sections { moments.insert(max(0, section.from)) }
        let newTempos = moments.sorted().map { TempoMark(time: warp($0), qpm: tempo(at: $0) * speed(at: $0)) }
        return ParsedSong(
            notes: newNotes, duration: warp(duration), beat: beat / speed(at: 0), tempos: newTempos,
            parts: parts)
    }
}
