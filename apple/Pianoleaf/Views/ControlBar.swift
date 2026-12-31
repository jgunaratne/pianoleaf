import SwiftUI

/// Song controls on the left, sound and keyboard controls on the right. An upright iPhone has them in two rows. The two
/// titles give way when space is short, so nothing runs off the screen.
struct ControlBar: View {
    @Environment(PianoModel.self) private var model
    let twoRows: Bool
    let chooseSong: () -> Void
    let chooseInstruments: () -> Void
    let playAlong: () -> Void

    var body: some View {
        if twoRows {
            VStack(spacing: 8) {
                HStack(spacing: 8) { songControls }
                HStack(spacing: 8) { soundControls }
            }
        } else {
            HStack(spacing: 8) {
                songControls
                Spacer(minLength: 0).layoutPriority(-2)
                soundControls
            }
        }
    }

    @ViewBuilder private var songControls: some View {
        @Bindable var player = model.player
        Button(action: chooseSong) {
            title(player.song?.title ?? "Choose a song", icon: "music.note.list")
        }
        .buttonStyle(BarButtonStyle())
        .layoutPriority(-1)
        .accessibilityLabel(player.song.map { "Song: \($0.title). Choose another." } ?? "Choose a song")

        if player.song != nil {
            iconButton("backward.end.fill", "Back to the start of the song") { player.stop() }
            iconButton(
                player.isPlaying ? "pause.fill" : "play.fill", player.isPlaying ? "Pause song" : "Play song",
                active: true
            ) { player.toggle() }
            Menu {
                Picker("Speed", selection: $player.speed) {
                    Text("Half speed").tag(0.5)
                    Text("Three-quarter speed").tag(0.75)
                    Text("Normal speed").tag(1.0)
                    Text("Quarter faster").tag(1.25)
                }
            } label: {
                // The tempo the song is playing at now, in quarter notes a minute.
                Text("♩ = \(player.tempo ?? 0)")
                    .monospacedDigit()
                    .fixedSize()
                    .barItem()
            }
            .accessibilityLabel("Tempo: \(player.tempo ?? 0) quarter notes a minute. Change speed.")
        }
    }

    @ViewBuilder private var soundControls: some View {
        @Bindable var keyboard = model.keyboard
        Button(action: chooseInstruments) {
            title(keyboard.instrument.title, icon: "pianokeys")
        }
        .buttonStyle(BarButtonStyle())
        .layoutPriority(-1)
        .accessibilityLabel("Instruments. The keyboard plays \(keyboard.instrument.title).")

        Menu {
            Picker("Reverb", selection: $keyboard.reverb) {
                ForEach(Reverb.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            Image(systemName: "dot.radiowaves.left.and.right").barItem()
        }
        .accessibilityLabel("Reverb: \(keyboard.reverb.title)")

        iconButton("minus.magnifyingglass", "Smaller keys") { keyboard.zoom(in: false) }
            .disabled(keyboard.isWhole)
        iconButton("plus.magnifyingglass", "Bigger keys") { keyboard.zoom(in: true) }
            .disabled(!keyboard.canZoomIn)
        iconButton("metronome", "Play along: beat, backing track and voice", active: isPlayingAlong, action: playAlong)
    }

    /// White while something started from the Play along sheet is running.
    private var isPlayingAlong: Bool {
        model.beat.isOn || model.backing.isPlaying || model.voice.isPlaying || model.voice.state != .idle
    }

    private func title(_ text: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).truncationMode(.tail)
        }
        .frame(maxWidth: twoRows ? .infinity : nil, alignment: .leading)
    }

    private func iconButton(
        _ icon: String, _ label: String, active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .buttonStyle(BarButtonStyle(active: active))
            .accessibilityLabel(label)
    }
}
