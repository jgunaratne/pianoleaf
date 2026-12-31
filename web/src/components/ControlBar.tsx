import { ChevronDown, ListMusic, Pause, Piano, Play, SkipBack } from 'lucide-react';
import { ALL_REVERBS, INSTRUMENT_TITLES, REVERB_TITLES, type ReverbId } from '../audio/instruments.ts';
import type { PianoController, PianoSnapshot } from '../state/pianoController.ts';

interface ControlBarProps {
  controller: PianoController;
  state: PianoSnapshot;
  onOpenSongs: () => void;
  onOpenInstruments: () => void;
}

const SPEEDS: ReadonlyArray<{ readonly label: string; readonly value: number }> = [
  { label: 'Half speed', value: 0.5 },
  { label: 'Three-quarter speed', value: 0.75 },
  { label: 'Normal speed', value: 1 },
  { label: 'Quarter faster', value: 1.25 },
];

export function ControlBar({ controller, state, onOpenSongs, onOpenInstruments }: ControlBarProps) {
  const song = state.songs.find((s) => s.id === state.currentSongId);

  return (
    <div className="toolbar" role="toolbar" aria-label="Piano controls">
      <div className="toolbar-song">
        <button
          type="button"
          className="btn song-button"
          onClick={onOpenSongs}
          aria-label={song ? `Song: ${song.title}. Choose another.` : 'Choose a song'}
        >
          <ListMusic size={17} />
          <span className="truncate">{song?.title ?? 'Choose a song'}</span>
        </button>
        {song && (
          <>
            <button
              type="button"
              className="btn icon"
              onClick={() => controller.stopSong()}
              aria-label="Back to the start"
              title="Back to the start"
            >
              <SkipBack size={17} />
            </button>
            <button
              type="button"
              className="btn icon primary"
              onClick={() => controller.toggleSong()}
              aria-label={state.songPlaying ? 'Pause' : 'Play'}
              title={state.songPlaying ? 'Pause' : 'Play'}
            >
              {state.songPlaying ? <Pause size={17} /> : <Play size={17} />}
            </button>
            <label className="select tempo">
              <span aria-hidden="true">♩ = {state.songTempo ?? '–'}</span>
              <ChevronDown size={14} aria-hidden="true" />
              <select
                aria-label={`Speed. Now ${state.songTempo ?? 'no'} quarter notes a minute.`}
                value={state.songSpeed}
                onChange={(e) => {
                  controller.setSongSpeed(Number(e.target.value));
                  // Give the letter keys back to the piano.
                  e.target.blur();
                }}
              >
                {SPEEDS.map((s) => (
                  <option key={s.value} value={s.value}>
                    {s.label}
                  </option>
                ))}
              </select>
            </label>
          </>
        )}
      </div>

      <div className="toolbar-sound">
        <button
          type="button"
          className="btn"
          onClick={onOpenInstruments}
          aria-label={`Instrument: ${INSTRUMENT_TITLES[state.instrument]}. Change.`}
        >
          <Piano size={17} />
          <span className="truncate">{INSTRUMENT_TITLES[state.instrument]}</span>
        </button>
        <label className="select">
          <span aria-hidden="true">{REVERB_TITLES[state.reverb]}</span>
          <ChevronDown size={14} aria-hidden="true" />
          <select
            aria-label="Reverb"
            value={state.reverb}
            onChange={(e) => {
              controller.setReverb(e.target.value as ReverbId);
              e.target.blur();
            }}
          >
            {ALL_REVERBS.map((r) => (
              <option key={r} value={r}>
                {REVERB_TITLES[r]}
              </option>
            ))}
          </select>
        </label>
      </div>
    </div>
  );
}
