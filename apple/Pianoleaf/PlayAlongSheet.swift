import SwiftUI
import UniformTypeIdentifiers

/// The beat, a backing track and voice recording.
struct PlayAlongSheet: View {
    @EnvironmentObject private var model: PianoModel
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false

    var body: some View {
        NavigationStack {
            Form {
                beat
                backing
                voice
            }
            .navigationTitle("Play along")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Color(white: 0.6))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { model.importTrack(from: url) }
        }
    }

    private var beat: some View {
        Section("Beat") {
            action(model.beatOn ? "Stop beat" : "Start beat", model.beatOn ? "stop.fill" : "play.fill") {
                model.beatOn.toggle()
            }
            Picker("Style", selection: $model.styleID) {
                ForEach(BeatStyle.all) { Text($0.title).tag($0.id) }
            }
            Picker("Tempo", selection: $model.bpm) {
                ForEach(Array(stride(from: 50.0, through: 180.0, by: 10.0)), id: \.self) { tempo in
                    Text("\(Int(tempo)) beats a minute").tag(tempo)
                }
            }
            Picker("Key", selection: $model.key) {
                ForEach(0..<12, id: \.self) { Text(MusicTheory.names[$0]).tag($0) }
            }
            Picker("Chords", selection: $model.progressionID) {
                ForEach(Progression.all) { Text($0.title).tag($0.id) }
            }
            Toggle("Drums", isOn: $model.drumsOn)
            Toggle("Bass", isOn: $model.bassOn)
            volume("Beat volume", $model.beatVolume)
        }
    }

    private var backing: some View {
        Section("Backing track") {
            ForEach(model.tracks) { track in
                let isPlaying = model.backingPlaying && track.id == model.currentTrackID
                action(track.title, isPlaying ? "pause.fill" : "play.fill") {
                    if track.id == model.currentTrackID { model.toggleBacking() } else { model.select(track) }
                }
                .swipeActions {
                    if model.isImported(track) {
                        Button("Remove", role: .destructive) { model.remove(track) }
                    }
                }
            }
            action("Import from Files…", "square.and.arrow.down") { importing = true }
            if !model.tracks.isEmpty { volume("Backing track volume", $model.backingVolume) }
        }
    }

    private var voice: some View {
        Section {
            switch model.voiceState {
            case .idle:
                action("Record voice", "mic.fill") { model.toggleRecording() }
            case .recording:
                action(
                    String(format: "Stop recording, %d:%02d", model.voiceSeconds / 60, model.voiceSeconds % 60),
                    "stop.fill"
                ) { model.toggleRecording() }
            case .tuning:
                HStack {
                    Text("Tuning your voice")
                    Spacer()
                    ProgressView()
                }
            }
            if model.voiceState == .idle, model.hasTunedVoice {
                action(
                    model.voicePlaying ? "Stop playing" : "Play tuned", model.voicePlaying ? "stop.fill" : "play.fill"
                ) {
                    model.toggleVoice(tuned: true)
                }
            }
            if model.voiceState == .idle, model.hasVoiceTake, !model.voicePlaying {
                action("Play as sung", "waveform") { model.toggleVoice(tuned: false) }
            }
            Toggle("Sing along with the song", isOn: $model.voiceFollowsSong)
            Picker("Scale", selection: $model.voiceScale) {
                ForEach(VoiceScale.allCases) { Text($0.title).tag($0) }
            }
            Picker("Strength", selection: $model.tuneStrength) {
                ForEach(TuneStrength.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Text("Voice")
        } footer: {
            Text("Tuned to \(model.voiceTuning). Wear headphones when you sing along.")
        }
    }

    private func action(_ title: String, _ icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon).foregroundStyle(.white)
        }
    }

    private func volume(_ label: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(.secondary)
            Slider(value: value, in: 0...1)
                .accessibilityLabel(label)
        }
    }
}
