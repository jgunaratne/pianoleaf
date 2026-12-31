import AVFoundation

/// The room the keyboard is heard in.
enum Reverb: String, CaseIterable, Identifiable {
    case off, room, hall, cathedral

    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "No reverb"
        case .room: return "Room"
        case .hall: return "Concert hall"
        case .cathedral: return "Cathedral"
        }
    }

    var preset: AVAudioUnitReverbPreset {
        switch self {
        case .off, .room: return .mediumRoom
        case .hall: return .largeHall
        case .cathedral: return .cathedral
        }
    }

    /// How much of the sound is reverberation, 0...100.
    var mix: Float {
        switch self {
        case .off: return 0
        case .room: return 28
        case .hall: return 40
        case .cathedral: return 55
        }
    }
}
