import Foundation
import OSLog
import Observation

/// The songs that can be played: the included ones, and the person's own.
@Observable
final class SongLibrary {
    /// An entry of `Songs/songs.json`.
    private struct Entry: Decodable {
        let file: String
        let title: String
        let detail: String
        var sections: [SongSection]?
        var tempo: Int?
        var instruments: [String: String]?
    }

    /// MIDI files are recognised by these file extensions.
    private static let fileExtensions: Set<String> = ["mid", "midi", "kar"]

    /// The included songs first, in the order of `songs.json`, then the person's own by name.
    private(set) var songs: [Song] = []

    @ObservationIgnored private lazy var included = Self.includedSongs()

    init() {
        do {
            // The folder exists from first launch so that it shows up in the Files app.
            try AppFolder.songs.create()
        } catch {
            Logger.app.error("The Songs folder could not be made: \(error)")
        }
        reload()
    }

    /// Finds the songs again. The person's own may have changed in the Files app.
    func reload() {
        let list =
            included
            + Self.songFiles(AppFolder.songs.files).map { file in
                Song(id: file.path, title: Self.title(of: file), detail: "Your song", url: file)
            }
        if list != songs { songs = list }
    }

    func isImported(_ song: Song) -> Bool { AppFolder.songs.contains(song.url) }

    /// Adds a copy of a MIDI file.
    func add(copyOf file: URL) throws -> Song? {
        find(try AppFolder.songs.add(copyOf: file))
    }

    /// Writes a new piece and adds it.
    func write(style: MusicStyle, mood: MusicMood) throws -> Song? {
        let piece = MusicGenerator.generate(style: style, mood: mood)
        try AppFolder.songs.create()
        var file = AppFolder.songs.url.appendingPathComponent(piece.title + ".mid")
        var copy = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = AppFolder.songs.url.appendingPathComponent("\(piece.title) \(copy).mid")
            copy += 1
        }
        try piece.midi.write(to: file)
        return find(file)
    }

    /// Deletes one of the person's own songs.
    func remove(_ song: Song) throws {
        guard isImported(song) else { return }
        try FileManager.default.removeItem(at: song.url)
        reload()
    }

    private func find(_ file: URL) -> Song? {
        reload()
        return songs.first { isImported($0) && $0.url.lastPathComponent == file.lastPathComponent }
    }

    /// The songs described in `songs.json`, then any other MIDI file put in the project's Songs folder.
    private static func includedSongs() -> [Song] {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Songs") else { return [] }
        var entries: [Entry] = []
        do {
            let data = try Data(contentsOf: folder.appendingPathComponent("songs.json"))
            entries = try JSONDecoder().decode([Entry].self, from: data)
        } catch {
            Logger.app.fault("songs.json could not be read: \(error)")
        }
        let files = songFiles(AppFolder.files(in: folder))
        let present = Set(files.map(\.lastPathComponent))
        let described = Set(entries.map(\.file))
        return entries.filter { present.contains($0.file) }.map { entry in
            let url = folder.appendingPathComponent(entry.file)
            return Song(
                id: url.path, title: entry.title, detail: entry.detail, url: url,
                sections: entry.sections ?? [], tempo: entry.tempo, instruments: entry.instruments ?? [:])
        }
            + files.filter { !described.contains($0.lastPathComponent) }.map { file in
                Song(id: file.path, title: title(of: file), detail: "Added to the Songs folder", url: file)
            }
    }

    private static func songFiles(_ files: [URL]) -> [URL] {
        files.filter { fileExtensions.contains($0.pathExtension.lowercased()) }
    }

    /// A readable title from a file name: "fur_elise.mid" becomes "fur elise".
    private static func title(of file: URL) -> String {
        file.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
