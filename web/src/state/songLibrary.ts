import { parseMidi } from '../audio/midiFile.ts';
import { type MusicMood, type MusicStyle, generateSongPiece } from '../audio/musicGenerator.ts';
import { type ParsedSong, type Song, type SongSection, retimeSong } from '../audio/song.ts';
import { deleteStoredSong, loadStoredSongs, saveStoredSong } from './storage.ts';

const SONGS_URL = `${import.meta.env.BASE_URL}songs/`;

/** An entry of songs.json. */
interface BundledSong {
  readonly file: string;
  readonly title: string;
  readonly detail: string;
  readonly sections?: readonly SongSection[];
  readonly tempo?: number;
  readonly instruments?: Record<string, string>;
}

function titleFromFilename(filename: string): string {
  return filename
    .replace(/\.[^.]+$/, '')
    .replace(/_/g, ' ')
    .trim();
}

async function fetchBundledSongs(): Promise<Song[]> {
  try {
    const response = await fetch(`${SONGS_URL}songs.json`);
    if (!response.ok) return [];
    const entries = (await response.json()) as BundledSong[];
    return entries.map(({ sections = [], instruments = {}, ...entry }) => ({
      ...entry,
      id: `bundled:${entry.file}`,
      url: SONGS_URL + entry.file,
      isImported: false,
      sections,
      instruments,
    }));
  } catch {
    // Imported songs still work without the included ones.
    return [];
  }
}

/** The included songs, and the ones imported or written in this browser. */
export class SongLibrary {
  private bundled: readonly Song[] = [];
  private stored: readonly Song[] = [];
  private storedData = new Map<string, ArrayBuffer>();

  /** Every song: the included ones first, then the person's own by title. */
  songs: readonly Song[] = [];

  find(id: string | null): Song | undefined {
    return this.songs.find((s) => s.id === id);
  }

  async load(): Promise<void> {
    this.bundled = await fetchBundledSongs();
    await this.reloadStored();
  }

  /** Reads a song's file. Throws if it is missing or is not a playable MIDI file. */
  async read(song: Song): Promise<ParsedSong> {
    const data = song.url ? await this.download(song.url) : this.storedData.get(song.id);
    if (!data) throw new Error(`No data for ${song.id}`);
    return retimeSong(parseMidi(data), song.sections);
  }

  /** Adds a MIDI file. Throws, adding nothing, if it cannot be played. */
  async importFile(file: File): Promise<Song | undefined> {
    const data = await file.arrayBuffer();
    parseMidi(data);
    return this.store(titleFromFilename(file.name), file.name, data);
  }

  /** Writes a new song and adds it. */
  async write(style: MusicStyle, mood: MusicMood): Promise<Song | undefined> {
    const piece = generateSongPiece(style, mood);
    const taken = new Set(this.stored.map((s) => s.title));
    let title = piece.title;
    for (let copy = 2; taken.has(title); copy++) title = `${piece.title} ${copy}`;
    return this.store(title, `${title}.mid`, new Uint8Array(piece.midi).buffer);
  }

  async remove(song: Song): Promise<void> {
    await deleteStoredSong(song.id);
    await this.reloadStored();
  }

  private async download(url: string): Promise<ArrayBuffer> {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return response.arrayBuffer();
  }

  private async store(title: string, file: string, data: ArrayBuffer): Promise<Song | undefined> {
    const id = `user:${Date.now()}:${file}`;
    await saveStoredSong({ id, file, title, detail: 'Your song', data });
    await this.reloadStored();
    return this.find(id);
  }

  private async reloadStored(): Promise<void> {
    const stored = await loadStoredSongs();
    this.storedData = new Map(stored.map((s) => [s.id, s.data]));
    this.stored = stored
      .map(({ id, file, title, detail }) => ({
        id,
        file,
        title,
        detail,
        isImported: true,
        sections: [],
        instruments: {},
      }))
      .sort((a, b) => a.title.localeCompare(b.title));
    this.songs = [...this.bundled, ...this.stored];
  }
}
