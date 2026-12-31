import AVFoundation

/// Simple additive synthesis used only when a recording is missing.
enum Synth {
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
