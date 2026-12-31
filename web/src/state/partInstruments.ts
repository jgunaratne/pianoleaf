import { type InstrumentId, instrumentForProgram, isInstrumentId } from '../audio/instruments.ts';
import type { Song, SongPart } from '../audio/song.ts';

/** What plays each part of a song; null follows the keyboard. */
export type PartInstruments = ReadonlyArray<InstrumentId | null>;

const VIOLIN = 40;
const keyFor = (song: Song): string => `parts.${song.file}`;

/** The instruments the song's file asks for, with any corrections from songs.json. */
export function defaultPartInstruments(parts: readonly SongPart[], song: Song): PartInstruments {
  const violins = parts.filter((p) => p.program === VIOLIN).length;
  return parts.map(({ name, program }) => {
    const override = song.instruments[name.toLowerCase()];
    if (override && isInstrumentId(override)) return override;
    if (program === null || program === 0) return null;
    // Several violin parts are a section; one, or one marked solo, is a soloist.
    if (program === VIOLIN && violins > 1 && !name.toLowerCase().includes('solo')) return 'orchestra';
    return instrumentForProgram(program);
  });
}

/** The person's own choices for the song, or its defaults. */
export function loadPartInstruments(parts: readonly SongPart[], song: Song): PartInstruments {
  try {
    const saved: unknown = JSON.parse(localStorage.getItem(keyFor(song)) ?? 'null');
    if (Array.isArray(saved) && saved.length === parts.length) {
      return saved.map((id) => (typeof id === 'string' && isInstrumentId(id) ? id : null));
    }
  } catch {
    // Unreadable choices are the same as none.
  }
  return defaultPartInstruments(parts, song);
}

export function savePartInstruments(song: Song, instruments: PartInstruments): void {
  try {
    localStorage.setItem(keyFor(song), JSON.stringify(instruments.map((id) => id ?? '')));
  } catch {
    // Storage is full or blocked; the choice still applies until the page closes.
  }
}

export function forgetPartInstruments(song: Song): void {
  try {
    localStorage.removeItem(keyFor(song));
  } catch {
    // Storage is blocked, so there is nothing to forget.
  }
}
