/// One bar of sixteenth notes per part. `x` is a full hit, `o` a soft one, `.` a rest. In `bass`, `r` plays the chord
/// root, `f` the fifth above it and `o` the octave.
struct BeatStyle: Identifiable, Hashable {
    let id: String
    let title: String
    let kick: String
    let snare: String
    let hat: String
    let open: String
    let bass: String
    /// How late the off-beat sixteenths land, as a fraction of a sixteenth (0 = straight).
    let swing: Double

    static let all: [BeatStyle] = [
        BeatStyle(
            id: "rock", title: "Rock",
            kick: "x.......x.x.....", snare: "....x.......x...",
            hat: "x.x.x.x.x.x.x.x.", open: "................",
            bass: "r...r...r.r.f...", swing: 0),
        BeatStyle(
            id: "pop", title: "Pop",
            kick: "x.....x.x.......", snare: "....x.......x...",
            hat: "x.x.x.x.x.x.x.x.", open: "..............x.",
            bass: "r.....r.r...f...", swing: 0),
        BeatStyle(
            id: "hiphop", title: "Hip-Hop",
            kick: "x.....x...x.....", snare: "....x.......x...",
            hat: "x.xox.x.x.xox.x.", open: "................",
            bass: "r.....r...o.....", swing: 0.25),
        BeatStyle(
            id: "funk", title: "Funk",
            kick: "x..x..x...x..x..", snare: "....x..o.o..x...",
            hat: "xoxoxoxoxoxoxoxo", open: "................",
            bass: "r..r..o.r..f.r..", swing: 0.1),
        BeatStyle(
            id: "bossa", title: "Bossa Nova",
            kick: "x..xx..xx..xx..x", snare: "o..o..o...o..o..",
            hat: "oooooooooooooooo", open: "................",
            bass: "r.....f.r.....f.", swing: 0),
    ]
}

/// The chord the bass follows in each bar, in semitones above the key note.
struct Progression: Identifiable, Hashable {
    let id: String
    let title: String
    let roots: [Int]

    static let all: [Progression] = [
        Progression(id: "pop", title: "I – V – vi – IV", roots: [0, 7, 9, 5]),
        Progression(id: "blues", title: "I – IV – V – IV", roots: [0, 5, 7, 5]),
        Progression(id: "jazz", title: "ii – V – I – I", roots: [2, 7, 0, 0]),
        Progression(id: "one", title: "Stay on I", roots: [0]),
    ]
}
