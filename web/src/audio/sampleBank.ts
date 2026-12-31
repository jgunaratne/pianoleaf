import { synthNote } from './fallbackSynth.ts';
import {
  type InstrumentId,
  isEnsemble,
  isInstrumentId,
  sustains,
} from './instruments.ts';
import { type Sample, buildLoopedSample } from './sampleLoop.ts';

/** A key-release sound and how loud to play it against a note at full level. */
export interface ReleaseSound {
  readonly buffer: AudioBuffer;
  readonly gain: number;
}

interface ManifestEntry {
  file: string;
  root: number;
  layer?: number;
  /** How loud the recording is, in dBFS, when the script that made it measured that. */
  loudness?: number;
  /** Read ahead with the instrument; the rest are fetched when first needed. */
  core?: boolean;
}

interface ManifestRelease {
  gainDb: number;
  files: Array<{ file: string; key: number }>;
}

/** Where the site is served from, so that it also works in a subfolder. */
const BASE = import.meta.env.BASE_URL;

/** The furthest, in semitones, a recording is shifted to stand in for one still loading. */
const MAX_SHIFT = 7;

/** What `chooseSlot` needs to know about a recording. */
export interface SlotInfo {
  readonly root: number;
  readonly layer: number;
  readonly ready: boolean;
}

/** The recording a note should use, and the one it can use right now. */
export interface SlotChoice<T> {
  readonly ideal: T | null;
  readonly playable: T | null;
}

/**
 * Picks the recording for `midi` struck at `velocity` (0...1): from the quietest
 * loudness level recorded for at least that touch, the one closest in pitch.
 * `alternate` asks for the second-closest instead, when it is within four
 * semitones. While the ideal recording is still being fetched, the playable one
 * is the loaded recording nearest to it, preferring the same note at a
 * neighbouring loudness level over a more distant note. A recording more than
 * `MAX_SHIFT` semitones from the note is never used: shifted that far, a piano
 * no longer sounds like one.
 */
export function chooseSlot<T extends SlotInfo>(
  slots: readonly T[],
  midi: number,
  velocity: number,
  alternate: boolean,
): SlotChoice<T> {
  if (slots.length === 0) return { ideal: null, playable: null };
  const layers = Array.from(new Set(slots.map((s) => s.layer))).sort((a, b) => a - b);
  const layer = layers.find((l) => l >= velocity) ?? layers[layers.length - 1];
  const byDistance = slots
    .filter((s) => s.layer === layer)
    .sort((a, b) => Math.abs(a.root - midi) - Math.abs(b.root - midi));
  if (alternate && byDistance.length > 1 && Math.abs(byDistance[1].root - midi) <= 4) {
    [byDistance[0], byDistance[1]] = [byDistance[1], byDistance[0]];
  }
  const ideal = byDistance[0];
  if (ideal.ready) return { ideal, playable: ideal };
  let playable: T | null = null;
  let best = Infinity;
  for (const slot of slots) {
    if (!slot.ready || Math.abs(slot.root - midi) > MAX_SHIFT) continue;
    const cost = Math.abs(slot.root - ideal.root) + 6 * Math.abs(slot.layer - layer);
    if (cost < best) {
      best = cost;
      playable = slot;
    }
  }
  return { ideal, playable };
}

interface SampleManifest {
  instruments?: Record<string, ManifestEntry[]>;
  releases?: Record<string, ManifestRelease>;
}

class SampleSlot implements SlotInfo {
  readonly root: number;
  readonly layer: number;
  readonly url: string | null;
  /** Whether to read this recording ahead with its instrument. */
  core = false;
  /** How loud the recording is, in dBFS, if known. */
  loudness: number | null = null;
  private readonly doesSustain: boolean;
  private readonly ensemble: boolean;
  sample: Sample | null = null;
  private loading: Promise<Sample | null> | null = null;
  private failed = false;

  constructor(
    url: string | null,
    root: number,
    layer: number,
    doesSustain: boolean,
    ensemble: boolean,
    initialSample?: Sample,
  ) {
    this.url = url;
    this.root = root;
    this.layer = layer;
    this.doesSustain = doesSustain;
    this.ensemble = ensemble;
    if (initialSample) this.sample = initialSample;
  }

  get ready(): boolean {
    return this.sample !== null;
  }

  loadAsync(ctx: AudioContext): Promise<Sample | null> {
    if (this.sample) return Promise.resolve(this.sample);
    if (this.failed || !this.url) return Promise.resolve(null);
    if (this.loading) return this.loading;

    const url = this.url;
    this.loading = fetch(url)
      .then((res) => {
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        return res.arrayBuffer();
      })
      .then((buf) => ctx.decodeAudioData(buf))
      .then((decoded) => {
        const result = this.doesSustain
          ? buildLoopedSample(ctx, decoded, this.root, this.ensemble)
          : { buffer: decoded, root: this.root, loop: null };
        this.sample = result;
        this.loading = null;
        return result;
      })
      .catch(() => {
        this.failed = true;
        this.loading = null;
        return null;
      });
    return this.loading;
  }
}

export class SampleBank {
  private melodic = new Map<InstrumentId, SampleSlot[]>();
  private fallback = new Map<InstrumentId, SampleSlot[]>();
  private shortStrokes = new Map<InstrumentId, SampleSlot[]>();
  private recordedInstruments = new Set<InstrumentId>();
  private warmed = new Set<InstrumentId>();
  private releases = new Map<InstrumentId, { gain: number; slots: Map<number, SampleSlot> }>();
  /** Recordings waiting to be fetched, the next one first. */
  private queue: SampleSlot[] = [];
  private fetching = 0;
  private readyPromise: Promise<void>;

  constructor() {
    this.readyPromise = this.loadManifest();
  }

  whenReady(): Promise<void> {
    return this.readyPromise;
  }

  private async loadManifest(): Promise<void> {
    try {
      const res = await fetch(`${BASE}samples/manifest.json`);
      if (!res.ok) return;
      const manifest = (await res.json()) as SampleManifest;
      for (const [name, entries] of Object.entries(manifest.instruments ?? {})) {
        if (name.endsWith('short')) {
          const base = name.slice(0, -5);
          if (isInstrumentId(base)) {
            this.shortStrokes.set(
              base,
              entries.map((e) => new SampleSlot(`${BASE}samples/${e.file}`, e.root, 1, false, false)),
            );
          }
          continue;
        }
        if (isInstrumentId(name)) {
          const doesSustain = sustains(name);
          const ensemble = isEnsemble(name);
          this.melodic.set(
            name,
            entries.map((e) => {
              const slot = new SampleSlot(`${BASE}samples/${e.file}`, e.root, e.layer ?? 1, doesSustain, ensemble);
              slot.core = e.core === true;
              slot.loudness = e.loudness ?? null;
              return slot;
            }),
          );
          this.recordedInstruments.add(name);
        }
      }
      for (const [name, release] of Object.entries(manifest.releases ?? {})) {
        if (!isInstrumentId(name)) continue;
        const slots = new Map<number, SampleSlot>();
        for (const f of release.files) {
          slots.set(f.key, new SampleSlot(`${BASE}samples/${f.file}`, f.key, 1, false, false));
        }
        this.releases.set(name, { gain: Math.pow(10, release.gainDb / 20), slots });
      }
    } catch {
      // Fall back silently to built-in synth if manifest is unreachable.
    }
  }

  isRecorded(instrument: InstrumentId): boolean {
    return this.recordedInstruments.has(instrument);
  }

  hasLayers(instrument: InstrumentId): boolean {
    const slots = this.melodic.get(instrument);
    if (!slots) return false;
    const layers = new Set(slots.map((s) => s.layer));
    return layers.size > 1;
  }

  sourceOf(instrument: InstrumentId): string {
    if (!this.isRecorded(instrument)) return 'Built-in synth';
    switch (instrument) {
      case 'grand':
        return 'Salamander Grand Piano recordings';
      case 'orchestra':
      case 'violin':
      case 'harp':
      case 'flute':
      case 'oboe':
      case 'clarinet':
      case 'bassoon':
      case 'trumpet':
      case 'horn':
      case 'trombone':
      case 'tuba':
        return 'VSCO 2 orchestra recordings';
      case 'harpsichord':
      case 'churchorgan':
        return 'VCSL recordings';
      case 'fmpiano':
      case 'synthbrass':
      case 'synthpad':
      case 'synthlead':
        return 'Synthesised for this app';
    }
  }

  warmUp(ctx: AudioContext, instrument: InstrumentId): void {
    void this.readyPromise.then(() => {
      if (this.warmed.has(instrument)) return;
      this.warmed.add(instrument);
      const recorded = this.melodic.get(instrument) ?? [];
      // An instrument with many loudness levels marks the ones to read ahead;
      // the medium level goes first, from the middle of the keyboard outwards,
      // so that the keys most likely to be played are ready soonest.
      const core = recorded.filter((s) => s.core);
      const ahead = (core.length > 0 ? core : recorded)
        .slice()
        .sort(
          (a, b) =>
            Math.abs(a.layer - 0.85) - Math.abs(b.layer - 0.85) ||
            Math.abs(a.root - 60) - Math.abs(b.root - 60),
        );
      const slots = [
        ...ahead,
        ...(this.shortStrokes.get(instrument) ?? []),
        ...(this.releases.get(instrument)?.slots.values() ?? []),
      ];
      for (const slot of slots) this.request(ctx, slot, false);
    });
  }

  /**
   * Fetches the recordings a note will need, ahead of time: a song asks for
   * its notes when it is chosen, so they are ready by the time they are played.
   */
  prefetch(ctx: AudioContext, instrument: InstrumentId, midi: number, velocity: number): void {
    const recorded = this.melodic.get(instrument);
    if (!recorded) return;
    for (const alternate of [false, true]) {
      const { ideal } = chooseSlot(recorded, midi, velocity, alternate);
      if (ideal && !ideal.ready) this.request(ctx, ideal, false);
    }
  }

  /** Whether the recording a note would ideally use has been fetched. */
  hasRecording(instrument: InstrumentId, midi: number, velocity: number, alternate: boolean): boolean {
    const recorded = this.melodic.get(instrument);
    if (!recorded) return false;
    return chooseSlot(recorded, midi, velocity, alternate).ideal?.ready === true;
  }

  /** The sound of this key being let go, if the instrument has one loaded. */
  releaseSound(ctx: AudioContext, instrument: InstrumentId, midi: number): ReleaseSound | null {
    const release = this.releases.get(instrument);
    const slot = release?.slots.get(midi);
    if (!release || !slot) return null;
    if (!slot.sample) {
      this.request(ctx, slot, true);
      return null;
    }
    return { buffer: slot.sample.buffer, gain: release.gain };
  }

  /**
   * Queues a recording to be fetched, a few at a time so the page stays
   * responsive. An urgent one (a key was just struck) goes to the front.
   */
  private request(ctx: AudioContext, slot: SampleSlot, urgent: boolean): void {
    if (slot.ready || !slot.url) return;
    const queued = this.queue.indexOf(slot);
    if (queued !== -1) {
      if (!urgent) return;
      this.queue.splice(queued, 1);
    }
    if (urgent) this.queue.unshift(slot);
    else this.queue.push(slot);
    this.pump(ctx);
  }

  private pump(ctx: AudioContext): void {
    while (this.fetching < 6 && this.queue.length > 0) {
      const slot = this.queue.shift();
      if (!slot) break;
      this.fetching += 1;
      void slot.loadAsync(ctx).finally(() => {
        this.fetching -= 1;
        this.pump(ctx);
      });
    }
  }

  private getFallbackSlots(ctx: AudioContext, instrument: InstrumentId): SampleSlot[] {
    let slots = this.fallback.get(instrument);
    if (!slots) {
      const doesSustain = sustains(instrument);
      const ensemble = isEnsemble(instrument);
      slots = [36, 48, 60, 72, 84].map((midi) => {
        const buf = synthNote(ctx, instrument, midi);
        const sample = doesSustain
          ? buildLoopedSample(ctx, buf, midi, ensemble)
          : { buffer: buf, root: midi, loop: null };
        return new SampleSlot(null, midi, 1, doesSustain, ensemble, sample);
      });
      this.fallback.set(instrument, slots);
    }
    return slots;
  }

  sample(
    ctx: AudioContext,
    midi: number,
    instrument: InstrumentId,
    velocity: number,
    alternate = false,
  ): Sample | null {
    const recorded = this.melodic.get(instrument);
    if (recorded && recorded.length > 0) {
      const { ideal, playable } = chooseSlot(recorded, midi, velocity, alternate);
      if (ideal && !ideal.ready) this.request(ctx, ideal, true);
      if (playable?.sample) {
        // A repeated strike plays the neighbouring note's recording, which may
        // be louder or softer than this note's own; play it as loud as that.
        const own = alternate ? chooseSlot(recorded, midi, velocity, false).ideal : null;
        if (own && own !== playable && own.loudness !== null && playable.loudness !== null) {
          const gain = Math.pow(10, (own.loudness - playable.loudness) / 20);
          return { ...playable.sample, gain: Math.min(2, Math.max(0.5, gain)) };
        }
        return playable.sample;
      }
    }
    return this.nearestReady(ctx, midi, this.getFallbackSlots(ctx, instrument), alternate);
  }

  shortSample(
    ctx: AudioContext,
    midi: number,
    instrument: InstrumentId,
    alternate: boolean,
  ): Sample | null {
    const slots = this.shortStrokes.get(instrument);
    if (!slots || slots.length === 0) return null;
    return this.nearestReady(ctx, midi, slots, alternate);
  }

  private nearestReady(
    ctx: AudioContext,
    midi: number,
    slots: readonly SampleSlot[],
    alternate: boolean,
  ): Sample | null {
    const byDistance = slots
      .slice()
      .sort((a, b) => Math.abs(a.root - midi) - Math.abs(b.root - midi));
    if (alternate && byDistance.length > 1 && Math.abs(byDistance[1].root - midi) <= 4) {
      const tmp = byDistance[0];
      byDistance[0] = byDistance[1];
      byDistance[1] = tmp;
    }
    // Kick off load of the ideal slot if not yet decoded.
    if (byDistance[0] && !byDistance[0].sample) {
      this.request(ctx, byDistance[0], true);
    }
    for (const slot of byDistance) {
      if (slot.sample) return slot.sample;
    }
    return null;
  }
}
