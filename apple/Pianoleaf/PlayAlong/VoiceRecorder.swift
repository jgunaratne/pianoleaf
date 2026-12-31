import AVFoundation
import OSLog
import Observation
import UIKit

/// Records the person singing, tunes the take and plays it back.
@Observable
final class VoiceRecorder {
    enum State {
        case idle, recording, tuning
    }

    /// The song a take was sung along with. It is kept between launches, like the take itself.
    private struct Accompaniment {
        private static let fileKey = "voiceSongFile"
        private static let speedKey = "voiceSongSpeed"

        let file: String
        /// The speed the song was playing at.
        let speed: Double

        static var saved: Accompaniment? {
            get {
                guard let file = UserDefaults.standard.string(forKey: fileKey) else { return nil }
                let speed = UserDefaults.standard.double(forKey: speedKey)
                return Accompaniment(file: file, speed: speed > 0 ? speed : 1)
            }
            set {
                UserDefaults.standard.set(newValue?.file, forKey: fileKey)
                UserDefaults.standard.set(newValue?.speed, forKey: speedKey)
            }
        }
    }

    /// The longest take, in seconds.
    private static let limit = 120
    private static let rawTake = AppFolder.voice.url.appendingPathComponent("My voice.wav")
    private static let tunedTake = AppFolder.voice.url.appendingPathComponent("My voice, tuned.wav")

    private(set) var state = State.idle
    /// Whole seconds recorded so far.
    private(set) var seconds = 0
    private(set) var isPlaying = false
    private(set) var hasTake = FileManager.default.fileExists(atPath: rawTake.path)
    /// True when a tuned take is ready to play.
    private(set) var hasTunedTake = FileManager.default.fileExists(atPath: tunedTake.path)
    var scale = VoiceScale.major { didSet { retune() } }
    var strength = TuneStrength.strong { didSet { retune() } }
    /// When on and a song is chosen, recording restarts the song so the person can sing along, and the take is tuned to
    /// the song's own notes.
    var followsSong = true

    private let audio: AudioEngine
    private let player: SongPlayer
    private let library: SongLibrary
    private let beat: Beat
    private let alerts: Alerts

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var playback: AVAudioPlayer?
    @ObservationIgnored private var timer: Timer?
    /// The tuning settings changed while a take was being tuned; tune it again afterwards.
    @ObservationIgnored private var needsRetune = false
    /// True while the take is playing together with the song it was sung to.
    @ObservationIgnored private var playsWithSong = false

    init(audio: AudioEngine, player: SongPlayer, library: SongLibrary, beat: Beat, alerts: Alerts) {
        self.audio = audio
        self.player = player
        self.library = library
        self.beat = beat
        self.alerts = alerts
    }

    /// The song the current take was sung along with, if it is still in the library.
    private var takeSong: Song? {
        guard hasTake, let file = Accompaniment.saved?.file else { return nil }
        return library.songs.first { $0.url.lastPathComponent == file }
    }

    /// What the voice is tuned to, for display: "C major".
    var target: String {
        if let song = takeSong { return "the melody of \(song.title)" }
        return scale == .chromatic
            ? "the nearest note" : "\(MusicTheory.names[beat.key]) \(scale.title.lowercased())"
    }

    // MARK: Recording

    /// Starts a recording, or stops the one in progress and tunes it.
    func toggleRecording() {
        switch state {
        case .recording: finish()
        case .tuning: break
        case .idle:
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async { self?.start(allowed: granted) }
            }
        }
    }

    /// Ends a take sung along with a song that has just ended. Returns false if there is none.
    func finishIfSingingAlong() -> Bool {
        guard state == .recording, Accompaniment.saved != nil else { return false }
        finish()
        return true
    }

    private func start(allowed: Bool) {
        guard allowed else {
            alerts.message =
                "Pianoleaf needs the microphone to record your voice. Allow it in Settings > Privacy & Security > Microphone."
            return
        }
        guard state == .idle else { return }
        stopPlayback()
        do {
            try AppFolder.voice.create()
            audio.setRecording(true)
            let recorder = try AVAudioRecorder(url: Self.rawTake, settings: VoiceTuner.fileSettings)
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
        } catch {
            audio.setRecording(false)
            alerts.message = "Recording could not start. \(error.localizedDescription)"
            return
        }
        if followsSong, let song = player.song {
            // Start the song from the top, so the take lines up with its notes.
            Accompaniment.saved = Accompaniment(file: song.url.lastPathComponent, speed: player.speed)
            player.stop()
            player.play()
        } else {
            Accompaniment.saved = nil
        }
        hasTake = true
        hasTunedTake = false
        seconds = 0
        state = .recording
        startTimer()
    }

    private func finish() {
        if Accompaniment.saved != nil { player.stop() }
        recorder?.stop()
        recorder = nil
        audio.setRecording(false)
        state = .idle
        tune(announce: true)
    }

    // MARK: Tuning

    /// Tunes the take again after a change of key, scale or strength.
    func retune() {
        tune(announce: false)
    }

    /// `announce` reports how the singing compared with the notes.
    private func tune(announce: Bool) {
        guard state != .recording, hasTake else { return }
        if state == .tuning {
            needsRetune = true
            return
        }
        stopPlayback()
        state = .tuning
        let (key, scale, strength, target) = (beat.key, scale, strength, target)
        let (song, speed) = (takeSong, Accompaniment.saved?.speed ?? 1)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result {
                try VoiceTuner.tune(
                    input: Self.rawTake, output: Self.tunedTake, key: key, scale: scale, strength: strength,
                    melody: song.map { Self.melody(of: $0, speed: speed) } ?? [])
            }
            DispatchQueue.main.async { self?.finishTuning(result, target: target, announce: announce) }
        }
    }

    /// The notes to tune to in a take sung along with a song; none if it cannot be read, which tunes to the scale.
    private static func melody(of song: Song, speed: Double) -> [Int?] {
        do {
            return VoiceTuner.melody(of: try MIDIFile.load(song.url).retimed(song.sections), speed: speed)
        } catch {
            Logger.app.error("The melody of \(song.title) could not be read: \(error)")
            return []
        }
    }

    private func finishTuning(_ result: Result<VoiceTuner.Summary, Error>, target: String, announce: Bool) {
        state = .idle
        if needsRetune {
            needsRetune = false
            tune(announce: announce)
            return
        }
        switch result {
        case .success(let summary):
            hasTunedTake = true
            guard announce else { return }
            let cents = Int(summary.averageError.rounded())
            alerts.message =
                "Your voice is tuned to \(target). You were \(cents) cents from the note on average (100 cents is a semitone). Choose Play tuned to hear it."
        case .failure(let error):
            hasTunedTake = false
            alerts.message = Self.explanation(of: error)
        }
    }

    private static func explanation(of error: Error) -> String {
        switch error {
        case VoiceTuner.Failure.noPitch:
            "No sung notes were found in the recording. Sing closer to the \(UIDevice.current.model) and hold each note a little longer."
        case VoiceTuner.Failure.tooShort:
            "The recording is too short to tune. Record at least a second."
        default:
            "The recording could not be tuned."
        }
    }

    // MARK: Playing back

    /// Plays the tuned take, or the take as it was sung; stops it if it is playing.
    func togglePlayback(tuned: Bool) {
        if isPlaying {
            let withSong = playsWithSong
            stopPlayback()
            if withSong { player.stop() }
            return
        }
        guard state == .idle else { return }
        do {
            let playback = try AVAudioPlayer(contentsOf: tuned ? Self.tunedTake : Self.rawTake)
            playback.prepareToPlay()
            audio.start()
            // A take sung along with a song plays back with that song, from the top and at the speed it was sung at, so
            // the voice and the notes line up again.
            if let song = takeSong {
                player.speed = Accompaniment.saved?.speed ?? 1
                player.select(song)
                playsWithSong = player.song?.id == song.id
            }
            guard playback.play() else { throw CocoaError(.fileReadUnknown) }
            self.playback = playback
            isPlaying = true
            startTimer()
        } catch {
            alerts.message = "The recording could not be played. \(error.localizedDescription)"
        }
    }

    private func stopPlayback() {
        playback?.stop()
        playback = nil
        playsWithSong = false
        isPlaying = false
    }

    // MARK: Keeping time

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Updates the recording clock, ends a take at the limit and notices playback ending.
    private func tick() {
        if state == .recording, let recorder {
            let elapsed = Int(recorder.currentTime)
            if elapsed != seconds { seconds = elapsed }
            if elapsed >= Self.limit { finish() }
        } else if isPlaying {
            if playback?.isPlaying != true { stopPlayback() }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }
}
