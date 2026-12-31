import Foundation
import Testing

@testable import Pianoleaf

/// Plays the piano as a person would, and checks what they would see.
@MainActor
@Suite(.serialized)
struct PianoModelTests {
    private let piano = Piano()

    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    private func song(_ title: String) throws -> Song {
        try #require(piano.songs.first { $0.title.contains(title) })
    }

    @Test func aKeyLightsAndIsWrittenOnTheStaff() {
        piano.press(60)
        #expect(piano.held == [60])
        #expect(piano.notes.map(\.midi) == [60])
        #expect(piano.notes[0].end == nil)
        piano.release(60)
        #expect(piano.held.isEmpty)
        #expect(piano.notes[0].end != nil)
    }

    @Test func zoomingKeepsTheKeyboardInRange() {
        #expect(piano.visibleWhites == 36)
        for _ in 0..<10 { piano.zoom(in: true) }
        #expect(piano.visibleWhites == 8)
        piano.scroll(to: 99)
        #expect(piano.firstWhite == 28)
        for _ in 0..<10 { piano.zoom(in: false) }
        #expect(piano.visibleWhites == 36)
        #expect(piano.firstWhite == 0)
        piano.fit(width: 402)
        #expect(piano.visibleWhites == 8)
        #expect(piano.firstWhite == 14)
    }

    @Test func aPipeOrganGetsACathedral() {
        piano.instrument = .churchOrgan
        #expect(piano.reverb == .cathedral)
    }

    @Test func aSongPlaysPausesAndSeeks() async throws {
        piano.select(try song("Für Elise"))
        #expect(piano.isPlaying)
        #expect(piano.tempo == 65)
        try await wait(1.5)
        #expect(piano.progress > 0)
        #expect(piano.notes.contains { $0.fromSong })

        piano.togglePlaying()
        #expect(!piano.isPlaying)
        #expect(piano.songKeys.isEmpty)
        #expect(piano.notes.allSatisfy { $0.end != nil })

        piano.scrub(to: 0.5)
        #expect(piano.progress == 0.5)
        piano.endScrub()
        #expect(!piano.isPlaying)

        piano.togglePlaying()
        piano.scrub(to: 0.25)
        #expect(!piano.isPlaying)
        piano.endScrub()
        #expect(piano.isPlaying)

        piano.speed = 0.5
        #expect(try #require(piano.tempo) < 40)
        piano.stop()
        #expect(piano.progress == 0)
    }

    @Test func aSongStopsAtItsEnd() async throws {
        piano.select(try song("Happy Birthday"))
        piano.scrub(to: 0.99)
        piano.endScrub()
        #expect(piano.isPlaying)
        try await wait(3)
        #expect(!piano.isPlaying)
        #expect(piano.progress == 0)
    }

    @Test func instrumentsForPartsAreRemembered() throws {
        let spring = try song("Spring")
        piano.select(spring)
        piano.resetParts()
        #expect(piano.parts.first == .violin)
        #expect(piano.parts.dropFirst().allSatisfy { $0 == .orchestra })

        piano.setPart(0, to: .flute)
        piano.select(try song("Für Elise"))
        piano.select(spring)
        #expect(piano.parts.first == .flute)

        piano.followKeyboard()
        #expect(piano.parts.allSatisfy { $0 == nil })
        piano.resetParts()
        #expect(piano.parts.first == .violin)
        piano.stop()
    }

    @Test func aWrittenSongIsSavedAndCanBeRemoved() throws {
        let before = piano.songs.count
        piano.write(.lullaby, .calm)
        #expect(piano.songs.count == before + 1)
        let written = try #require(piano.currentSong)
        #expect(piano.isImported(written))
        #expect(piano.isPlaying)

        piano.remove(written)
        #expect(piano.songs.count == before)
        #expect(piano.currentSong == nil)
        #expect(!piano.isPlaying)
        #expect(piano.tempo == nil)
    }

    @Test func aFileThatIsNotMusicIsExplained() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("broken.mid")
        try Data("not music".utf8).write(to: url)
        piano.importSong(from: url)
        #expect(piano.message?.contains("could not be read") == true)
        #expect(piano.currentSong == nil)
        let imported = try #require(piano.songs.first { $0.title == "broken" })
        piano.remove(imported)
    }

    @Test func aMissingBackingTrackIsExplained() {
        piano.toggleBacking()
        #expect(piano.message?.contains("no backing track") == true)
    }

    @Test func theBeatCountsInFours() async throws {
        piano.beatOn = true
        try await wait(1.5)
        #expect(piano.beatPulse != nil)
        piano.beatOn = false
        #expect(piano.beatPulse == nil)
    }
}
