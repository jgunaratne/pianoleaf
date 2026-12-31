/** Helpers for MIDI note numbers (60 = middle C, C4). */
export const NOTE_NAMES = [
  'C', 'C♯', 'D', 'D♯', 'E', 'F', 'F♯', 'G', 'G♯', 'A', 'A♯', 'B',
] as const;

const LETTER_OFFSETS = [0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6] as const;
const BLACK_FLAGS = [
  false, true, false, true, false, false, true, false, true, false, true, false,
] as const;

/** The keyboard is a 61-key practice keyboard: C2 to C7. */
export const LOWEST_KEY = 36;
export const HIGHEST_KEY = 96;

export function pitchClass(midi: number): number {
  return ((midi % 12) + 12) % 12;
}

export function isBlack(midi: number): boolean {
  return BLACK_FLAGS[pitchClass(midi)];
}

export function octave(midi: number): number {
  return Math.floor(midi / 12) - 1;
}

export function noteName(midi: number): string {
  return `${NOTE_NAMES[pitchClass(midi)]}${octave(midi)}`;
}

/**
 * Position on the staff counted in diatonic steps (lines and spaces).
 * Middle C is 28; treble staff lines are 30..38, bass staff lines 18..26.
 * Black keys are written as sharps, so they share the step of the white key below.
 */
export function staffStep(midi: number): number {
  return octave(midi) * 7 + LETTER_OFFSETS[pitchClass(midi)];
}

/** Every white key on the keyboard, lowest first (36 of them). */
export const WHITE_KEYS: readonly number[] = (() => {
  const keys: number[] = [];
  for (let m = LOWEST_KEY; m <= HIGHEST_KEY; m++) {
    if (!isBlack(m)) keys.push(m);
  }
  return keys;
})();

export type NoteValueKind = 'sixteenth' | 'eighth' | 'quarter' | 'half' | 'whole';

export function noteValueFromBeats(beats: number): NoteValueKind {
  if (beats < 0.3) return 'sixteenth';
  if (beats < 0.7) return 'eighth';
  if (beats < 1.4) return 'quarter';
  if (beats < 2.8) return 'half';
  return 'whole';
}

export function isHollowNote(kind: NoteValueKind): boolean {
  return kind === 'half' || kind === 'whole';
}

export function hasStem(kind: NoteValueKind): boolean {
  return kind !== 'whole';
}

/** One note that sounded, kept so the staff can draw it scrolling past. */
export interface PlayedNote {
  readonly id: number;
  readonly midi: number;
  /** Seconds (performance.now() / 1000). */
  readonly start: number;
  end: number | null;
  /** Seconds per beat when the note was played; decides which note value is drawn. */
  readonly beat: number;
  /** True when the song player played it rather than the person at the keys. */
  readonly fromSong: boolean;
  /** The word or syllable sung on this note, for songs with lyrics. */
  readonly lyric: string | null;
}
