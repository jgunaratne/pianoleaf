import { AudioEngine } from '../audio/audioEngine.ts';
import type { InstrumentId, ReverbId } from '../audio/instruments.ts';
import { MidiParseError } from '../audio/midiFile.ts';
import type { MusicMood, MusicStyle } from '../audio/musicGenerator.ts';
import { type PlayedNote, WHITE_KEYS } from '../audio/musicTheory.ts';
import {
  type ParsedSong,
  type Song,
  type SongOutline,
  type SongPart,
  buildSongOutline,
  tempoAt,
} from '../audio/song.ts';
import {
  type PartInstruments,
  defaultPartInstruments,
  forgetPartInstruments,
  loadPartInstruments,
  savePartInstruments,
} from './partInstruments.ts';
import { SongLibrary } from './songLibrary.ts';

/** A song note that is sounding now. */
interface SoundingNote {
  readonly midi: number;
  readonly token: number | null;
  readonly end: number;
  readonly lightEnd: number;
  readonly staffId: number;
}

export interface PianoSnapshot {
  readonly instrument: InstrumentId;
  readonly soundSource: string;
  readonly reverb: ReverbId;
  readonly held: ReadonlySet<number>;
  readonly firstWhite: number;
  readonly visibleWhites: number;

  readonly songs: readonly Song[];
  readonly currentSongId: string | null;
  readonly songPlaying: boolean;
  readonly songKeys: ReadonlySet<number>;
  readonly songProgress: number;
  readonly songParts: readonly SongPart[];
  readonly partInstruments: PartInstruments;
  readonly songOutline: SongOutline | null;
  readonly songSpeed: number;
  readonly songTempo: number | null;

  readonly message: string | null;
}

/**
 * Seconds per beat for notes played by hand, which decides the note value the
 * staff writes for them: 100 beats a minute.
 */
const HAND_BEAT_SECONDS = 0.6;

/** The fewest pixels a white key can have before the keyboard starts zoomed in. */
const MIN_KEY_WIDTH = 27;
const MIDDLE_C_INDEX = WHITE_KEYS.indexOf(60);

/** How many white keys fit on a screen of `width` pixels, in the steps zooming uses. */
export function whitesForWidth(width: number): number {
  let count = WHITE_KEYS.length;
  while (count > 8 && width / count < MIN_KEY_WIDTH) count = Math.max(8, count - 7);
  return count;
}

function nowSeconds(): number {
  return performance.now() / 1000;
}

function sameKeys(a: ReadonlySet<number>, b: ReadonlySet<number>): boolean {
  if (a.size !== b.size) return false;
  for (const key of a) if (!b.has(key)) return false;
  return true;
}

/** Why a song could not be played, in words for the person. */
function describeFailure(name: string, error: unknown): string {
  return error instanceof MidiParseError && error.code === 'noNotes'
    ? `${name} has no notes to play.`
    : `${name} could not be read. It needs to be a standard MIDI file (.mid).`;
}

/** How often the song player looks for notes to start and stop, in milliseconds. */
const TICK_MS = 8;
/** How far ahead notes are handed to the audio clock, in seconds; a timer alone is uneven. */
const LOOKAHEAD = 0.06;
/** How long a note stays on the staff's list, in seconds. */
const STAFF_MEMORY = 25;

/**
 * The state of the piano and the song player. Components subscribe to snapshots.
 * Collections in a snapshot are replaced, never changed, so that a component can
 * tell whether to redraw by comparing references.
 */
export class PianoController {
  private readonly audio = new AudioEngine();
  private readonly library = new SongLibrary();
  private listeners = new Set<() => void>();

  // Keyboard state
  private _instrument: InstrumentId = 'grand';
  private _reverb: ReverbId = 'hall';
  private _held: ReadonlySet<number> = new Set();
  private _notes: PlayedNote[] = [];
  private _nextNoteId = 0;
  private _firstWhite = 0;
  private _visibleWhites = WHITE_KEYS.length;

  // Song state
  private _currentSongId: string | null = null;
  private _parsedSong: ParsedSong | null = null;
  private _songPlaying = false;
  private _songKeys: ReadonlySet<number> = new Set();
  private _songProgress = 0;
  private _songParts: readonly SongPart[] = [];
  private _partInstruments: PartInstruments = [];
  private _songOutline: SongOutline | null = null;
  private _songSpeed = 1.0;
  private _songTempo: number | null = null;
  private _songPosition = 0;
  private _nextSongNote = 0;
  private _nextAudioNote = 0;
  private _pendingTokens = new Map<number, number>();
  private _sounding: SoundingNote[] = [];
  private _songTimer: number | null = null;
  private _lastSongTick = 0;
  private _scrubbing = false;
  private _resumeAfterScrub = false;

  private _message: string | null = null;
  private _snapshot: PianoSnapshot;

  constructor() {
    this._visibleWhites = whitesForWidth(window.innerWidth);
    this._firstWhite = Math.min(
      WHITE_KEYS.length - this._visibleWhites,
      Math.max(0, MIDDLE_C_INDEX - Math.floor((this._visibleWhites - 8) / 2)),
    );
    this._snapshot = this.buildSnapshot();
    void this.initAsync();
  }

  private async initAsync(): Promise<void> {
    this.audio.prepare();
    await this.audio.bank.whenReady();
    await this.library.load();
    this.emit();
  }

  subscribe = (listener: () => void): (() => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  getSnapshot = (): PianoSnapshot => this._snapshot;

  /** Direct read for 60fps Canvas staff rendering. */
  getNotes(): readonly PlayedNote[] {
    return this._notes;
  }

  private emit(): void {
    this._snapshot = this.buildSnapshot();
    for (const l of this.listeners) l();
  }

  private buildSnapshot(): PianoSnapshot {
    return {
      instrument: this._instrument,
      soundSource: this.audio.bank.sourceOf(this._instrument),
      reverb: this._reverb,
      held: this._held,
      firstWhite: this._firstWhite,
      visibleWhites: this._visibleWhites,

      songs: this.library.songs,
      currentSongId: this._currentSongId,
      songPlaying: this._songPlaying,
      songKeys: this._songKeys,
      songProgress: this._songProgress,
      songParts: this._songParts,
      partInstruments: this._partInstruments,
      songOutline: this._songOutline,
      songSpeed: this._songSpeed,
      songTempo: this._songTempo,

      message: this._message,
    };
  }

  dismissMessage(): void {
    if (this._message !== null) {
      this._message = null;
      this.emit();
    }
  }

  // --- Keyboard ---

  setInstrument(instrument: InstrumentId): void {
    const prev = this._instrument;
    this._instrument = instrument;
    this.audio.instrument = instrument;
    // A pipe organ belongs in a big stone room.
    if (instrument === 'churchorgan' && prev !== 'churchorgan') {
      this._reverb = 'cathedral';
      this.audio.reverb = 'cathedral';
    }
    this.prefetchSong();
    this.emit();
  }

  setReverb(reverb: ReverbId): void {
    this._reverb = reverb;
    this.audio.reverb = reverb;
    this.emit();
  }

  noteOn(midi: number, velocity = 1): void {
    if (this._held.has(midi)) return;
    this._held = new Set(this._held).add(midi);
    this.audio.noteOn(midi, velocity);
    this.addStaffNote(midi, HAND_BEAT_SECONDS, false, null);
    this.emit();
  }

  noteOff(midi: number): void {
    if (!this._held.has(midi)) return;
    this._held = new Set([...this._held].filter((m) => m !== midi));
    this.audio.noteOff(midi);
    const now = nowSeconds();
    for (let i = this._notes.length - 1; i >= 0; i--) {
      const n = this._notes[i];
      if (n.midi === midi && n.end === null && !n.fromSong) {
        n.end = now;
        break;
      }
    }
    this.emit();
  }

  releaseAll(): void {
    for (const midi of Array.from(this._held)) {
      this.noteOff(midi);
    }
  }

  private addStaffNote(midi: number, beat: number, fromSong: boolean, lyric: string | null): number {
    const now = nowSeconds();
    this._notes = this._notes.filter((n) => (n.end ?? now) >= now - STAFF_MEMORY);
    const id = ++this._nextNoteId;
    this._notes.push({ id, midi, start: now, end: null, beat, fromSong, lyric });
    return id;
  }

  private endStaffNote(id: number, time: number): void {
    for (let i = this._notes.length - 1; i >= 0; i--) {
      if (this._notes[i].id === id) {
        this._notes[i].end = time;
        return;
      }
    }
  }

  scrollKeyboard(toWhite: number): void {
    const target = Math.min(WHITE_KEYS.length - this._visibleWhites, Math.max(0, toWhite));
    if (target === this._firstWhite) return;
    this.releaseAll();
    this._firstWhite = target;
    this.emit();
  }

  zoomKeyboard(zoomIn: boolean): void {
    const total = WHITE_KEYS.length;
    const target = Math.min(total, Math.max(8, this._visibleWhites + (zoomIn ? -7 : 7)));
    if (target === this._visibleWhites) return;
    this.releaseAll();
    const middle = this._firstWhite + Math.floor(this._visibleWhites / 2);
    this._visibleWhites = target;
    this._firstWhite = Math.min(total - target, Math.max(0, middle - Math.floor(target / 2)));
    this.emit();
  }

  // --- Songs ---

  async selectSong(song: Song): Promise<void> {
    this.stopSong();
    this.audio.ensureContext();
    try {
      this._parsedSong = await this.library.read(song);
      this._currentSongId = song.id;
      this.loadParts(song);
      this.updateSongTempo();
      this.playSong();
    } catch (error) {
      this.clearSong();
      this.showMessage(describeFailure(song.title, error));
    }
  }

  /** Leaves no song chosen. */
  private clearSong(): void {
    this.stopSong();
    this._parsedSong = null;
    this._currentSongId = null;
    this._songOutline = null;
    this._songParts = [];
    this._partInstruments = [];
    this.updateSongTempo();
  }

  private showMessage(message: string): void {
    this._message = message;
    this.emit();
  }

  toggleSong(): void {
    if (this._songPlaying) this.pauseSong();
    else this.playSong();
  }

  private playSong(): void {
    if (!this._parsedSong || this._songPlaying) return;
    this.audio.ensureContext();
    this._songPlaying = true;
    this._lastSongTick = nowSeconds();
    this._songTimer = window.setInterval(() => this.songTick(), TICK_MS);
    this.emit();
  }

  pauseSong(): void {
    if (this._songTimer !== null) {
      window.clearInterval(this._songTimer);
      this._songTimer = null;
    }
    this._songPlaying = false;
    this.silenceSong();
    this.emit();
  }

  stopSong(): void {
    this.pauseSong();
    this._songPosition = 0;
    this._nextSongNote = 0;
    this._nextAudioNote = 0;
    this._songProgress = 0;
    this.updateSongTempo();
    this.emit();
  }

  private silenceSong(): void {
    const now = nowSeconds();
    for (const item of this._sounding) this.endStaffNote(item.staffId, now);
    this._sounding = [];
    this.audio.silence(this._held);
    this._pendingTokens.clear();
    this._nextAudioNote = this._nextSongNote;
    this._songKeys = new Set();
  }

  setSongSpeed(speed: number): void {
    this._songSpeed = speed;
    this.updateSongTempo();
    this.emit();
  }

  private updateSongTempo(): void {
    const tempo = this._parsedSong
      ? Math.round(tempoAt(this._parsedSong, this._songPosition) * this._songSpeed)
      : null;
    this._songTempo = tempo;
  }

  private songTick(): void {
    const song = this._parsedSong;
    if (!song || !this._songPlaying) return;
    const tick = nowSeconds();
    this._songPosition += Math.min(0.1, tick - this._lastSongTick) * this._songSpeed;
    this._lastSongTick = tick;

    const horizon = this._songPosition + LOOKAHEAD * this._songSpeed;
    while (this._nextAudioNote < song.notes.length && song.notes[this._nextAudioNote].start <= horizon) {
      const note = song.notes[this._nextAudioNote];
      const wait = Math.max(0, (note.start - this._songPosition) / this._songSpeed);
      const token = this.audio.noteOn(
        note.midi,
        note.velocity,
        wait,
        this.instrumentForPart(note.part),
        note.duration / this._songSpeed,
        note.glideFrom,
      );
      this._pendingTokens.set(this._nextAudioNote, token);
      this._nextAudioNote += 1;
    }

    const stillSounding: SoundingNote[] = [];
    for (const item of this._sounding) {
      if (item.end <= this._songPosition) {
        if (item.token !== null && !this._held.has(item.midi)) {
          this.audio.noteOffToken(item.token);
        }
        this.endStaffNote(item.staffId, tick);
      } else {
        stillSounding.push(item);
      }
    }
    this._sounding = stillSounding;

    while (this._nextSongNote < song.notes.length && song.notes[this._nextSongNote].start <= this._songPosition) {
      const note = song.notes[this._nextSongNote];
      const token = this._pendingTokens.get(this._nextSongNote) ?? null;
      this._pendingTokens.delete(this._nextSongNote);
      this._nextSongNote += 1;
      const staffId = this.addStaffNote(note.midi, song.beat / this._songSpeed, true, note.lyric);
      const dark = Math.min(0.08 * this._songSpeed, note.duration * 0.4);
      this._sounding.push({
        midi: note.midi,
        token,
        end: note.start + note.duration,
        lightEnd: note.start + note.duration - dark,
        staffId,
      });
    }

    const nextKeys = new Set<number>();
    for (const s of this._sounding) {
      if (s.lightEnd > this._songPosition) nextKeys.add(s.midi);
    }

    let changed = !sameKeys(nextKeys, this._songKeys);
    if (changed) this._songKeys = nextKeys;

    const progress = song.duration > 0 ? Math.min(1, this._songPosition / song.duration) : 0;
    if (Math.abs(progress - this._songProgress) >= 0.001) {
      this._songProgress = progress;
      changed = true;
    }

    const prevTempo = this._songTempo;
    this.updateSongTempo();
    if (this._songTempo !== prevTempo) changed = true;

    if (this._nextSongNote >= song.notes.length && this._sounding.length === 0) {
      this.stopSong();
      return;
    }

    if (changed) this.emit();
  }

  scrubSong(fraction: number): void {
    if (!this._scrubbing) {
      this._scrubbing = true;
      this._resumeAfterScrub = this._songPlaying;
      if (this._songPlaying) this.pauseSong();
    }
    this.seekSong(fraction);
  }

  endScrub(): void {
    if (!this._scrubbing) return;
    this._scrubbing = false;
    if (this._resumeAfterScrub) this.playSong();
  }

  seekSong(fraction: number): void {
    const song = this._parsedSong;
    if (!song) return;
    const clamped = Math.min(1, Math.max(0, fraction));
    const position = clamped * song.duration;
    let idx = song.notes.findIndex((n) => n.start >= position);
    if (idx === -1) idx = song.notes.length;
    this._nextSongNote = idx;
    this.silenceSong();
    this._songPosition = position;
    this._songProgress = song.duration > 0 ? position / song.duration : 0;
    this.updateSongTempo();
    this.emit();
  }

  async importSongFile(file: File): Promise<void> {
    try {
      const song = await this.library.importFile(file);
      if (song) await this.selectSong(song);
    } catch (error) {
      this.showMessage(describeFailure(file.name, error));
    }
  }

  async generateAndPlaySong(style: MusicStyle, mood: MusicMood): Promise<void> {
    try {
      const song = await this.library.write(style, mood);
      if (song) await this.selectSong(song);
    } catch {
      this.showMessage('The new song could not be saved. Your browser may be blocking storage.');
    }
  }

  async removeSong(song: Song): Promise<void> {
    if (this._currentSongId === song.id) this.clearSong();
    await this.library.remove(song);
    this.emit();
  }

  // --- Parts ---

  private instrumentForPart(index: number): InstrumentId | null {
    return this._partInstruments[index] ?? null;
  }

  setInstrumentForPart(instrument: InstrumentId | null, index: number): void {
    this.changeParts(this._partInstruments.map((old, i) => (i === index ? instrument : old)));
  }

  setAllParts(instrument: InstrumentId | null): void {
    this.changeParts(this._partInstruments.map(() => instrument));
  }

  resetParts(): void {
    const song = this.library.find(this._currentSongId);
    if (!song) return;
    forgetPartInstruments(song);
    this.useParts(defaultPartInstruments(this._songParts, song));
    this.emit();
  }

  private changeParts(instruments: PartInstruments): void {
    const song = this.library.find(this._currentSongId);
    if (song) savePartInstruments(song, instruments);
    this.useParts(instruments);
    this.emit();
  }

  /** Plays the parts on these instruments, and fetches their recordings ahead. */
  private useParts(instruments: PartInstruments): void {
    this._partInstruments = instruments;
    for (const id of new Set(instruments)) {
      if (id) this.audio.warmUpInstrument(id);
    }
    this.prefetchSong();
  }

  private loadParts(song: Song): void {
    this._songParts = this._parsedSong?.parts ?? [];
    this._songOutline = this._parsedSong ? buildSongOutline(this._parsedSong) : null;
    this.useParts(loadPartInstruments(this._songParts, song));
  }

  /**
   * Asks for the recordings the current song's notes will use, so that each
   * loudness level it needs is ready before the note that needs it.
   */
  private prefetchSong(): void {
    const song = this._parsedSong;
    if (!song) return;
    const seen = new Set<string>();
    for (const note of song.notes) {
      const part = this.instrumentForPart(note.part);
      const key = `${part ?? ''}:${note.midi}:${note.velocity.toFixed(2)}`;
      if (seen.has(key)) continue;
      seen.add(key);
      this.audio.prefetchNote(note.midi, note.velocity, part);
    }
  }
}
