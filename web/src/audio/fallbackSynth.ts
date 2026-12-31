import type { InstrumentId } from './instruments.ts';

function freqOf(midi: number): number {
  return 440 * Math.pow(2, (midi - 69) / 12);
}

function renderSynth(ctx: AudioContext, seconds: number, fn: (t: number) => number): AudioBuffer {
  const rate = ctx.sampleRate;
  const count = Math.max(1, Math.floor(seconds * rate));
  const buffer = ctx.createBuffer(1, count, rate);
  const out = buffer.getChannelData(0);
  const values = new Float32Array(count);
  let peak = 0;
  for (let i = 0; i < count; i++) {
    const v = fn(i / rate);
    values[i] = v;
    const av = Math.abs(v);
    if (av > peak) peak = av;
  }
  const gain = peak > 0 ? 0.8 / peak : 0;
  const fade = Math.min(count, Math.floor(0.03 * rate));
  for (let i = 0; i < count; i++) {
    let v = values[i] * gain;
    if (i >= count - fade) v *= (count - 1 - i) / fade;
    out[i] = v;
  }
  return buffer;
}

/** A plain imitation of an instrument, for when its recordings cannot be read. */
export function synthNote(ctx: AudioContext, instrument: InstrumentId, midi: number): AudioBuffer {
  const f = freqOf(midi);
  const w = 2 * Math.PI * f;
  switch (instrument) {
    case 'grand':
    case 'harpsichord':
    case 'harp':
      return renderSynth(ctx, 3.0, (t) => {
        let sum = 0;
        for (let h = 1; h <= 6; h++) {
          sum += (Math.sin(w * h * t) / h) * Math.exp(-t * (1.2 + 0.5 * h));
        }
        return sum * Math.min(1, t / 0.004);
      });
    case 'fmpiano':
      return renderSynth(ctx, 2.5, (t) => {
        const body = Math.sin(w * t) * Math.exp(-t * 1.5);
        const bell =
          0.4 * Math.sin(w * 2 * t) * Math.exp(-t * 3) +
          0.25 * Math.sin(w * 7 * t) * Math.exp(-t * 9);
        return (body + bell) * Math.min(1, t / 0.003);
      });
    case 'churchorgan': {
      const ranks: ReadonlyArray<readonly [number, number]> = [
        [1, 1], [2, 0.6], [3, 0.35], [4, 0.3], [5, 0.12], [6, 0.15], [8, 0.1],
      ];
      return renderSynth(ctx, 4.0, (t) => {
        let sum = 0;
        for (const [n, level] of ranks) sum += level * Math.sin(w * n * t);
        return sum * Math.min(1, t / 0.04);
      });
    }
    default:
      return renderSynth(ctx, 4.0, (t) => {
        const vib = t + 0.0006 * Math.sin(2 * Math.PI * 5.5 * t);
        let sum = 0;
        for (let h = 1; h <= 8; h++) sum += Math.sin(w * h * vib) / h;
        return sum * Math.min(1, t / 0.12);
      });
  }
}
