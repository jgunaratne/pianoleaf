import { useCallback, useMemo, useState, useSyncExternalStore } from 'react';
import { Minus, Plus } from 'lucide-react';
import { WHITE_KEYS, noteName } from './audio/musicTheory.ts';
import { ControlBar } from './components/ControlBar.tsx';
import { InstrumentSheet } from './components/InstrumentSheet.tsx';
import { KeyboardOverview } from './components/KeyboardOverview.tsx';
import { KeyboardView } from './components/KeyboardView.tsx';
import { Sheet } from './components/Sheet.tsx';
import { SongOverview } from './components/SongOverview.tsx';
import { SongSheet } from './components/SongSheet.tsx';
import { StaffView } from './components/StaffView.tsx';
import { PianoController } from './state/pianoController.ts';

export function App() {
  const controller = useMemo(() => new PianoController(), []);
  const state = useSyncExternalStore(controller.subscribe, controller.getSnapshot);

  const [open, setOpen] = useState<'songs' | 'instruments' | null>(null);
  const [typedBase, setTypedBase] = useState(60);
  const close = useCallback(() => setOpen(null), []);

  const getNotes = useCallback(() => controller.getNotes(), [controller]);
  const noteOn = useCallback(
    (midi: number, velocity: number) => controller.noteOn(midi, velocity),
    [controller],
  );
  const noteOff = useCallback((midi: number) => controller.noteOff(midi), [controller]);
  const moveKeyboard = useCallback((white: number) => controller.scrollKeyboard(white), [controller]);

  const wholeKeyboard = state.visibleWhites === WHITE_KEYS.length;

  return (
    <main className="app">
      <ControlBar
        controller={controller}
        state={state}
        onOpenSongs={() => setOpen('songs')}
        onOpenInstruments={() => setOpen('instruments')}
      />

      <div className="score">
        <StaffView getNotes={getNotes} />
        {state.currentSongId !== null && state.songOutline !== null && (
          <SongOverview
            outline={state.songOutline}
            progress={state.songProgress}
            windowFraction={Math.min(1, (4 * state.songSpeed) / Math.max(1, state.songOutline.duration))}
            onSeek={(f) => controller.scrubSong(f)}
            onRelease={() => controller.endScrub()}
          />
        )}
      </div>

      <div className="keyboard-bar">
        {wholeKeyboard ? (
          <p className="typing-hint">
            Type <kbd>A</kbd> to <kbd>;</kbd> to play from {noteName(typedBase)}. <kbd>Z</kbd> and{' '}
            <kbd>X</kbd> change octave.
          </p>
        ) : (
          <KeyboardOverview
            firstWhite={state.firstWhite}
            visibleWhites={state.visibleWhites}
            held={state.held}
            songKeys={state.songKeys}
            onMove={moveKeyboard}
          />
        )}
        <div className="zoom" role="group" aria-label="Key size">
          <button
            type="button"
            className="btn icon"
            disabled={wholeKeyboard}
            onClick={() => controller.zoomKeyboard(false)}
            aria-label="Smaller keys"
            title="Smaller keys"
          >
            <Minus size={17} />
          </button>
          <button
            type="button"
            className="btn icon"
            disabled={state.visibleWhites <= 8}
            onClick={() => controller.zoomKeyboard(true)}
            aria-label="Bigger keys"
            title="Bigger keys"
          >
            <Plus size={17} />
          </button>
        </div>
      </div>

      <KeyboardView
        firstMidi={WHITE_KEYS[state.firstWhite] ?? WHITE_KEYS[0]}
        whiteKeys={state.visibleWhites}
        held={state.held}
        songKeys={state.songKeys}
        noteOn={noteOn}
        noteOff={noteOff}
        typedBase={typedBase}
        onTypedBaseChange={setTypedBase}
      />

      {open === 'songs' && <SongSheet controller={controller} state={state} onClose={close} />}
      {open === 'instruments' && (
        <InstrumentSheet controller={controller} state={state} onClose={close} />
      )}
      {state.message !== null && (
        <Sheet title="Something went wrong" onClose={() => controller.dismissMessage()}>
          <p>{state.message}</p>
        </Sheet>
      )}
    </main>
  );
}
