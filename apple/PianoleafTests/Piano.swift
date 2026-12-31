import Foundation

@testable import Pianoleaf

/// The model as the tests use it, so that they describe behaviour rather than structure.
@MainActor
final class Piano {
    private let model = PianoModel()

    var held: Set<Int> { model.keyboard.held }
    var notes: [PlayedNote] { model.staff.notes }
    var firstWhite: Int { model.keyboard.firstWhite }
    var visibleWhites: Int { model.keyboard.visibleWhites }
    var instrument: Instrument {
        get { model.keyboard.instrument }
        set { model.keyboard.instrument = newValue }
    }
    var reverb: Reverb { model.keyboard.reverb }
    func press(_ midi: Int) { model.keyboard.press(midi) }
    func release(_ midi: Int) { model.keyboard.release(midi) }
    func zoom(in zoomIn: Bool) { model.keyboard.zoom(in: zoomIn) }
    func scroll(to white: Int) { model.keyboard.scroll(toWhite: white) }
    func fit(width: CGFloat) { model.keyboard.fit(width: width) }

    var songs: [Song] { model.library.songs }
    var currentSong: Song? { model.player.song }
    var isPlaying: Bool { model.player.isPlaying }
    var progress: Double { model.player.progress }
    var tempo: Int? { model.player.tempo }
    var speed: Double {
        get { model.player.speed }
        set { model.player.speed = newValue }
    }
    var songKeys: Set<Int> { model.player.keys }
    var parts: [Instrument?] { model.player.instruments }
    func select(_ song: Song) { model.player.select(song) }
    func togglePlaying() { model.player.toggle() }
    func stop() { model.player.stop() }
    func scrub(to fraction: Double) { model.player.scrub(to: fraction) }
    func endScrub() { model.player.endScrub() }
    func setPart(_ index: Int, to instrument: Instrument?) { model.player.setInstrument(instrument, forPart: index) }
    func followKeyboard() { model.player.followKeyboard() }
    func resetParts() { model.player.resetInstruments() }

    func isImported(_ song: Song) -> Bool { model.library.isImported(song) }
    func importSong(from url: URL) { model.importSong(from: url) }
    func write(_ style: MusicStyle, _ mood: MusicMood) { model.writeSong(style: style, mood: mood) }
    func remove(_ song: Song) { model.remove(song) }

    var beatOn: Bool {
        get { model.beat.isOn }
        set { model.beat.isOn = newValue }
    }
    var beatPulse: Int? { model.beat.pulse }
    func toggleBacking() { model.backing.toggle() }
    var message: String? { model.alerts.message }
}
