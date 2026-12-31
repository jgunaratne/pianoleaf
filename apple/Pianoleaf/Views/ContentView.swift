import SwiftUI

struct ContentView: View {
    private enum Sheet: String, Identifiable {
        case songs, instruments, playAlong
        var id: String { rawValue }
    }

    @Environment(PianoModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
    @State private var sheet: Sheet?

    /// An iPhone, whichever way up it is held.
    private var isPhone: Bool { horizontal == .compact || vertical == .compact }
    /// An iPhone on its side, where height is scarce.
    private var isShort: Bool { vertical == .compact }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: isShort ? 6 : 10) {
                Group {
                    ControlBar(
                        twoRows: horizontal == .compact && !isShort,
                        chooseSong: { sheet = .songs },
                        chooseInstruments: { sheet = .instruments },
                        playAlong: { sheet = .playAlong }
                    )
                    .padding(.top, isShort ? 4 : 8)
                    StaffPanel()
                    SongPanel(height: isShort ? 24 : 40)
                }
                .padding(.horizontal, 12)
                KeyboardPanel(
                    overviewHeight: isShort ? 22 : 34, keysHeight: geometry.size.height * (isShort ? 0.45 : 0.38))
            }
            .onAppear { fitKeyboard(to: geometry.size.width) }
            .onChange(of: geometry.size.width) { _, width in fitKeyboard(to: width) }
        }
        .background(Palette.background.ignoresSafeArea())
        // Keep a finger on the lowest part of the keys from pulling at the home bar.
        .defersSystemGestures(on: .bottom)
        .persistentSystemOverlays(.hidden)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .songs: SongPicker()
            case .instruments: InstrumentSheet()
            case .playAlong: PlayAlongSheet().presentationDetents([.medium, .large])
            }
        }
        .alert(
            "Pianoleaf",
            isPresented: Binding(get: { model.alerts.message != nil }, set: { if !$0 { model.alerts.message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alerts.message ?? "")
        }
    }

    private func fitKeyboard(to width: CGFloat) {
        if isPhone { model.keyboard.fit(width: width) }
    }
}

// Each panel reads only what it draws, so that a note lighting a key does not redraw the staff or the controls.

private struct StaffPanel: View {
    @Environment(PianoModel.self) private var model

    var body: some View {
        StaffView(notes: model.staff.notes)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous))
    }
}

private struct SongPanel: View {
    /// The staff shows about this many seconds of music.
    private static let staffSeconds = 4.0

    @Environment(PianoModel.self) private var model
    let height: CGFloat

    var body: some View {
        let player = model.player
        if let outline = player.outline {
            SongOverview(
                outline: outline, progress: player.progress,
                window: min(1, Self.staffSeconds * player.speed / max(1, outline.duration)),
                onSeek: { player.scrub(to: $0) },
                onRelease: { player.endScrub() }
            )
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous))
        }
    }
}

private struct KeyboardPanel: View {
    @Environment(PianoModel.self) private var model
    let overviewHeight: CGFloat
    let keysHeight: CGFloat

    var body: some View {
        let keyboard = model.keyboard
        if !keyboard.isWhole {
            KeyboardOverview(
                firstWhite: keyboard.firstWhite,
                visibleWhites: keyboard.visibleWhites,
                held: keyboard.held,
                songKeys: model.player.keys,
                height: overviewHeight,
                onMove: { keyboard.scroll(toWhite: $0) }
            )
            .padding(.horizontal, 12)
        }
        KeyboardView(
            firstMidi: keyboard.firstMidi,
            whiteKeys: keyboard.visibleWhites,
            held: keyboard.held,
            songKeys: model.player.keys,
            noteOn: { keyboard.press($0, velocity: $1) },
            noteOff: { keyboard.release($0) }
        )
        .frame(height: keysHeight)
    }
}
