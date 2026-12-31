import SwiftUI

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
