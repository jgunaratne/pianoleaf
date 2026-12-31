import { useState } from 'react';
import { Check, ChevronLeft, ChevronRight } from 'lucide-react';
import {
  ALL_INSTRUMENTS,
  INSTRUMENT_FAMILIES,
  INSTRUMENT_TITLES,
  type InstrumentId,
  instrumentFamily,
} from '../audio/instruments.ts';
import type { PianoController, PianoSnapshot } from '../state/pianoController.ts';
import { Sheet } from './Sheet.tsx';

interface InstrumentSheetProps {
  controller: PianoController;
  state: PianoSnapshot;
  onClose: () => void;
}

/** What an instrument is being chosen for: the keyboard, or a part of the song by index. */
type Target = 'keyboard' | number;

export function InstrumentSheet({ controller, state, onClose }: InstrumentSheetProps) {
  const hasParts = state.currentSongId !== null && state.songParts.length > 0;
  // With no song there is only the keyboard to choose for, so go straight to the list.
  const [target, setTarget] = useState<Target | null>(hasParts ? null : 'keyboard');

  if (target !== null) {
    const selected: InstrumentId | null =
      target === 'keyboard' ? state.instrument : (state.partInstruments[target] ?? null);
    const choose = (inst: InstrumentId | null): void => {
      if (target !== 'keyboard') controller.setInstrumentForPart(inst, target);
      else if (inst) controller.setInstrument(inst);
      if (hasParts) setTarget(null);
      else onClose();
    };
    const choice = (label: string, inst: InstrumentId | null) => (
      <li key={inst ?? 'keyboard'}>
        <button
          type="button"
          className="row"
          aria-current={selected === inst || undefined}
          onClick={() => choose(inst)}
        >
          <span className="row-title">{label}</span>
          {selected === inst && <Check size={16} aria-label="Selected" />}
        </button>
      </li>
    );

    return (
      <Sheet
        key="choose"
        title={target === 'keyboard' ? 'Keyboard instrument' : state.songParts[target].name}
        onClose={onClose}
        leading={
          hasParts && (
            <button
              type="button"
              className="btn icon"
              onClick={() => setTarget(null)}
              aria-label="Back to instruments"
            >
              <ChevronLeft size={18} />
            </button>
          )
        }
      >
        {target !== 'keyboard' && <ul className="rows">{choice('Same as keyboard', null)}</ul>}
        {INSTRUMENT_FAMILIES.map((family) => (
          <section key={family}>
            <h3>{family}</h3>
            <ul className="rows columns">
              {ALL_INSTRUMENTS.filter((id) => instrumentFamily(id) === family).map((id) =>
                choice(INSTRUMENT_TITLES[id], id),
              )}
            </ul>
          </section>
        ))}
      </Sheet>
    );
  }

  const part = (label: string, value: string, to: Target) => (
    <li key={to}>
      <button type="button" className="row" onClick={() => setTarget(to)}>
        <span className="row-title">{label}</span>
        <span className="row-value">
          {value}
          <ChevronRight size={16} aria-hidden="true" />
        </span>
      </button>
    </li>
  );

  return (
    <Sheet key="parts" title="Instruments" onClose={onClose}>
      <ul className="rows">{part('Keyboard', INSTRUMENT_TITLES[state.instrument], 'keyboard')}</ul>
      <section>
        <h3>Parts of this song</h3>
        <ul className="rows">
          {state.songParts.map((p, i) => {
            const inst = state.partInstruments[i];
            return part(p.name, inst ? INSTRUMENT_TITLES[inst] : 'Same as keyboard', i);
          })}
        </ul>
        <div className="sheet-actions">
          <button
            type="button"
            className="btn"
            disabled={state.partInstruments.every((p) => p === null)}
            onClick={() => controller.setAllParts(null)}
          >
            Use keyboard instrument for all
          </button>
          <button type="button" className="btn" onClick={() => controller.resetParts()}>
            Reset to the song’s own
          </button>
        </div>
      </section>
    </Sheet>
  );
}
