import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: PianoModel
    @State private var playingAlong = false
    @State private var choosingSong = false
    @State private var choosingInstruments = false
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical

    /// An iPhone, whichever way up it is held.
    private var isPhone: Bool { horizontal == .compact || vertical == .compact }
    /// An iPhone on its side, where height is scarce.
    private var isShort: Bool { vertical == .compact }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Palette.background.ignoresSafeArea()
                VStack(spacing: isShort ? 6 : 10) {
                    ControlBar(
                        twoRows: horizontal == .compact && !isShort,
                        chooseSong: { choosingSong = true },
                        chooseInstruments: { choosingInstruments = true },
                        playAlong: { playingAlong = true }
                    )
                    .padding(.horizontal, 12)
                    .padding(.top, isShort ? 4 : 8)

                    StaffView(notes: model.notes)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .padding(.horizontal, 12)

                    if model.currentSong != nil, let outline = model.songOutline {
                        // The staff shows about the last four seconds of music.
                        SongOverview(
                            outline: outline, progress: model.songProgress,
                            window: min(1, 4 * model.songSpeed / max(1, outline.duration)),
                            onSeek: { model.scrubSong(to: $0) },
                            onRelease: { model.endScrub() }
                        )
                        .frame(height: isShort ? 24 : 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.horizontal, 12)
                    }

                    if !model.showsWholeKeyboard {
                        KeyboardOverview(
                            firstWhite: model.firstWhite,
                            visibleWhites: model.visibleWhites,
                            held: model.held,
                            songKeys: model.songKeys,
                            height: isShort ? 22 : 34,
                            onMove: { model.scrollKeyboard(toWhite: $0) }
                        )
                        .padding(.horizontal, 12)
                    }
                    KeyboardView(
                        firstMidi: model.firstMidi,
                        whiteKeys: model.visibleWhites,
                        held: model.held,
                        songKeys: model.songKeys,
                        noteOn: { model.noteOn($0, velocity: $1) },
                        noteOff: { model.noteOff($0) }
                    )
                    .frame(height: geometry.size.height * (isShort ? 0.45 : 0.38))
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .onAppear { if isPhone { model.fitKeyboard(width: geometry.size.width) } }
            .onChange(of: geometry.size.width) { _, width in
                if isPhone { model.fitKeyboard(width: width) }
            }
        }
        // Keep a finger on the lowest part of the keys from pulling at the home bar.
        .defersSystemGestures(on: .bottom)
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $playingAlong) {
            PlayAlongSheet()
                .environmentObject(model)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $choosingInstruments) {
            InstrumentSheet()
                .environmentObject(model)
                .tint(.white)
        }
        .sheet(isPresented: $choosingSong) {
            SongPicker()
                .environmentObject(model)
                .tint(.white)
        }
        .alert(
            "Pianoleaf",
            isPresented: Binding(
                get: { model.message != nil },
                set: { if !$0 { model.message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}
