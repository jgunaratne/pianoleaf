import Foundation

/// Helpers for MIDI note numbers (60 = middle C, C4).
enum MusicTheory {
    static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    private static let letter = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6]
    private static let black = [false, true, false, true, false, false, true, false, true, false, true, false]

    /// The keyboard is a 61-key practice keyboard: C2 to C7.
    static let lowestKey = 36
    static let highestKey = 96
    /// Every white key on the keyboard, lowest first (36 of them).
    static let whiteKeys: [Int] = (36...96).filter { !MusicTheory.isBlack($0) }

    static func pitchClass(_ midi: Int) -> Int { ((midi % 12) + 12) % 12 }
    static func isBlack(_ midi: Int) -> Bool { black[pitchClass(midi)] }
    static func octave(_ midi: Int) -> Int { Int((Double(midi) / 12).rounded(.down)) - 1 }
    static func name(_ midi: Int) -> String { "\(names[pitchClass(midi)])\(octave(midi))" }

    /// Position on the staff counted in diatonic steps (lines and spaces). Middle C is 28; the treble staff lines are
    /// 30...38, the bass staff lines 18...26. Black keys are written as sharps, so they share the step of the white key
    /// below.
    static func staffStep(_ midi: Int) -> Int { octave(midi) * 7 + letter[pitchClass(midi)] }
}

/// The written length of a note, chosen from how long it sounded.
enum NoteValue {
    case sixteenth, eighth, quarter, half, whole

    init(beats: Double) {
        switch beats {
        case ..<0.3: self = .sixteenth
        case ..<0.7: self = .eighth
        case ..<1.4: self = .quarter
        case ..<2.8: self = .half
        default: self = .whole
        }
    }

    var isHollow: Bool { self == .half || self == .whole }
    var hasStem: Bool { self != .whole }
}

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
    var lyric: String? = nil
}
