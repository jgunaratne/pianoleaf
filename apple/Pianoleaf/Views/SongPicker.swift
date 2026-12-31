import SwiftUI
import UniformTypeIdentifiers

/// The song list, shown as a sheet: choose a song to play it, import a MIDI file, or swipe an imported song to remove
/// it.
struct SongPicker: View {
    @Environment(PianoModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var style = MusicStyle.ballad
    @State private var mood = MusicMood.happy

    private var included: [Song] { model.library.songs.filter { !model.library.isImported($0) } }
    private var imported: [Song] { model.library.songs.filter { model.library.isImported($0) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Style", selection: $style) {
                        ForEach(MusicStyle.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Mood", selection: $mood) {
                        ForEach(MusicMood.allCases) { Text($0.title).tag($0) }
                    }
                    Button {
                        model.writeSong(style: style, mood: mood)
                        dismiss()
                    } label: {
                        Label("Write and play", systemImage: "wand.and.stars")
                    }
                } header: {
                    Text("Write a new song")
                } footer: {
                    Text(
                        "Writes a new 32-bar piece each time, with a tune, chords and a bass line on separate instruments. It is saved under Your songs."
                    )
                }
                Section("Included") {
                    ForEach(included) { song in
                        row(song)
                    }
                }
                Section {
                    ForEach(imported) { song in
                        row(song)
                    }
                    .onDelete { offsets in
                        for song in offsets.map({ imported[$0] }) { model.remove(song) }
                    }
                    Button {
                        importing = true
                    } label: {
                        Label("Import MIDI File…", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("Your songs")
                } footer: {
                    Text(
                        "Import any standard MIDI file (.mid), or copy files into On My \(UIDevice.current.model) > Pianoleaf > Songs with the Files app. Swipe a song left to remove it."
                    )
                }
            }
            .navigationTitle("Songs")
            // Pick up MIDI files copied into the app's Songs folder with the Files app.
            .onAppear { model.reloadSongs() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(.white)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.midi]) { result in
            guard case .success(let url) = result else { return }
            model.importSong(from: url)
            // Close the list either way: the song is playing, or the main screen explains why not.
            dismiss()
        }
    }

    private func row(_ song: Song) -> some View {
        Button {
            model.player.select(song)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(song.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let tempo = song.tempo {
                    Text("♩ = \(tempo)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(tempo) quarter notes a minute")
                }
                if song.id == model.player.song?.id {
                    Image(systemName: model.player.isPlaying ? "speaker.wave.2.fill" : "checkmark")
                        .foregroundStyle(.white)
                        .accessibilityLabel(model.player.isPlaying ? "Playing" : "Selected")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
