export type MusicStyle = 'ballad' | 'minuet' | 'synthPop' | 'lullaby' | 'march';

export const ALL_MUSIC_STYLES: readonly MusicStyle[] = [
  'ballad',
  'minuet',
  'synthPop',
  'lullaby',
  'march',
] as const;

export const MUSIC_STYLE_TITLES: Record<MusicStyle, string> = {
  ballad: 'Pop ballad',
  minuet: 'Minuet',
  synthPop: 'Synth-pop',
  lullaby: 'Lullaby',
  march: 'March',
};

export type MusicMood = 'happy' | 'calm' | 'sad' | 'dramatic';

export const ALL_MUSIC_MOODS: readonly MusicMood[] = [
  'happy',
  'calm',
  'sad',
  'dramatic',
] as const;

export const MUSIC_MOOD_TITLES: Record<MusicMood, string> = {
  happy: 'Happy',
  calm: 'Calm',
  sad: 'Sad',
  dramatic: 'Dramatic',
};

export interface GeneratedPiece {
  readonly title: string;
  readonly midi: Uint8Array;
}

interface GeneratedNote {
  readonly start: number;
  readonly length: number;
  readonly midi: number;
  readonly velocity: number;
}

interface GeneratedPart {
  readonly name: string;
  readonly program: number;
  notes: GeneratedNote[];
}

interface Motif {
  readonly rhythm: readonly number[];
  readonly deltas: readonly number[];
}

interface Tone {
  readonly offset: number;
  readonly length: number;
  readonly step: number;
}

const HOME_SECTIONS: readonly (readonly number[])[] = [
  [0, 5, 3, 4, 0, 5, 4, 0],
  [0, 3, 0, 4, 0, 3, 4, 0],
  [0, 0, 3, 4, 5, 3, 4, 0],
];

const MIDDLE_SECTIONS: readonly (readonly number[])[] = [
  [3, 3, 0, 0, 3, 3, 4, 4],
  [5, 5, 3, 3, 3, 3, 4, 4],
  [3, 4, 5, 5, 3, 3, 4, 4],
];

const RHYTHMS_IN_FOUR: readonly (readonly number[])[] = [
  [1, 1, 1, 1],
  [1.5, 0.5, 1, 1],
  [1, 0.5, 0.5, 2],
  [0.5, 0.5, 1, 1, 1],
  [2, 1, 1],
  [1, 1, 2],
  [0.5, 0.5, 0.5, 0.5, 1, 1],
];

const RHYTHMS_IN_THREE: readonly (readonly number[])[] = [
  [1, 1, 1],
  [2, 1],
  [1, 0.5, 0.5, 1],
  [1.5, 0.5, 1],
  [0.5, 0.5, 1, 1],
];

const KEYS: ReadonlyArray<{ readonly pitch: number; readonly name: string }> = [
  { pitch: 0, name: 'C' },
  { pitch: 2, name: 'D' },
  { pitch: 3, name: 'E flat' },
  { pitch: 5, name: 'F' },
  { pitch: 7, name: 'G' },
  { pitch: 9, name: 'A' },
  { pitch: 10, name: 'B flat' },
];

function pick<T>(items: readonly T[]): T {
  return items[Math.floor(Math.random() * items.length)];
}

function bigEndian(value: number, count: number): number[] {
  const out: number[] = [];
  for (let i = count - 1; i >= 0; i--) {
    out.push((value >> (i * 8)) & 0xff);
  }
  return out;
}

function variableLength(value: number): number[] {
  const bytes = [value & 0x7f];
  let rest = value >> 7;
  while (rest > 0) {
    bytes.unshift((rest & 0x7f) | 0x80);
    rest >>= 7;
  }
  return bytes;
}

const textEncoder = new TextEncoder();

function chunk(tag: string, body: number[]): number[] {
  const tagBytes = Array.from(textEncoder.encode(tag));
  return [...tagBytes, ...bigEndian(body.length, 4), ...body];
}

function buildTrack(events: Array<{ tick: number; order: number; bytes: number[] }>): number[] {
  events.sort((a, b) => (a.tick !== b.tick ? a.tick - b.tick : a.order - b.order));
  const body: number[] = [];
  let last = 0;
  for (const ev of events) {
    body.push(...variableLength(ev.tick - last), ...ev.bytes);
    last = ev.tick;
  }
  body.push(0x00, 0xff, 0x2f, 0x00);
  return chunk('MTrk', body);
}

function encodeMidiFile(parts: GeneratedPart[], tempo: number, beats: number): Uint8Array {
  const division = 480;
  const file: number[] = [
    ...chunk('MThd', [
      ...bigEndian(1, 2),
      ...bigEndian(parts.length + 1, 2),
      ...bigEndian(division, 2),
    ]),
  ];

  const microseconds = Math.round(60_000_000 / tempo);
  file.push(
    ...buildTrack([
      { tick: 0, order: 1, bytes: [0xff, 0x51, 0x03, ...bigEndian(microseconds, 3)] },
      { tick: 0, order: 1, bytes: [0xff, 0x58, 0x04, beats, 2, 24, 8] },
    ]),
  );

  parts.forEach((part, index) => {
    const channel = (index < 9 ? index : index + 1) & 0x0f;
    const nameBytes = Array.from(textEncoder.encode(part.name).subarray(0, 100));
    const events: Array<{ tick: number; order: number; bytes: number[] }> = [
      { tick: 0, order: 1, bytes: [0xff, 0x03, ...variableLength(nameBytes.length), ...nameBytes] },
      { tick: 0, order: 1, bytes: [0xc0 | channel, part.program] },
    ];
    for (const note of part.notes) {
      const on = Math.round(note.start * division);
      const off = Math.max(on + 1, Math.round((note.start + note.length) * division));
      const pitch = Math.min(127, Math.max(0, note.midi));
      const vel = Math.min(127, Math.max(1, note.velocity));
      events.push({ tick: on, order: 1, bytes: [0x90 | channel, pitch, vel] });
      events.push({ tick: off, order: 0, bytes: [0x80 | channel, pitch, 0] });
    }
    file.push(...buildTrack(events));
  });

  return new Uint8Array(file);
}

export function generateSongPiece(style: MusicStyle, mood: MusicMood): GeneratedPiece {
  const minor = mood === 'sad' || mood === 'dramatic';
  const scale = minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11];
  const key = pick(KEYS);
  const tonic = key.pitch >= 7 ? 48 + key.pitch : 60 + key.pitch;
  const low = 0;
  const high = 9;

  let beats: number;
  let base: number;
  switch (style) {
    case 'ballad':
      beats = 4;
      base = 76;
      break;
    case 'minuet':
      beats = 3;
      base = 108;
      break;
    case 'synthPop':
      beats = 4;
      base = 120;
      break;
    case 'lullaby':
      beats = 3;
      base = 84;
      break;
    case 'march':
      beats = 4;
      base = 112;
      break;
  }

  const pace =
    mood === 'happy' ? 1.08 : mood === 'calm' ? 0.92 : mood === 'sad' ? 0.86 : 1.1;
  const tempo = Math.round(base * pace);
  const title = `${MUSIC_MOOD_TITLES[mood]} ${MUSIC_STYLE_TITLES[style].toLowerCase()} in ${key.name} ${minor ? 'minor' : 'major'}`;

  const pitchOf = (step: number, chord: number, baseMidi: number): number => {
    const oct = Math.floor(step / 7);
    const degree = step - oct * 7;
    let semitones = scale[degree];
    if (minor && chord === 4 && degree === 6) semitones += 1;
    return baseMidi + 12 * oct + semitones;
  };

  const isChordTone = (step: number, chord: number): boolean => {
    const rel = (((step - chord) % 7) + 7) % 7;
    return rel === 0 || rel === 2 || rel === 4;
  };

  const nearestChordTone = (step: number, chord: number): number => {
    for (let distance = 0; distance <= 4; distance++) {
      for (const candidate of [step + distance, step - distance]) {
        if (candidate >= low && candidate <= high && isChordTone(candidate, chord)) {
          return candidate;
        }
      }
    }
    return Math.min(high, Math.max(low, step));
  };

  const makeMotif = (): Motif => {
    const rhythm = pick(beats === 3 ? RHYTHMS_IN_THREE : RHYTHMS_IN_FOUR);
    const deltas: number[] = [];
    for (let i = 1; i < rhythm.length; i++) {
      deltas.push(pick([-2, -1, -1, 1, 1, 2, 0]));
    }
    return { rhythm, deltas };
  };

  const makeBar = (motif: Motif, chord: number, previous: number): Tone[] => {
    let step = nearestChordTone(previous, chord);
    let offset = 0;
    const tones: Tone[] = [];
    for (let i = 0; i < motif.rhythm.length; i++) {
      const length = motif.rhythm[i];
      if (i > 0) {
        let next = step + motif.deltas[i - 1];
        if (next > high || next < low) next = step - motif.deltas[i - 1];
        step = Math.min(high, Math.max(low, next));
      }
      tones.push({ offset, length, step });
      offset += length;
    }
    return tones;
  };

  const makeCadence = (chord: number, previous: number, home: boolean): Tone[] => {
    const target = home ? (previous >= 4 ? 7 : 0) : nearestChordTone(previous, chord);
    const approach = Math.min(high, Math.max(low, target + (previous > target ? 1 : -1)));
    return [
      { offset: 0, length: 1, step: approach },
      { offset: 1, length: beats - 1.5, step: target },
    ];
  };

  const makeSection = (
    chords: readonly number[],
    motif: Motif,
    start: number,
    endsAtHome: boolean,
  ): Tone[][] => {
    const upsideDown: Motif = {
      rhythm: motif.rhythm,
      deltas: motif.deltas.map((d) => -d),
    };
    const bars: Tone[][] = [];
    for (let half = 0; half < 2; half++) {
      let previous = start;
      for (let i = 0; i < 3; i++) {
        const tones = makeBar(i === 2 ? upsideDown : motif, chords[half * 4 + i], previous);
        bars.push(tones);
        previous = tones[tones.length - 1]?.step ?? previous;
      }
      bars.push(makeCadence(chords[half * 4 + 3], previous, half === 1 && endsAtHome));
    }
    return bars;
  };

  const home = pick(HOME_SECTIONS);
  const middle = pick(MIDDLE_SECTIONS);
  const chords = [...home, ...home, ...middle, ...home];

  const tune = makeMotif();
  let contrast = makeMotif();
  for (let i = 0; i < 4; i++) {
    if (
      contrast.rhythm.length === tune.rhythm.length &&
      contrast.rhythm.every((v, idx) => v === tune.rhythm[idx])
    ) {
      contrast = makeMotif();
    }
  }

  const a = makeSection(home, tune, pick([0, 2, 4]), true);
  const b = makeSection(middle, contrast, pick([4, 5, 7]), false);
  const bars: Tone[][] = [...a, ...a, ...b, ...a];
  const lastBar = bars.length - 1;
  bars[lastBar] = [{ offset: 0, length: beats, step: bars[lastBar][bars[lastBar].length - 1]?.step ?? 0 }];

  const loudness = mood === 'happy' ? 96 : mood === 'calm' ? 84 : mood === 'sad' ? 80 : 104;

  let melody: GeneratedPart;
  let harmony: GeneratedPart;
  let bass: GeneratedPart | null = null;
  let pad: GeneratedPart | null = null;

  switch (style) {
    case 'ballad':
      melody = { name: 'Flute', program: 73, notes: [] };
      harmony = { name: 'Piano', program: 0, notes: [] };
      bass = { name: 'Cellos', program: 42, notes: [] };
      pad = { name: 'Strings', program: 48, notes: [] };
      break;
    case 'minuet':
      melody = { name: 'Oboe', program: 68, notes: [] };
      harmony = { name: 'Harpsichord', program: 6, notes: [] };
      bass = { name: 'Cellos', program: 42, notes: [] };
      break;
    case 'synthPop':
      melody = { name: 'Synth lead', program: 80, notes: [] };
      harmony = { name: 'Electric piano', program: 4, notes: [] };
      bass = { name: 'Synth bass', program: 62, notes: [] };
      pad = { name: 'Synth pad', program: 88, notes: [] };
      break;
    case 'lullaby':
      melody = { name: 'Clarinet', program: 71, notes: [] };
      harmony = { name: 'Harp', program: 46, notes: [] };
      break;
    case 'march':
      melody = { name: 'Trumpet', program: 56, notes: [] };
      harmony = { name: 'Horn', program: 60, notes: [] };
      bass = { name: 'Tuba', program: 58, notes: [] };
      break;
  }

  for (let index = 0; index < bars.length; index++) {
    const tones = bars[index];
    const chord = chords[index];
    const barStart = index * beats;

    for (const tone of tones) {
      melody.notes.push({
        start: barStart + tone.offset,
        length: tone.length * 0.92,
        midi: pitchOf(tone.step, chord, tonic),
        velocity: loudness + (tone.offset === 0 ? 8 : 0),
      });
    }

    const middleTonic = tonic - 12;
    const root = pitchOf(chord, chord, middleTonic);
    const third = pitchOf(chord + 2, chord, middleTonic);
    const fifth = pitchOf(chord + 4, chord, middleTonic);
    let lowNote = pitchOf(chord, chord, tonic - 24);
    if (lowNote > tonic - 17) lowNote -= 12;
    const soft = loudness - 34;

    const add = (part: GeneratedPart, beat: number, length: number, midi: number, velocity: number): void => {
      part.notes.push({ start: barStart + beat, length, midi, velocity });
    };

    if (index === lastBar) {
      for (const n of [root, third, fifth]) add(harmony, 0, beats, n, soft);
      if (bass) add(bass, 0, beats, lowNote, soft + 12);
      continue;
    }

    switch (style) {
      case 'ballad': {
        const pattern = [root, fifth, third + 12, fifth];
        for (let eighth = 0; eighth < 8; eighth++) {
          add(harmony, eighth * 0.5, 0.6, pattern[eighth % 4], soft);
        }
        if (bass) add(bass, 0, beats * 0.97, lowNote, soft + 10);
        if (pad) {
          add(pad, 0, beats * 0.97, third, soft - 12);
          add(pad, 0, beats * 0.97, fifth, soft - 12);
        }
        break;
      }
      case 'minuet':
        if (bass) add(bass, 0, beats * 0.93, lowNote, soft + 12);
        for (const beat of [1, 2]) {
          add(harmony, beat, 0.8, third, soft + 6);
          add(harmony, beat, 0.8, fifth, soft + 6);
        }
        break;
      case 'synthPop': {
        const jumps = [0, 0, 12, 0, 0, 0, 12, 0];
        const ripple = [root + 12, third + 12, fifth + 12, third + 12];
        for (let eighth = 0; eighth < 8; eighth++) {
          if (bass) add(bass, eighth * 0.5, 0.4, lowNote + jumps[eighth], soft + 22);
          add(harmony, eighth * 0.5, 0.45, ripple[eighth % 4], soft);
        }
        if (pad) {
          for (const n of [root, third, fifth]) add(pad, 0, beats * 0.97, n, soft - 10);
        }
        break;
      }
      case 'lullaby': {
        const figure = [lowNote + 12, fifth, root + 12, third + 12, fifth + 12, third + 12];
        for (let eighth = 0; eighth < 6; eighth++) {
          add(harmony, eighth * 0.5, 1.2, figure[eighth], soft + 4);
        }
        break;
      }
      case 'march':
        if (bass) {
          add(bass, 0, 0.8, lowNote, soft + 20);
          const secondBass =
            lowNote + (fifth - root) - 12 >= tonic - 31
              ? lowNote + (fifth - root) - 12
              : lowNote + (fifth - root);
          add(bass, 2, 0.8, secondBass, soft + 16);
        }
        for (const beat of [1, 3]) {
          add(harmony, beat, 0.5, third, soft + 8);
          add(harmony, beat, 0.5, fifth, soft + 8);
        }
        break;
    }
  }

  const parts = [melody, harmony, bass, pad].filter(
    (p): p is GeneratedPart => p !== null && p.notes.length > 0,
  );
  return { title, midi: encodeMidiFile(parts, tempo, beats) };
}
