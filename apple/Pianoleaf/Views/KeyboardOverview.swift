import SwiftUI

/// A small picture of the whole keyboard. The bright part is what the big keys show; drag it to move along the
/// keyboard.
struct KeyboardOverview: View {
    let firstWhite: Int
    let visibleWhites: Int
    let held: Set<Int>
    let songKeys: Set<Int>
    var height: CGFloat = 34
    let onMove: (Int) -> Void

    var body: some View {
        GeometryReader { geometry in
            let whites = MusicTheory.whiteKeys
            let width = geometry.size.width / CGFloat(whites.count)
            Canvas { context, size in
                func color(_ midi: Int, rest: Color) -> Color {
                    if held.contains(midi) { return Palette.played }
                    if songKeys.contains(midi) { return Palette.song }
                    return rest
                }
                for (index, midi) in whites.enumerated() {
                    let rect = CGRect(x: CGFloat(index) * width + 0.5, y: 0, width: width - 1, height: size.height)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: 1.5),
                        with: .color(color(midi, rest: .white.opacity(0.85))))
                }
                for (index, midi) in whites.enumerated() where index < whites.count - 1 && MusicTheory.isBlack(midi + 1)
                {
                    let rect = CGRect(
                        x: CGFloat(index + 1) * width - width * 0.3, y: 0,
                        width: width * 0.6, height: size.height * 0.58)
                    context.fill(Path(rect), with: .color(color(midi + 1, rest: .black)))
                }
                // Dim what is off screen and outline what is on screen.
                let window = CGRect(
                    x: CGFloat(firstWhite) * width, y: 0,
                    width: CGFloat(visibleWhites) * width, height: size.height)
                var outside = Path(CGRect(origin: .zero, size: size))
                outside.addRect(window)
                context.fill(outside, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
                context.stroke(
                    Path(roundedRect: window.insetBy(dx: 1, dy: 1), cornerRadius: 4),
                    with: .color(.white), lineWidth: 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    // Centre the visible part on the finger.
                    let white = Int((value.location.x / width).rounded(.down))
                    onMove(white - visibleWhites / 2)
                })
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Keyboard position")
        .accessibilityValue(
            "\(MusicTheory.name(MusicTheory.whiteKeys[firstWhite])) to \(MusicTheory.name(MusicTheory.whiteKeys[firstWhite + visibleWhites - 1]))"
        )
        .accessibilityAdjustableAction { direction in
            onMove(firstWhite + (direction == .increment ? 7 : -7))
        }
    }
}
