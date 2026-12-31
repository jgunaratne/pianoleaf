import type { ParsedSong, SongNote, SongPart, TempoMark } from './song.ts';

export class MidiParseError extends Error {
  readonly code: 'notMIDI' | 'unsupportedTiming' | 'noNotes';
  constructor(code: 'notMIDI' | 'unsupportedTiming' | 'noNotes') {
    super(code);
    this.code = code;
  }
}

const enum EventKind {
  NoteOff = 0,
  Pedal = 1,
  Tempo = 2,
  Program = 3,
  Name = 4,
  NoteOn = 5,
  Lyric = 6,
}

interface MidiEvent {
  tick: number;
  kind: EventKind;
  channel: number;
  value: number;
  velocity: number;
  order: number;
  track: number;
}

interface OpenNote {
  start: number;
  midi: number;
  velocity: number;
  part: number;
}

class ByteReader {
  position = 0;
  readonly bytes: Uint8Array;
  constructor(bytes: Uint8Array) {
    this.bytes = bytes;
  }

  byte(): number | null {
    if (this.position >= this.bytes.length) return null;
    return this.bytes[this.position++];
  }

  integer(count: number): number | null {
    if (count < 0 || this.position + count > this.bytes.length) return null;
    let value = 0;
    for (let i = 0; i < count; i++) {
      value = value * 256 + this.bytes[this.position++];
    }
    return value;
  }

  tag(): string | null {
    if (this.position + 4 > this.bytes.length) return null;
    const slice = this.bytes.subarray(this.position, this.position + 4);
    this.position += 4;
    return String.fromCharCode(slice[0], slice[1], slice[2], slice[3]);
  }

  variableLength(): number | null {
    let value = 0;
    for (let i = 0; i < 4; i++) {
      const next = this.byte();
      if (next === null) return null;
      value = (value << 7) | (next & 0x7f);
      if ((next & 0x80) === 0) return value;
    }
    return value;
  }

  skip(count: number): boolean {
    if (count < 0 || this.position + count > this.bytes.length) return false;
    this.position += count;
    return true;
  }
}

const textDecoder = new TextDecoder('utf-8', { fatal: false });

function readTrack(
  reader: ByteReader,
  end: number,
  events: MidiEvent[],
  texts: string[],
  track: number,
): void {
  let tick = 0;
  let status = 0;
  const add = (kind: EventKind, value: number, channel = 0, velocity = 0): void => {
    events.push({ tick, kind, channel, value, velocity, order: events.length, track });
  };
  while (reader.position < end) {
    const delta = reader.variableLength();
    const first = reader.byte();
    if (delta === null || first === null) return;
    tick += delta;

    if (first === 0xff) {
      const type = reader.byte();
      const length = reader.variableLength();
      if (type === null || length === null || reader.position + length > end) return;
      if (type === 0x2f) return;
      const dataStart = reader.position;
      if (type === 0x51 && length === 3) {
        const tempo = reader.integer(3);
        if (tempo !== null && tempo > 0) {
          add(EventKind.Tempo, tempo);
        }
      } else if (type === 0x03 && length > 0) {
        const str = textDecoder.decode(reader.bytes.subarray(dataStart, dataStart + length));
        texts.push(str);
        add(EventKind.Name, texts.length - 1);
      } else if (type === 0x05 && length > 0) {
        const str = textDecoder.decode(reader.bytes.subarray(dataStart, dataStart + length));
        texts.push(str);
        add(EventKind.Lyric, texts.length - 1);
      }
      reader.position = dataStart + length;
      continue;
    }

    if (first === 0xf0 || first === 0xf7) {
      const length = reader.variableLength();
      if (length === null || !reader.skip(length)) return;
      continue;
    }

    let data1: number;
    if ((first & 0x80) !== 0) {
      status = first;
      const next = reader.byte();
      if (next === null) return;
      data1 = next;
    } else {
      data1 = first;
    }
    if ((status & 0x80) === 0) return;

    const type = status & 0xf0;
    const channel = status & 0x0f;
    let data2 = 0;
    if (type !== 0xc0 && type !== 0xd0) {
      const next = reader.byte();
      if (next === null) return;
      data2 = next;
    }
    // Channel 10 (index 9) is percussion, not pitched notes.
    if (channel === 9) continue;

    if (type === 0x90 && data2 > 0) {
      add(EventKind.NoteOn, data1, channel, data2);
    } else if (type === 0x80 || type === 0x90) {
      add(EventKind.NoteOff, data1, channel);
    } else if (type === 0xb0 && data1 === 64) {
      add(EventKind.Pedal, data2 >= 64 ? 1 : 0, channel);
    } else if (type === 0xc0) {
      add(EventKind.Program, data1, channel);
    }
  }
}

/** What reading a file's events in order gives, before any musical shaping. */
interface Score {
  readonly notes: SongNote[];
  readonly tempos: TempoMark[];
  /** Seconds per beat at the start. */
  readonly beat: number;
  readonly parts: SongPart[];
  /** Parts the file names as a soloist's. */
  readonly soloParts: ReadonlySet<number>;
  readonly sung: ReadonlyArray<SungWord>;
}

interface SungWord {
  readonly time: number;
  readonly text: string;
}

/** Two notes starting this close together, in seconds, are one chord. */
const CHORD_WINDOW = 0.03;

/** Reads a standard MIDI file. Throws `MidiParseError` if it cannot be played. */
export function parseMidi(data: ArrayBuffer | Uint8Array): ParsedSong {
  const reader = new ByteReader(data instanceof Uint8Array ? data : new Uint8Array(data));
  const { trackCount, division } = readHeader(reader);
  const { events, texts } = readEvents(reader, trackCount);
  const score = collectScore(events, texts, division);
  if (score.notes.length === 0) throw new MidiParseError('noNotes');

  const { tempos, beat, parts } = score;
  const notes = shapePhrasing(score).sort((a, b) => a.start - b.start);
  assignLyrics(notes, score.sung);
  markGlides(notes);
  const duration = notes.reduce((end, n) => Math.max(end, n.start + n.duration), 0);
  return { notes, duration, beat, tempos, parts };
}

function readHeader(reader: ByteReader): { trackCount: number; division: number } {
  const headerTag = reader.tag();
  const headerLength = reader.integer(4);
  const format = reader.integer(2);
  const trackCount = reader.integer(2);
  const division = reader.integer(2);
  if (
    headerTag !== 'MThd' ||
    headerLength === null ||
    headerLength < 6 ||
    format === null ||
    trackCount === null ||
    division === null ||
    !reader.skip(headerLength - 6)
  ) {
    throw new MidiParseError('notMIDI');
  }
  if ((division & 0x8000) !== 0 || division <= 0) {
    throw new MidiParseError('unsupportedTiming');
  }
  return { trackCount, division };
}

/** Every event of every track, in the order they happen. */
function readEvents(
  reader: ByteReader,
  trackCount: number,
): { events: MidiEvent[]; texts: string[] } {
  const events: MidiEvent[] = [];
  const texts: string[] = [];
  for (let track = 0; track < trackCount; track++) {
    const tag = reader.tag();
    const length = reader.integer(4);
    if (tag === null || length === null || reader.position + length > reader.bytes.length) break;
    const end = reader.position + length;
    if (tag === 'MTrk') {
      readTrack(reader, end, events, texts, track);
    }
    reader.position = end;
  }

  events.sort((a, b) => {
    if (a.tick !== b.tick) return a.tick - b.tick;
    if (a.kind !== b.kind) return a.kind - b.kind;
    return a.order - b.order;
  });
  return { events, texts };
}

/** Pairs note-ons with note-offs, holding notes for as long as the pedal is down. */
function collectScore(events: readonly MidiEvent[], texts: readonly string[], division: number): Score {
  let microsPerQuarter = 500_000;
  const tempos: TempoMark[] = [];
  let firstTempo: number | null = null;
  let lastTick = 0;
  let seconds = 0;
  const held = new Map<number, OpenNote>();
  const sustained = new Map<number, OpenNote[]>();
  const pedalDown = new Set<number>();
  const notes: SongNote[] = [];
  const sung: SungWord[] = [];
  const partIndex = new Map<number, number>();
  const partTracks: number[] = [];
  const partPrograms: Array<number | null> = [];
  const programs = new Map<number, number>();
  const trackNames = new Map<number, string>();

  const close = (note: OpenNote, at: number): void => {
    notes.push({
      lyric: null,
      midi: note.midi,
      start: note.start,
      duration: Math.max(0.05, at - note.start),
      velocity: note.velocity / 127,
      part: note.part,
      glideFrom: null,
    });
  };

  for (const event of events) {
    seconds += ((event.tick - lastTick) * microsPerQuarter) / 1_000_000 / division;
    lastTick = event.tick;
    const key = event.channel * 128 + event.value;

    switch (event.kind) {
      case EventKind.Program:
        programs.set(event.channel, event.value);
        break;
      case EventKind.Name:
        if (!trackNames.has(event.track)) {
          trackNames.set(event.track, texts[event.value]);
        }
        break;
      case EventKind.Lyric:
        sung.push({ time: seconds, text: texts[event.value] });
        break;
      case EventKind.Tempo:
        microsPerQuarter = event.value;
        if (firstTempo === null) firstTempo = microsPerQuarter;
        tempos.push({ time: seconds, qpm: 60_000_000 / microsPerQuarter });
        break;
      case EventKind.NoteOn: {
        const earlier = held.get(key);
        if (earlier) {
          held.delete(key);
          close(earlier, seconds);
        }
        const susList = sustained.get(event.channel);
        if (susList) {
          const idx = susList.findIndex((n) => n.midi === event.value);
          if (idx !== -1) {
            close(susList[idx], seconds);
            susList.splice(idx, 1);
          }
        }
        const partKey = event.track * 16 + event.channel;
        let part = partIndex.get(partKey);
        if (part === undefined) {
          part = partTracks.length;
          partIndex.set(partKey, part);
          partTracks.push(event.track);
          partPrograms.push(programs.get(event.channel) ?? null);
        }
        held.set(key, {
          start: seconds,
          midi: event.value,
          velocity: event.velocity,
          part,
        });
        break;
      }
      case EventKind.NoteOff: {
        const note = held.get(key);
        if (!note) break;
        held.delete(key);
        if (pedalDown.has(event.channel)) {
          const list = sustained.get(event.channel) ?? [];
          list.push(note);
          sustained.set(event.channel, list);
        } else {
          close(note, seconds);
        }
        break;
      }
      case EventKind.Pedal:
        if (event.value === 1) {
          pedalDown.add(event.channel);
        } else {
          pedalDown.delete(event.channel);
          const list = sustained.get(event.channel);
          if (list) {
            for (const n of list) close(n, seconds);
            sustained.set(event.channel, []);
          }
        }
        break;
    }
  }

  for (const n of held.values()) close(n, seconds);
  for (const list of sustained.values()) {
    for (const n of list) close(n, seconds);
  }

  if ((tempos[0]?.time ?? 1) > 0) {
    tempos.unshift({ time: 0, qpm: 120 });
  }

  const parts: SongPart[] = partTracks.map((track, idx) => {
    const raw = (trackNames.get(track) ?? '').replace(/^[:\s]+|[:\s]+$/g, '');
    const unnamed = raw.length === 0 || raw.startsWith('\\');
    const name = unnamed ? `Part ${idx + 1}` : raw.charAt(0).toUpperCase() + raw.slice(1);
    return { name, program: partPrograms[idx] };
  });

  const soloParts = new Set(
    partTracks.flatMap((track, i) =>
      (trackNames.get(track) ?? '').toLowerCase().includes('solo') ? [i] : [],
    ),
  );
  return { notes, tempos, beat: (firstTempo ?? 500_000) / 1_000_000, parts, soloParts, sung };
}

/**
 * Many typeset files give every note the same loudness. Those are shaped as a
 * player would: beats are leaned on, a line gets louder as it climbs, a soloist
 * stands out, and the piece swells in long phrases.
 */
function shapePhrasing({ notes, beat, soloParts }: Score): SongNote[] {
  if (notes.some((n) => n.velocity !== notes[0].velocity)) return notes;

  const pitchTotal = new Map<number, number>();
  const pitchCount = new Map<number, number>();
  for (const n of notes) {
    pitchTotal.set(n.part, (pitchTotal.get(n.part) ?? 0) + n.midi);
    pitchCount.set(n.part, (pitchCount.get(n.part) ?? 0) + 1);
  }
  return notes.map((note) => {
    const position = note.start / beat;
    const offBeat = Math.abs(position - Math.round(position));
    const average = (pitchTotal.get(note.part) ?? note.midi) / Math.max(1, pitchCount.get(note.part) ?? 1);
    let loudness = 0.58;
    if (soloParts.size > 0) loudness += soloParts.has(note.part) ? 0.1 : -0.04;
    if (offBeat < 0.06) loudness += 0.05;
    loudness += Math.min(0.08, Math.max(-0.08, (note.midi - average) / 24));
    loudness += 0.05 * Math.sin((2 * Math.PI * position) / 16);
    return {
      ...note,
      velocity: Math.min(0.95, Math.max(0.3, loudness)),
    };
  });
}

/** Puts each word on the highest note that starts with it. */
function assignLyrics(notes: readonly SongNote[], sung: readonly SungWord[]): void {
  for (const { time, text } of sung) {
    const word = text.trim();
    if (!word) continue;
    let melody: number | null = null;
    for (let i = 0; i < notes.length; i++) {
      if (Math.abs(notes[i].start - time) < CHORD_WINDOW) {
        if (melody !== null && notes[melody].midi >= notes[i].midi) continue;
        melody = i;
      }
    }
    if (melody !== null) notes[melody].lyric = word;
  }
}

/** Marks notes that follow straight on from another in their part, to be played legato. */
function markGlides(notes: readonly SongNote[]): void {
  const recent = new Map<number, number[]>();
  for (let i = 0; i < notes.length; i++) {
    const note = notes[i];
    const earlier = recent.get(note.part) ?? [];
    const nextRecent = earlier.concat(i);
    if (nextRecent.length > 12) nextRecent.splice(0, nextRecent.length - 12);
    recent.set(note.part, nextRecent);

    let isChord = earlier.some((idx) => Math.abs(notes[idx].start - note.start) < CHORD_WINDOW);
    if (!isChord) {
      const limit = Math.min(notes.length, i + 9);
      for (let j = i + 1; j < limit; j++) {
        if (notes[j].part === note.part && Math.abs(notes[j].start - note.start) < CHORD_WINDOW) {
          isChord = true;
          break;
        }
      }
    }
    if (isChord) continue;

    const ending = earlier.filter((idx) => Math.abs(notes[idx].start + notes[idx].duration - note.start) < 0.04);
    const through = earlier.some((idx) => notes[idx].start + notes[idx].duration > note.start + 0.04);
    if (ending.length !== 1 || through) continue;
    const prev = notes[ending[0]];
    const interval = Math.abs(prev.midi - note.midi);
    if (interval >= 1 && interval <= 7) {
      note.glideFrom = prev.midi;
    }
  }
}
