import {
  type InstrumentId,
  REVERB_MIX,
  type ReverbId,
  ignoresTouch,
  isAcoustic,
  isBowed,
  isWind,
  releaseTime,
  stagePosition,
} from './instruments.ts';
import { createImpulseResponse } from './reverb.ts';
import { SampleBank } from './sampleBank.ts';
import type { Sample } from './sampleLoop.ts';

type Articulation = 'normal' | 'short' | 'joined';

interface ActiveVoice {
  readonly id: number;
  readonly stamp: number;
  midi: number | null;
  readonly lastMidi: number;
  readonly instrument: InstrumentId;
  readonly sources: AudioBufferSourceNode[];
  readonly gain: GainNode;
  readonly baseRate: number;
  readonly wanders: boolean;
  glide: number;
  readonly glideTime: number;
  readonly driftPhaseA: number;
  readonly driftPhaseB: number;
  readonly driftSpeedA: number;
  readonly driftSpeedB: number;
  /** How hard the key was struck, 0...1. */
  readonly touch: number;
  /** When the note began, on the audio clock. */
  readonly startTime: number;
  readonly pan: number;
  /** The gain the note plays at once any fade-in is over. */
  readonly level: number;
  /** When the fade-in ends; `startTime` for a note that starts at full level. */
  readonly fadeInEnd: number;
  /** The fade-out in progress, if the note has been released or cut. */
  fade: { readonly start: number; readonly duration: number; readonly from: number } | null;
  /** Counts fade-outs, so that only the latest one removes the voice. */
  fadeSeq: number;
  /** False once the voice has faded out or run out. A released note still sounds as it dies away. */
  sounding: boolean;
}

/** Everything needed to start one recording sounding. */
interface VoiceOptions {
  readonly sample: Sample;
  readonly style: Articulation;
  readonly midi: number;
  readonly instrument: InstrumentId;
  readonly stamp: number;
  readonly level: number;
  /** Low-pass cutoff in Hz. */
  readonly brightness: number;
  readonly pan: number;
  readonly tuning: number;
  /** Seconds the note takes to speak. */
  readonly attack: number;
  readonly startTime: number;
  readonly glideFrom: number | null;
  readonly touch: number;
}

/**
 * How much of its level a note still has, `progress` (0...1) of the way through
 * dying away: it falls quickly at first and then tails off.
 */
export function releaseCurve(progress: number): number {
  const remaining = 1 - Math.min(1, Math.max(0, progress));
  return remaining * remaining;
}

function playbackRate(root: number, midi: number): number {
  return Math.min(4, Math.max(0.25, Math.pow(2, (midi - root) / 12)));
}

function createDefaultContext(): AudioContext {
  const AudioCtx =
    window.AudioContext ||
    (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
  return new AudioCtx();
}

export class AudioEngine {
  readonly bank = new SampleBank();

  private readonly createContext: () => AudioContext;
  private ctx: AudioContext | null = null;
  private melodyMixer: GainNode | null = null;
  private dryGain: GainNode | null = null;
  private wetGain: GainNode | null = null;
  private convolver: ConvolverNode | null = null;
  private impulseCache = new Map<ReverbId, AudioBuffer>();

  private _instrument: InstrumentId = 'grand';
  private _reverb: ReverbId = 'hall';

  private voices: ActiveVoice[] = [];
  private clock = 0;
  private voiceSeq = 0;
  private strikes = new Map<number, number>();
  private wanderTimer: number | null = null;

  /** `createContext` lets a test render the engine's sound without speakers. */
  constructor(createContext: () => AudioContext = createDefaultContext) {
    this.createContext = createContext;
  }

  get instrument(): InstrumentId {
    return this._instrument;
  }

  set instrument(value: InstrumentId) {
    if (value !== this._instrument) {
      this._instrument = value;
      if (this.ctx) this.bank.warmUp(this.ctx, value);
    }
  }

  get reverb(): ReverbId {
    return this._reverb;
  }

  set reverb(value: ReverbId) {
    this._reverb = value;
    this.applyReverb();
  }

  /**
   * Sets up the sound and starts fetching the recordings, without playing
   * anything. Browsers allow this before the first key is pressed, so that the
   * first note is already a real recording.
   */
  prepare(): AudioContext {
    if (!this.ctx) {
      const ctx = this.createContext();
      this.ctx = ctx;

      // A limiter, not a compressor: it leaves the sound alone until the notes
      // together would clip, so one loud note does not turn the others down.
      const compressor = ctx.createDynamicsCompressor();
      compressor.threshold.value = -2;
      compressor.knee.value = 0;
      compressor.ratio.value = 20;
      compressor.attack.value = 0.002;
      compressor.release.value = 0.1;
      compressor.connect(ctx.destination);

      const melodyMixer = ctx.createGain();
      melodyMixer.gain.value = 0.8;
      this.melodyMixer = melodyMixer;

      const dryGain = ctx.createGain();
      const wetGain = ctx.createGain();
      const convolver = ctx.createConvolver();
      convolver.normalize = false;
      this.dryGain = dryGain;
      this.wetGain = wetGain;
      this.convolver = convolver;

      melodyMixer.connect(dryGain);
      dryGain.connect(compressor);
      melodyMixer.connect(convolver);
      convolver.connect(wetGain);
      wetGain.connect(compressor);

      this.applyReverb();
      this.bank.warmUp(ctx, this._instrument);

      this.wanderTimer = window.setInterval(() => this.wander(), 16);
    }
    return this.ctx;
  }

  ensureContext(): AudioContext {
    const ctx = this.prepare();
    if (ctx.state === 'suspended') void ctx.resume();
    return ctx;
  }

  warmUpInstrument(instrument: InstrumentId): void {
    if (this.ctx) {
      this.bank.warmUp(this.ctx, instrument);
    }
  }

  /** Fetches ahead the recording a coming note will need; `part` as in `noteOn`. */
  prefetchNote(midi: number, velocity: number, part: InstrumentId | null): void {
    if (!this.ctx) return;
    const instrument = part ?? this._instrument;
    const touch = ignoresTouch(instrument) ? 0.8 : Math.min(1, Math.max(0, velocity));
    this.bank.prefetch(this.ctx, instrument, midi, touch);
  }

  private applyReverb(): void {
    if (!this.ctx || !this.dryGain || !this.wetGain || !this.convolver) return;
    const wet = REVERB_MIX[this._reverb];
    const dry = 1 - wet * 0.3;
    const now = this.ctx.currentTime;
    this.dryGain.gain.setTargetAtTime(dry, now, 0.02);
    this.wetGain.gain.setTargetAtTime(wet, now, 0.02);

    if (this._reverb !== 'off') {
      let impulse = this.impulseCache.get(this._reverb);
      if (!impulse) {
        impulse = createImpulseResponse(this.ctx, this._reverb);
        this.impulseCache.set(this._reverb, impulse);
      }
      this.convolver.buffer = impulse;
    }
  }

  noteOn(
    midi: number,
    velocity = 1,
    delay = 0,
    part: InstrumentId | null = null,
    length: number | null = null,
    glideFrom: number | null = null,
  ): number {
    const ctx = this.ensureContext();
    const instrument = part ?? this._instrument;
    const touch = ignoresTouch(instrument) ? 0.8 : Math.min(1, Math.max(0, velocity));
    const strike = this.strikes.get(midi) ?? 0;
    this.strikes.set(midi, strike + 1);
    this.clock += 1;
    const stamp = this.clock;

    const alternate = strike % 2 === 1;
    const breathes = isBowed(instrument) || isWind(instrument);

    let style: Articulation = 'normal';
    let chosen: Sample | null = null;
    if (length !== null && length < 0.28) {
      const stroke = this.bank.shortSample(ctx, midi, instrument, alternate);
      if (stroke) {
        chosen = stroke;
        style = 'short';
      }
    }
    if (!chosen) {
      chosen = this.bank.sample(ctx, midi, instrument, touch, alternate);
      if (glideFrom !== null && breathes && chosen?.loop !== null) {
        style = 'joined';
      }
    }
    if (!chosen) return stamp;

    const startTime = ctx.currentTime + Math.max(0, delay);

    // Cut earlier strikes of the same key on the same instrument.
    for (const v of this.voices) {
      if (v.sounding && v.lastMidi === midi && v.instrument === instrument) {
        v.midi = null;
        this.fadeOutVoice(v, 0.035, delay);
      }
    }

    let level: number;
    let brightness = 18_000;
    if (this.bank.hasLayers(instrument)) {
      level = 0.55 + 0.45 * touch;
    } else if (isAcoustic(instrument)) {
      level = 0.35 + 0.65 * touch;
    } else {
      level = 0.25 + 0.75 * touch;
      brightness = 1_200 * Math.pow(15, touch);
    }

    const wide = chosen.buffer.numberOfChannels >= 2;
    const basePan = stagePosition(instrument, midi) ?? Math.min(0.45, Math.max(-0.45, (midi - 66) / 60));
    const pan = basePan * (wide ? 0.5 : 1);
    const attack = breathes ? 0.02 + (1 - touch) * 0.09 : 0;

    const doubled = instrument === 'orchestra' && !wide;
    const tuning = 0.9992 + Math.random() * 0.0016;

    const voice: VoiceOptions = {
      sample: chosen,
      style,
      midi,
      instrument,
      stamp,
      level: doubled ? level * 0.85 : level * (chosen.gain ?? 1),
      brightness,
      pan,
      tuning,
      attack,
      startTime,
      glideFrom,
      touch,
    };
    this.spawnVoice(ctx, voice);

    if (doubled) {
      const other =
        style === 'short'
          ? this.bank.shortSample(ctx, midi, instrument, !alternate)
          : this.bank.sample(ctx, midi, instrument, touch, !alternate);
      if (other && (style !== 'joined' || other.loop !== null)) {
        // The second desk: another recording, a few cents sharp, a moment late, further along.
        this.spawnVoice(ctx, {
          ...voice,
          sample: other,
          level: level * 0.6,
          pan: Math.min(0.6, pan + 0.22),
          tuning: 1.0035,
          attack: attack + 0.02,
          startTime: startTime + 0.014,
        });
      }
    }

    // Cap polyphony to prevent runaway CPU usage on huge dense MIDI files.
    if (this.voices.length > 88) {
      const excess = this.voices.length - 80;
      for (let i = 0; i < excess; i++) {
        const oldest = this.voices[i];
        if (oldest.sounding) this.fadeOutVoice(oldest, 0.03, 0);
      }
    }

    return stamp;
  }

  private spawnVoice(ctx: AudioContext, options: VoiceOptions): void {
    const { sample, style, midi, instrument, stamp, level, brightness, pan, tuning, attack } = options;
    const { startTime, glideFrom, touch } = options;
    if (!this.melodyMixer) return;

    const filter = ctx.createBiquadFilter();
    filter.type = 'lowpass';
    filter.frequency.setValueAtTime(brightness, startTime);

    const panner = ctx.createStereoPanner();
    panner.pan.setValueAtTime(pan, startTime);

    const gain = ctx.createGain();
    filter.connect(panner);
    panner.connect(gain);
    gain.connect(this.melodyMixer);

    const rate = playbackRate(sample.root, midi) * tuning;
    let glide = 0;
    let fade = 0;
    const sources: AudioBufferSourceNode[] = [];

    if (style === 'joined' && sample.loop) {
      const loopSrc = ctx.createBufferSource();
      loopSrc.buffer = sample.loop;
      loopSrc.loop = true;
      if (glideFrom !== null) {
        glide = Math.max(-40, Math.min(40, (glideFrom - midi) * 10));
      }
      loopSrc.playbackRate.setValueAtTime(rate * Math.pow(2, glide / 1200), startTime);
      loopSrc.connect(filter);
      loopSrc.start(startTime);
      sources.push(loopSrc);
      fade = 0.05;
    } else if (style === 'short' || !sample.loop) {
      const src = ctx.createBufferSource();
      src.buffer = sample.buffer;
      src.playbackRate.setValueAtTime(rate, startTime);
      src.connect(filter);
      src.start(startTime);
      sources.push(src);
      fade = style === 'short' ? 0 : attack;
    } else {
      const attackSrc = ctx.createBufferSource();
      attackSrc.buffer = sample.buffer;
      attackSrc.playbackRate.setValueAtTime(rate, startTime);
      attackSrc.connect(filter);
      attackSrc.start(startTime);

      const attackDuration = sample.buffer.duration / rate;
      const loopSrc = ctx.createBufferSource();
      loopSrc.buffer = sample.loop;
      loopSrc.loop = true;
      loopSrc.playbackRate.setValueAtTime(rate, startTime + attackDuration);
      loopSrc.connect(filter);
      loopSrc.start(startTime + attackDuration);
      sources.push(attackSrc, loopSrc);
      fade = attack;
    }

    if (fade > 0) {
      gain.gain.setValueAtTime(0.0001, startTime);
      gain.gain.linearRampToValueAtTime(level, startTime + fade);
    } else {
      gain.gain.setValueAtTime(level, startTime);
    }

    const voice: ActiveVoice = {
      id: ++this.voiceSeq,
      stamp,
      midi,
      lastMidi: midi,
      instrument,
      sources,
      gain,
      baseRate: rate,
      wanders: (isBowed(instrument) || isWind(instrument)) && style !== 'short',
      glide,
      glideTime: 0.05,
      driftPhaseA: Math.random() * Math.PI * 2,
      driftPhaseB: Math.random() * Math.PI * 2,
      driftSpeedA: 1.4 + Math.random() * 1.2,
      driftSpeedB: 3.1 + Math.random() * 1.3,
      touch,
      startTime,
      pan,
      level,
      fadeInEnd: startTime + fade,
      fade: null,
      fadeSeq: 0,
      sounding: true,
    };

    const lastSource = sources[sources.length - 1];
    if (!lastSource.loop) {
      lastSource.onended = () => {
        voice.sounding = false;
        this.removeVoice(voice);
      };
    }

    this.voices.push(voice);
  }

  private wander(): void {
    if (!this.ctx || this.voices.length === 0) return;
    const now = this.ctx.currentTime;
    const t = now % 3600;
    for (const v of this.voices) {
      if (!v.sounding || (!v.wanders && v.glide === 0)) continue;
      let cents = v.glide;
      if (v.wanders) {
        cents +=
          3 * Math.sin(t * v.driftSpeedA + v.driftPhaseA) +
          2 * Math.sin(t * v.driftSpeedB + v.driftPhaseB);
      }
      const nextRate = v.baseRate * Math.pow(2, cents / 1200);
      for (const src of v.sources) {
        src.playbackRate.setTargetAtTime(nextRate, now, 0.015);
      }
      v.glide = Math.abs(v.glide) < 1 ? 0 : v.glide * Math.exp(-0.016 / v.glideTime);
    }
  }

  noteOff(midi: number): void {
    const released = new Set<number>();
    for (const v of this.voices) {
      if (v.midi === midi) {
        v.midi = null;
        this.playRelease(v, midi, released);
        this.fadeOutVoice(v, releaseTime(midi, v.instrument), 0);
      }
    }
  }

  noteOffToken(token: number): void {
    const released = new Set<number>();
    for (const v of this.voices) {
      if (v.stamp === token && v.midi !== null) {
        const midi = v.midi;
        v.midi = null;
        this.playRelease(v, midi, released);
        this.fadeOutVoice(v, releaseTime(midi, v.instrument), 0);
      }
    }
  }

  /**
   * The soft thump of a key coming back up, for instruments recorded with one.
   * It is quieter after a soft strike and after a long-held note, as on the
   * instrument. `done` holds the strikes already given one, since a strike can
   * be sounding on two voices.
   */
  private playRelease(voice: ActiveVoice, midi: number, done: Set<number>): void {
    if (!this.ctx || !this.melodyMixer || !voice.sounding || done.has(voice.stamp)) return;
    const now = this.ctx.currentTime;
    // A note released before it has begun to sound makes no noise.
    if (voice.startTime > now) return;
    const sound = this.bank.releaseSound(this.ctx, voice.instrument, midi);
    if (!sound) return;
    done.add(voice.stamp);
    const held = now - voice.startTime;
    const touch = 1 - 0.82 * (1 - voice.touch * voice.touch);
    const src = this.ctx.createBufferSource();
    src.buffer = sound.buffer;
    const panner = this.ctx.createStereoPanner();
    panner.pan.value = voice.pan;
    const gain = this.ctx.createGain();
    // Two decibels quieter for every second the note was held.
    gain.gain.value = sound.gain * touch * Math.pow(10, (-2 * held) / 20);
    src.connect(panner);
    panner.connect(gain);
    gain.connect(this.melodyMixer);
    src.start(now);
  }

  silence(keeping: ReadonlySet<number>): void {
    for (const v of this.voices) {
      if (!v.sounding) continue;
      if (v.midi !== null && keeping.has(v.midi)) continue;
      v.midi = null;
      this.fadeOutVoice(v, 0.06, 0);
    }
  }

  /** The gain a voice has at `time` on the audio clock, from what has been scheduled for it. */
  private gainAt(voice: ActiveVoice, time: number): number {
    if (voice.fade) {
      return voice.fade.from * releaseCurve((time - voice.fade.start) / voice.fade.duration);
    }
    if (time >= voice.fadeInEnd) return voice.level;
    const span = voice.fadeInEnd - voice.startTime;
    if (span <= 0) return voice.level;
    return voice.level * Math.min(1, Math.max(0, (time - voice.startTime) / span));
  }

  /**
   * Fades a voice to silence over `seconds`, beginning `delay` seconds from now,
   * along `releaseCurve`. A voice that is already fading carries on from where
   * it has got to, so a note cut short while it dies away does not jump.
   */
  private fadeOutVoice(voice: ActiveVoice, seconds: number, delay: number): void {
    if (!this.ctx || !voice.sounding) return;
    const start = this.ctx.currentTime + Math.max(0, delay);
    const duration = Math.max(0.015, seconds);
    // A fade never makes a note that is already dying away last longer.
    if (voice.fade && voice.fade.start + voice.fade.duration <= start + duration) return;
    const from = this.gainAt(voice, start);
    const g = voice.gain.gain;
    if ('cancelAndHoldAtTime' in g) {
      g.cancelAndHoldAtTime(start);
    } else {
      (g as AudioParam).cancelScheduledValues(start);
    }
    g.setValueAtTime(from, start);
    // Short straight steps follow the curve; a step every 4 ms is too fine to hear.
    const steps = Math.min(80, Math.max(6, Math.round(duration / 0.004)));
    for (let i = 1; i <= steps; i++) {
      g.linearRampToValueAtTime(from * releaseCurve(i / steps), start + (duration * i) / steps);
    }
    voice.fade = { start, duration, from };
    voice.fadeSeq += 1;
    const seq = voice.fadeSeq;
    for (const src of voice.sources) {
      try {
        src.stop(start + duration + 0.02);
      } catch {
        // Already stopped.
      }
    }
    window.setTimeout(
      () => {
        if (voice.fadeSeq !== seq) return;
        voice.sounding = false;
        this.removeVoice(voice);
      },
      (Math.max(0, delay) + duration + 0.08) * 1000,
    );
  }

  private removeVoice(voice: ActiveVoice): void {
    const idx = this.voices.indexOf(voice);
    if (idx !== -1) this.voices.splice(idx, 1);
  }

  dispose(): void {
    if (this.wanderTimer !== null) {
      window.clearInterval(this.wanderTimer);
      this.wanderTimer = null;
    }
    if (this.ctx) {
      void this.ctx.close();
      this.ctx = null;
    }
  }
}
