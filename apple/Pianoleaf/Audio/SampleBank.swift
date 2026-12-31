import AVFoundation
import OSLog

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
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Samples") else { return }
        let manifest: Manifest
        do {
            let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            // Every instrument then plays on the built-in synthesiser.
            Logger.app.fault("The list of recordings could not be read: \(error)")
            return
        }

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
        let input: AVAudioPCMBuffer
        do {
            let file = try AVAudioFile(forReading: url)
            let length = AVAudioFrameCount(file.length)
            guard length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: length)
            else { return nil }
            try file.read(into: buffer)
            input = buffer
        } catch {
            Logger.app.error("\(url.lastPathComponent) could not be read: \(error)")
            return nil
        }
        let source = input.format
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
