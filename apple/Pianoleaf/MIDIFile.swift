import Foundation

/// A song the app can play: a Standard MIDI File, bundled or imported.
struct Song: Identifiable, Hashable {
    let id: String
    let title: String
    /// Composer and credit line, shown under the title.
    let detail: String
    let url: URL
    /// Stretches of the file to play faster or slower than it is written; empty plays it as written.
    var sections: [SongSection] = []
    /// Quarter notes a minute at the start, once `sections` are applied; nil when not known yet.
    var tempo: Int? = nil
    /// Instruments for parts whose file names the wrong one, by part name in lower case.
    var instruments: [String: String] = [:]
}

/// From `from` seconds into the file (as written) until the next section, play at `speed` times the written tempo.
struct SongSection: Hashable, Decodable {
    let from: Double
    let speed: Double
}

struct TempoMark {
    /// Seconds from the start of the song.
    let time: Double
    /// Quarter notes a minute from here on.
    let qpm: Double
}

struct SongNote {
    /// The word or syllable sung on this note, when the file has lyrics.
    var lyric: String? = nil
    let midi: Int
    /// Seconds from the start of the song.
    let start: Double
    let duration: Double
    /// 0...1
    let velocity: Float
    /// Which of the song's parts plays this note: an index into `ParsedSong.parts`.
    var part = 0
    /// For a note that follows straight on from another in the same part, with no gap and nothing else sounding in that
    /// part: the pitch of that earlier note. A string or wind player joins such notes in one bow or one breath.
    var glideFrom: Int? = nil
}

/// One instrument's line in a song: a track and channel of the MIDI file.
struct SongPart {
    /// The track's name in the file, or "Part 1", "Part 2", ...
    let name: String
    /// The General MIDI instrument number (0...127) the file asks for, if it names one.
    let program: Int?
}

struct ParsedSong {
    let notes: [SongNote]
    let duration: Double
    /// Seconds per quarter note at the start of the song.
    let beat: Double
    /// Every tempo in the song, in order; the first is at time 0.
    let tempos: [TempoMark]
    /// The instruments' lines, in the order they first play.
    var parts: [SongPart] = []

    /// Quarter notes a minute at `time` seconds into the song.
    func tempo(at time: Double) -> Double {
        tempos.last(where: { $0.time <= time })?.qpm ?? tempos.first?.qpm ?? 120
    }

    /// The song with stretches of it played faster or slower.
    func retimed(_ sections: [SongSection]) -> ParsedSong {
        let sections = sections.filter { $0.speed > 0 }.sorted { $0.from < $1.from }
        guard let opening = sections.first else { return self }

        func speed(at time: Double) -> Double {
            sections.last(where: { $0.from <= time })?.speed ?? opening.speed
        }
        /// Where a moment of the written song falls once each section runs at its own speed.
        func warp(_ time: Double) -> Double {
            var result = 0.0
            var cursor = 0.0
            var current = opening.speed
            for section in sections where section.from > 0 {
                if section.from >= time { break }
                result += (section.from - cursor) / current
                cursor = section.from
                current = section.speed
            }
            return result + (time - cursor) / current
        }

        let newNotes = notes.map { note -> SongNote in
            let start = warp(note.start)
            return SongNote(
                lyric: note.lyric, midi: note.midi, start: start,
                duration: max(0.05, warp(note.start + note.duration) - start),
                velocity: note.velocity, part: note.part, glideFrom: note.glideFrom)
        }
        // A new tempo applies wherever the file changes tempo or a section begins.
        var moments = Set(tempos.map { $0.time })
        moments.insert(0)
        for section in sections { moments.insert(max(0, section.from)) }
        let newTempos = moments.sorted().map { TempoMark(time: warp($0), qpm: tempo(at: $0) * speed(at: $0)) }
        return ParsedSong(
            notes: newNotes, duration: warp(duration), beat: beat / speed(at: 0), tempos: newTempos,
            parts: parts)
    }
}

/// Reads Standard MIDI Files (formats 0 and 1): notes, tempo changes and the sustain pedal.
enum MIDIFile {
    enum Failure: Error {
        case notMIDI
        case unsupportedTiming
        case noNotes
    }

    static func load(_ url: URL) throws -> ParsedSong {
        try parse(Data(contentsOf: url))
    }

    private struct Reader {
        let bytes: [UInt8]
        var position = 0

        mutating func byte() -> UInt8? {
            guard position < bytes.count else { return nil }
            position += 1
            return bytes[position - 1]
        }

        /// A big-endian integer of `count` bytes.
        mutating func integer(_ count: Int) -> Int? {
            guard count >= 0, position + count <= bytes.count else { return nil }
            var value = 0
            for _ in 0..<count {
                value = value << 8 | Int(bytes[position])
                position += 1
            }
            return value
        }

        mutating func tag() -> String? {
            guard position + 4 <= bytes.count else { return nil }
            position += 4
            return String(bytes: bytes[(position - 4)..<position], encoding: .ascii)
        }

        /// A MIDI variable-length quantity: 7 bits per byte, high bit set on all but the last.
        mutating func variableLength() -> Int? {
            var value = 0
            for _ in 0..<4 {
                guard let next = byte() else { return nil }
                value = value << 7 | Int(next & 0x7F)
                if next & 0x80 == 0 { return value }
            }
            return value
        }

        mutating func skip(_ count: Int) -> Bool {
            guard count >= 0, position + count <= bytes.count else { return false }
            position += count
            return true
        }
    }

    /// The raw value orders events that share a tick: releases first, new notes last.
    private enum Kind: Int {
        case noteOff = 0, pedal, tempo, program, name, noteOn, lyric
    }

    private struct Event {
        let tick: Int
        let kind: Kind
        let channel: Int
        /// Note number, pedal state (1 = down) or microseconds per quarter note.
        let value: Int
        let velocity: Int
        let order: Int
        /// The track the event came from.
        var track = 0
    }

    private struct OpenNote {
        let start: Double
        let midi: Int
        let velocity: Int
        var part = 0
    }

    static func parse(_ data: Data) throws -> ParsedSong {
        var reader = Reader(bytes: [UInt8](data))
        guard reader.tag() == "MThd",
            let headerLength = reader.integer(4), headerLength >= 6,
            reader.integer(2) != nil,
            let trackCount = reader.integer(2),
            let division = reader.integer(2),
            reader.skip(headerLength - 6)
        else { throw Failure.notMIDI }
        // A set high bit means SMPTE frames instead of ticks per quarter note.
        guard division & 0x8000 == 0, division > 0 else { throw Failure.unsupportedTiming }

        var events: [Event] = []
        /// The text of each lyric event; the event's `value` is its index here.
        var lyrics: [String] = []
        for track in 0..<trackCount {
            guard let tag = reader.tag(), let length = reader.integer(4),
                reader.position + length <= reader.bytes.count
            else { break }
            let end = reader.position + length
            let first = events.count
            if tag == "MTrk" { readTrack(&reader, end: end, into: &events, lyrics: &lyrics) }
            for index in first..<events.count { events[index].track = track }
            reader.position = end
        }
        events.sort { a, b in
            if a.tick != b.tick { return a.tick < b.tick }
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            return a.order < b.order
        }

        var microsPerQuarter = 500_000.0
        var tempos: [TempoMark] = []
        var firstTempo: Double?
        var lastTick = 0
        var seconds = 0.0
        var held: [Int: OpenNote] = [:]  // key down, by channel * 128 + note
        var sustained: [Int: [OpenNote]] = [:]  // key released while the channel's pedal is down
        var pedalDown: Set<Int> = []
        var notes: [SongNote] = []
        var sung: [(time: Double, text: String)] = []
        // A part is one channel of one track.
        var partIndex: [Int: Int] = [:]  // by track * 16 + channel
        var partTracks: [Int] = []
        var partPrograms: [Int?] = []
        var programs: [Int: Int] = [:]  // the instrument last chosen on each channel
        var trackNames: [Int: String] = [:]

        func close(_ note: OpenNote, at time: Double) {
            notes.append(
                SongNote(
                    midi: note.midi, start: note.start,
                    duration: max(0.05, time - note.start),
                    velocity: Float(note.velocity) / 127, part: note.part))
        }

        for event in events {
            seconds += Double(event.tick - lastTick) * microsPerQuarter / 1_000_000 / Double(division)
            lastTick = event.tick
            let key = event.channel * 128 + event.value
            switch event.kind {
            case .program:
                programs[event.channel] = event.value
            case .name:
                if trackNames[event.track] == nil { trackNames[event.track] = lyrics[event.value] }
            case .lyric:
                sung.append((seconds, lyrics[event.value]))
            case .tempo:
                microsPerQuarter = Double(event.value)
                if firstTempo == nil { firstTempo = microsPerQuarter }
                tempos.append(TempoMark(time: seconds, qpm: 60_000_000 / microsPerQuarter))
            case .noteOn:
                // Striking a note that is still sounding ends the earlier one.
                if let earlier = held.removeValue(forKey: key) { close(earlier, at: seconds) }
                if var list = sustained[event.channel],
                    let index = list.firstIndex(where: { $0.midi == event.value })
                {
                    close(list[index], at: seconds)
                    list.remove(at: index)
                    sustained[event.channel] = list
                }
                let partKey = event.track * 16 + event.channel
                if partIndex[partKey] == nil {
                    partIndex[partKey] = partTracks.count
                    partTracks.append(event.track)
                    partPrograms.append(programs[event.channel])
                }
                held[key] = OpenNote(
                    start: seconds, midi: event.value, velocity: event.velocity,
                    part: partIndex[partKey] ?? 0)
            case .noteOff:
                guard let note = held.removeValue(forKey: key) else { break }
                if pedalDown.contains(event.channel) {
                    sustained[event.channel, default: []].append(note)
                } else {
                    close(note, at: seconds)
                }
            case .pedal:
                if event.value == 1 {
                    pedalDown.insert(event.channel)
                } else {
                    pedalDown.remove(event.channel)
                    for note in sustained[event.channel] ?? [] { close(note, at: seconds) }
                    sustained[event.channel] = []
                }
            }
        }
        for note in held.values { close(note, at: seconds) }
        for list in sustained.values {
            for note in list { close(note, at: seconds) }
        }

        guard !notes.isEmpty else { throw Failure.noNotes }
        // Many files, including all typeset scores, give every note the same loudness,
        // often the maximum. Played like that a piece sounds like a machine, so those files
        // are given the shaping a player adds without thinking.
        if let first = notes.first, notes.allSatisfy({ $0.velocity == first.velocity }) {
            let beat = (firstTempo ?? 500_000) / 1_000_000
            var pitchTotal: [Int: Int] = [:]
            var pitchCount: [Int: Int] = [:]
            for note in notes {
                pitchTotal[note.part, default: 0] += note.midi
                pitchCount[note.part, default: 0] += 1
            }
            let soloParts = Set(
                partTracks.indices.filter {
                    (trackNames[partTracks[$0]] ?? "").lowercased().contains("solo")
                })
            notes = notes.map { note -> SongNote in
                let position = note.start / beat
                let offBeat = abs(position - position.rounded())
                let average = Double(pitchTotal[note.part] ?? note.midi) / Double(max(1, pitchCount[note.part] ?? 1))
                var loudness = 0.58
                // A soloist stands out from the players behind.
                if !soloParts.isEmpty { loudness += soloParts.contains(note.part) ? 0.1 : -0.04 }
                // Notes on the beat are leaned on a little.
                if offBeat < 0.06 { loudness += 0.05 }
                // A line gets louder as it climbs and softer as it falls.
                loudness += min(0.08, max(-0.08, (Double(note.midi) - average) / 24))
                // And the whole piece breathes in long phrases of sixteen beats.
                loudness += 0.05 * sin(2 * Double.pi * position / 16)
                return SongNote(
                    midi: note.midi, start: note.start, duration: note.duration,
                    velocity: Float(min(0.95, max(0.3, loudness))), part: note.part)
            }
        }
        notes.sort { $0.start < $1.start }
        // Each lyric belongs to the highest note that starts with it (the melody).
        for (time, text) in sung {
            let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty else { continue }
            var melody: Int?
            for index in notes.indices where abs(notes[index].start - time) < 0.03 {
                if let current = melody, notes[current].midi >= notes[index].midi { continue }
                melody = index
            }
            if let melody { notes[melody].lyric = word }
        }
        // Find the notes that follow straight on from one other note in the same part.
        var recent: [Int: [Int]] = [:]  // each part's last few notes, as indices
        for index in notes.indices {
            let note = notes[index]
            let earlier = recent[note.part] ?? []
            recent[note.part] = Array((earlier + [index]).suffix(12))
            // Not part of a chord...
            let later = notes[(index + 1)...].prefix(8)
            if earlier.contains(where: { abs(notes[$0].start - note.start) < 0.03 })
                || later.contains(where: { $0.part == note.part && abs($0.start - note.start) < 0.03 })
            {
                continue
            }
            // ...exactly one note of the part ends as this one begins, and none carries on through it.
            let ending = earlier.filter { abs(notes[$0].start + notes[$0].duration - note.start) < 0.04 }
            let through = earlier.contains { notes[$0].start + notes[$0].duration > note.start + 0.04 }
            guard ending.count == 1, !through, let previous = ending.first else { continue }
            // A repeated note needs a fresh start, and a leap is not joined.
            let interval = abs(notes[previous].midi - note.midi)
            if interval >= 1 && interval <= 7 { notes[index].glideFrom = notes[previous].midi }
        }
        let duration = notes.map { $0.start + $0.duration }.max() ?? 0
        // A file with no tempo at its start plays at the MIDI default of 120 quarter notes a minute.
        if (tempos.first?.time ?? 1) > 0 { tempos.insert(TempoMark(time: 0, qpm: 120), at: 0) }
        let parts = partTracks.indices.map { index -> SongPart in
            let name = (trackNames[partTracks[index]] ?? "")
                .trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespacesAndNewlines))
            // Some files carry a typesetting command in place of a name.
            let unnamed = name.isEmpty || name.hasPrefix("\\")
            return SongPart(
                name: unnamed ? "Part \(index + 1)" : name.prefix(1).uppercased() + name.dropFirst(),
                program: partPrograms[index])
        }
        return ParsedSong(
            notes: notes, duration: duration, beat: (firstTempo ?? 500_000) / 1_000_000,
            tempos: tempos, parts: parts)
    }

    private static func readTrack(
        _ reader: inout Reader, end: Int, into events: inout [Event],
        lyrics: inout [String]
    ) {
        var tick = 0
        var status: UInt8 = 0
        while reader.position < end {
            guard let delta = reader.variableLength(), let first = reader.byte() else { return }
            tick += delta

            if first == 0xFF {
                // Meta event: type, length, data.
                guard let type = reader.byte(), let length = reader.variableLength(),
                    reader.position + length <= end
                else { return }
                if type == 0x2F { return }
                let dataStart = reader.position
                if type == 0x51, length == 3, let tempo = reader.integer(3), tempo > 0 {
                    events.append(
                        Event(
                            tick: tick, kind: .tempo, channel: 0, value: tempo,
                            velocity: 0, order: events.count))
                }
                if type == 0x03, length > 0 {
                    // The track's name, usually the instrument or the hand that plays it.
                    lyrics.append(String(decoding: reader.bytes[dataStart..<(dataStart + length)], as: UTF8.self))
                    events.append(
                        Event(
                            tick: tick, kind: .name, channel: 0, value: lyrics.count - 1,
                            velocity: 0, order: events.count))
                }
                if type == 0x05, length > 0 {
                    // A lyric: the word or syllable sung from this moment.
                    lyrics.append(String(decoding: reader.bytes[dataStart..<(dataStart + length)], as: UTF8.self))
                    events.append(
                        Event(
                            tick: tick, kind: .lyric, channel: 0, value: lyrics.count - 1,
                            velocity: 0, order: events.count))
                }
                reader.position = dataStart + length
                continue
            }
            if first == 0xF0 || first == 0xF7 {
                // System-exclusive data: skip it.
                guard let length = reader.variableLength(), reader.skip(length) else { return }
                continue
            }

            // A channel message. When the status byte is omitted the previous one applies
            // ("running status") and `first` is already the first data byte.
            let data1: UInt8
            if first & 0x80 != 0 {
                status = first
                guard let next = reader.byte() else { return }
                data1 = next
            } else {
                data1 = first
            }
            guard status & 0x80 != 0 else { return }
            let type = status & 0xF0
            let channel = Int(status & 0x0F)
            var data2: UInt8 = 0
            if type != 0xC0 && type != 0xD0 {
                // Every channel message except program change and channel pressure has two data bytes.
                guard let next = reader.byte() else { return }
                data2 = next
            }
            // Channel 10 is percussion, not pitched notes.
            if channel == 9 { continue }

            if type == 0x90 && data2 > 0 {
                events.append(
                    Event(
                        tick: tick, kind: .noteOn, channel: channel, value: Int(data1),
                        velocity: Int(data2), order: events.count))
            } else if type == 0x80 || type == 0x90 {
                events.append(
                    Event(
                        tick: tick, kind: .noteOff, channel: channel, value: Int(data1),
                        velocity: 0, order: events.count))
            } else if type == 0xB0 && data1 == 64 {
                events.append(
                    Event(
                        tick: tick, kind: .pedal, channel: channel, value: data2 >= 64 ? 1 : 0,
                        velocity: 0, order: events.count))
            } else if type == 0xC0 {
                // Program change: which instrument this channel plays from here on.
                events.append(
                    Event(
                        tick: tick, kind: .program, channel: channel, value: Int(data1),
                        velocity: 0, order: events.count))
            }
        }
    }
}
