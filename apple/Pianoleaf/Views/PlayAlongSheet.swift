import SwiftUI
import UniformTypeIdentifiers

/// The beat, a backing track and voice recording.
struct PlayAlongSheet: View {
    @Environment(PianoModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                BeatSection(beat: model.beat)
                BackingSection(backing: model.backing)
                VoiceSection(voice: model.voice)
            }
            .navigationTitle("Play along")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(.white)
                }
            }
        }
        .tint(Palette.sliderFill)
    }
}

private struct BeatSection: View {
    @Bindable var beat: Beat

    var body: some View {
        Section("Beat") {
            ActionRow(beat.isOn ? "Stop beat" : "Start beat", icon: beat.isOn ? "stop.fill" : "play.fill") {
                beat.isOn.toggle()
            }
            Picker("Style", selection: $beat.styleID) {
                ForEach(BeatStyle.all) { Text($0.title).tag($0.id) }
            }
            Picker("Tempo", selection: $beat.bpm) {
                ForEach(Array(stride(from: 50.0, through: 180.0, by: 10.0)), id: \.self) { tempo in
                    Text("\(Int(tempo)) beats a minute").tag(tempo)
                }
            }
            Picker("Key", selection: $beat.key) {
                ForEach(0..<12, id: \.self) { Text(MusicTheory.names[$0]).tag($0) }
            }
            Picker("Chords", selection: $beat.progressionID) {
                ForEach(Progression.all) { Text($0.title).tag($0.id) }
            }
            Toggle("Drums", isOn: $beat.hasDrums)
            Toggle("Bass", isOn: $beat.hasBass)
            VolumeRow("Beat volume", value: $beat.volume)
        }
    }
}

private struct BackingSection: View {
    @Bindable var backing: BackingPlayer
    @State private var importing = false

    var body: some View {
        Section("Backing track") {
            ForEach(backing.tracks) { track in
                let isCurrent = track.id == backing.current?.id
                ActionRow(track.title, icon: isCurrent && backing.isPlaying ? "pause.fill" : "play.fill") {
                    if isCurrent { backing.toggle() } else { backing.select(track) }
                }
                .swipeActions {
                    if backing.isImported(track) {
                        Button("Remove", role: .destructive) { backing.remove(track) }
                    }
                }
            }
            ActionRow("Import from Files…", icon: "square.and.arrow.down") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                    if case .success(let file) = result { backing.add(copyOf: file) }
                }
            if !backing.tracks.isEmpty { VolumeRow("Backing track volume", value: $backing.volume) }
        }
    }
}

private struct VoiceSection: View {
    @Bindable var voice: VoiceRecorder

    var body: some View {
        Section {
            switch voice.state {
            case .idle:
                ActionRow("Record voice", icon: "mic.fill") { voice.toggleRecording() }
                takes
            case .recording:
                ActionRow("Stop recording, \(elapsed)", icon: "stop.fill") { voice.toggleRecording() }
            case .tuning:
                LabeledContent("Tuning your voice") { ProgressView() }
            }
            Toggle("Sing along with the song", isOn: $voice.followsSong)
            Picker("Scale", selection: $voice.scale) {
                ForEach(VoiceScale.allCases) { Text($0.title).tag($0) }
            }
            Picker("Strength", selection: $voice.strength) {
                ForEach(TuneStrength.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Text("Voice")
        } footer: {
            Text("Tuned to \(voice.target). Wear headphones when you sing along.")
        }
    }

    @ViewBuilder private var takes: some View {
        if voice.isPlaying {
            ActionRow("Stop playing", icon: "stop.fill") { voice.togglePlayback(tuned: true) }
        } else {
            if voice.hasTunedTake {
                ActionRow("Play tuned", icon: "play.fill") { voice.togglePlayback(tuned: true) }
            }
            if voice.hasTake {
                ActionRow("Play as sung", icon: "waveform") { voice.togglePlayback(tuned: false) }
            }
        }
    }

    private var elapsed: String {
        Duration.seconds(voice.seconds).formatted(.time(pattern: .minuteSecond))
    }
}

private struct ActionRow: View {
    private let title: String
    private let icon: String
    private let action: () -> Void

    init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).foregroundStyle(.white)
        }
    }
}

private struct VolumeRow: View {
    private let label: String
    @Binding private var value: Double

    init(_ label: String, value: Binding<Double>) {
        self.label = label
        _value = value
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(.secondary)
            Slider(value: $value, in: 0...1).accessibilityLabel(label)
        }
    }
}
