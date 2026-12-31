import AVFoundation
import QuartzCore
import SwiftUI

/// App state: the keyboard, the song player, the beat and the backing track.
final class PianoModel: ObservableObject {
    let audio: AudioEngine
    private let beat: BeatEngine

    // Keyboard
    @Published var instrument: Instrument = .grand {
        didSet {
            audio.instrument = instrument
            // A pipe organ belongs in a big stone room.
            if instrument == .churchOrgan && oldValue != .churchOrgan { reverb = .cathedral }
        }
    }
    /// The room the keyboard is heard in.
    @Published var reverb: Reverb = .hall {
        didSet { audio.reverb = reverb }
    }
    /// Keys under the player's fingers.
    @Published private(set) var held: Set<Int> = []
    /// Notes drawn on the staff, oldest first.
    @Published private(set) var notes: [PlayedNote] = []
    /// Index into `MusicTheory.whiteKeys` of the leftmost key on screen.
    @Published private(set) var firstWhite = 0
    /// How many white keys are on screen; 36 is the whole 61-key keyboard.
    @Published private(set) var visibleWhites = MusicTheory.whiteKeys.count

    // Song player
    @Published private(set) var songs: [Song] = []
    @Published private(set) var currentSongID: String?
    @Published private(set) var songPlaying = false
    /// Keys the song player is sounding now.
    @Published private(set) var songKeys: Set<Int> = []
    /// 0...1 through the current song.
    @Published private(set) var songProgress = 0.0
    /// The instruments' lines in the current song.
    @Published private(set) var songParts: [SongPart] = []
    /// The instrument chosen for each part; nil plays it on the keyboard's instrument.
    @Published private(set) var partInstruments: [Instrument?] = []
    /// Every note of the current song in miniature, for the overview under the staff.
    @Published private(set) var songOutline: SongOutline?
    @Published var songSpeed = 1.0 {
        didSet { updateSongTempo() }
    }
    /// Quarter notes a minute at the point the song has reached, including `songSpeed`.
    @Published private(set) var songTempo: Int?

    // Beat
    @Published var beatOn = false {
        didSet {
            if beatOn { beat.start() } else { beat.stop(); beatPulse = nil }
        }
    }
    @Published var bpm = 100.0 { didSet { syncBeat() } }
    @Published var styleID = BeatStyle.all[0].id { didSet { syncBeat() } }
    @Published var progressionID = Progression.all[0].id { didSet { syncBeat() } }
    @Published var key = 0 {
        didSet {
            syncBeat()
            tuneVoice(announce: false)
        }
    }
    @Published var drumsOn = true { didSet { syncBeat() } }
    @Published var bassOn = true { didSet { syncBeat() } }
    @Published var beatVolume = 0.7 { didSet { audio.beatVolume = Float(beatVolume) } }
    @Published private(set) var beatPulse: Int?

    // Backing track
    @Published private(set) var tracks: [BackingTrack] = []
    @Published private(set) var currentTrackID: String?
    @Published private(set) var backingPlaying = false
    @Published var backingVolume = 0.6 { didSet { backing?.volume = Float(backingVolume) } }

    @Published var message: String?

    // Voice
    enum VoiceState {
        case idle, recording, tuning
    }
    @Published private(set) var voiceState = VoiceState.idle
    /// Whole seconds recorded so far.
    @Published private(set) var voiceSeconds = 0
    /// True when a tuned take is ready to play.
    @Published private(set) var hasTunedVoice = false
    @Published private(set) var voicePlaying = false
    @Published var voiceScale = VoiceScale.major { didSet { tuneVoice(announce: false) } }
    @Published var tuneStrength = TuneStrength.strong { didSet { tuneVoice(announce: false) } }
    private var recorder: AVAudioRecorder?
    private var voicePlayer: AVAudioPlayer?
    private var voiceTimer: Timer?
    /// The tuning settings changed while a take was being tuned; tune it again afterwards.
    private var voiceNeedsRetune = false
    /// When on and a song is chosen, recording restarts the song so you can sing along, and the take is tuned to the
    /// song's own notes.
    @Published var voiceFollowsSong = true
    /// True while the tuned take is playing together with the song it was sung to.
    private var voicePlaysWithSong = false

    private var backing: AVAudioPlayer?
    private var nextNoteID = 0

    private struct Sounding {
        let midi: Int
        /// Identifies this note to the audio engine, so releasing it cannot cut a later strike of the same key.
        let token: Int?
        let end: Double
        /// When the key stops being lit: a little before the note ends, so that a key played twice in a row is seen to
        /// go dark and light up again.
        let lightEnd: Double
        let staffID: Int
    }
    private var parsedSong: ParsedSong?
    private var songPosition = 0.0
    private var nextSongNote = 0
    /// True while a finger is dragging along the song overview.
    private var scrubbing = false
    /// Whether the song was playing when the drag began, and so should carry on afterwards.
    private var resumeAfterScrub = false
    /// Index of the next note whose sound has not been asked for yet. It runs a little ahead of `nextSongNote`, which
    /// is where the keys and the staff have got to.
    private var nextAudioNote = 0
    /// Audio tokens of notes that have been asked for but not yet shown, by note index.
    private var pendingTokens: [Int: Int] = [:]
    private var sounding: [Sounding] = []
    private var songTimer: Timer?
    private var lastSongTick: CFTimeInterval = 0

    init() {
        audio = AudioEngine()
        beat = BeatEngine(audio: audio)
        beat.onBeat = { [weak self] beat in
            guard let self, self.beatOn else { return }
            self.beatPulse = beat
        }
        reloadTracks()
        reloadSongs()
        hasTunedVoice = FileManager.default.fileExists(atPath: Self.tunedVoice.path)
    }

    var style: BeatStyle { BeatStyle.all.first { $0.id == styleID } ?? BeatStyle.all[0] }
    var progression: Progression { Progression.all.first { $0.id == progressionID } ?? Progression.all[0] }
    var currentTrack: BackingTrack? { tracks.first { $0.id == currentTrackID } }
    var currentSong: Song? { songs.first { $0.id == currentSongID } }
    /// Where the current instrument's sound comes from, for display.
    var soundSource: String { audio.bank.source(of: instrument) }

    // MARK: Keyboard

    var firstMidi: Int { MusicTheory.whiteKeys[firstWhite] }
    var lastMidi: Int { MusicTheory.whiteKeys[firstWhite + visibleWhites - 1] }
    var showsWholeKeyboard: Bool { visibleWhites == MusicTheory.whiteKeys.count }

    /// `velocity` is how hard the key was struck, 0...1.
    func noteOn(_ midi: Int, velocity: Float = 1) {
        guard !held.contains(midi) else { return }
        held.insert(midi)
        audio.noteOn(midi, velocity: velocity)
        _ = addStaffNote(midi, beat: 60 / bpm, fromSong: false)
    }

    func noteOff(_ midi: Int) {
        guard held.remove(midi) != nil else { return }
        audio.noteOff(midi)
        if let index = notes.lastIndex(where: { $0.midi == midi && $0.end == nil && !$0.fromSong }) {
            notes[index].end = Date.timeIntervalSinceReferenceDate
        }
    }

    func releaseAll() {
        for midi in held { noteOff(midi) }
    }

    private func addStaffNote(_ midi: Int, beat: TimeInterval, fromSong: Bool, lyric: String? = nil) -> Int {
        let now = Date.timeIntervalSinceReferenceDate
        // Notes that ended this long ago have scrolled off the staff.
        notes.removeAll { ($0.end ?? now) < now - 25 }
        nextNoteID += 1
        notes.append(
            PlayedNote(
                id: nextNoteID, midi: midi, start: now, end: nil, beat: beat, fromSong: fromSong,
                lyric: lyric))
        return nextNoteID
    }

    /// Moves the visible part of the keyboard so that it starts at this white key.
    func scrollKeyboard(toWhite index: Int) {
        let target = min(MusicTheory.whiteKeys.count - visibleWhites, max(0, index))
        guard target != firstWhite else { return }
        releaseAll()
        firstWhite = target
    }

    var canZoomIn: Bool { visibleWhites > 8 }
    var canZoomOut: Bool { !showsWholeKeyboard }

    /// Shows an octave fewer (bigger keys) or an octave more, keeping the middle in place.
    func zoomKeyboard(in zoomIn: Bool) {
        let total = MusicTheory.whiteKeys.count
        let target = min(total, max(8, visibleWhites + (zoomIn ? -7 : 7)))
        guard target != visibleWhites else { return }
        releaseAll()
        let middle = firstWhite + visibleWhites / 2
        visibleWhites = target
        firstWhite = min(total - target, max(0, middle - target / 2))
    }

    /// Shows as many keys as fit at a size a fingertip can hit, starting near middle C.
    func fitKeyboard(width: CGFloat) {
        let total = MusicTheory.whiteKeys.count
        var target = total
        while target > 8, width / CGFloat(target) < 42 { target = max(8, target - 7) }
        guard target != visibleWhites else { return }
        releaseAll()
        let middleC = MusicTheory.whiteKeys.firstIndex(of: 60) ?? 0
        visibleWhites = target
        firstWhite = min(total - target, max(0, middleC - (target - 8) / 2))
    }

    // MARK: Songs

    private static var songFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Songs", isDirectory: true)
    }

    private struct BundledSong: Decodable {
        let file: String
        let title: String
        let detail: String
        var sections: [SongSection]?
        var tempo: Int?
        var instruments: [String: String]?
    }

    /// MIDI files are recognised by these file extensions.
    private static let songExtensions: Set<String> = ["mid", "midi", "kar"]

    private static func songFiles(in folder: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return
            files
            .filter { songExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// A readable title from a file name: "fur_elise.mid" becomes "fur elise".
    private static func title(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Rebuilds the song list from three places:
    /// 1. the songs described in `Songs/songs.json` in the app, in that order;
    /// 2. any other MIDI file dropped into the project's `Piano/Songs` folder before building;
    /// 3. MIDI files in the app's own Songs folder on the iPad (imported in the app, or copied in with the Files app
    ///    under On My iPhone or iPad > Pianoleaf > Songs).
    func reloadSongs() {
        var list: [Song] = []
        if let folder = Bundle.main.resourceURL?.appendingPathComponent("Songs") {
            var described: Set<String> = []
            if let data = try? Data(contentsOf: folder.appendingPathComponent("songs.json")),
                let bundled = try? JSONDecoder().decode([BundledSong].self, from: data)
            {
                for entry in bundled {
                    let url = folder.appendingPathComponent(entry.file)
                    described.insert(entry.file)
                    if FileManager.default.fileExists(atPath: url.path) {
                        list.append(
                            Song(
                                id: url.path, title: entry.title, detail: entry.detail, url: url,
                                sections: entry.sections ?? [], tempo: entry.tempo,
                                instruments: entry.instruments ?? [:]))
                    }
                }
            }
            for url in Self.songFiles(in: folder) where !described.contains(url.lastPathComponent) {
                list.append(
                    Song(id: url.path, title: Self.title(for: url), detail: "Added to the Songs folder", url: url))
            }
        }
        // The folder exists from first launch so that it shows up in the Files app.
        try? FileManager.default.createDirectory(at: Self.songFolder, withIntermediateDirectories: true)
        list += Self.songFiles(in: Self.songFolder).map {
            Song(id: $0.path, title: Self.title(for: $0), detail: "Your song", url: $0)
        }
        if list != songs { songs = list }
        // A song that was playing may have been removed in the Files app.
        if let id = currentSongID, !list.contains(where: { $0.id == id }) {
            stopSong()
            parsedSong = nil
            currentSongID = nil
            updateSongTempo()
        }
    }

    func isImported(_ song: Song) -> Bool {
        song.url.path.hasPrefix(Self.songFolder.path)
    }

    func select(_ song: Song) {
        stopSong()
        do {
            parsedSong = try MIDIFile.load(song.url).retimed(song.sections)
        } catch MIDIFile.Failure.noNotes {
            parsedSong = nil
            message = "\(song.title) has no notes to play."
        } catch {
            parsedSong = nil
            message = "\(song.title) could not be read. It needs to be a standard MIDI file (.mid)."
        }
        currentSongID = parsedSong == nil ? nil : song.id
        loadParts(for: song)
        updateSongTempo()
        if parsedSong != nil { playSong() }
    }

    func toggleSong() {
        if songPlaying {
            pauseSong()
        } else if parsedSong != nil {
            playSong()
        } else if let song = currentSong ?? songs.first {
            select(song)
        } else {
            message = "There are no songs yet. Choose Songs, then Import MIDI File."
        }
    }

    private func playSong() {
        guard parsedSong != nil, !songPlaying else { return }
        audio.start()
        songPlaying = true
        lastSongTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.008, repeats: true) { [weak self] _ in self?.songTick() }
        // Common mode keeps the song going while a menu or slider is being used.
        RunLoop.main.add(timer, forMode: .common)
        songTimer = timer
    }

    func pauseSong() {
        songTimer?.invalidate()
        songTimer = nil
        songPlaying = false
        silenceSong()
    }

    /// Stops and returns to the beginning.
    func stopSong() {
        pauseSong()
        songPosition = 0
        nextSongNote = 0
        nextAudioNote = 0
        songProgress = 0
        updateSongTempo()
    }

    private func silenceSong() {
        let now = Date.timeIntervalSinceReferenceDate
        for item in sounding { endStaffNote(item.staffID, at: now) }
        sounding.removeAll()
        // Stops the song's notes, including any asked for ahead of time, but not the
        // keys under the player's fingers.
        audio.silence(keeping: held)
        pendingTokens.removeAll()
        nextAudioNote = nextSongNote
        if !songKeys.isEmpty { songKeys = [] }
    }

    private func endStaffNote(_ id: Int, at time: TimeInterval) {
        if let index = notes.lastIndex(where: { $0.id == id }) { notes[index].end = time }
    }

    private func updateSongTempo() {
        let tempo = parsedSong.map { Int(($0.tempo(at: songPosition) * songSpeed).rounded()) }
        if tempo != songTempo { songTempo = tempo }
    }

    private func songTick() {
        guard let song = parsedSong, songPlaying else { return }
        let tick = CACurrentMediaTime()
        // A long stall (app in the background) must not fire a burst of notes.
        songPosition += min(0.1, tick - lastSongTick) * songSpeed
        lastSongTick = tick
        let now = Date.timeIntervalSinceReferenceDate

        // Ask for the sound of every note due in the next 60 ms, to start at its exact
        // time. The timer that drives this is too uneven to place fast notes itself.
        let horizon = songPosition + 0.06 * songSpeed
        while nextAudioNote < song.notes.count, song.notes[nextAudioNote].start <= horizon {
            let note = song.notes[nextAudioNote]
            let wait = max(0, (note.start - songPosition) / songSpeed)
            pendingTokens[nextAudioNote] = audio.noteOn(
                note.midi, velocity: note.velocity, after: wait,
                on: instrument(forPart: note.part),
                length: note.duration / songSpeed,
                glideFrom: note.glideFrom)
            nextAudioNote += 1
        }

        // Release the notes that have ended.
        var stillSounding: [Sounding] = []
        for item in sounding {
            if item.end <= songPosition {
                if let token = item.token, !held.contains(item.midi) { audio.noteOff(token: token) }
                endStaffNote(item.staffID, at: now)
            } else {
                stillSounding.append(item)
            }
        }
        sounding = stillSounding

        // Light the keys and write the notes that have now begun.
        while nextSongNote < song.notes.count, song.notes[nextSongNote].start <= songPosition {
            let note = song.notes[nextSongNote]
            let token = pendingTokens.removeValue(forKey: nextSongNote)
            nextSongNote += 1
            let staffID = addStaffNote(note.midi, beat: song.beat / songSpeed, fromSong: true, lyric: note.lyric)
            // The key goes dark for the last 80 ms of the note (measured on screen, so it is
            // the same at any speed), or for the last 40% of a very short note.
            let dark = min(0.08 * songSpeed, note.duration * 0.4)
            sounding.append(
                Sounding(
                    midi: note.midi, token: token, end: note.start + note.duration,
                    lightEnd: note.start + note.duration - dark, staffID: staffID))
        }
        let keys = Set(sounding.filter { $0.lightEnd > songPosition }.map { $0.midi })
        if keys != songKeys { songKeys = keys }

        let progress = song.duration > 0 ? min(1, songPosition / song.duration) : 0
        if abs(progress - songProgress) >= 0.001 { songProgress = progress }
        updateSongTempo()
        if nextSongNote >= song.notes.count && sounding.isEmpty {
            // A take sung along with the song ends when the song does.
            if voiceState == .recording && voiceSongFile != nil { finishRecording() } else { stopSong() }
        }
    }

    /// Copies a MIDI file picked in Files into the app and plays it.
    func importSong(from url: URL) {
        guard let destination = copyIntoApp(url, folder: Self.songFolder) else { return }
        reloadSongs()
        if let song = songs.first(where: { $0.url.path == destination.path }) { select(song) }
    }

    func remove(_ song: Song) {
        guard isImported(song) else { return }
        if currentSongID == song.id {
            stopSong()
            parsedSong = nil
            currentSongID = nil
            updateSongTempo()
        }
        try? FileManager.default.removeItem(at: song.url)
        reloadSongs()
    }

    // MARK: Beat

    private func syncBeat() {
        beat.apply(
            BeatEngine.Settings(
                bpm: bpm, style: style, progression: progression,
                key: key, drums: drumsOn, bass: bassOn))
    }

    // MARK: Backing track

    private static var backingFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backing", isDirectory: true)
    }

    private func reloadTracks() {
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: Self.backingFolder,
                includingPropertiesForKeys: nil)) ?? []
        let imported =
            files
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            .map { BackingTrack(id: $0.path, title: $0.deletingPathExtension().lastPathComponent, url: $0) }
        tracks = audio.bank.bundledTracks + imported
    }

    func isImported(_ track: BackingTrack) -> Bool {
        track.url.path.hasPrefix(Self.backingFolder.path)
    }

    func select(_ track: BackingTrack) {
        currentTrackID = track.id
        playBacking()
    }

    func toggleBacking() {
        if backingPlaying {
            backing?.pause()
            backingPlaying = false
        } else {
            playBacking()
        }
    }

    private func playBacking() {
        guard let track = currentTrack ?? tracks.first else {
            message = "There is no backing track yet. Choose Backing, then Import from Files."
            return
        }
        currentTrackID = track.id
        if backing?.url != track.url {
            backing?.stop()
            do {
                let player = try AVAudioPlayer(contentsOf: track.url)
                player.numberOfLoops = -1
                backing = player
            } catch {
                backing = nil
                backingPlaying = false
                message = "\(track.title) could not be played. Try an MP3, M4A or WAV file."
                return
            }
        }
        audio.start()
        backing?.volume = Float(backingVolume)
        backingPlaying = backing?.play() ?? false
    }

    /// Copies an audio file picked in Files into the app and plays it.
    func importTrack(from url: URL) {
        guard let destination = copyIntoApp(url, folder: Self.backingFolder) else { return }
        backing?.stop()
        backing = nil
        reloadTracks()
        if let track = tracks.first(where: { $0.url.path == destination.path }) { select(track) }
    }

    func remove(_ track: BackingTrack) {
        guard isImported(track) else { return }
        if currentTrackID == track.id {
            backing?.stop()
            backing = nil
            backingPlaying = false
            currentTrackID = nil
        }
        try? FileManager.default.removeItem(at: track.url)
        reloadTracks()
    }

    /// Copies a file picked in Files into one of the app's folders so it stays available.
    private func copyIntoApp(_ url: URL, folder: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let destination = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
            return destination
        } catch {
            message = "\(url.lastPathComponent) could not be imported. \(error.localizedDescription)"
            return nil
        }
    }
}

// MARK: - Voice

extension PianoModel {
    /// The longest take, in seconds.
    static let voiceLimit = 120

    private static var voiceFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Voice", isDirectory: true)
    }
    private static var rawVoice: URL { voiceFolder.appendingPathComponent("My voice.wav") }
    private static var tunedVoice: URL { voiceFolder.appendingPathComponent("My voice, tuned.wav") }

    /// The key and scale the voice is tuned to, for display: "C major".
    var voiceTuning: String {
        if hasVoiceTake, let song = voiceSong { return "the melody of \(song.title)" }
        return voiceScale == .chromatic
            ? "the nearest note" : "\(MusicTheory.names[key]) \(voiceScale.title.lowercased())"
    }
    /// The file name of the song the current take was sung along with, if any. It is kept between launches, like the
    /// take itself.
    private var voiceSongFile: String? {
        get { UserDefaults.standard.string(forKey: "voiceSongFile") }
        set { UserDefaults.standard.set(newValue, forKey: "voiceSongFile") }
    }
    /// The speed the song was playing at while the take was recorded.
    private var voiceSongSpeed: Double {
        get {
            let speed = UserDefaults.standard.double(forKey: "voiceSongSpeed")
            return speed > 0 ? speed : 1
        }
        set { UserDefaults.standard.set(newValue, forKey: "voiceSongSpeed") }
    }
    private var voiceSong: Song? {
        guard let file = voiceSongFile else { return nil }
        return songs.first { $0.url.lastPathComponent == file }
    }

    var hasVoiceTake: Bool { FileManager.default.fileExists(atPath: Self.rawVoice.path) }

    /// Starts a recording, or stops the one in progress and tunes it.
    func toggleRecording() {
        switch voiceState {
        case .recording:
            finishRecording()
        case .tuning:
            break
        case .idle:
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.startRecording()
                    } else {
                        self.message =
                            "Piano needs the microphone to record your voice. Allow it in Settings > Privacy & Security > Microphone."
                    }
                }
            }
        }
    }

    private func startRecording() {
        guard voiceState == .idle else { return }
        stopVoice()
        do {
            try FileManager.default.createDirectory(at: Self.voiceFolder, withIntermediateDirectories: true)
            audio.setRecording(true)
            let recorder = try AVAudioRecorder(url: Self.rawVoice, settings: VoiceTuner.fileSettings)
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
        } catch {
            audio.setRecording(false)
            message = "Recording could not start. \(error.localizedDescription)"
            return
        }
        if voiceFollowsSong, let song = currentSong, parsedSong != nil {
            // Sing along: start the song from the top, so the take lines up with its notes.
            voiceSongFile = song.url.lastPathComponent
            voiceSongSpeed = songSpeed
            stopSong()
            playSong()
        } else {
            voiceSongFile = nil
        }
        hasTunedVoice = false
        voiceSeconds = 0
        voiceState = .recording
        startVoiceTimer()
    }

    private func finishRecording() {
        if voiceSongFile != nil { stopSong() }
        recorder?.stop()
        recorder = nil
        audio.setRecording(false)
        voiceState = .idle
        tuneVoice(announce: true)
    }

    /// Tunes the current take to the key, scale and strength now selected. `announce` reports how the singing compared
    /// with the notes.
    private func tuneVoice(announce: Bool) {
        guard voiceState != .recording, hasVoiceTake else { return }
        if voiceState == .tuning {
            voiceNeedsRetune = true
            return
        }
        stopVoice()
        voiceState = .tuning
        let key = self.key
        let scale = voiceScale
        let strength = tuneStrength
        let tuning = voiceTuning
        let followed = voiceSong
        let speed = voiceSongSpeed
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () throws -> VoiceTuner.Summary in
                // For a take sung along with a song, tune to that song's notes.
                var melody: [Int?] = []
                if let followed, let parsed = try? MIDIFile.load(followed.url).retimed(followed.sections) {
                    melody = VoiceTuner.melody(of: parsed, speed: speed)
                }
                return try VoiceTuner.tune(
                    input: Self.rawVoice, output: Self.tunedVoice,
                    key: key, scale: scale, strength: strength, melody: melody)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.voiceState = .idle
                if self.voiceNeedsRetune {
                    self.voiceNeedsRetune = false
                    self.tuneVoice(announce: announce)
                    return
                }
                switch result {
                case .success(let summary):
                    self.hasTunedVoice = true
                    if announce {
                        self.message =
                            "Your voice is tuned to \(tuning). You were \(Int(summary.averageError.rounded())) cents from the note on average (100 cents is a semitone). Press play in the Voice controls to hear it."
                    }
                case .failure(VoiceTuner.Failure.noPitch):
                    self.hasTunedVoice = false
                    self.message =
                        "No sung notes were found in the recording. Sing closer to the iPad and hold each note a little longer."
                case .failure(VoiceTuner.Failure.tooShort):
                    self.hasTunedVoice = false
                    self.message = "The recording is too short to tune. Record at least a second."
                case .failure:
                    self.hasTunedVoice = false
                    self.message = "The recording could not be tuned."
                }
            }
        }
    }

    /// Plays the tuned take, or the take as it was sung; stops it if it is playing.
    func toggleVoice(tuned: Bool) {
        if voicePlaying {
            let withSong = voicePlaysWithSong
            stopVoice()
            if withSong { stopSong() }
            return
        }
        guard voiceState == .idle else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: tuned ? Self.tunedVoice : Self.rawVoice)
            player.prepareToPlay()
            audio.start()
            // A take sung along with a song plays back with that song, from the top and at
            // the speed it was sung at, so the voice and the notes line up again.
            if let song = voiceSong {
                songSpeed = voiceSongSpeed
                select(song)
                voicePlaysWithSong = currentSongID == song.id
            }
            guard player.play() else { throw CocoaError(.fileReadUnknown) }
            voicePlayer = player
            voicePlaying = true
            startVoiceTimer()
        } catch {
            message = "There is no recording to play yet. Press Record and sing."
        }
    }

    private func stopVoice() {
        voicePlayer?.stop()
        voicePlayer = nil
        voicePlaysWithSong = false
        if voicePlaying { voicePlaying = false }
    }

    private func startVoiceTimer() {
        voiceTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.voiceTick() }
        RunLoop.main.add(timer, forMode: .common)
        voiceTimer = timer
    }

    /// Updates the recording clock, ends a take at the limit and notices playback ending.
    private func voiceTick() {
        if voiceState == .recording, let recorder {
            let seconds = Int(recorder.currentTime)
            if seconds != voiceSeconds { voiceSeconds = seconds }
            if seconds >= Self.voiceLimit { finishRecording() }
        } else if voicePlaying {
            if voicePlayer?.isPlaying != true { stopVoice() }
        } else {
            voiceTimer?.invalidate()
            voiceTimer = nil
        }
    }
}

// MARK: - Parts and generated songs

extension PianoModel {
    func instrument(forPart index: Int) -> Instrument? {
        index >= 0 && index < partInstruments.count ? partInstruments[index] : nil
    }

    /// Chooses the instrument for one part of the current song; nil follows the keyboard. The choice is remembered for
    /// that song.
    func setInstrument(_ instrument: Instrument?, forPart index: Int) {
        guard index >= 0 && index < partInstruments.count else { return }
        partInstruments[index] = instrument
        if let instrument { audio.bank.warmUp(instrument) }
        if let song = currentSong {
            UserDefaults.standard.set(
                partInstruments.map { $0?.rawValue ?? "" },
                forKey: "parts." + song.url.lastPathComponent)
        }
    }

    /// Sets up the parts of a song that has just been loaded: the instruments chosen for it before, or else the ones
    /// the file asks for.
    private func loadParts(for song: Song) {
        let parts = parsedSong?.parts ?? []
        songParts = parts
        let saved = UserDefaults.standard.stringArray(forKey: "parts." + song.url.lastPathComponent) ?? []
        if saved.count == parts.count {
            partInstruments = saved.map { Instrument(rawValue: $0) }
        } else {
            partInstruments = defaultInstruments(for: parts, in: song)
        }
        songOutline = parsedSong.map { SongOutline($0) }
        // Read the recordings ahead so the first notes do not wait for the disk.
        for instrument in Set(partInstruments.compactMap { $0 }) { audio.bank.warmUp(instrument) }
    }

    /// Writes a new piece, saves it with your songs and plays it.
    func generateSong(style: MusicStyle, mood: MusicMood) {
        let piece = MusicGenerator.generate(style: style, mood: mood)
        do {
            try FileManager.default.createDirectory(at: Self.songFolder, withIntermediateDirectories: true)
            var url = Self.songFolder.appendingPathComponent(piece.title + ".mid")
            var copy = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = Self.songFolder.appendingPathComponent("\(piece.title) \(copy).mid")
                copy += 1
            }
            try piece.midi.write(to: url)
            reloadSongs()
            if let song = songs.first(where: { $0.url.lastPathComponent == url.lastPathComponent && isImported($0) }) {
                select(song)
            }
        } catch {
            message = "The new song could not be saved. \(error.localizedDescription)"
        }
    }
}

extension PianoModel {
    /// The instruments a song's file asks for, part by part; nil follows the keyboard.
    private func defaultInstruments(for parts: [SongPart], in song: Song) -> [Instrument?] {
        let violins = parts.filter { $0.program == 40 }.count
        return parts.map { part -> Instrument? in
            // Some files name the wrong instrument for a part; the song list corrects those.
            if let name = song.instruments[part.name.lowercased()], let chosen = Instrument(rawValue: name) {
                return chosen
            }
            // No instrument named, or plain piano: play it on whatever the keyboard is set to.
            guard let program = part.program, program != 0 else { return nil }
            // Several violin parts are an orchestra's sections; only a part marked solo is one player.
            if program == 40 && violins > 1 && !part.name.lowercased().contains("solo") { return .orchestra }
            return Instrument.forProgram(program)
        }
    }

    /// Plays every part of the current song on one instrument; nil means the keyboard's.
    func setAllParts(_ instrument: Instrument?) {
        for index in partInstruments.indices { setInstrument(instrument, forPart: index) }
    }

    /// Goes back to the instruments the song's file asks for.
    func resetParts() {
        guard let song = currentSong else { return }
        UserDefaults.standard.removeObject(forKey: "parts." + song.url.lastPathComponent)
        partInstruments = defaultInstruments(for: songParts, in: song)
        for instrument in Set(partInstruments.compactMap { $0 }) { audio.bank.warmUp(instrument) }
    }

    /// True when every part follows the keyboard.
    var allPartsFollowKeyboard: Bool { partInstruments.allSatisfy { $0 == nil } }

    /// Follows a finger dragged along the song overview. The song goes quiet while the finger is down, so that dragging
    /// does not fire off a jumble of notes.
    func scrubSong(to fraction: Double) {
        if !scrubbing {
            scrubbing = true
            resumeAfterScrub = songPlaying
            if songPlaying { pauseSong() }
        }
        seekSong(to: fraction)
    }

    /// The finger has lifted: carry on playing from the new place if the song was playing.
    func endScrub() {
        guard scrubbing else { return }
        scrubbing = false
        if resumeAfterScrub { playSong() }
    }

    /// Jumps to a place in the current song; 0 is the start and 1 the end.
    func seekSong(to fraction: Double) {
        guard let song = parsedSong else { return }
        let position = min(1, max(0, fraction)) * song.duration
        nextSongNote = song.notes.firstIndex { $0.start >= position } ?? song.notes.count
        silenceSong()
        songPosition = position
        songProgress = song.duration > 0 ? position / song.duration : 0
        updateSongTempo()
    }
}

/// A song reduced to what the overview draws: where each note starts and ends, as fractions of the song's length, and
/// its pitch.
struct SongOutline {
    struct Mark {
        let start: Double
        let end: Double
        let midi: Int
    }
    let marks: [Mark]
    let lowest: Int
    let highest: Int
    /// Seconds.
    let duration: Double

    init(_ song: ParsedSong) {
        let length = max(0.001, song.duration)
        marks = song.notes.map { Mark(start: $0.start / length, end: ($0.start + $0.duration) / length, midi: $0.midi) }
        lowest = song.notes.map { $0.midi }.min() ?? 60
        highest = song.notes.map { $0.midi }.max() ?? 72
        duration = song.duration
    }
}
