import SwiftUI

/// A grand staff (treble and bass clef), drawn in black on white like a printed score. Each note is written at the
/// dashed line on the right when it sounds and scrolls left. Notes struck together share one stem, as a chord does in
/// print. A note is filled while it is short and becomes an open half note, then a whole note, as it is held.
struct StaffView: View {
    let notes: [PlayedNote]

    private let ink = Color.black
    private let paper = Color.white
    /// How far notes travel each second, in staff spaces. One staff space is the gap between two staff lines, so the
    /// spacing between notes stays in proportion to the note size.
    private let spacesPerSecond: CGFloat = 24

    /// Notes on one staff that began together.
    private struct Chord {
        let start: TimeInterval
        let treble: Bool
        let fromSong: Bool
        var notes: [PlayedNote]
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                draw(context, size: size, now: timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .background(paper)
        .accessibilityElement()
        .accessibilityLabel("Staff")
        .accessibilityValue(soundingDescription)
    }

    private var soundingDescription: String {
        let sounding = notes.filter { $0.end == nil }.map { MusicTheory.name($0.midi) }
        return sounding.isEmpty ? "No notes playing" : sounding.joined(separator: ", ")
    }

    /// Groups notes that began within a moment of each other on the same staff. `notes` is in the order the notes
    /// began.
    private static func chords(in notes: [PlayedNote]) -> [Chord] {
        var result: [Chord] = []
        var latest: [Bool: Int] = [:]
        for note in notes {
            let treble = MusicTheory.staffStep(note.midi) >= 28
            if let index = latest[treble],
                note.start - result[index].start < 0.035,
                result[index].fromSong == note.fromSong
            {
                result[index].notes.append(note)
            } else {
                latest[treble] = result.count
                result.append(Chord(start: note.start, treble: treble, fromSong: note.fromSong, notes: [note]))
            }
        }
        return result
    }

    private func draw(_ context: GraphicsContext, size: CGSize, now: TimeInterval) {
        // Half the distance between two staff lines; every measure derives from it.
        let half = size.height / 46
        func y(_ step: Int) -> CGFloat { size.height / 2 - (CGFloat(step) - 28) * half }
        let speed = half * 2 * spacesPerSecond

        let left: CGFloat = 22
        let right = size.width - 22
        let clefEdge = left + half * 11
        let nowX = size.width - half * 8

        for step in [18, 20, 22, 24, 26, 30, 32, 34, 36, 38] {
            var line = Path()
            line.move(to: CGPoint(x: left, y: y(step)))
            line.addLine(to: CGPoint(x: right, y: y(step)))
            context.stroke(line, with: .color(ink), lineWidth: 1)
        }
        var brace = Path()
        brace.move(to: CGPoint(x: left, y: y(38)))
        brace.addLine(to: CGPoint(x: left, y: y(18)))
        context.stroke(brace, with: .color(ink), lineWidth: 2)

        context.draw(
            Text("𝄞").font(.system(size: half * 15)).foregroundColor(ink),
            at: CGPoint(x: left + half * 5.5, y: y(33)))
        context.draw(
            Text("𝄢").font(.system(size: half * 8.5)).foregroundColor(ink),
            at: CGPoint(x: left + half * 5.5, y: y(23)))

        var marker = Path()
        marker.move(to: CGPoint(x: nowX, y: y(42)))
        marker.addLine(to: CGPoint(x: nowX, y: y(14)))
        context.stroke(marker, with: .color(ink.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        if notes.isEmpty {
            context.draw(
                Text("Play a key or choose a song")
                    .font(.system(size: 15))
                    .foregroundColor(ink.opacity(0.6)),
                at: CGPoint(x: size.width / 2, y: min(size.height - 14, y(11))))
        }

        for chord in Self.chords(in: notes) {
            let x = nowX - CGFloat(now - chord.start) * speed
            guard x > clefEdge else { continue }
            let steps = chord.notes.map { MusicTheory.staffStep($0.midi) }
            guard let lowest = steps.min(), let highest = steps.max() else { continue }

            var layer = context
            // Fade out on the way into the clefs.
            layer.opacity = Double(min(1, (x - clefEdge) / (half * 8)))

            // The chord is written with the value of its shortest note.
            let beats = chord.notes.map { (($0.end ?? now) - $0.start) / max(0.05, $0.beat) }.min() ?? 1
            let value = NoteValue(beats: beats)

            for ledger in Set(steps.flatMap { Self.ledgerSteps(for: $0) }) {
                var line = Path()
                line.move(to: CGPoint(x: x - half * 1.9, y: y(ledger)))
                line.addLine(to: CGPoint(x: x + half * 1.9, y: y(ledger)))
                layer.stroke(line, with: .color(ink), lineWidth: 1)
            }
            for (note, step) in zip(chord.notes, steps) {
                drawHead(layer, x: x, y: y(step), half: half, hollow: value.isHollow)
                if MusicTheory.isBlack(note.midi) {
                    layer.draw(
                        Text("♯").font(.system(size: half * 3.4, weight: .semibold)).foregroundColor(ink),
                        at: CGPoint(x: x - half * 3.1, y: y(step)))
                }
            }
            // Words run in a line under the staves, each under its note, as in a song sheet.
            // The word being sung is bold; the ones already sung are grey.
            if let word = chord.notes.compactMap({ $0.lyric }).first {
                let singing = chord.notes.contains { $0.lyric != nil && $0.end == nil }
                layer.draw(
                    Text(word)
                        .font(.system(size: half * 3.2, weight: singing ? .bold : .regular, design: .serif))
                        .foregroundColor(singing ? ink : ink.opacity(0.55)),
                    at: CGPoint(x: x, y: y(9)))
            }
            if value.hasStem {
                // Stems go up when the chord sits below the middle line of its staff, down otherwise.
                let middle = chord.treble ? 34 : 22
                let up = (lowest + highest) / 2 < middle
                drawStem(
                    layer, x: x, from: y(up ? lowest : highest), past: y(up ? highest : lowest),
                    half: half, up: up)
            }
        }
    }

    /// A slanted note head, open for half and whole notes.
    private func drawHead(_ context: GraphicsContext, x: CGFloat, y: CGFloat, half: CGFloat, hollow: Bool) {
        let width = half * 2.6
        let height = half * 1.75
        var head = context
        head.translateBy(x: x, y: y)
        head.rotate(by: .degrees(-20))
        let oval = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
        if hollow {
            let line = half * 0.45
            head.stroke(Path(ellipseIn: oval.insetBy(dx: line / 2, dy: line / 2)), with: .color(ink), lineWidth: line)
        } else {
            head.fill(Path(ellipseIn: oval), with: .color(ink))
        }
    }

    /// One stem for a note or a whole chord. It starts at the head at `from`, runs past the head at `past` and on for
    /// three and a half staff spaces. Short notes are drawn without flags (the hooks on eighth and sixteenth notes),
    /// which keeps fast passages clear.
    private func drawStem(
        _ context: GraphicsContext, x: CGFloat, from: CGFloat, past: CGFloat,
        half: CGFloat, up: Bool
    ) {
        // The stem leaves the right edge of the head going up, or the left edge going down.
        let direction: CGFloat = up ? -1 : 1
        let stemX = x - direction * half * 2.6 * 0.44
        let stemEnd = past + direction * half * 7
        var stem = Path()
        stem.move(to: CGPoint(x: stemX, y: from + direction * half * 0.35))
        stem.addLine(to: CGPoint(x: stemX, y: stemEnd))
        context.stroke(stem, with: .color(ink), style: StrokeStyle(lineWidth: max(1.2, half * 0.26), lineCap: .round))
    }

    /// The short extra lines needed for notes above, below or between the two staves.
    private static func ledgerSteps(for step: Int) -> [Int] {
        if step >= 40 { return Array(stride(from: 40, through: step, by: 2)) }
        if step <= 16 { return Array(stride(from: 16, through: step, by: -2)) }
        if step == 28 { return [28] }
        return []
    }
}

/// The whole song in miniature: every note as a short dash, low notes at the bottom. The part already played is tinted,
/// a line marks the place the staff has reached, and the band behind the line is the stretch the staff is showing. Tap
/// to jump to a place, or drag to scrub through the song; it carries on from where the finger lifts.
struct SongOverview: View {
    let outline: SongOutline
    /// 0...1 through the song.
    let progress: Double
    /// How much of the song the staff shows at once, as a fraction of its length.
    let window: Double
    /// Called with the place under the finger (0...1) while it is down.
    let onSeek: (Double) -> Void
    /// Called when the finger lifts.
    let onRelease: () -> Void

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let span = CGFloat(max(12, outline.highest - outline.lowest))
                let rowHeight = max(1.5, (size.height - 8) / span)
                let here = CGFloat(progress) * size.width

                // The stretch the staff is showing ends at the line.
                let band = CGRect(
                    x: max(0, here - CGFloat(window) * size.width), y: 0,
                    width: min(here, CGFloat(window) * size.width), height: size.height)
                context.fill(Path(band), with: .color(Color.black.opacity(0.12)))

                for mark in outline.marks {
                    let x = CGFloat(mark.start) * size.width
                    let width = max(1, CGFloat(mark.end - mark.start) * size.width)
                    let y = 4 + (size.height - 8) * (1 - CGFloat(mark.midi - outline.lowest) / span) - rowHeight / 2
                    let played = mark.start <= progress
                    context.fill(
                        Path(CGRect(x: x, y: y, width: width, height: rowHeight)),
                        with: .color(played ? Color.black.opacity(0.35) : Color.black))
                }

                var line = Path()
                line.move(to: CGPoint(x: here, y: 0))
                line.addLine(to: CGPoint(x: here, y: size.height))
                context.stroke(line, with: .color(Color(white: 0.25)), lineWidth: 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onSeek(Double(value.location.x / max(1, geometry.size.width)))
                    }
                    .onEnded { _ in onRelease() })
        }
        .background(Color.white)
        .accessibilityElement()
        .accessibilityLabel("Place in the song")
        .accessibilityValue("\(Int((progress * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            onSeek(progress + (direction == .increment ? 0.05 : -0.05))
            onRelease()
        }
    }
}
