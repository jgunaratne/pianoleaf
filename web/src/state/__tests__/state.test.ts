import { describe, expect, it } from 'vitest';
import type { Song } from '../../audio/song.ts';
import { defaultPartInstruments } from '../partInstruments.ts';
import { whitesForWidth } from '../pianoController.ts';

const song = (instruments: Record<string, string> = {}): Song => ({
  id: 'x',
  file: 'x.mid',
  title: 'X',
  detail: '',
  isImported: false,
  sections: [],
  instruments,
});

describe('defaultPartInstruments', () => {
  it('follows the keyboard for piano parts and the file for others', () => {
    const parts = [
      { name: 'Right hand', program: 0 },
      { name: 'Left hand', program: null },
      { name: 'Flute', program: 73 },
    ];
    expect(defaultPartInstruments(parts, song())).toEqual([null, null, 'flute']);
  });

  it('plays several violin parts as a section, but not the soloist', () => {
    const parts = ['Solo', 'Violin one', 'Violin two'].map((name) => ({ name, program: 40 }));
    expect(defaultPartInstruments(parts, song())).toEqual(['violin', 'orchestra', 'orchestra']);
  });

  it('prefers the corrections in songs.json', () => {
    const parts = [{ name: 'Five', program: 0 }];
    expect(defaultPartInstruments(parts, song({ five: 'horn' }))).toEqual(['horn']);
  });
});

describe('whitesForWidth', () => {
  it('shows the whole keyboard on a desktop and an octave on a phone', () => {
    expect(whitesForWidth(1440)).toBe(36);
    expect(whitesForWidth(390)).toBe(8);
    expect(whitesForWidth(0)).toBe(8);
  });
});
