import Foundation
import Observation

/// Drums and bass to play along with.
@Observable
final class Beat {
    var isOn = false {
        didSet {
            if isOn {
                engine.start()
            } else {
                engine.stop()
                pulse = nil
            }
        }
    }
    var bpm = 100.0 { didSet { apply() } }
    var styleID = BeatStyle.all[0].id { didSet { apply() } }
    var progressionID = Progression.all[0].id { didSet { apply() } }
    /// The key the bass plays in, as semitones above C. The voice is tuned to it too.
    var key = 0 {
        didSet {
            apply()
            onKeyChange()
        }
    }
    var hasDrums = true { didSet { apply() } }
    var hasBass = true { didSet { apply() } }
    var volume = 0.7 { didSet { audio.beatVolume = Float(volume) } }
    /// The beat of the bar being played, 0...3; nil when stopped.
    private(set) var pulse: Int?

    @ObservationIgnored var onKeyChange: () -> Void = {}

    private let audio: AudioEngine
    private let engine: BeatEngine

    init(audio: AudioEngine) {
        self.audio = audio
        engine = BeatEngine(audio: audio)
        engine.onBeat = { [weak self] beat in
            guard let self, isOn else { return }
            pulse = beat
        }
    }

    var secondsPerBeat: TimeInterval { 60 / bpm }

    private func apply() {
        engine.apply(
            BeatEngine.Settings(
                bpm: bpm,
                style: BeatStyle.all.first { $0.id == styleID } ?? BeatStyle.all[0],
                progression: Progression.all.first { $0.id == progressionID } ?? Progression.all[0],
                key: key, drums: hasDrums, bass: hasBass))
    }
}
