import Foundation

/// The kind of piece to write. Each has its own metre, tempo, instruments and accompaniment.
enum MusicStyle: String, CaseIterable, Identifiable {
    case ballad, minuet, synthPop, lullaby, march

    var id: String { rawValue }
    var title: String {
        switch self {
        case .ballad: return "Pop ballad"
        case .minuet: return "Minuet"
        case .synthPop: return "Synth-pop"
        case .lullaby: return "Lullaby"
        case .march: return "March"
        }
    }
}

/// The feeling of the piece: it sets major or minor, how fast and how loud.
enum MusicMood: String, CaseIterable, Identifiable {
    case happy, calm, sad, dramatic

    var id: String { rawValue }
    var title: String {
        switch self {
        case .happy: return "Happy"
        case .calm: return "Calm"
        case .sad: return "Sad"
        case .dramatic: return "Dramatic"
        }
    }
}

/// Writes a new piece of music by rule, as a Standard MIDI File with one track per instrument.
///
/// It follows the way a simple tune is put together rather than using a trained model:
/// - a template for the whole piece: key, metre, tempo and a chord for every bar;
/// - a short motif (a rhythm and a shape) that is repeated, moved to fit each chord and turned upside down, so the tune
///   hangs together;
/// - phrases that end in cadences: a question that stops on an unfinished note, then an answer that comes home to the
///   key note;
/// - a form of four eight-bar sections, A A B A: a tune, the tune again, a contrasting middle, and the tune once more;
/// - an accompaniment written from the same chords for the style's other instruments.
enum MusicGenerator {
    struct Piece {
        let title: String
        let midi: Data
    }

    static func generate(style: MusicStyle, mood: MusicMood) -> Piece {
        let composer = Composer(style: style, mood: mood)
        let parts = composer.compose()
        return Piece(
            title: composer.title,
            midi: midiFile(parts: parts, tempo: composer.tempo, beats: composer.beats))
    }

    // MARK: Writing the MIDI file

    private static func midiFile(parts: [GeneratedPart], tempo: Double, beats: Int) -> Data {
        let division = 480

        func bigEndian(_ value: Int, bytes count: Int) -> [UInt8] {
            (0..<count).reversed().map { UInt8((value >> ($0 * 8)) & 0xFF) }
        }
        /// A MIDI variable-length quantity: 7 bits per byte, high bit set on all but the last.
        func variable(_ value: Int) -> [UInt8] {
            var bytes = [UInt8(value & 0x7F)]
            var rest = value >> 7
            while rest > 0 {
                bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
                rest >>= 7
            }
            return bytes
        }
        func chunk(_ tag: String, _ body: [UInt8]) -> [UInt8] {
            Array(tag.utf8) + bigEndian(body.count, bytes: 4) + body
        }
        /// `order` sorts events at the same tick: note-offs (0) before everything else (1).
        func track(_ events: [(tick: Int, order: Int, bytes: [UInt8])]) -> [UInt8] {
            var body: [UInt8] = []
            var last = 0
            for event in events.sorted(by: { ($0.tick, $0.order) < ($1.tick, $1.order) }) {
                body += variable(event.tick - last) + event.bytes
                last = event.tick
            }
            body += [0x00, 0xFF, 0x2F, 0x00]
            return chunk("MTrk", body)
        }

        var file = chunk(
            "MThd",
            bigEndian(1, bytes: 2) + bigEndian(parts.count + 1, bytes: 2)
                + bigEndian(division, bytes: 2))
        // The first track holds the tempo and the time signature (beats in a bar, over 4).
        let microseconds = Int((60_000_000 / tempo).rounded())
        file += track([
            (0, 1, [0xFF, 0x51, 0x03] + bigEndian(microseconds, bytes: 3)),
            (0, 1, [0xFF, 0x58, 0x04, UInt8(beats), 2, 24, 8]),
        ])

        for (index, part) in parts.enumerated() {
            // Channel 10 (number 9) is reserved for drums.
            let channel = UInt8(index < 9 ? index : index + 1) & 0x0F
            let name = Array(part.name.utf8.prefix(100))
            var events: [(tick: Int, order: Int, bytes: [UInt8])] = [
                (0, 1, [0xFF, 0x03] + variable(name.count) + name),
                (0, 1, [0xC0 | channel, UInt8(part.program)]),
            ]
            for note in part.notes {
                let on = Int((note.start * Double(division)).rounded())
                let off = max(on + 1, Int(((note.start + note.length) * Double(division)).rounded()))
                let pitch = UInt8(min(127, max(0, note.midi)))
                events.append((on, 1, [0x90 | channel, pitch, UInt8(min(127, max(1, note.velocity)))]))
                events.append((off, 0, [0x80 | channel, pitch, 0]))
            }
            file += track(events)
        }
        return Data(file)
    }
}

/// One note of a generated piece. `start` and `length` are in beats.
private struct GeneratedNote {
    let start: Double
    let length: Double
    let midi: Int
    let velocity: Int
}

/// One instrument's line. `program` is its General MIDI instrument number.
private struct GeneratedPart {
    let name: String
    let program: Int
    var notes: [GeneratedNote] = []
}

/// A one-bar idea: a rhythm (note lengths in beats) and the steps between its notes.
private struct Motif {
    let rhythm: [Double]
    let deltas: [Int]
}

/// A melody note within a bar: beats from the start of the bar, length in beats, and its place in the scale counted in
/// steps from the key note (7 is the key note an octave up).
private struct Tone {
    let offset: Double
    let length: Double
    let step: Int
}

private final class Composer {
    let style: MusicStyle
    let mood: MusicMood
    let minor: Bool
    let scale: [Int]
    /// The key note the melody is built on, between G3 and F#4.
    let tonic: Int
    let beats: Int
    let tempo: Double
    let title: String
    private var random = SystemRandomNumberGenerator()
    /// The melody stays between the key note and a tenth above it.
    private let low = 0
    private let high = 9

    /// A chord for each bar of an eight-bar section, as scale degrees (0 is the key chord, 3 the chord on the fourth
    /// degree, 4 on the fifth, 5 on the sixth). The fourth bar asks a question; the A sections end at home and the B
    /// sections end on the fifth.
    private static let homeSections = [[0, 5, 3, 4, 0, 5, 4, 0], [0, 3, 0, 4, 0, 3, 4, 0], [0, 0, 3, 4, 5, 3, 4, 0]]
    private static let middleSections = [
        [3, 3, 0, 0, 3, 3, 4, 4], [5, 5, 3, 3, 3, 3, 4, 4], [3, 4, 5, 5, 3, 3, 4, 4],
    ]
    private static let rhythmsInFour: [[Double]] = [
        [1, 1, 1, 1], [1.5, 0.5, 1, 1], [1, 0.5, 0.5, 2], [0.5, 0.5, 1, 1, 1], [2, 1, 1], [1, 1, 2],
        [0.5, 0.5, 0.5, 0.5, 1, 1],
    ]
    private static let rhythmsInThree: [[Double]] = [
        [1, 1, 1], [2, 1], [1, 0.5, 0.5, 1], [1.5, 0.5, 1], [0.5, 0.5, 1, 1],
    ]

    init(style: MusicStyle, mood: MusicMood) {
        self.style = style
        self.mood = mood
        minor = mood == .sad || mood == .dramatic
        scale = minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]
        let keys: [(pitch: Int, name: String)] = [
            (0, "C"), (2, "D"), (3, "E flat"), (5, "F"), (7, "G"), (9, "A"), (10, "B flat"),
        ]
        let key = keys.randomElement() ?? keys[0]
        tonic = key.pitch >= 7 ? 48 + key.pitch : 60 + key.pitch

        let base: Double
        switch style {
        case .ballad: beats = 4; base = 76
        case .minuet: beats = 3; base = 108
        case .synthPop: beats = 4; base = 120
        case .lullaby: beats = 3; base = 84
        case .march: beats = 4; base = 112
        }
        let pace: Double
        switch mood {
        case .happy: pace = 1.08
        case .calm: pace = 0.92
        case .sad: pace = 0.86
        case .dramatic: pace = 1.1
        }
        tempo = (base * pace).rounded()
        title = "\(mood.title) \(style.title.lowercased()) in \(key.name) \(minor ? "minor" : "major")"
    }

    private func pick<T>(_ items: [T]) -> T {
        items[Int.random(in: 0..<items.count, using: &random)]
    }

    /// The MIDI note for a scale step above `base`. In a minor key the chord on the fifth degree is made major by
    /// raising the seventh note, as is usual.
    private func pitch(_ step: Int, chord: Int, above base: Int) -> Int {
        let octave = Int((Double(step) / 7).rounded(.down))
        let degree = step - octave * 7
        var semitones = scale[degree]
        if minor && chord == 4 && degree == 6 { semitones += 1 }
        return base + 12 * octave + semitones
    }

    private func isChordTone(_ step: Int, _ chord: Int) -> Bool {
        [0, 2, 4].contains(((step - chord) % 7 + 7) % 7)
    }

    private func nearestChordTone(to step: Int, chord: Int) -> Int {
        for distance in 0...4 {
            for candidate in [step + distance, step - distance]
            where candidate >= low && candidate <= high && isChordTone(candidate, chord) {
                return candidate
            }
        }
        return min(high, max(low, step))
    }

    // MARK: Melody

    private func motif() -> Motif {
        let rhythm = pick(beats == 3 ? Self.rhythmsInThree : Self.rhythmsInFour)
        let deltas = (1..<rhythm.count).map { _ in pick([-2, -1, -1, 1, 1, 2, 0]) }
        return Motif(rhythm: rhythm, deltas: deltas)
    }

    /// One bar of the motif, starting on the note of the bar's chord nearest to where the tune had got to.
    private func bar(_ motif: Motif, chord: Int, after previous: Int) -> [Tone] {
        var step = nearestChordTone(to: previous, chord: chord)
        var offset = 0.0
        var tones: [Tone] = []
        for (index, length) in motif.rhythm.enumerated() {
            if index > 0 {
                var next = step + motif.deltas[index - 1]
                // Turn back rather than leave the range.
                if next > high || next < low { next = step - motif.deltas[index - 1] }
                step = min(high, max(low, next))
            }
            tones.append(Tone(offset: offset, length: length, step: step))
            offset += length
        }
        return tones
    }

    /// The bar that ends a phrase: a step onto a long note. The long note is the key note when the phrase comes home,
    /// and otherwise a note of the bar's chord.
    private func cadence(chord: Int, after previous: Int, home: Bool) -> [Tone] {
        let target = home ? (previous >= 4 ? 7 : 0) : nearestChordTone(to: previous, chord: chord)
        let approach = min(high, max(low, target + (previous > target ? 1 : -1)))
        return [
            Tone(offset: 0, length: 1, step: approach),
            Tone(offset: 1, length: Double(beats) - 1.5, step: target),
        ]
    }

    /// Eight bars: a four-bar question and a four-bar answer that begins the same way.
    private func section(chords: [Int], motif: Motif, start: Int, endsAtHome: Bool) -> [[Tone]] {
        let upsideDown = Motif(rhythm: motif.rhythm, deltas: motif.deltas.map { -$0 })
        var bars: [[Tone]] = []
        for half in 0..<2 {
            var previous = start
            for index in 0..<3 {
                let tones = bar(index == 2 ? upsideDown : motif, chord: chords[half * 4 + index], after: previous)
                bars.append(tones)
                previous = tones.last?.step ?? previous
            }
            bars.append(cadence(chord: chords[half * 4 + 3], after: previous, home: half == 1 && endsAtHome))
        }
        return bars
    }

    // MARK: The whole piece

    func compose() -> [GeneratedPart] {
        let home = pick(Self.homeSections)
        let middle = pick(Self.middleSections)
        let chords = home + home + middle + home

        let tune = motif()
        var contrast = motif()
        for _ in 0..<4 where contrast.rhythm == tune.rhythm { contrast = motif() }
        let a = section(chords: home, motif: tune, start: pick([0, 2, 4]), endsAtHome: true)
        let b = section(chords: middle, motif: contrast, start: pick([4, 5, 7]), endsAtHome: false)
        var bars = a + a + b + a
        // The very last bar is one long key note.
        let lastBar = bars.count - 1
        bars[lastBar] = [Tone(offset: 0, length: Double(beats), step: bars[lastBar].last?.step ?? 0)]

        let loudness: Int
        switch mood {
        case .happy: loudness = 96
        case .calm: loudness = 84
        case .sad: loudness = 80
        case .dramatic: loudness = 104
        }

        var melody: GeneratedPart
        var harmony: GeneratedPart
        var bass: GeneratedPart?
        var pad: GeneratedPart?
        // The numbers are General MIDI instruments.
        switch style {
        case .ballad:
            melody = GeneratedPart(name: "Flute", program: 73)
            harmony = GeneratedPart(name: "Piano", program: 0)
            bass = GeneratedPart(name: "Cellos", program: 42)
            pad = GeneratedPart(name: "Strings", program: 48)
        case .minuet:
            melody = GeneratedPart(name: "Oboe", program: 68)
            harmony = GeneratedPart(name: "Harpsichord", program: 6)
            bass = GeneratedPart(name: "Cellos", program: 42)
        case .synthPop:
            melody = GeneratedPart(name: "Synth lead", program: 80)
            harmony = GeneratedPart(name: "Electric piano", program: 4)
            bass = GeneratedPart(name: "Synth bass", program: 62)
            pad = GeneratedPart(name: "Synth pad", program: 88)
        case .lullaby:
            melody = GeneratedPart(name: "Clarinet", program: 71)
            harmony = GeneratedPart(name: "Harp", program: 46)
        case .march:
            melody = GeneratedPart(name: "Trumpet", program: 56)
            harmony = GeneratedPart(name: "Horn", program: 60)
            bass = GeneratedPart(name: "Tuba", program: 58)
        }

        for (index, tones) in bars.enumerated() {
            let chord = chords[index]
            let barStart = Double(index * beats)
            for tone in tones {
                melody.notes.append(
                    GeneratedNote(
                        start: barStart + tone.offset, length: tone.length * 0.92,
                        midi: pitch(tone.step, chord: chord, above: tonic),
                        velocity: loudness + (tone.offset == 0 ? 8 : 0)))
            }

            // The chord's three notes in the octave below the melody, and its root in the bass.
            let middleTonic = tonic - 12
            let root = pitch(chord, chord: chord, above: middleTonic)
            let third = pitch(chord + 2, chord: chord, above: middleTonic)
            let fifth = pitch(chord + 4, chord: chord, above: middleTonic)
            var low = pitch(chord, chord: chord, above: tonic - 24)
            if low > tonic - 17 { low -= 12 }
            let soft = loudness - 34
            let whole = Double(beats)

            func add(_ part: inout GeneratedPart, _ beat: Double, _ length: Double, _ midi: Int, _ velocity: Int) {
                part.notes.append(GeneratedNote(start: barStart + beat, length: length, midi: midi, velocity: velocity))
            }

            if index == lastBar {
                // End on one held chord.
                for note in [root, third, fifth] { add(&harmony, 0, whole, note, soft) }
                if bass != nil { add(&bass!, 0, whole, low, soft + 12) }
                continue
            }
            switch style {
            case .ballad:
                // Broken chords in eighth notes over a held bass and soft strings.
                let pattern = [root, fifth, third + 12, fifth]
                for eighth in 0..<8 { add(&harmony, Double(eighth) * 0.5, 0.6, pattern[eighth % 4], soft) }
                add(&bass!, 0, whole * 0.97, low, soft + 10)
                add(&pad!, 0, whole * 0.97, third, soft - 12)
                add(&pad!, 0, whole * 0.97, fifth, soft - 12)
            case .minuet:
                // Bass on the first beat, the chord on the second and third.
                add(&bass!, 0, whole * 0.93, low, soft + 12)
                for beat in [1.0, 2.0] {
                    add(&harmony, beat, 0.8, third, soft + 6)
                    add(&harmony, beat, 0.8, fifth, soft + 6)
                }
            case .synthPop:
                // A driving eighth-note bass with octave jumps, a held pad and a rippling chord.
                let jumps = [0, 0, 12, 0, 0, 0, 12, 0]
                let ripple = [root + 12, third + 12, fifth + 12, third + 12]
                for eighth in 0..<8 {
                    add(&bass!, Double(eighth) * 0.5, 0.4, low + jumps[eighth], soft + 22)
                    add(&harmony, Double(eighth) * 0.5, 0.45, ripple[eighth % 4], soft)
                }
                for note in [root, third, fifth] { add(&pad!, 0, whole * 0.97, note, soft - 10) }
            case .lullaby:
                // A rising and falling harp figure in eighth notes, left to ring.
                let figure = [low + 12, fifth, root + 12, third + 12, fifth + 12, third + 12]
                for eighth in 0..<6 { add(&harmony, Double(eighth) * 0.5, 1.2, figure[eighth], soft + 4) }
            case .march:
                // Tuba on beats one and three, horns answering on two and four.
                add(&bass!, 0, 0.8, low, soft + 20)
                add(
                    &bass!, 2, 0.8,
                    low + (fifth - root) - 12 >= tonic - 31 ? low + (fifth - root) - 12 : low + (fifth - root),
                    soft + 16)
                for beat in [1.0, 3.0] {
                    add(&harmony, beat, 0.5, third, soft + 8)
                    add(&harmony, beat, 0.5, fifth, soft + 8)
                }
            }
        }
        return [melody, harmony, bass, pad].compactMap { $0 }.filter { !$0.notes.isEmpty }
    }
}
