import AVFoundation
import Observation

/// Plays a recording, round and round, to play along with.
@Observable
final class BackingPlayer {
    private(set) var tracks: [BackingTrack] = []
    private(set) var current: BackingTrack?
    private(set) var isPlaying = false
    var volume = 0.6 { didSet { player?.volume = Float(volume) } }

    private let audio: AudioEngine
    private let alerts: Alerts
    @ObservationIgnored private var player: AVAudioPlayer?

    init(audio: AudioEngine, alerts: Alerts) {
        self.audio = audio
        self.alerts = alerts
        reload()
    }

    func isImported(_ track: BackingTrack) -> Bool { AppFolder.backing.contains(track.url) }

    func select(_ track: BackingTrack) {
        do {
            if player?.url != track.url {
                player?.stop()
                let player = try AVAudioPlayer(contentsOf: track.url)
                player.numberOfLoops = -1
                self.player = player
            }
            current = track
            audio.start()
            player?.volume = Float(volume)
            isPlaying = player?.play() ?? false
        } catch {
            unload()
            alerts.message = "\(track.title) could not be played. Try an MP3, M4A or WAV file."
        }
    }

    /// Pauses the track, or carries on with it.
    func toggle() {
        if isPlaying {
            player?.pause()
            isPlaying = false
        } else if let track = current ?? tracks.first {
            select(track)
        } else {
            alerts.message = "There is no backing track yet. Import one from Files."
        }
    }

    /// Copies an audio file picked in Files into the app and plays it.
    func add(copyOf file: URL) {
        do {
            let copy = try AppFolder.backing.add(copyOf: file)
            // The file may have replaced the one that is playing.
            unload()
            reload()
            if let track = tracks.first(where: { $0.url.lastPathComponent == copy.lastPathComponent && isImported($0) })
            {
                select(track)
            }
        } catch {
            alerts.message = "\(file.lastPathComponent) could not be imported. \(error.localizedDescription)"
        }
    }

    func remove(_ track: BackingTrack) {
        guard isImported(track) else { return }
        if current?.id == track.id { unload() }
        do {
            try FileManager.default.removeItem(at: track.url)
        } catch {
            alerts.message = "\(track.title) could not be removed. \(error.localizedDescription)"
        }
        reload()
    }

    private func unload() {
        player?.stop()
        player = nil
        isPlaying = false
        current = nil
    }

    private func reload() {
        tracks =
            audio.bank.bundledTracks
            + AppFolder.backing.files.map { file in
                BackingTrack(id: file.path, title: file.deletingPathExtension().lastPathComponent, url: file)
            }
    }
}
