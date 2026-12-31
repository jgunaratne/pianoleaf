import Foundation

/// Which instrument plays each part of a song. Nil plays the part on the keyboard's instrument.
enum PartInstruments {
    private static let violin = 40

    /// The person's own choices for the song, or else the instruments its file asks for.
    static func load(for parts: [SongPart], in song: Song) -> [Instrument?] {
        let saved = UserDefaults.standard.stringArray(forKey: key(song)) ?? []
        return saved.count == parts.count ? saved.map { Instrument(rawValue: $0) } : defaults(for: parts, in: song)
    }

    static func save(_ instruments: [Instrument?], for song: Song) {
        UserDefaults.standard.set(instruments.map { $0?.rawValue ?? "" }, forKey: key(song))
    }

    static func forget(for song: Song) {
        UserDefaults.standard.removeObject(forKey: key(song))
    }

    /// The instruments a song's file asks for.
    static func defaults(for parts: [SongPart], in song: Song) -> [Instrument?] {
        let violins = parts.filter { $0.program == violin }.count
        return parts.map { part in
            let name = part.name.lowercased()
            // Some files name the wrong instrument for a part; the song list corrects those.
            if let correction = song.instruments[name].flatMap(Instrument.init(rawValue:)) { return correction }
            // No instrument named, or plain piano: play it on whatever the keyboard is set to.
            guard let program = part.program, program != 0 else { return nil }
            // Several violin parts are an orchestra's sections; only a part marked solo is one player.
            if program == violin && violins > 1 && !name.contains("solo") { return .orchestra }
            return Instrument.forProgram(program)
        }
    }

    private static func key(_ song: Song) -> String { "parts." + song.url.lastPathComponent }
}
