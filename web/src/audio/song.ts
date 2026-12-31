export interface SongSection {
  readonly from: number;
  readonly speed: number;
}

export interface Song {
  readonly id: string;
  readonly file: string;
  readonly title: string;
  readonly detail: string;
  /** URL for bundled songs, or undefined for user-imported/generated songs stored in IndexedDB. */
  readonly url?: string;
  readonly isImported: boolean;
  readonly sections: readonly SongSection[];
  readonly tempo?: number;
  readonly instruments: Record<string, string>;
}

export interface TempoMark {
  readonly time: number;
  readonly qpm: number;
}

export interface SongNote {
  lyric: string | null;
  readonly midi: number;
  readonly start: number;
  readonly duration: number;
  readonly velocity: number;
  readonly part: number;
  glideFrom: number | null;
}

export interface SongPart {
  readonly name: string;
  readonly program: number | null;
}

export interface ParsedSong {
  readonly notes: readonly SongNote[];
  readonly duration: number;
  readonly beat: number;
  readonly tempos: readonly TempoMark[];
  readonly parts: readonly SongPart[];
}

export interface SongOutlineMark {
  readonly start: number;
  readonly end: number;
  readonly midi: number;
}

export interface SongOutline {
  readonly marks: readonly SongOutlineMark[];
  readonly lowest: number;
  readonly highest: number;
  readonly duration: number;
}

export function buildSongOutline(song: ParsedSong): SongOutline {
  const length = Math.max(0.001, song.duration);
  let lowest = 127;
  let highest = 0;
  const marks: SongOutlineMark[] = [];
  for (const n of song.notes) {
    if (n.midi < lowest) lowest = n.midi;
    if (n.midi > highest) highest = n.midi;
    marks.push({
      start: n.start / length,
      end: (n.start + n.duration) / length,
      midi: n.midi,
    });
  }
  if (marks.length === 0) {
    lowest = 60;
    highest = 72;
  }
  return { marks, lowest, highest, duration: song.duration };
}

export function tempoAt(song: ParsedSong, time: number): number {
  for (let i = song.tempos.length - 1; i >= 0; i--) {
    if (song.tempos[i].time <= time) return song.tempos[i].qpm;
  }
  return song.tempos[0]?.qpm ?? 120;
}

export function retimeSong(song: ParsedSong, rawSections: readonly SongSection[]): ParsedSong {
  const sections = rawSections
    .filter((s) => s.speed > 0)
    .slice()
    .sort((a, b) => a.from - b.from);
  if (sections.length === 0) return song;
  const opening = sections[0];

  const speedAt = (time: number): number => {
    for (let i = sections.length - 1; i >= 0; i--) {
      if (sections[i].from <= time) return sections[i].speed;
    }
    return opening.speed;
  };

  const warp = (time: number): number => {
    let result = 0;
    let cursor = 0;
    let current = opening.speed;
    for (const section of sections) {
      if (section.from <= 0) continue;
      if (section.from >= time) break;
      result += (section.from - cursor) / current;
      cursor = section.from;
      current = section.speed;
    }
    return result + (time - cursor) / current;
  };

  const newNotes: SongNote[] = song.notes.map((note) => {
    const start = warp(note.start);
    return {
      lyric: note.lyric,
      midi: note.midi,
      start,
      duration: Math.max(0.05, warp(note.start + note.duration) - start),
      velocity: note.velocity,
      part: note.part,
      glideFrom: note.glideFrom,
    };
  });

  const moments = new Set<number>([0]);
  for (const t of song.tempos) moments.add(t.time);
  for (const s of sections) moments.add(Math.max(0, s.from));
  const sortedMoments = Array.from(moments).sort((a, b) => a - b);
  const newTempos: TempoMark[] = sortedMoments.map((m) => ({
    time: warp(m),
    qpm: tempoAt(song, m) * speedAt(m),
  }));

  return {
    notes: newNotes,
    duration: warp(song.duration),
    beat: song.beat / speedAt(0),
    tempos: newTempos,
    parts: song.parts,
  };
}
