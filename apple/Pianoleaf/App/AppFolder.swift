import Foundation

/// A folder of the person's own files. They show in the Files app, under the app's name.
struct AppFolder {
    static let songs = AppFolder(name: "Songs")
    static let backing = AppFolder(name: "Backing")
    static let voice = AppFolder(name: "Voice")

    let url: URL

    private init(name: String) {
        url = URL.documentsDirectory.appendingPathComponent(name, isDirectory: true)
    }

    func create() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func contains(_ file: URL) -> Bool {
        file.path.hasPrefix(url.path + "/")
    }

    /// The folder's visible files by name, or none if it does not exist yet.
    var files: [URL] { Self.files(in: url) }

    static func files(in folder: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        return (files ?? []).sorted {
            $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    /// Copies in a file picked in Files, replacing one with the same name, so that it stays available.
    func add(copyOf file: URL) throws -> URL {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        try create()
        let destination = url.appendingPathComponent(file.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: file, to: destination)
        return destination
    }
}
