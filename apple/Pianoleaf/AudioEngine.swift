import AVFoundation
import QuartzCore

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

    fileprivate var preset: AVAudioUnitReverbPreset {
        switch self {
        case .off, .room: return .mediumRoom
        case .hall: return .largeHall
        case .cathedral: return .cathedral
        }
    }

    /// How much of the sound is reverberation, 0...100.
    fileprivate var mix: Float {
        switch self {
        case .off: return 0
        case .room: return 28
        case .hall: return 40
        case .cathedral: return 55
        }
    }
}

/// Plays the keyboard, drums and bass. Each sound is a short buffer played through a varispeed unit, which shifts a
/// recording up or down to the requested note.
///
/// Keyboard notes then pass through what makes a struck piano sound like one: a filter that makes soft notes mellower,
/// a position between the speakers (low notes left, high notes right), a release that lets the string die away, and a
/// shared reverb.
final class AudioEngine {
    let bank = SampleBank()
    var instrument: Instrument = .grand {
        didSet { if instrument != oldValue { bank.warmUp(instrument) } }
    }

    var reverb: Reverb = .hall {
        didSet { applyReverb() }
    }

    var beatVolume: Float {
        get { beatMixer.outputVolume }
        set { beatMixer.outputVolume = newValue }
    }

    private final class Voice {
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitVarispeed()
        let tone = AVAudioUnitEQ(numberOfBands: 1)
        let gain = AVAudioMixerNode()
        /// The note this voice is holding, or nil once its key has been released.
        var midi: Int?
        /// Whether this voice plays stereo recordings. A voice is wired for one or the other.
        var stereo = false
        /// The instrument this voice is playing.
        var instrument = Instrument.grand
        /// The last note this voice played, kept after release while it dies away.
        var lastMidi: Int?
        /// False once the voice has been faded out and stopped.
        var sounding = false
        /// When this voice last started a note; the lowest is the best one to reuse. It also identifies the note to
        /// `noteOff(token:)`.
        var stamp = 0
        /// Changes whenever a note or a fade starts, which cancels any fade still running.
        var fade = 0
        /// The playback rate that puts the recording on pitch, before any wander or glide.
        var baseRate: Float = 1
        /// Whether the pitch drifts slightly while the note is held, as a player's does.
        var wanders = false
        /// Cents still to go of a slide in from the previous note.
        var glide: Float = 0
        /// Seconds the slide takes to cover most of its distance.
        var glideTime: Float = 0.06
        /// True while the voice is holding the steady, repeating part of a recording.
        var loops = false
        /// The pitch the recording itself was played at, as a fractional MIDI note.
        var root = 60.0
        /// Whether the note swells and settles as it is held, the way a bowed or blown note does.
        var swells = false
        /// When the current note began, on the clock `CACurrentMediaTime` reads.
        var born = 0.0
        // Each voice drifts at its own pace so that no two held notes move together.
        let driftPhaseA = Float.random(in: 0...(2 * .pi))
        let driftPhaseB = Float.random(in: 0...(2 * .pi))
        let driftSpeedA = Float.random(in: 1.4...2.6)
        let driftSpeedB = Float.random(in: 3.1...4.4)
    }

    private let engine = AVAudioEngine()
    private let melodyMixer = AVAudioMixerNode()
    private let reverbUnit = AVAudioUnitReverb()
    private let beatMixer = AVAudioMixerNode()
    private var voices: [Voice] = []
    private var drumPlayers: [Drum: AVAudioPlayerNode] = [:]
    private let bassPlayer = AVAudioPlayerNode()
    private let bassPitch = AVAudioUnitVarispeed()
    private var clock = 0
    /// True while the microphone is in use, which needs a different audio session.
    private var recording = false
    /// How many times each key has been struck, to alternate recordings on repeats.
    private var strikes: [Int: Int] = [:]
    private let startLock = NSLock()
    private var observers: [NSObjectProtocol] = []
    private var wanderTimer: Timer?

    /// How a note is begun.
    private enum Articulation {
        /// From the start of the recording.
        case normal
        /// A short bow stroke, for a fast note.
        case short
        /// Carried on from the note before, without a new attack.
        case joined
    }

    init() {
        let mono = SampleBank.format
        let stereo = AVAudioFormat(standardFormatWithSampleRate: mono.sampleRate, channels: 2)!
        engine.attach(melodyMixer)
        engine.attach(reverbUnit)
        engine.attach(beatMixer)
        engine.connect(melodyMixer, to: reverbUnit, format: stereo)
        engine.connect(reverbUnit, to: engine.mainMixerNode, format: stereo)
        engine.connect(beatMixer, to: engine.mainMixerNode, format: stereo)
        // Headroom: many notes at once must not clip.
        melodyMixer.outputVolume = 0.8

        // Enough voices for a song with the sustain pedal down plus the player's own hands.
        // A full orchestra needs many: the strings alone use two per note.
        // 48 voices for mono recordings and 32 for the stereo strings.
        for index in 0..<80 {
            let voice = Voice()
            voice.stereo = index >= 48
            let layout = voice.stereo ? stereo : mono
            voice.tone.bands[0].filterType = .lowPass
            voice.tone.bands[0].frequency = 18_000
            voice.tone.bands[0].bypass = false
            engine.attach(voice.player)
            engine.attach(voice.pitch)
            engine.attach(voice.tone)
            engine.attach(voice.gain)
            engine.connect(voice.player, to: voice.pitch, format: layout)
            engine.connect(voice.pitch, to: voice.tone, format: layout)
            engine.connect(voice.tone, to: voice.gain, format: layout)
            engine.connect(voice.gain, to: melodyMixer, format: layout)
            voices.append(voice)
        }
        for drum in Drum.allCases {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: beatMixer, format: mono)
            drumPlayers[drum] = player
        }
        engine.attach(bassPlayer)
        engine.attach(bassPitch)
        engine.connect(bassPlayer, to: bassPitch, format: mono)
        engine.connect(bassPitch, to: beatMixer, format: mono)
        beatMixer.outputVolume = 0.7
        applyReverb()
        bank.warmUp(instrument)
        let timer = Timer(timeInterval: 0.01, repeats: true) { [weak self] _ in self?.wander() }
        RunLoop.main.add(timer, forMode: .common)
        wanderTimer = timer

        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) {
                [weak self] _ in
                self?.start()
            })
        observers.append(
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) {
                [weak self] note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if raw == AVAudioSession.InterruptionType.ended.rawValue { self?.start() }
            })
        start()
    }

    deinit {
        wanderTimer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Starts the engine if it is not running. Player nodes must not be played on a stopped engine.
    @discardableResult
    func start() -> Bool {
        startLock.lock()
        defer { startLock.unlock() }
        if engine.isRunning { return true }
        let session = AVAudioSession.sharedInstance()
        if recording {
            try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setPreferredIOBufferDuration(0.005)
        try? session.setActive(true)
        engine.prepare()
        do {
            try engine.start()
            return true
        } catch {
            return false
        }
    }

    /// Switches the audio session between playing only and playing while the microphone records. The switch can stop
    /// the engine for a moment; it is started again here.
    func setRecording(_ on: Bool) {
        guard on != recording else { return }
        recording = on
        let session = AVAudioSession.sharedInstance()
        if on {
            try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        } else {
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setActive(true)
        start()
    }

    private func applyReverb() {
        reverbUnit.loadFactoryPreset(reverb.preset)
        reverbUnit.wetDryMix = reverb.mix
    }

    // MARK: Keyboard (main thread)

    /// Starts a note and returns a token for `noteOff(token:)`.
    /// - Parameters:
    ///   - velocity: how hard the key was struck, 0...1.
    ///   - delay: seconds from now at which the note should sound. The song player asks a few hundredths of a second
    ///     ahead so the audio hardware can start each note at its exact time; a timer alone is too uneven for fast
    ///     repeated notes.
    ///   - part: the instrument to play it on; nil plays the keyboard's instrument.
    ///   - length: how long the note will last, in seconds, when that is known in advance (a song's notes). Strings
    ///     play a note shorter than about a quarter of a second as a short bow stroke.
    ///   - glideFrom: the pitch of the note this one follows straight on from, if any. Strings and winds then carry on
    ///     without a new attack and slide in slightly.
    @discardableResult
    func noteOn(
        _ midi: Int, velocity: Float = 1, after delay: Double = 0, on part: Instrument? = nil,
        length: Double? = nil, glideFrom: Int? = nil
    ) -> Int {
        let instrument = part ?? self.instrument
        // Organs and harpsichords are not touch-sensitive; everything else responds to how hard the key is struck.
        let touch: Float = instrument.ignoresTouch ? 0.8 : min(1, max(0, velocity))
        // Alternate between two recordings on successive strikes of the same key.
        let strike = strikes[midi, default: 0]
        strikes[midi] = strike + 1
        clock += 1
        guard start() else { return clock }

        let alternate = strike % 2 == 1
        let breathes = instrument.isBowed || instrument.isWind

        var style = Articulation.normal
        var chosen: Sample?
        if let length, length < 0.28,
            let stroke = bank.shortSample(for: midi, instrument: instrument, alternate: alternate)
        {
            // A fast string note is a short bow stroke.
            chosen = stroke
            style = .short
        } else {
            chosen = bank.sample(for: midi, instrument: instrument, velocity: touch, alternate: alternate)
            // A slower note that follows straight on from another starts without a new attack.
            if glideFrom != nil, breathes, chosen?.loop != nil { style = .joined }
        }
        guard let sample = chosen else { return clock }

        // The same key struck again: the earlier strike must die away at once. Two copies
        // of one recording a fraction of a second apart cancel and reinforce each other,
        // which is heard as a hollow, metallic ring on fast repeats.
        for voice in voices where voice.sounding && voice.lastMidi == midi && voice.instrument == instrument {
            voice.midi = nil
            fadeOut(voice, over: 0.035, after: delay)
        }
        let level: Float
        var brightness: Float = 18_000
        if bank.hasLayers(instrument) {
            // The piano was recorded soft, medium and loud, so a softer touch already has
            // a softer recording with its own mellower tone; only trim the volume a little.
            level = 0.55 + 0.45 * touch
        } else if instrument.isAcoustic {
            // A real violin, string section or harpsichord: a softer touch is quieter, but
            // the recorded tone is not filtered, which would only make it sound muffled.
            level = 0.35 + 0.65 * touch
        } else {
            // One recording per note: make a softer touch quieter and filter it mellower,
            // from 1.2 kHz for the softest touch up to 18 kHz (fully open) for the hardest.
            level = 0.25 + 0.75 * touch
            brightness = 1_200 * pow(15, touch)
        }
        // Orchestral instruments sit where they do on a stage; the rest are spread by pitch,
        // low notes to the left and high notes to the right, as heard from the piano stool.
        // A stereo recording already carries the width of the room, so it is moved only half as far.
        let wide = sample.buffer.format.channelCount == 2
        let pan =
            (instrument.stagePosition(for: midi) ?? min(0.45, max(-0.45, Float(midi - 66) / 60))) * (wide ? 0.5 : 1)
        // A bow or a breath takes a moment to speak, and longer when played softly:
        // from 20 ms at the hardest touch to 110 ms at the softest.
        let attack = breathes ? 0.02 + Double(1 - touch) * 0.09 : 0

        // A string section is many players, never quite together or quite in tune. The
        // orchestra therefore sounds each note twice: the second time from a different
        // recording where there is one, a few cents sharp, a moment late and further along
        // the stage.
        // Stereo section recordings are already many players in a room and are left as they are.
        let doubled = instrument == .orchestra && !wide
        let voice = freeVoice(for: midi, besides: nil, stereo: wide)
        begin(
            voice, sample, style, midi: midi, instrument: instrument, stamp: clock,
            level: doubled ? level * 0.85 : level, brightness: brightness, pan: pan,
            tuning: Float.random(in: 0.9992...1.0008), attack: attack, delay: delay, glideFrom: glideFrom)
        if doubled {
            let other =
                style == .short
                ? bank.shortSample(for: midi, instrument: instrument, alternate: !alternate)
                : bank.sample(for: midi, instrument: instrument, velocity: touch, alternate: !alternate)
            if let other, style != .joined || other.loop != nil {
                begin(
                    freeVoice(for: midi, besides: voice, stereo: other.buffer.format.channelCount == 2), other, style,
                    midi: midi, instrument: instrument,
                    stamp: clock, level: level * 0.6, brightness: brightness, pan: min(0.6, pan + 0.22),
                    tuning: 1.0035, attack: attack + 0.02, delay: delay + 0.014, glideFrom: glideFrom)
            }
        }
        return clock
    }

    /// A voice to play a new note on: a silent one if there is one, then one that has been released, the longest idle
    /// first.
    private func freeVoice(for midi: Int, besides taken: Voice?, stereo: Bool) -> Voice {
        let candidates = voices.filter { $0 !== taken && $0.stereo == stereo }
        return candidates.filter({ !$0.sounding }).min(by: { $0.stamp < $1.stamp })
            ?? candidates.filter({ $0.midi == nil && $0.lastMidi != midi }).min(by: { $0.stamp < $1.stamp })
            ?? candidates.min(by: { $0.stamp < $1.stamp })!
    }

    /// Sets a voice playing one recording of a note. Two voices given the same `stamp` are released together.
    private func begin(
        _ voice: Voice, _ sample: Sample, _ style: Articulation, midi: Int, instrument: Instrument,
        stamp: Int, level: Float, brightness: Float, pan: Float, tuning: Float,
        attack: Double, delay: Double, glideFrom: Int?
    ) {
        voice.midi = midi
        voice.instrument = instrument
        voice.lastMidi = midi
        voice.sounding = true
        voice.stamp = stamp
        voice.fade += 1
        voice.tone.bands[0].frequency = brightness
        voice.gain.pan = pan
        // No two strikes of a real key are identical, so `tuning` varies by a cent or so.
        let rate = Self.rate(from: sample.root, to: midi) * tuning
        voice.baseRate = rate
        voice.pitch.rate = rate
        voice.glide = 0
        voice.glideTime = 0.05
        voice.root = sample.root
        voice.loops = style != .short && sample.loop != nil
        voice.swells = false
        voice.born = CACurrentMediaTime() + delay
        voice.player.volume = 1
        // A held string or wind note is never perfectly still.
        voice.wanders = (instrument.isBowed || instrument.isWind) && style != .short

        voice.player.stop()
        // Seconds over which the note fades in; zero starts it at full level.
        var fade = 0.0
        switch style {
        case .joined:
            // Carry on from the note before: begin in the steady part of the recording,
            // fade in quickly under the old note's release, and slide in from a little
            // way toward the old pitch.
            if let loop = sample.loop {
                voice.player.scheduleBuffer(loop, at: nil, options: .loops, completionHandler: nil)
            }
            if let from = glideFrom {
                voice.glide = Float(max(-40, min(40, (from - midi) * 10)))
                voice.pitch.rate = rate * pow(2, voice.glide / 1200)
            }
            fade = 0.05
        case .short:
            voice.player.scheduleBuffer(sample.buffer, at: nil, options: [], completionHandler: nil)
        case .normal:
            voice.player.scheduleBuffer(sample.buffer, at: nil, options: [], completionHandler: nil)
            if let loop = sample.loop {
                // Organ and string notes carry on, repeating their steady part, until the key is released.
                voice.player.scheduleBuffer(loop, at: nil, options: .loops, completionHandler: nil)
            }
            fade = attack
        }
        if fade > 0 {
            voice.gain.outputVolume = 0
            fadeIn(voice, to: level, over: fade, after: delay)
        } else {
            voice.gain.outputVolume = level
        }
        if delay > 0.002 {
            let time = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: delay)
            voice.player.play(at: AVAudioTime(hostTime: time))
        } else {
            voice.player.play()
        }
    }

    /// Runs a hundred times a second: lets held string and wind notes drift a few cents in pitch, and carries each
    /// slide from a previous note on toward its own pitch.
    private func wander() {
        let now = Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 3600))
        for voice in voices where voice.sounding && (voice.wanders || voice.glide != 0) {
            var cents = voice.glide
            if voice.wanders {
                cents +=
                    3 * sin(now * voice.driftSpeedA + voice.driftPhaseA)
                    + 2 * sin(now * voice.driftSpeedB + voice.driftPhaseB)
            }
            voice.pitch.rate = voice.baseRate * pow(2, cents / 1200)
            voice.glide = abs(voice.glide) < 1 ? 0 : voice.glide * exp(-0.01 / voice.glideTime)
        }
        // Expression: a held note is not held at one loudness. It grows for the first
        // half second as the bow or breath settles in, then eases back a little. This
        // uses the player's own volume, so it rides on top of the fades in and out.
        let clockNow = CACurrentMediaTime()
        for voice in voices where voice.sounding && voice.swells {
            let age = Float(max(0, clockNow - voice.born))
            let rise = min(1, age / 0.5)
            let swell = rise * rise * (3 - 2 * rise)  // eases in and out
            let ease = 0.07 * (1 - exp(-max(0, age - 0.5) / 1.5))  // then settles back
            voice.player.volume = 0.84 + 0.16 * swell - ease
        }
    }

    /// Brings a voice up from silence, beginning when the note itself begins. `crossing` is for a note that takes over
    /// from another as that one fades: the curve then rises quickly at first, which keeps the loudness even across the
    /// change.
    private func fadeIn(
        _ voice: Voice, to level: Float, over seconds: Double, after delay: Double,
        crossing: Bool = false
    ) {
        voice.fade += 1
        let fade = voice.fade
        let steps = min(40, max(4, Int(seconds / 0.004)))
        for i in 1...steps {
            let when = delay + seconds * Double(i) / Double(steps)
            DispatchQueue.main.asyncAfter(deadline: .now() + when) { [weak voice] in
                // A release or a new note on this voice changes `fade` and so ends this fade-in.
                guard let voice, voice.fade == fade else { return }
                let progress = Float(i) / Float(steps)
                voice.gain.outputVolume = level * (crossing ? progress.squareRoot() : progress)
            }
        }
    }

    /// Releases every voice holding this key.
    func noteOff(_ midi: Int) {
        for voice in voices where voice.midi == midi {
            voice.midi = nil
            fadeOut(voice, over: releaseTime(midi, voice.instrument))
        }
    }

    /// Releases the one note that `noteOn` returned this token for, if it is still held.
    func noteOff(token: Int) {
        for voice in voices where voice.stamp == token {
            guard let midi = voice.midi else { continue }
            voice.midi = nil
            fadeOut(voice, over: releaseTime(midi, voice.instrument))
        }
    }

    /// Quickly silences everything except the keys in `keeping`, including notes that have been asked for but have not
    /// started yet.
    func silence(keeping: Set<Int>) {
        for voice in voices where voice.sounding {
            if let midi = voice.midi, keeping.contains(midi) { continue }
            voice.midi = nil
            fadeOut(voice, over: 0.06)
        }
    }

    /// How long a note takes to die away after its key is released.
    private func releaseTime(_ midi: Int, _ instrument: Instrument) -> Double {
        switch instrument {
        case .grand:
            // The top octave and a half of a piano has no dampers, so those notes ring on;
            // heavy bass strings take longer to damp than the middle of the keyboard.
            if midi >= 90 { return 1.4 }
            return midi < 48 ? 0.45 : 0.28
        case .fmPiano: return 0.22
        case .synthBrass: return 0.12
        case .synthPad: return 0.7
        case .synthLead: return 0.08
        case .churchOrgan: return 0.3
        case .orchestra: return 0.4
        case .violin: return 0.22
        case .flute, .oboe, .clarinet, .bassoon, .trumpet, .horn, .trombone, .tuba: return 0.12
        case .harp: return 0.9
        case .harpsichord: return 0.1
        }
    }

    /// Fades a voice to silence with a curve that falls quickly and then tails off. `delay` holds the fade back, for a
    /// note that is being replaced a moment from now.
    private func fadeOut(_ voice: Voice, over seconds: Double, after delay: Double = 0) {
        voice.fade += 1
        let fade = voice.fade
        let from = voice.gain.outputVolume
        // Steps of about 4 ms: coarser steps are heard as a faint zipper or click.
        let steps = min(80, max(6, Int(seconds / 0.004)))
        for i in 1...steps {
            let when = delay + seconds * Double(i) / Double(steps)
            DispatchQueue.main.asyncAfter(deadline: .now() + when) { [weak self, weak voice] in
                guard let self, let voice, voice.fade == fade else { return }
                let remaining = Float(steps - i) / Float(steps)
                voice.gain.outputVolume = from * remaining * remaining
                if i == steps {
                    if self.engine.isRunning { voice.player.stop() }
                    voice.sounding = false
                }
            }
        }
    }

    // MARK: Beat (beat thread)

    func playDrum(_ drum: Drum, velocity: Float) {
        guard start(), let player = drumPlayers[drum], let buffer = bank.drums[drum] else { return }
        player.volume = velocity
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        player.play()
    }

    func playBass(_ midi: Int) {
        guard start(), let sample = bank.bassSample(for: midi) else { return }
        bassPitch.rate = Self.rate(from: sample.root, to: midi)
        bassPlayer.scheduleBuffer(sample.buffer, at: nil, options: .interrupts, completionHandler: nil)
        bassPlayer.play()
    }

    func stopBeat() {
        guard engine.isRunning else { return }
        bassPlayer.stop()
        drumPlayers.values.forEach { $0.stop() }
    }

    private static func rate(from root: Double, to midi: Int) -> Float {
        Float(min(4, max(0.25, pow(2, (Double(midi) - root) / 12))))
    }
}
