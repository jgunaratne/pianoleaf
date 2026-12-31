import SwiftUI
import UIKit

/// The piano keys. Built on UIKit touch handling because every finger has to be tracked separately: chords need several
/// touches at once and a slide has to move from key to key.
struct KeyboardView: UIViewRepresentable {
    var firstMidi: Int
    var whiteKeys: Int
    /// Keys under the player's fingers.
    var held: Set<Int>
    /// Keys the song player is sounding.
    var songKeys: Set<Int>
    /// Called with the key and how hard it was struck (0...1).
    var noteOn: (Int, Float) -> Void
    var noteOff: (Int) -> Void

    func makeUIView(context: Context) -> KeyboardUIView {
        let view = KeyboardUIView()
        view.isMultipleTouchEnabled = true
        view.isExclusiveTouch = false
        view.contentMode = .redraw
        view.backgroundColor = UIColor(white: 0.05, alpha: 1)
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Piano keyboard"
        view.accessibilityTraits = .allowsDirectInteraction
        return view
    }

    func updateUIView(_ view: KeyboardUIView, context: Context) {
        view.noteOn = noteOn
        view.noteOff = noteOff
        view.setRange(firstMidi: firstMidi, whiteKeys: whiteKeys)
        view.held = held
        view.songKeys = songKeys
        view.setNeedsDisplay()
    }
}

final class KeyboardUIView: UIView {
    /// Called with the key and how hard it was struck (0...1).
    var noteOn: ((Int, Float) -> Void)?
    var noteOff: ((Int) -> Void)?
    var held: Set<Int> = []
    var songKeys: Set<Int> = []

    private var firstMidi = MusicTheory.lowestKey
    private var whiteKeys = MusicTheory.whiteKeys.count
    /// The key under each finger currently on the keyboard.
    private var touchKeys: [ObjectIdentifier: Int] = [:]

    private struct Key {
        let midi: Int
        let rect: CGRect
    }

    func setRange(firstMidi: Int, whiteKeys: Int) {
        guard firstMidi != self.firstMidi || whiteKeys != self.whiteKeys else { return }
        self.firstMidi = firstMidi
        self.whiteKeys = whiteKeys
        // The model has already released every note; forget which finger was on which key.
        touchKeys.removeAll()
        typedNotes.removeAll()
    }

    private func layoutKeys() -> (white: [Key], black: [Key]) {
        let width = bounds.width / CGFloat(max(1, whiteKeys))
        var white: [Key] = []
        var midi = firstMidi
        while white.count < whiteKeys {
            if !MusicTheory.isBlack(midi) {
                let rect = CGRect(x: CGFloat(white.count) * width, y: 0, width: width, height: bounds.height)
                white.append(Key(midi: midi, rect: rect))
            }
            midi += 1
        }
        var black: [Key] = []
        let blackWidth = width * 0.62
        for (index, key) in white.enumerated() where index < white.count - 1 && MusicTheory.isBlack(key.midi + 1) {
            let rect = CGRect(
                x: CGFloat(index + 1) * width - blackWidth / 2, y: 0,
                width: blackWidth, height: bounds.height * 0.62)
            black.append(Key(midi: key.midi + 1, rect: rect))
        }
        return (white, black)
    }

    /// The key under a point and how hard it counts as struck (0.5...1). Touching a key near its front edge plays it
    /// louder and brighter than touching it near the back, which gives the glass screen a way to play softly or loudly.
    private func strike(at point: CGPoint) -> (midi: Int, velocity: Float)? {
        guard bounds.contains(point) else { return nil }
        let keys = layoutKeys()
        guard
            let key = keys.black.first(where: { $0.rect.contains(point) })
                ?? keys.white.first(where: { $0.rect.contains(point) })
        else { return nil }
        let depth = min(1, max(0, point.y / max(1, key.rect.height)))
        return (key.midi, Float(0.5 + 0.5 * depth))
    }

    // MARK: Computer keyboard

    /// The two rows of a computer keyboard laid out like piano keys, as semitones above the C the typing octave starts
    /// on: A S D F G H J are the white keys from C, and W E T Y U the black keys between them. Z and X move the typing
    /// octave down and up.
    private static let typedOffsets: [String: Int] = [
        "a": 0, "w": 1, "s": 2, "e": 3, "d": 4, "f": 5, "t": 6, "g": 7, "y": 8, "h": 9, "u": 10, "j": 11,
        "k": 12, "o": 13, "l": 14, "p": 15, ";": 16,
    ]
    /// The C that the A key plays; middle C to begin with.
    private var typedBase = 60
    /// The note each held computer key is playing.
    private var typedNotes: [String: Int] = [:]

    override var canBecomeFirstResponder: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Take the keyboard's key presses as soon as the piano is on screen.
        if window != nil { becomeFirstResponder() }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled: Set<UIPress> = []
        for press in presses {
            guard let key = press.key,
                key.modifierFlags.intersection([.command, .control, .alternate]).isEmpty
            else {
                unhandled.insert(press)
                continue
            }
            let character = key.charactersIgnoringModifiers.lowercased()
            if character == "z" {
                typedBase = max(MusicTheory.lowestKey, typedBase - 12)
            } else if character == "x" {
                typedBase = min(MusicTheory.highestKey - 12, typedBase + 12)
            } else if let offset = Self.typedOffsets[character] {
                let midi = typedBase + offset
                if typedNotes[character] == nil, midi <= MusicTheory.highestKey {
                    typedNotes[character] = midi
                    // A typed key has no touch, so it plays moderately loud.
                    if !touchKeys.values.contains(midi) { noteOn?(midi, 0.8) }
                }
            } else {
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        releaseTyped(presses)
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        releaseTyped(presses)
        super.pressesCancelled(presses, with: event)
    }

    private func releaseTyped(_ presses: Set<UIPress>) {
        for press in presses {
            guard let character = press.key?.charactersIgnoringModifiers.lowercased(),
                let midi = typedNotes.removeValue(forKey: character)
            else { continue }
            if !touchKeys.values.contains(midi) && !typedNotes.values.contains(midi) { noteOff?(midi) }
        }
    }

    // MARK: Touches

    private func track(_ touch: UITouch) {
        let id = ObjectIdentifier(touch)
        let old = touchKeys[id]
        let hit = strike(at: touch.location(in: self))
        let new = hit?.midi
        guard new != old else { return }
        touchKeys[id] = new
        if let old, !touchKeys.values.contains(old) { noteOff?(old) }
        if let hit, touchKeys.values.filter({ $0 == hit.midi }).count == 1 { noteOn?(hit.midi, hit.velocity) }
    }

    private func release(_ touch: UITouch) {
        guard let old = touchKeys.removeValue(forKey: ObjectIdentifier(touch)) else { return }
        if !touchKeys.values.contains(old) { noteOff?(old) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Take key presses back after a menu or sheet has had them.
        if !isFirstResponder { becomeFirstResponder() }
        touches.forEach(track)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach(track)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach(release)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.forEach(release)
    }

    // MARK: Drawing

    private static let playedColor = UIColor(white: 0.36, alpha: 1)
    private static let songColor = UIColor(white: 0.7, alpha: 1)

    /// The highlight for a key, or nil when it is at rest. The player's own touch wins.
    private func highlight(_ midi: Int) -> UIColor? {
        if held.contains(midi) { return Self.playedColor }
        if songKeys.contains(midi) { return Self.songColor }
        return nil
    }

    private func drawLabel(_ text: String, in rect: CGRect, size: CGFloat, color: UIColor, bottomInset: CGFloat) {
        let label = text as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color,
        ]
        let bounds = label.size(withAttributes: attributes)
        label.draw(
            at: CGPoint(x: rect.midX - bounds.width / 2, y: rect.maxY - bounds.height - bottomInset),
            withAttributes: attributes)
    }

    override func draw(_ rect: CGRect) {
        let keys = layoutKeys()

        for key in keys.white {
            let shape = UIBezierPath(
                roundedRect: key.rect.insetBy(dx: 1, dy: 0),
                byRoundingCorners: [.bottomLeft, .bottomRight],
                cornerRadii: CGSize(width: 6, height: 6))
            (highlight(key.midi) ?? UIColor(white: 0.97, alpha: 1)).setFill()
            shape.fill()
            // Every white key carries its note name; each C also carries its octave number.
            let isC = MusicTheory.pitchClass(key.midi) == 0
            let name = isC ? MusicTheory.name(key.midi) : MusicTheory.names[MusicTheory.pitchClass(key.midi)]
            drawLabel(
                name, in: key.rect,
                size: min(17, max(9, key.rect.width * (isC ? 0.36 : 0.42))),
                color: UIColor(
                    white: held.contains(key.midi) ? 1 : isC || songKeys.contains(key.midi) ? 0.1 : 0.42, alpha: 1),
                bottomInset: 10)
        }
        for key in keys.black {
            let shape = UIBezierPath(
                roundedRect: key.rect,
                byRoundingCorners: [.bottomLeft, .bottomRight],
                cornerRadii: CGSize(width: 4, height: 4))
            // Lit black keys are lighter than lit white ones, to stand out from their own colour.
            let shade = held.contains(key.midi) ? 0.85 : songKeys.contains(key.midi) ? 0.52 : 0.1
            UIColor(white: shade, alpha: 1).setFill()
            shape.fill()
            drawLabel(
                MusicTheory.names[MusicTheory.pitchClass(key.midi)], in: key.rect,
                size: min(13, max(7, key.rect.width * 0.4)),
                color: UIColor(white: shade > 0.5 ? 0.05 : 0.8, alpha: 1), bottomInset: 8)
        }
    }
}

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
