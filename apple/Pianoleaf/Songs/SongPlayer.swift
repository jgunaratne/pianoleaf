import Foundation
import Observation
import QuartzCore

/// Plays a song: sounds its notes, lights its keys and writes it on the staff.
@Observable
final class SongPlayer {
    /// How often the player looks for notes to start and stop, in seconds.
    private static let tickInterval = 0.008
    /// How far ahead a note's sound is asked for, in seconds, so that it starts at its exact time. The timer that
    /// drives the player is too uneven to place fast notes itself.
    private static let lookahead = 0.06

    private struct Sounding {
        let midi: Int
        /// Identifies this note to the audio engine, so releasing it cannot cut a later strike of the same key.
        let token: Int?
        let end: Double
        /// When the key stops being lit: a little before the note ends, so that a key played twice in a row is seen to
        /// go dark and light up again.
        let lightEnd: Double
        let staffID: Int
    }

    /// The song that is chosen, if any.
    private(set) var song: Song?
    private(set) var isPlaying = false
    /// Keys the song is sounding now.
    private(set) var keys: Set<Int> = []
    /// 0...1 through the song.
    private(set) var progress = 0.0
    /// The instruments' lines in the song.
    private(set) var parts: [SongPart] = []
    /// What plays each part; nil plays it on the keyboard's instrument.
    private(set) var instruments: [Instrument?] = []
    /// Every note of the song in miniature, for the overview under the staff.
    private(set) var outline: SongOutline?
    var speed = 1.0 {
        didSet { updateTempo() }
    }
    /// Quarter notes a minute at the point the song has reached, including `speed`.
    private(set) var tempo: Int?

    /// Asked when the song reaches its end. Returning true means the stop has been dealt with.
    @ObservationIgnored var onEnd: () -> Bool = { false }

    private let audio: AudioEngine
    private let staff: Staff
    private let keyboard: Keyboard
    private let alerts: Alerts

    @ObservationIgnored private var score: ParsedSong?
    @ObservationIgnored private var position = 0.0
    /// Index of the next note to light and write.
    @ObservationIgnored private var nextNote = 0
    /// Index of the next note whose sound has not been asked for yet, a little ahead of `nextNote`.
    @ObservationIgnored private var nextSound = 0
    /// Audio tokens of notes that have been asked for but not yet shown, by note index.
    @ObservationIgnored private var pendingTokens: [Int: Int] = [:]
    @ObservationIgnored private var sounding: [Sounding] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    /// While a finger is dragging along the overview: whether to carry on playing afterwards.
    @ObservationIgnored private var resumesAfterScrub: Bool?

    init(audio: AudioEngine, staff: Staff, keyboard: Keyboard, alerts: Alerts) {
        self.audio = audio
        self.staff = staff
        self.keyboard = keyboard
        self.alerts = alerts
    }

    // MARK: Choosing a song

    /// Chooses a song and plays it from the start.
    func select(_ song: Song) {
        clear()
        do {
            let score = try MIDIFile.load(song.url).retimed(song.sections)
            self.score = score
            self.song = song
            parts = score.parts
            outline = SongOutline(score)
            use(PartInstruments.load(for: parts, in: song))
            updateTempo()
            play()
        } catch MIDIFile.Failure.noNotes {
            alerts.message = "\(song.title) has no notes to play."
        } catch {
            alerts.message = "\(song.title) could not be read. It needs to be a standard MIDI file (.mid)."
        }
    }

    /// Leaves no song chosen.
    func clear() {
        stop()
        score = nil
        song = nil
        parts = []
        instruments = []
        outline = nil
        updateTempo()
    }

    // MARK: Playing

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard score != nil, !isPlaying else { return }
        audio.start()
        isPlaying = true
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in self?.tick() }
        // Common mode keeps the song going while a menu or slider is being used.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        isPlaying = false
        silence()
    }

    /// Stops and returns to the beginning.
    func stop() {
        pause()
        move(to: 0, note: 0)
    }

    /// Follows a finger dragged along the overview, 0...1. The song goes quiet while the finger is down, so that
    /// dragging does not fire off a jumble of notes.
    func scrub(to fraction: Double) {
        guard let score else { return }
        if resumesAfterScrub == nil {
            resumesAfterScrub = isPlaying
            pause()
        }
        let time = min(1, max(0, fraction)) * score.duration
        move(to: time, note: score.notes.firstIndex { $0.start >= time } ?? score.notes.count)
    }

    /// The finger has lifted: carry on from the new place if the song was playing.
    func endScrub() {
        if resumesAfterScrub == true { play() }
        resumesAfterScrub = nil
    }

    private func move(to time: Double, note: Int) {
        position = time
        nextNote = note
        nextSound = note
        let duration = score?.duration ?? 0
        progress = duration > 0 ? time / duration : 0
        updateTempo()
    }

    /// Stops the song's notes, including any asked for ahead of time, but not the person's own.
    private func silence() {
        for note in sounding { staff.end(id: note.staffID) }
        sounding.removeAll()
        audio.silence(keeping: keyboard.held)
        pendingTokens.removeAll()
        nextSound = nextNote
        if !keys.isEmpty { keys = [] }
    }

    private func updateTempo() {
        let tempo = score.map { Int(($0.tempo(at: position) * speed).rounded()) }
        if tempo != self.tempo { self.tempo = tempo }
    }

    // MARK: Following the score

    private func tick() {
        guard let score, isPlaying else { return }
        let now = CACurrentMediaTime()
        // A long stall (app in the background) must not fire a burst of notes.
        position += min(0.1, now - lastTick) * speed
        lastTick = now

        askForSounds(score)
        endNotes()
        beginNotes(score)

        // Published values are only set when they change, so that views are not redrawn for nothing.
        let lit = Set(sounding.filter { $0.lightEnd > position }.map(\.midi))
        if lit != keys { keys = lit }
        let progress = score.duration > 0 ? min(1, position / score.duration) : 0
        if abs(progress - self.progress) >= 0.001 { self.progress = progress }
        updateTempo()

        if nextNote >= score.notes.count && sounding.isEmpty && !onEnd() { stop() }
    }

    /// Asks for the sound of every note that is due shortly.
    private func askForSounds(_ score: ParsedSong) {
        let horizon = position + Self.lookahead * speed
        while nextSound < score.notes.count, score.notes[nextSound].start <= horizon {
            let note = score.notes[nextSound]
            pendingTokens[nextSound] = audio.noteOn(
                note.midi, velocity: note.velocity,
                after: max(0, (note.start - position) / speed),
                on: instrument(forPart: note.part),
                length: note.duration / speed,
                glideFrom: note.glideFrom)
            nextSound += 1
        }
    }

    private func endNotes() {
        for note in sounding where note.end <= position {
            if let token = note.token, !keyboard.held.contains(note.midi) { audio.noteOff(token: token) }
            staff.end(id: note.staffID)
        }
        sounding.removeAll { $0.end <= position }
    }

    private func beginNotes(_ score: ParsedSong) {
        while nextNote < score.notes.count, score.notes[nextNote].start <= position {
            let note = score.notes[nextNote]
            let end = note.start + note.duration
            // The key goes dark for the last 80 ms of the note (measured on screen, so it is the same at any speed), or
            // for the last 40% of a very short note.
            let dark = min(0.08 * speed, note.duration * 0.4)
            sounding.append(
                Sounding(
                    midi: note.midi, token: pendingTokens.removeValue(forKey: nextNote), end: end,
                    lightEnd: end - dark,
                    staffID: staff.begin(note.midi, beat: score.beat / speed, fromSong: true, lyric: note.lyric)))
            nextNote += 1
        }
    }

    // MARK: Instruments

    /// True when every part follows the keyboard.
    var allPartsFollowKeyboard: Bool { instruments.allSatisfy { $0 == nil } }

    func instrument(forPart index: Int) -> Instrument? {
        instruments.indices.contains(index) ? instruments[index] : nil
    }

    /// Chooses the instrument for one part; nil follows the keyboard. The choice is remembered for the song.
    func setInstrument(_ instrument: Instrument?, forPart index: Int) {
        guard let song, instruments.indices.contains(index) else { return }
        var changed = instruments
        changed[index] = instrument
        use(changed)
        PartInstruments.save(changed, for: song)
    }

    /// Plays every part on the keyboard's instrument.
    func followKeyboard() {
        guard let song else { return }
        use(parts.map { _ in nil })
        PartInstruments.save(instruments, for: song)
    }

    /// Goes back to the instruments the song's file asks for.
    func resetInstruments() {
        guard let song else { return }
        PartInstruments.forget(for: song)
        use(PartInstruments.defaults(for: parts, in: song))
    }

    private func use(_ instruments: [Instrument?]) {
        self.instruments = instruments
        // Read the recordings ahead so the first notes do not wait for the disk.
        for instrument in Set(instruments.compactMap { $0 }) { audio.bank.warmUp(instrument) }
    }
}
