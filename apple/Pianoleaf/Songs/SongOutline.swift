/// A song reduced to what the overview draws: where each note starts and ends, as fractions of the song's length, and
/// its pitch.
struct SongOutline {
    struct Mark {
        let start: Double
        let end: Double
        let midi: Int
    }
    let marks: [Mark]
    let lowest: Int
    let highest: Int
    /// Seconds.
    let duration: Double

    init(_ song: ParsedSong) {
        let length = max(0.001, song.duration)
        marks = song.notes.map { Mark(start: $0.start / length, end: ($0.start + $0.duration) / length, midi: $0.midi) }
        lowest = song.notes.map { $0.midi }.min() ?? 60
        highest = song.notes.map { $0.midi }.max() ?? 72
        duration = song.duration
    }
}
