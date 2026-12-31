import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { parseMidi } from '../midiFile.ts';
import { retimeSong } from '../song.ts';
import { ALL_MUSIC_MOODS, ALL_MUSIC_STYLES, generateSongPiece } from '../musicGenerator.ts';
import { WHITE_KEYS, isBlack, noteName, staffStep } from '../musicTheory.ts';
import { type SlotInfo, chooseSlot } from '../sampleBank.ts';
import { releaseCurve } from '../audioEngine.ts';

describe('musicTheory', () => {
  it('computes 61-key practice keyboard layout (36 white keys C2..C7)', () => {
    expect(WHITE_KEYS.length).toBe(36);
    expect(WHITE_KEYS[0]).toBe(36);
    expect(WHITE_KEYS[WHITE_KEYS.length - 1]).toBe(96);
    expect(noteName(60)).toBe('C4');
    expect(noteName(61)).toBe('C♯4');
    expect(isBlack(61)).toBe(true);
    expect(isBlack(60)).toBe(false);
    expect(staffStep(60)).toBe(28);
  });
});

describe('midiFile', () => {
  it('parses bundled Moonlight Sonata and applies retiming', () => {
    const buf = readFileSync(resolve(process.cwd(), 'public/songs/moonlight_sonata_1.mid'));
    const parsed = parseMidi(new Uint8Array(buf));
    expect(parsed.notes.length).toBeGreaterThan(500);
    expect(parsed.duration).toBeGreaterThan(60);
    const retimed = retimeSong(parsed, [{ from: 0, speed: 0.87 }]);
    expect(retimed.duration).toBeCloseTo(parsed.duration / 0.87, 1);
  });

  it('parses lyrics from Happy Birthday MIDI', () => {
    const buf = readFileSync(resolve(process.cwd(), 'public/songs/happy_birthday.mid'));
    const parsed = parseMidi(new Uint8Array(buf));
    const lyrics = parsed.notes.filter((n) => n.lyric !== null).map((n) => n.lyric);
    expect(lyrics.length).toBeGreaterThan(10);
  });
});

describe('sampleBank', () => {
  const slot = (root: number, layer: number, ready: boolean): SlotInfo => ({ root, layer, ready });

  it('picks the quietest level recorded for the touch, nearest in pitch', () => {
    const slots = [slot(60, 0.5, true), slot(63, 0.5, true), slot(60, 1, true), slot(63, 1, true)];
    expect(chooseSlot(slots, 61, 0.4, false).playable).toBe(slots[0]);
    expect(chooseSlot(slots, 62, 0.4, false).playable).toBe(slots[1]);
    expect(chooseSlot(slots, 61, 0.7, false).playable).toBe(slots[2]);
    // Harder than any level recorded: the loudest.
    expect(chooseSlot([slot(60, 0.5, true)], 60, 0.9, false).playable?.layer).toBe(0.5);
    // A repeated strike takes the second-closest recording.
    expect(chooseSlot(slots, 61, 0.4, true).playable).toBe(slots[1]);
  });

  it('plays the same note at a neighbouring level while the ideal one loads', () => {
    const slots = [slot(60, 0.5, true), slot(63, 0.5, true), slot(60, 0.65, false), slot(72, 0.65, true)];
    const choice = chooseSlot(slots, 60, 0.6, false);
    expect(choice.ideal).toBe(slots[2]);
    expect(choice.playable).toBe(slots[0]);
    expect(chooseSlot([slot(60, 1, false)], 60, 1, false).playable).toBeNull();
    // A recording an octave away is not shifted to stand in.
    expect(chooseSlot([slot(60, 1, false), slot(72, 1, true)], 60, 1, false).playable).toBeNull();
  });

  it('lists a grand piano whose every file exists', () => {
    const samples = resolve(process.cwd(), 'public/samples');
    const manifest = JSON.parse(readFileSync(resolve(samples, 'manifest.json'), 'utf8')) as {
      instruments: Record<string, Array<{ file: string; layer: number; core?: boolean }>>;
      releases: Record<string, { gainDb: number; files: Array<{ file: string; key: number }> }>;
    };
    const grand = manifest.instruments['grand'];
    expect(new Set(grand.map((e) => e.layer)).size).toBe(8);
    expect(grand.length).toBe(240);
    expect(grand.filter((e) => e.core === true).length).toBe(90);
    const releases = manifest.releases['grand'];
    expect(releases.files.length).toBe(88);
    expect(releases.gainDb).toBeLessThan(-30);
    for (const entry of [...grand, ...releases.files]) {
      expect(existsSync(resolve(samples, entry.file)), entry.file).toBe(true);
    }
  });
});

describe('audioEngine', () => {
  it('lets a released note fall quickly at first and then tail off', () => {
    expect(releaseCurve(0)).toBe(1);
    expect(releaseCurve(0.5)).toBe(0.25);
    expect(releaseCurve(1)).toBe(0);
    expect(releaseCurve(-1)).toBe(1);
    expect(releaseCurve(2)).toBe(0);
  });
});

describe('musicGenerator', () => {
  it('generates valid multi-part MIDI files for every style and mood', () => {
    for (const style of ALL_MUSIC_STYLES) {
      for (const mood of ALL_MUSIC_MOODS) {
        const piece = generateSongPiece(style, mood);
        expect(piece.title.length).toBeGreaterThan(5);
        const parsed = parseMidi(piece.midi);
        expect(parsed.notes.length).toBeGreaterThan(40);
        expect(parsed.parts.length).toBeGreaterThanOrEqual(2);
      }
    }
  });
});
