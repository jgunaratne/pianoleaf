import { useEffect, useRef } from 'react';
import { HIGHEST_KEY, LOWEST_KEY } from '../audio/musicTheory.ts';

/** Semitones above the base note for each letter, laid out like piano keys. */
const TYPED_OFFSETS: Record<string, number> = {
  a: 0,
  w: 1,
  s: 2,
  e: 3,
  d: 4,
  f: 5,
  t: 6,
  g: 7,
  y: 8,
  h: 9,
  u: 10,
  j: 11,
  k: 12,
  o: 13,
  l: 14,
  p: 15,
  ';': 16,
};

/**
 * A typed key has no touch, so it plays moderately loud: at the medium loudness
 * level, which is always read ahead.
 */
const TYPED_VELOCITY = 0.85;

function isTyping(target: EventTarget | null): boolean {
  return (
    target instanceof HTMLElement &&
    (target.isContentEditable || ['INPUT', 'TEXTAREA', 'SELECT'].includes(target.tagName))
  );
}

interface TypedKeysOptions {
  /** The note the A key plays. */
  base: number;
  onBaseChange: (midi: number) => void;
  onDown: (midi: number, velocity: number) => void;
  onUp: (midi: number) => void;
}

/** Plays notes from the computer keyboard. Z and X move down and up an octave. */
export function useTypedKeys({ base, onBaseChange, onDown, onUp }: TypedKeysOptions): void {
  /** The note each held letter started, which stays its note if the octave changes. */
  const held = useRef(new Map<string, number>());

  useEffect(() => {
    const notes = held.current;

    const onKeyDown = (e: KeyboardEvent): void => {
      if (e.metaKey || e.ctrlKey || e.altKey || e.repeat) return;
      if (isTyping(e.target) || document.querySelector('dialog[open]')) return;
      const letter = e.key.toLowerCase();
      if (letter === 'z') return onBaseChange(Math.max(LOWEST_KEY, base - 12));
      if (letter === 'x') return onBaseChange(Math.min(HIGHEST_KEY - 12, base + 12));
      const offset = TYPED_OFFSETS[letter];
      if (offset === undefined || base + offset > HIGHEST_KEY || notes.has(letter)) return;
      notes.set(letter, base + offset);
      onDown(base + offset, TYPED_VELOCITY);
    };

    const onKeyUp = (e: KeyboardEvent): void => {
      const letter = e.key.toLowerCase();
      const midi = notes.get(letter);
      if (midi === undefined) return;
      notes.delete(letter);
      onUp(midi);
    };

    const releaseAll = (): void => {
      for (const midi of notes.values()) onUp(midi);
      notes.clear();
    };

    window.addEventListener('keydown', onKeyDown);
    window.addEventListener('keyup', onKeyUp);
    window.addEventListener('blur', releaseAll);
    return () => {
      window.removeEventListener('keydown', onKeyDown);
      window.removeEventListener('keyup', onKeyUp);
      window.removeEventListener('blur', releaseAll);
    };
  }, [base, onBaseChange, onDown, onUp]);
}
