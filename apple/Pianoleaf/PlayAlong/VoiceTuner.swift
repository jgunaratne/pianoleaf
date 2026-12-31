import AVFoundation
import Accelerate

/// The notes a voice is tuned to, relative to the key.
enum VoiceScale: String, CaseIterable, Identifiable {
    case major, minor, chromatic

    var id: String { rawValue }
    var title: String {
        switch self {
        case .major: return "Major"
        case .minor: return "Minor"
        case .chromatic: return "All notes"
        }
    }

    /// Semitones above the key note that belong to the scale.
    var steps: Set<Int> {
        switch self {
        case .major: return [0, 2, 4, 5, 7, 9, 11]
        case .minor: return [0, 2, 3, 5, 7, 8, 10]
        case .chromatic: return Set(0..<12)
        }
    }
}

/// How firmly the voice is pulled onto each note.
enum TuneStrength: String, CaseIterable, Identifiable {
    case gentle, strong, robot

    var id: String { rawValue }
    var title: String {
        switch self {
        case .gentle: return "Gentle"
        case .strong: return "Strong"
        case .robot: return "Robot"
        }
    }

    /// The share of the pitch error that is removed.
    fileprivate var amount: Double { self == .gentle ? 0.7 : 1 }
    /// Seconds the correction takes to follow a new note. Zero snaps at once, which gives the hard, stepped sound of
    /// heavy auto-tune.
    fileprivate var glide: Double {
        switch self {
        case .gentle: return 0.08
        case .strong: return 0.035
        case .robot: return 0
        }
    }
}

/// Tunes a recorded voice: it follows the pitch of the singing, works out which note of the scale each moment is
/// closest to, and shifts the pitch onto that note.
enum VoiceTuner {
    struct Summary {
        /// The share of the recording (0...1) in which a sung pitch was found.
        let sung: Double
        /// How far the singing was from the note it was tuned to on average, in cents (hundredths of a semitone).
        let averageError: Double
    }

    enum Failure: Error {
        case unreadable
        case tooShort
        case noPitch
        case renderFailed
    }

    private static let rate = 44100.0
    /// The pitch is measured every 10 ms...
    private static let hop = 441
    /// ...over a window of about 46 ms.
    private static let window = 2048

    /// Reads `input` (mono, 44.1 kHz), tunes it and writes the result to `output`.
    ///
    /// `melody` is the note of a song's tune at each 10 ms step of the recording, for a take sung along with that song
    /// (see `melody(of:speed:)`). Where it has a note, the voice is tuned to that note; elsewhere, and when it is
    /// empty, to the nearest note of the scale.
    static func tune(
        input: URL, output: URL, key: Int, scale: VoiceScale, strength: TuneStrength,
        melody: [Int?] = []
    ) throws -> Summary {
        let voice = try read(input)
        guard let samples = voice.floatChannelData?[0] else { throw Failure.unreadable }
        let pitches = smoothed(track(samples, count: Int(voice.frameLength)))
        let sung = pitches.compactMap { $0 }
        guard !pitches.isEmpty else { throw Failure.tooShort }
        guard sung.count >= 10 else { throw Failure.noPitch }

        let (cents, averageError) = corrections(pitches, melody: melody, key: key, scale: scale, strength: strength)
        let tuned = try render(voice, cents: cents)
        do {
            if FileManager.default.fileExists(atPath: output.path) { try FileManager.default.removeItem(at: output) }
            let file = try AVAudioFile(forWriting: output, settings: fileSettings)
            try file.write(from: tuned)
        } catch {
            throw Failure.renderFailed
        }

        return Summary(sung: Double(sung.count) / Double(pitches.count), averageError: averageError)
    }

    /// 16-bit mono 44.1 kHz, for both the recording and the tuned file.
    static var fileSettings: [String: Any] {
        [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
    }

    private static func read(_ url: URL) throws -> AVAudioPCMBuffer {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { throw Failure.unreadable }
        let format = file.processingFormat
        guard format.sampleRate == rate, format.channelCount == 1,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
        else { throw Failure.unreadable }
        do { try file.read(into: buffer) } catch { throw Failure.unreadable }
        return buffer
    }

    // MARK: Following the pitch

    /// The sung pitch every 10 ms as a fractional MIDI note, or nil where nothing is sung (silence, breath,
    /// consonants). Entry `i` describes the audio centred on sample `i * hop + window / 2`.
    private static func track(_ samples: UnsafePointer<Float>, count: Int) -> [Double?] {
        // Search from 70 Hz (a low bass voice) to 800 Hz (a high soprano).
        let shortest = Int(rate / 800)
        let longest = Int(rate / 70)
        let frames = (count - window - longest) / hop
        guard frames > 0 else { return [] }
        var pitches: [Double?] = []
        pitches.reserveCapacity(frames)
        var scores = [Float](repeating: 0, count: longest - shortest + 1)

        for frame in 0..<frames {
            let start = samples + frame * hop
            var energy: Float = 0
            vDSP_svesq(start, 1, &energy, vDSP_Length(window))
            // Too quiet to be singing.
            guard (energy / Float(window)).squareRoot() > 0.005 else {
                pitches.append(nil)
                continue
            }
            // How well the sound matches itself shifted by each possible period.
            for index in scores.indices {
                let shifted = start + shortest + index
                var cross: Float = 0
                var shiftedEnergy: Float = 0
                vDSP_dotpr(start, 1, shifted, 1, &cross, vDSP_Length(window))
                vDSP_svesq(shifted, 1, &shiftedEnergy, vDSP_Length(window))
                scores[index] = shiftedEnergy > 0 ? cross / (energy * shiftedEnergy).squareRoot() : 0
            }
            let strongest = scores.max() ?? 0
            // A sung vowel repeats itself closely; noise does not.
            guard strongest >= 0.6 else {
                pitches.append(nil)
                continue
            }
            // A periodic sound matches equally well at two, three, ... periods. The pitch
            // is the shortest period with a peak nearly as strong as the strongest one.
            var best: Int?
            for index in 1..<(scores.count - 1)
            where scores[index] >= 0.9 * strongest && scores[index] >= scores[index - 1]
                && scores[index] > scores[index + 1]
            {
                best = index
                break
            }
            guard let best else {
                pitches.append(nil)
                continue
            }
            // Fit a parabola through the peak and its neighbours for a sub-sample period.
            let before = Double(scores[best - 1])
            let peak = Double(scores[best])
            let after = Double(scores[best + 1])
            let curvature = before - 2 * peak + after
            let period = Double(shortest + best) + (curvature != 0 ? 0.5 * (before - after) / curvature : 0)
            pitches.append(69 + 12 * log2(rate / period / 440))
        }
        return pitches
    }

    /// Replaces each reading with the middle one of its neighbours (50 ms), which removes the odd reading that jumped
    /// an octave.
    private static func smoothed(_ pitches: [Double?]) -> [Double?] {
        pitches.indices.map { index -> Double? in
            guard pitches[index] != nil else { return nil }
            let near = (max(0, index - 2)...min(pitches.count - 1, index + 2)).compactMap { pitches[$0] }.sorted()
            return near[near.count / 2]
        }
    }

    // MARK: Choosing the notes

    private static func nearestNote(to pitch: Double, key: Int, scale: VoiceScale) -> Int {
        let base = Int(pitch.rounded(.down))
        let allowed = ((base - 2)...(base + 3)).filter { scale.steps.contains((($0 - key) % 12 + 12) % 12) }
        return allowed.min { abs(Double($0) - pitch) < abs(Double($1) - pitch) } ?? Int(pitch.rounded())
    }

    /// The note of a song's tune at each 10 ms step of a take that was sung along with it. The song must have been
    /// started from its beginning when the recording began, playing at `speed` times its normal speed.
    ///
    /// The tune is taken to be the notes that carry lyrics when the song has lyrics, and otherwise the highest note
    /// sounding at each moment.
    static func melody(of song: ParsedSong, speed: Double) -> [Int?] {
        guard speed > 0 else { return [] }
        let sung = song.notes.filter { $0.lyric != nil }
        let tune = sung.isEmpty ? song.notes : sung
        let frames = Int((song.duration / speed + 1) * rate) / hop
        guard frames > 0 else { return [] }
        var result = [Int?](repeating: nil, count: frames)
        func frame(at songTime: Double) -> Int {
            Int(((songTime / speed) * rate - Double(window) / 2) / Double(hop))
        }
        for note in tune {
            // Carry each note on for a moment, so a singer who holds it slightly long stays on it.
            let first = max(0, frame(at: note.start))
            let last = min(frames - 1, frame(at: note.start + note.duration) + 8)
            guard first <= last else { continue }
            for index in first...last {
                result[index] = max(result[index] ?? 0, note.midi)
            }
        }
        return result
    }

    /// How far to shift the pitch at each 10 ms step, in cents, and how far the singing was from the notes it was tuned
    /// to on average.
    private static func corrections(
        _ pitches: [Double?], melody: [Int?], key: Int, scale: VoiceScale,
        strength: TuneStrength
    ) -> (cents: [Float], averageError: Double) {
        let follow = strength.glide > 0 ? 1 - exp(-Double(hop) / rate / strength.glide) : 1
        var target: Double?
        var current = 0.0
        var errorTotal = 0.0
        var errorCount = 0
        var cents: [Float] = []
        cents.reserveCapacity(pitches.count)
        for (index, pitch) in pitches.enumerated() {
            if let pitch {
                // The song's note here, moved to whichever octave the singer is in. If the
                // singer is far from it (more than three and a half semitones), they are
                // not singing the tune at this moment, so fall back to the scale.
                var songNote: Double?
                if index < melody.count, let note = melody[index] {
                    let inSingersOctave = Double(note) + 12 * ((pitch - Double(note)) / 12).rounded()
                    if abs(inSingersOctave - pitch) <= 3.5 { songNote = inSingersOctave }
                }
                if let songNote {
                    target = songNote
                } else {
                    let nearest = Double(nearestNote(to: pitch, key: key, scale: scale))
                    // Stay on the current note until another is clearly closer, so that
                    // vibrato around the midpoint between two notes does not flip back and forth.
                    if let held = target, abs(pitch - held) <= abs(pitch - nearest) + 0.3 {
                        // Keep the held note.
                    } else {
                        target = nearest
                    }
                }
                let goal = target ?? pitch
                errorTotal += abs(goal - pitch) * 100
                errorCount += 1
                current += ((goal - pitch) * strength.amount - current) * follow
            } else {
                // Between sung sounds, keep the last shift and let the next phrase choose afresh.
                target = nil
            }
            current = min(3.5, max(-3.5, current))
            cents.append(Float(current * 100))
        }
        return (cents, errorCount > 0 ? errorTotal / Double(errorCount) : 0)
    }

    // MARK: Shifting the pitch

    /// Plays the voice through a pitch shifter, faster than real time, changing the shift every 10 ms.
    private static func render(_ voice: AVAudioPCMBuffer, cents: [Float]) throws -> AVAudioPCMBuffer {
        let format = voice.format
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let shifter = AVAudioUnitTimePitch()
        engine.attach(player)
        engine.attach(shifter)
        engine.connect(player, to: shifter, format: format)
        engine.connect(shifter, to: engine.mainMixerNode, format: format)
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            try engine.start()
        } catch {
            throw Failure.renderFailed
        }
        defer { engine.stop() }
        player.scheduleBuffer(voice, at: nil, options: [], completionHandler: nil)
        player.play()

        // The shifter delays the sound; what comes out now went in `delay` samples ago.
        let delay = max(0, Int((shifter.latency * rate).rounded()))
        let length = Int(voice.frameLength)
        guard let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
            let chunk = AVAudioPCMBuffer(
                pcmFormat: engine.manualRenderingFormat,
                frameCapacity: engine.manualRenderingMaximumFrameCount),
            let out = result.floatChannelData?[0]
        else { throw Failure.renderFailed }
        result.frameLength = AVAudioFrameCount(length)

        var rendered = 0
        var stalls = 0
        while rendered < length + delay {
            let step = min(hop, length + delay - rendered)
            // The pitch reading for the audio now going through the shifter.
            let reading = (rendered - delay - window / 2) / hop
            shifter.pitch = cents[min(cents.count - 1, max(0, reading))]
            let status: AVAudioEngineManualRenderingStatus
            do { status = try engine.renderOffline(AVAudioFrameCount(step), to: chunk) } catch {
                throw Failure.renderFailed
            }
            switch status {
            case .success, .insufficientDataFromInputNode:
                guard let source = chunk.floatChannelData?[0] else { throw Failure.renderFailed }
                let produced = Int(chunk.frameLength)
                for index in 0..<produced {
                    // Drop the shifter's delay from the start so the result lines up with the recording.
                    let place = rendered + index - delay
                    if place >= 0 && place < length { out[place] = source[index] }
                }
                rendered += max(1, produced)
                stalls = 0
            case .cannotDoInCurrentContext:
                stalls += 1
                if stalls > 100 { throw Failure.renderFailed }
            default:
                throw Failure.renderFailed
            }
        }
        return result
    }
}
