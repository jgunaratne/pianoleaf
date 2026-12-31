import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { MidiParseError, parseMidi } from '../midiFile.ts';
import { type SongSection, buildSongOutline, retimeSong, tempoAt } from '../song.ts';

interface Entry {
  file: string;
  title: string;
  sections?: SongSection[];
  tempo?: number;
}

const entries = JSON.parse(readFileSync('public/songs/songs.json', 'utf8')) as Entry[];
const read = (file: string) => parseMidi(new Uint8Array(readFileSync(`public/songs/${file}`)));

describe('included songs', () => {
  it.each(entries)('$title plays, in order and within its length', ({ file, sections = [] }) => {
    const song = retimeSong(read(file), sections);
    expect(song.notes.length).toBeGreaterThan(20);
    for (const [i, note] of song.notes.entries()) {
      expect(note.duration).toBeGreaterThan(0);
      expect(note.velocity).toBeGreaterThan(0);
      expect(note.velocity).toBeLessThanOrEqual(1);
      expect(song.parts[note.part]).toBeDefined();
      if (i > 0) expect(note.start).toBeGreaterThanOrEqual(song.notes[i - 1].start);
    }
    const outline = buildSongOutline(song);
    expect(outline.marks).toHaveLength(song.notes.length);
    expect(Math.max(...outline.marks.map((m) => m.end))).toBeCloseTo(1, 5);
  });
});

describe('retimeSong', () => {
  it('changes speed from the given second onwards', () => {
    const song = read('fur_elise.mid');
    const faster = retimeSong(song, [{ from: 0, speed: 1 }, { from: 10, speed: 2 }]);
    expect(faster.duration).toBeCloseTo(10 + (song.duration - 10) / 2, 3);
    expect(tempoAt(faster, 11)).toBeCloseTo(2 * tempoAt(song, 12), 3);
  });
});

describe('parseMidi', () => {
  it('says why a file cannot be played', () => {
    const codeFor = (bytes: number[]): string | null => {
      try {
        parseMidi(new Uint8Array(bytes));
        return null;
      } catch (error) {
        return error instanceof MidiParseError ? error.code : 'other';
      }
    };
    const header = [0x4d, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 0];
    expect(codeFor([1, 2, 3])).toBe('notMIDI');
    expect(codeFor([...header, 0, 96])).toBe('noNotes');
    expect(codeFor([...header, 0xe7, 0x28])).toBe('unsupportedTiming');
  });
});
