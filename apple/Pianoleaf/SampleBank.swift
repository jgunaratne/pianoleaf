import AVFoundation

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

enum Drum: String, CaseIterable {
    case kick, snare, hat, openhat
}

/// A recording (or synthesised stand-in) and the pitch it actually sounds at. `root` is a fractional MIDI note so
/// slightly out-of-tune recordings are corrected on playback.
struct Sample {
    /// The whole note, or for a looped note everything up to the end of the first pass of the loop.
    let buffer: AVAudioPCMBuffer
    let root: Double
    /// For sustaining instruments: the steady part of the note, repeated for as long as the key is held.
    var loop: AVAudioPCMBuffer? = nil
}

struct BackingTrack: Identifiable, Hashable {
    let id: String
    let title: String
    let url: URL
}

/// Finds the audio in the bundled `Samples` folder (written by the scripts in tools/) and synthesises a plain stand-in
/// for anything that is missing, so the app always makes sound.
///
/// Recordings are read from disk the first time they are needed, and the current instrument is read ahead in the
/// background, so the app starts at once even though a full piano is about ninety recordings.
final class SampleBank {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    /// Recordings made in stereo are kept in stereo.
    static let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!

    /// One recording, or a synthesised note that is already in memory.
    private final class Slot {
        let root: Double
        /// The hardest touch (0...1) this recording is used for. Instruments recorded at several loudness levels have
        /// several slots per note, one per level.
        let layer: Float
        private let url: URL?
        private let sustains: Bool
        private let ensemble: Bool
        private var sample: Sample?
        private var failed = false
        private let lock = NSLock()

        init(url: URL, root: Double, layer: Float, sustains: Bool, ensemble: Bool) {
            self.url = url
            self.root = root
            self.layer = layer
            self.sustains = sustains
            self.ensemble = ensemble
        }

        init(sample: Sample) {
            self.url = nil
            self.root = sample.root
            self.layer = 1
            self.sustains = false
            self.ensemble = false
            self.sample = sample
        }

        /// The recording, read from disk on first use. Safe to call from any thread.
        func load() -> Sample? {
            lock.lock()
            defer { lock.unlock() }
            if let sample { return sample }
            guard !failed, let url, let buffer = SampleBank.read(url) else {
                failed = true
                return nil
            }
            let loaded =
                sustains
                ? SampleBank.looped(buffer, root: root, ensemble: ensemble)
                : Sample(buffer: buffer, root: root)
            sample = loaded
            return loaded
        }
    }

    private var melodic: [Instrument: [Slot]] = [:]
    /// Short bow strokes for some string instruments, used for fast notes.
    private var short: [Instrument: [Slot]] = [:]
    private var recordedInstruments: Set<Instrument> = []
    private var bass: [Slot] = []
    private(set) var drums: [Drum: AVAudioPCMBuffer] = [:]
    private(set) var bundledTracks: [BackingTrack] = []

    private struct Manifest: Decodable {
        struct Entry: Decodable {
            let file: String
            let root: Double
            var layer: Float?
        }
        struct Track: Decodable {
            let file: String
            let title: String
        }
        var instruments: [String: [Entry]]?
        var drums: [String: String]?
        var backing: [Track]?
    }

    init() {
        findRecordings()
        if bass.isEmpty {
            bass = [28, 40].map { Slot(sample: Sample(buffer: Synth.bass(midi: $0), root: Double($0))) }
        }
        for drum in Drum.allCases where drums[drum] == nil {
            drums[drum] = Synth.drum(drum)
        }
    }

    func isRecorded(_ instrument: Instrument) -> Bool { recordedInstruments.contains(instrument) }

    /// True when the instrument was recorded at more than one loudness level.
    func hasLayers(_ instrument: Instrument) -> Bool {
        Set(slots(for: instrument).map { $0.layer }).count > 1
    }

    /// Where the instrument's sound comes from, for display.
    func source(of instrument: Instrument) -> String {
        guard isRecorded(instrument) else { return "Built-in synth" }
        switch instrument {
        case .grand: return "Salamander Grand Piano recordings"
        case .orchestra, .violin, .harp, .flute, .oboe, .clarinet, .bassoon, .trumpet, .horn, .trombone, .tuba:
            return "VSCO 2 orchestra recordings"
        case .harpsichord, .churchOrgan: return "VCSL recordings"
        case .fmPiano, .synthBrass, .synthPad, .synthLead: return "Synthesised for this app"
        }
    }

    /// Call from the main thread only.
    private func slots(for instrument: Instrument) -> [Slot] {
        if let slots = melodic[instrument] { return slots }
        let slots = [36, 48, 60, 72, 84].map { midi -> Slot in
            let buffer = Synth.note(instrument, midi: midi)
            let root = Double(midi)
            return Slot(
                sample: instrument.sustains
                    ? Self.looped(buffer, root: root, ensemble: instrument.isEnsemble)
                    : Sample(buffer: buffer, root: root))
        }
        melodic[instrument] = slots
        return slots
    }

    /// Reads the instrument's recordings in the background so the first notes do not wait for the disk.
    func warmUp(_ instrument: Instrument) {
        let slots = slots(for: instrument) + (short[instrument] ?? [])
        DispatchQueue.global(qos: .utility).async {
            for slot in slots { _ = slot.load() }
        }
    }

    /// The recording to play for `midi` struck at `velocity` (0...1): from the quietest loudness level recorded for at
    /// least that touch, the one closest in pitch. Call from the main thread only.
    ///
    /// `alternate` asks for the second-closest recording instead, when there is one within four semitones. Alternating
    /// on repeated strikes of one key means the same recording is never played twice running, which is what makes fast
    /// repeats sound mechanical.
    func sample(for midi: Int, instrument: Instrument, velocity: Float, alternate: Bool = false) -> Sample? {
        let slots = slots(for: instrument)
        let layers = Set(slots.map { $0.layer }).sorted()
        let layer = layers.first(where: { $0 >= velocity }) ?? layers.last ?? 1
        return Self.nearest(to: midi, in: slots.filter { $0.layer == layer }, alternate: alternate)
    }

    /// A short bow stroke for `midi`, for the instruments that have them.
    func shortSample(for midi: Int, instrument: Instrument, alternate: Bool) -> Sample? {
        guard let slots = short[instrument], !slots.isEmpty else { return nil }
        return Self.nearest(to: midi, in: slots, alternate: alternate)
    }

    func bassSample(for midi: Int) -> Sample? { Self.nearest(to: midi, in: bass) }

    /// The slot closest in pitch that can be read; a missing file falls back to the next closest.
    private static func nearest(to midi: Int, in slots: [Slot], alternate: Bool = false) -> Sample? {
        var byDistance = slots.sorted { abs($0.root - Double(midi)) < abs($1.root - Double(midi)) }
        if alternate, byDistance.count > 1, abs(byDistance[1].root - Double(midi)) <= 4 {
            byDistance.swapAt(0, 1)
        }
        for slot in byDistance {
            if let sample = slot.load() { return sample }
        }
        return nil
    }

    private func findRecordings() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Samples"),
            let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
            let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        else { return }

        for (name, entries) in manifest.instruments ?? [:] {
            // "orchestrashort" holds the short bow strokes of "orchestra".
            if name.hasSuffix("short"), let base = Instrument(rawValue: String(name.dropLast(5))) {
                short[base] = entries.compactMap { entry -> Slot? in
                    let url = folder.appendingPathComponent(entry.file)
                    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                    return Slot(url: url, root: entry.root, layer: 1, sustains: false, ensemble: false)
                }
                continue
            }
            let instrument = Instrument(rawValue: name)
            guard name == "bass" || instrument != nil else { continue }
            let slots = entries.compactMap { entry -> Slot? in
                let url = folder.appendingPathComponent(entry.file)
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return Slot(
                    url: url, root: entry.root, layer: entry.layer ?? 1,
                    sustains: instrument?.sustains ?? false,
                    ensemble: instrument?.isEnsemble ?? false)
            }
            guard !slots.isEmpty else { continue }
            if let instrument {
                melodic[instrument] = slots
                recordedInstruments.insert(instrument)
            } else {
                bass = slots
            }
        }
        for (name, file) in manifest.drums ?? [:] {
            if let drum = Drum(rawValue: name), let buffer = Self.read(folder.appendingPathComponent(file)) {
                drums[drum] = buffer
            }
        }
        for track in manifest.backing ?? [] {
            let url = folder.appendingPathComponent(track.file)
            if FileManager.default.fileExists(atPath: url.path) {
                bundledTracks.append(BackingTrack(id: url.path, title: track.title, url: url))
            }
        }
    }

    /// Splits a held note into its beginning and a seamless loop of its steady part, so that an organ or string note
    /// lasts for as long as the key is down instead of running out.
    ///
    /// The loop is a whole number of periods of the note long, so the wave lines up with itself where the loop repeats,
    /// and its start is cross-faded with the audio that follows it, so there is no click. Any slow drift in loudness
    /// across the loop is levelled out, which would otherwise be heard as a pulse on every repeat.
    ///
    /// `ensemble` is for a section of players, whose sound never lines up with itself: the cross-fade then keeps the
    /// power constant instead of the amplitude, which would dip.
    private static func looped(_ buffer: AVAudioPCMBuffer, root: Double, ensemble: Bool) -> Sample {
        let whole = Sample(buffer: buffer, root: root)
        let rate = buffer.format.sampleRate
        let channels = Int(buffer.format.channelCount)
        let count = Int(buffer.frameLength)
        let fade = Int(rate * 0.25)
        // Loop the stretch from 35% to 90% of the recording: after the attack has settled
        // and clear of the fade at the very end.
        let start = Int(Double(count) * 0.35)
        let room = Int(Double(count) * 0.9) - start - fade
        let period = rate / (440 * pow(2, (root - 69) / 12))
        let periods = (Double(room) / period).rounded(.down)
        let length = Int((periods * period).rounded())
        guard periods >= 8, length > fade * 2, start + length + fade <= count,
            let source = buffer.floatChannelData,
            let attack = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(start + length)),
            let loop = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(length)),
            let attackOut = attack.floatChannelData,
            let loopOut = loop.floatChannelData
        else { return whole }
        attack.frameLength = AVAudioFrameCount(start + length)
        loop.frameLength = AVAudioFrameCount(length)

        /// Loudness over a quarter of a second, across every channel.
        func level(from: Int) -> Float {
            var sum: Float = 0
            for channel in 0..<channels {
                let input = source[channel]
                for i in from..<(from + fade) { sum += input[i] * input[i] }
            }
            return (sum / Float(fade * channels)).squareRoot()
        }
        // How much louder the loop's start is than its end; the gain rises (or falls) across
        // the loop to cancel that, so the end meets the start at the same loudness.
        let first = level(from: start)
        let last = level(from: start + length)
        let drift: Float = first > 0 && last > 0 ? min(2, max(0.5, first / last)) : 1
        func gain(_ i: Int) -> Float { 1 + (drift - 1) * Float(i) / Float(length) }

        for channel in 0..<channels {
            let input = source[channel]
            let head = attackOut[channel]
            let body = loopOut[channel]
            for i in 0..<start { head[i] = input[i] }
            for i in 0..<length {
                let value = input[start + i] * gain(i)
                head[start + i] = value
                if i < fade {
                    // Blend from the audio just past the loop (what the listener was hearing) into the loop.
                    let weight = Float(i) / Float(fade)
                    let fadeIn = ensemble ? weight.squareRoot() : weight
                    let fadeOut = ensemble ? (1 - weight).squareRoot() : 1 - weight
                    body[i] = value * fadeIn + input[start + length + i] * drift * fadeOut
                } else {
                    body[i] = value
                }
            }
        }
        return Sample(buffer: attack, root: root, loop: loop)
    }

    /// Reads an audio file into memory at 44.1 kHz, in mono or, for a stereo file, in stereo.
    private static func read(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let source = file.processingFormat
        guard let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(file.length)) else {
            return nil
        }
        do { try file.read(into: input) } catch { return nil }
        let target = source.channelCount >= 2 ? stereoFormat : format
        if source.sampleRate == target.sampleRate && source.channelCount == target.channelCount {
            return input
        }
        guard let converter = AVAudioConverter(from: source, to: target) else { return nil }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * target.sampleRate / source.sampleRate) + 4096
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var delivered = false
        var failure: NSError?
        let result = converter.convert(to: output, error: &failure) { _, status in
            if delivered {
                status.pointee = .endOfStream
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return input
        }
        return result != .error && failure == nil && output.frameLength > 0 ? output : nil
    }
}

/// Simple additive synthesis used only when a recording is missing.
private enum Synth {
    static func frequency(_ midi: Int) -> Double { 440 * pow(2, (Double(midi) - 69) / 12) }

    static func render(seconds: Double, _ value: (Double) -> Double) -> AVAudioPCMBuffer {
        let rate = SampleBank.format.sampleRate
        let count = max(1, Int(seconds * rate))
        let buffer = AVAudioPCMBuffer(pcmFormat: SampleBank.format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        var values = [Double](repeating: 0, count: count)
        var peak = 0.0
        for i in 0..<count {
            let v = value(Double(i) / rate)
            values[i] = v
            peak = max(peak, abs(v))
        }
        let gain = peak > 0 ? 0.8 / peak : 0
        let fade = min(count, Int(0.03 * rate))
        let out = buffer.floatChannelData![0]
        for i in 0..<count {
            var v = values[i] * gain
            if i >= count - fade { v *= Double(count - 1 - i) / Double(fade) }
            out[i] = Float(v)
        }
        return buffer
    }

    static func note(_ instrument: Instrument, midi: Int) -> AVAudioPCMBuffer {
        let f = frequency(midi)
        let w = 2 * Double.pi * f
        switch instrument {
        case .grand, .harpsichord, .harp:
            return render(seconds: 3.0) { t in
                var sum = 0.0
                for h in 1...6 {
                    let n = Double(h)
                    sum += sin(w * n * t) / n * exp(-t * (1.2 + 0.5 * n))
                }
                return sum * min(1, t / 0.004)
            }
        case .fmPiano:
            return render(seconds: 2.5) { t in
                let body = sin(w * t) * exp(-t * 1.5)
                let bell = 0.4 * sin(w * 2 * t) * exp(-t * 3) + 0.25 * sin(w * 7 * t) * exp(-t * 9)
                return (body + bell) * min(1, t / 0.003)
            }
        case .churchOrgan:
            // A principal chorus: strong fundamental and octave, weaker upper ranks.
            let ranks: [(Double, Double)] = [(1, 1), (2, 0.6), (3, 0.35), (4, 0.3), (5, 0.12), (6, 0.15), (8, 0.1)]
            return render(seconds: 4.0) { t in
                var sum = 0.0
                for (n, level) in ranks { sum += level * sin(w * n * t) }
                return sum * min(1, t / 0.04)
            }
        case .orchestra, .violin, .synthBrass, .synthPad, .synthLead,
            .flute, .oboe, .clarinet, .bassoon, .trumpet, .horn, .trombone, .tuba:
            return render(seconds: 4.0) { t in
                let vibrato = t + 0.0006 * sin(2 * Double.pi * 5.5 * t)
                var sum = 0.0
                for h in 1...8 {
                    let n = Double(h)
                    sum += sin(w * n * vibrato) / n
                }
                return sum * min(1, t / 0.12)
            }
        }
    }

    static func bass(midi: Int) -> AVAudioPCMBuffer {
        let w = 2 * Double.pi * frequency(midi)
        return render(seconds: 1.2) { t in
            var sum = 0.0
            for h in 1...4 {
                let n = Double(h)
                sum += sin(w * n * t) / pow(n, 1.5)
            }
            return sum * exp(-t * 3) * min(1, t / 0.004)
        }
    }

    static func drum(_ drum: Drum) -> AVAudioPCMBuffer {
        switch drum {
        case .kick:
            return render(seconds: 0.4) { t in
                // Pitch sweeps from 155 Hz down to 45 Hz.
                let phase = 2 * Double.pi * (45 * t + 110 / 30 * (1 - exp(-30 * t)))
                return sin(phase) * exp(-t * 9)
            }
        case .snare:
            return render(seconds: 0.25) { t in
                Double.random(in: -1...1) * 0.8 * exp(-t * 22) + sin(2 * Double.pi * 185 * t) * 0.5 * exp(-t * 18)
            }
        case .hat, .openhat:
            let decay: Double = drum == .hat ? 70 : 12
            var last = 0.0
            return render(seconds: drum == .hat ? 0.08 : 0.35) { t in
                // Differencing white noise removes the low end, which is what makes it sound metallic.
                let noise = Double.random(in: -1...1)
                let bright = noise - last
                last = noise
                return bright * exp(-t * decay)
            }
        }
    }
}
