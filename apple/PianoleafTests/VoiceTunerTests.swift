import AVFoundation
import Testing

@testable import Pianoleaf

struct VoiceTunerTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Writes a steady tone, with a few overtones as a voice has, and returns its file.
    private func recording(midi: Double, seconds: Double, loudness: Float = 0.3) throws -> URL {
        let url = folder.appendingPathComponent("take.wav")
        let file = try AVAudioFile(forWriting: url, settings: VoiceTuner.fileSettings)
        let count = AVAudioFrameCount(seconds * 44_100)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count))
        buffer.frameLength = count
        let samples = try #require(buffer.floatChannelData?[0])
        let step = 2 * Double.pi * 440 * pow(2, (midi - 69) / 12) / 44_100
        for i in 0..<Int(count) {
            let phase = step * Double(i)
            samples[i] = loudness * Float(sin(phase) + 0.5 * sin(2 * phase) + 0.25 * sin(3 * phase))
        }
        try file.write(from: buffer)
        return url
    }

    @Test func pullsAFlatNoteToTheScale() throws {
        let output = folder.appendingPathComponent("tuned.wav")
        // 40 cents flat of A3.
        let summary = try VoiceTuner.tune(
            input: recording(midi: 56.6, seconds: 2), output: output, key: 0, scale: .major, strength: .robot)
        #expect(abs(summary.averageError - 40) < 8)
        #expect(FileManager.default.fileExists(atPath: output.path))

        // Tuned again, there is almost nothing left to correct.
        let again = try VoiceTuner.tune(
            input: output, output: folder.appendingPathComponent("again.wav"), key: 0, scale: .major, strength: .robot)
        #expect(again.averageError < 12)
    }

    @Test func saysWhenNothingWasSung() throws {
        let silence = try recording(midi: 57, seconds: 2, loudness: 0)
        #expect(throws: VoiceTuner.Failure.noPitch) {
            try VoiceTuner.tune(
                input: silence, output: folder.appendingPathComponent("x.wav"), key: 0, scale: .major, strength: .robot)
        }
    }
}
