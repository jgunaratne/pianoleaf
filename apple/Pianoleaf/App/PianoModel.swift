import Foundation
import Observation

/// The whole app's state, made of one object for each thing the app does. This connects them; what each does is in its
/// own file.
@Observable
final class PianoModel {
    let alerts = Alerts()
    let staff = Staff()
    let library = SongLibrary()
    let keyboard: Keyboard
    let player: SongPlayer
    let beat: Beat
    let backing: BackingPlayer
    let voice: VoiceRecorder

    init() {
        let audio = AudioEngine()
        beat = Beat(audio: audio)
        keyboard = Keyboard(audio: audio, staff: staff, beat: beat)
        player = SongPlayer(audio: audio, staff: staff, keyboard: keyboard, alerts: alerts)
        backing = BackingPlayer(audio: audio, alerts: alerts)
        voice = VoiceRecorder(audio: audio, player: player, library: library, beat: beat, alerts: alerts)

        // The voice is tuned to the key the beat is in.
        beat.onKeyChange = { [weak voice] in voice?.retune() }
        // A take sung along with the song ends when the song does.
        player.onEnd = { [weak voice] in voice?.finishIfSingingAlong() ?? false }
    }

    /// Looks again for songs, which may have been added or removed in the Files app.
    func reloadSongs() {
        library.reload()
        if let song = player.song, !library.songs.contains(where: { $0.id == song.id }) { player.clear() }
    }

    /// Copies a MIDI file picked in Files into the app and plays it.
    func importSong(from file: URL) {
        do {
            if let song = try library.add(copyOf: file) { player.select(song) }
        } catch {
            alerts.message = "\(file.lastPathComponent) could not be imported. \(error.localizedDescription)"
        }
    }

    /// Writes a new piece, saves it with the person's songs and plays it.
    func writeSong(style: MusicStyle, mood: MusicMood) {
        do {
            if let song = try library.write(style: style, mood: mood) { player.select(song) }
        } catch {
            alerts.message = "The new song could not be saved. \(error.localizedDescription)"
        }
    }

    func remove(_ song: Song) {
        if player.song?.id == song.id { player.clear() }
        do {
            try library.remove(song)
        } catch {
            alerts.message = "\(song.title) could not be removed. \(error.localizedDescription)"
        }
    }
}
