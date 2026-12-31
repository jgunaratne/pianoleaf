import Foundation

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

/// Steps through the pattern on its own high-priority queue. Deadlines are computed from a running grid time, so timer
/// jitter on one step never accumulates into drift.
final class BeatEngine {
    struct Settings {
        var bpm = 100.0
        var style = BeatStyle.all[0]
        var progression = Progression.all[0]
        var key = 0
        var drums = true
        var bass = true
    }

    /// Called on the main thread at each quarter note with the beat number in the bar (0...3).
    var onBeat: ((Int) -> Void)?

    private let audio: AudioEngine
    private let queue = DispatchQueue(label: "piano.beat", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var settings = Settings()
    private var step = 0
    private var grid = DispatchTime.now()

    init(audio: AudioEngine) {
        self.audio = audio
    }

    func apply(_ settings: Settings) {
        queue.async { self.settings = settings }
    }

    func start() {
        queue.async {
            guard self.timer == nil else { return }
            self.step = 0
            self.grid = DispatchTime.now() + 0.05
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: self.queue)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.schedule(deadline: self.grid, leeway: .nanoseconds(0))
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.audio.stopBeat()
        }
    }

    private func tick() {
        guard let timer else { return }
        play(step)
        step += 1
        let sixteenth = 60 / settings.bpm / 4
        grid = grid + sixteenth
        let swing = step % 2 == 1 ? settings.style.swing * sixteenth : 0
        timer.schedule(deadline: grid + swing, leeway: .nanoseconds(0))
    }

    private func play(_ step: Int) {
        let style = settings.style
        let s = step % 16
        if settings.drums {
            let kick = Self.level(style.kick, s)
            let snare = Self.level(style.snare, s)
            let open = Self.level(style.open, s)
            let hat = Self.level(style.hat, s)
            if kick > 0 { audio.playDrum(.kick, velocity: kick) }
            if snare > 0 { audio.playDrum(.snare, velocity: snare) }
            if open > 0 {
                audio.playDrum(.openhat, velocity: open * 0.7)
            } else if hat > 0 {
                audio.playDrum(.hat, velocity: hat * 0.6)
            }
        }
        if settings.bass, let interval = Self.interval(style.bass, s) {
            let roots = settings.progression.roots
            let chord = roots[(step / 16) % roots.count]
            // Keep the chord root between E1 (28) and D#2 (39), the range of a bass guitar's low string.
            let root = 28 + (((settings.key + chord - 4) % 12) + 12) % 12
            audio.playBass(root + interval)
        }
        if s % 4 == 0 {
            let beat = s / 4
            DispatchQueue.main.async { [weak self] in self?.onBeat?(beat) }
        }
    }

    private static func symbol(_ pattern: String, _ step: Int) -> Character {
        let chars = Array(pattern)
        return step < chars.count ? chars[step] : "."
    }

    private static func level(_ pattern: String, _ step: Int) -> Float {
        switch symbol(pattern, step) {
        case "x": return 1
        case "o": return 0.45
        default: return 0
        }
    }

    private static func interval(_ pattern: String, _ step: Int) -> Int? {
        switch symbol(pattern, step) {
        case "r": return 0
        case "f": return 7
        case "o": return 12
        default: return nil
        }
    }
}
