enum Instrument: String, CaseIterable, Identifiable {
    case grand, harpsichord, churchOrgan = "churchorgan", orchestra, violin
    case flute, oboe, clarinet, bassoon, trumpet, horn, trombone, tuba, harp
    // 1980s synthesisers, made by tools/make_synths.py.
    case fmPiano = "fmpiano", synthBrass = "synthbrass", synthPad = "synthpad", synthLead = "synthlead"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .grand: return "Grand Piano"
        case .churchOrgan: return "Church Organ"
        case .harpsichord: return "Harpsichord"
        case .orchestra: return "String Orchestra"
        case .violin: return "Solo Violin"
        case .flute: return "Flute"
        case .oboe: return "Oboe"
        case .clarinet: return "Clarinet"
        case .bassoon: return "Bassoon"
        case .trumpet: return "Trumpet"
        case .horn: return "French Horn"
        case .trombone: return "Trombone"
        case .tuba: return "Tuba"
        case .harp: return "Harp"
        case .fmPiano: return "FM Electric Piano"
        case .synthBrass: return "Synth Brass"
        case .synthPad: return "Synth Pad"
        case .synthLead: return "Synth Lead"
        }
    }

    /// The headings instruments are listed under, in order.
    static let families = ["Keyboards and harp", "Strings", "Woodwind", "Brass", "1980s synthesisers"]

    var family: String {
        switch self {
        case .grand, .harpsichord, .churchOrgan, .harp: return "Keyboards and harp"
        case .orchestra, .violin: return "Strings"
        case .flute, .oboe, .clarinet, .bassoon: return "Woodwind"
        case .trumpet, .horn, .trombone, .tuba: return "Brass"
        case .fmPiano, .synthBrass, .synthPad, .synthLead: return "1980s synthesisers"
        }
    }

    /// Bowed strings recorded for this app's orchestra.
    var isBowed: Bool { self == .orchestra || self == .violin }

    /// Where the instrument sits across the stage, from -1 (left) to 1 (right), as an orchestra is seated: violins on
    /// the left, cellos and low brass on the right. Nil for instruments that are spread by pitch, like a piano's
    /// strings.
    func stagePosition(for midi: Int) -> Float? {
        switch self {
        case .orchestra: return midi >= 67 ? -0.35 : (midi >= 55 ? 0.1 : 0.35)
        case .violin: return -0.15
        case .harp: return -0.4
        case .flute: return -0.1
        case .oboe: return 0.1
        case .clarinet: return -0.2
        case .bassoon: return 0.2
        case .horn: return -0.3
        case .trumpet: return 0.25
        case .trombone: return 0.35
        case .tuba: return 0.4
        default: return nil
        }
    }

    /// Solo woodwind and brass: one player holding a note.
    var isWind: Bool {
        switch self {
        case .flute, .oboe, .clarinet, .bassoon, .trumpet, .horn, .trombone, .tuba: return true
        default: return false
        }
    }

    /// The instrument that stands in for a General MIDI instrument number (0...127), which is how a MIDI file says what
    /// each part should be played on.
    static func forProgram(_ program: Int) -> Instrument {
        switch program {
        case 0...3: return .grand
        case 4, 5: return .fmPiano
        case 6, 7: return .harpsichord
        case 8...15: return .harp  // bells, vibraphone, marimba
        case 16...23: return .churchOrgan
        case 24...39: return .harp  // guitars and plucked basses
        case 40: return .violin
        case 41...44: return .orchestra  // viola, cello, double bass, tremolo strings
        case 45, 46: return .harp  // pizzicato strings, harp
        case 47...49: return .orchestra  // timpani, string ensembles
        case 50...55: return .synthPad  // synth strings, choirs
        case 56, 59, 61: return .trumpet
        case 57: return .trombone
        case 58: return .tuba
        case 60: return .horn
        case 62, 63: return .synthBrass
        case 64...67, 71: return .clarinet  // saxophones, clarinet
        case 68, 69: return .oboe
        case 70: return .bassoon
        case 72...79: return .flute
        case 80...87: return .synthLead
        case 88...103: return .synthPad
        default: return .grand
        }
    }

    var isOrgan: Bool { self == .churchOrgan }
    /// Recordings of a real acoustic instrument. Their tone is left exactly as recorded.
    var isAcoustic: Bool {
        switch self {
        case .grand, .harpsichord, .churchOrgan, .orchestra, .violin, .harp: return true
        default: return isWind
        }
    }
    /// Organs and harpsichords sound the same however hard a key is struck.
    var ignoresTouch: Bool { isOrgan || self == .harpsichord }
    /// True for instruments whose notes last for as long as the key is held.
    var sustains: Bool { isOrgan || isEnsemble }
    /// Many players bowing together, or detuned synth oscillators drifting against each other: no two moments of the
    /// sound line up exactly.
    var isEnsemble: Bool {
        switch self {
        case .orchestra, .violin, .churchOrgan, .synthBrass, .synthPad, .synthLead: return true
        default: return isWind
        }
    }
}
