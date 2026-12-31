import SwiftUI

/// The instruments sheet: what the keyboard plays, and what plays each part of the song.
struct InstrumentSheet: View {
    @Environment(PianoModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        InstrumentChooser(
                            title: "Keyboard", offersKeyboard: false,
                            selection: Binding(
                                get: { model.keyboard.instrument },
                                set: { if let chosen = $0 { model.keyboard.instrument = chosen } }))
                    } label: {
                        row("Keyboard", model.keyboard.instrument.title)
                    }
                } footer: {
                    Text("What the keys play. \(model.keyboard.soundSource).")
                }

                if let song = model.player.song, !model.player.parts.isEmpty {
                    Section {
                        ForEach(Array(model.player.parts.enumerated()), id: \.offset) { index, part in
                            NavigationLink {
                                InstrumentChooser(
                                    title: part.name, offersKeyboard: true,
                                    selection: Binding(
                                        get: { model.player.instrument(forPart: index) },
                                        set: { model.player.setInstrument($0, forPart: index) }))
                            } label: {
                                row(
                                    part.name,
                                    model.player.instrument(forPart: index)?.title
                                        ?? "Same as keyboard (\(model.keyboard.instrument.title))")
                            }
                        }
                    } header: {
                        Text("Parts of \(song.title)")
                    } footer: {
                        Text(
                            "Each part of the song can have its own instrument. Your choices are remembered for this song."
                        )
                    }

                    Section {
                        Button {
                            model.player.followKeyboard()
                        } label: {
                            Label("Play everything on the keyboard instrument", systemImage: "pianokeys")
                        }
                        .disabled(model.player.allPartsFollowKeyboard)
                        Button {
                            model.player.resetInstruments()
                        } label: {
                            Label("Use the song's own instruments", systemImage: "arrow.uturn.backward")
                        }
                    } footer: {
                        Text(
                            "To hear the whole song on one instrument, choose the first option and then pick that instrument for the keyboard."
                        )
                    }
                }
            }
            .navigationTitle("Instruments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(.white)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// A list of every instrument, grouped by family. Choosing one goes back.
private struct InstrumentChooser: View {
    let title: String
    /// Whether to offer "Same as keyboard", which is a selection of nil.
    let offersKeyboard: Bool
    @Binding var selection: Instrument?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if offersKeyboard {
                Section {
                    choice("Same as keyboard", nil)
                }
            }
            ForEach(Instrument.families, id: \.self) { family in
                Section(family) {
                    ForEach(Instrument.allCases.filter { $0.family == family }) { instrument in
                        choice(instrument.title, instrument)
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ name: String, _ instrument: Instrument?) -> some View {
        Button {
            selection = instrument
            dismiss()
        } label: {
            HStack {
                Text(name)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                if selection == instrument {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.white)
                        .accessibilityLabel("Selected")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
