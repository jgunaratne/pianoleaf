import Foundation
import Observation

/// The keys the person plays: what they sound like, which are down and which are on screen.
@Observable
final class Keyboard {
    /// The fewest white keys that can be shown, an octave.
    private static let fewestWhites = 8
    /// The narrowest a white key can be, in points, for a fingertip to hit it.
    private static let fingerWidth: CGFloat = 42

    var instrument = Instrument.grand {
        didSet {
            audio.instrument = instrument
            // A pipe organ belongs in a big stone room.
            if instrument == .churchOrgan && oldValue != .churchOrgan { reverb = .cathedral }
        }
    }
    /// The room the piano is heard in.
    var reverb = Reverb.hall {
        didSet { audio.reverb = reverb }
    }
    /// Keys under the person's fingers.
    private(set) var held: Set<Int> = []
    /// Index into `MusicTheory.whiteKeys` of the leftmost key on screen.
    private(set) var firstWhite = 0
    /// How many white keys are on screen; 36 is the whole 61-key keyboard.
    private(set) var visibleWhites = MusicTheory.whiteKeys.count

    private let audio: AudioEngine
    private let staff: Staff
    private let beat: Beat

    init(audio: AudioEngine, staff: Staff, beat: Beat) {
        self.audio = audio
        self.staff = staff
        self.beat = beat
    }

    var firstMidi: Int { MusicTheory.whiteKeys[firstWhite] }
    var isWhole: Bool { visibleWhites == MusicTheory.whiteKeys.count }
    var canZoomIn: Bool { visibleWhites > Self.fewestWhites }
    /// Where the instrument's sound comes from, for display.
    var soundSource: String { audio.bank.source(of: instrument) }

    /// `velocity` is how hard the key was struck, 0...1.
    func press(_ midi: Int, velocity: Float = 1) {
        guard held.insert(midi).inserted else { return }
        audio.noteOn(midi, velocity: velocity)
        staff.begin(midi, beat: beat.secondsPerBeat, fromSong: false)
    }

    func release(_ midi: Int) {
        guard held.remove(midi) != nil else { return }
        audio.noteOff(midi)
        staff.endHeld(midi)
    }

    /// Moves along the keyboard so that it starts at this white key.
    func scroll(toWhite index: Int) {
        show(visibleWhites, from: index)
    }

    /// Shows an octave fewer (bigger keys) or an octave more, keeping the middle in place.
    func zoom(in zoomIn: Bool) {
        let count = min(MusicTheory.whiteKeys.count, max(Self.fewestWhites, visibleWhites + (zoomIn ? -7 : 7)))
        guard count != visibleWhites else { return }
        show(count, from: firstWhite + visibleWhites / 2 - count / 2)
    }

    /// Shows as many keys as fit at a size a fingertip can hit, starting near middle C.
    func fit(width: CGFloat) {
        var count = MusicTheory.whiteKeys.count
        while count > Self.fewestWhites, width / CGFloat(count) < Self.fingerWidth {
            count = max(Self.fewestWhites, count - 7)
        }
        guard count != visibleWhites else { return }
        let middleC = MusicTheory.whiteKeys.firstIndex(of: 60) ?? 0
        show(count, from: middleC - (count - Self.fewestWhites) / 2)
    }

    private func show(_ count: Int, from index: Int) {
        let first = min(MusicTheory.whiteKeys.count - count, max(0, index))
        guard count != visibleWhites || first != firstWhite else { return }
        // The keys are about to move from under the person's fingers.
        for midi in held { release(midi) }
        visibleWhites = count
        firstWhite = first
    }
}
