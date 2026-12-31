import SwiftUI

/// The app's greys. Notes and keys are told apart by how dark they are, not by colour.
enum Palette {
    static let background = Color(white: 0.09)
    static let cornerRadius: CGFloat = 9
    static let sliderFill = Color(white: 0.6)
    static let control = Color(white: 0.17)
    /// The song player's notes and keys, and its place in the song.
    static let song = Color(white: 0.7)
    /// The person's own notes and keys.
    static let played = Color(white: 0.36)
}

/// A flat grey button. An active one, such as Pause, is white.
struct BarButtonStyle: ButtonStyle {
    var active = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .barItem(active: active)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
    }
}

extension View {
    /// The look of a toolbar button, also used for the labels of menus.
    func barItem(active: Bool = false) -> some View {
        self
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minWidth: 40, minHeight: 40)
            .foregroundStyle(active ? Color.black : Color.white)
            .background(
                active ? Color.white : Palette.control,
                in: RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous)
            )
            .contentShape(Rectangle())
    }
}
