import type { ReverbId } from './instruments.ts';

/** How a room sounds. */
interface Room {
  /** Seconds for the sound to fall by 60 dB. */
  readonly decay: number;
  /** Seconds before the first echo comes back. */
  readonly gap: number;
}

const ROOMS: Record<Exclude<ReverbId, 'off'>, Room> = {
  room: { decay: 1.1, gap: 0.008 },
  hall: { decay: 3, gap: 0.022 },
  cathedral: { decay: 7, gap: 0.04 },
};

/**
 * The echo of a room: noise that dies away evenly, as sound does between real
 * walls, losing its high notes sooner than its low ones. Each side has its own
 * noise, which makes the room sound wide. Its total energy is 1, so the reverb
 * is as loud as the notes going into it and `REVERB_MIX` alone sets the balance.
 */
export function createImpulseResponse(
  ctx: BaseAudioContext,
  room: Exclude<ReverbId, 'off'>,
): AudioBuffer {
  const { decay, gap } = ROOMS[room];
  const rate = ctx.sampleRate;
  const start = Math.floor(rate * gap);
  const length = start + Math.floor(rate * decay);
  const impulse = ctx.createBuffer(2, length, rate);
  // Takes out rumble, which would muddy the bass notes.
  const rumble = 1 - Math.exp((-2 * Math.PI * 150) / rate);
  for (let ch = 0; ch < 2; ch++) {
    const data = impulse.getChannelData(ch);
    let soft = 0;
    let low = 0;
    let energy = 0;
    for (let i = start; i < length; i++) {
      const t = (i - start) / rate;
      const cutoff = 1_500 + 7_500 * Math.exp((-4 * t) / decay);
      soft += (Math.random() * 2 - 1 - soft) * (1 - Math.exp((-2 * Math.PI * cutoff) / rate));
      low += (soft - low) * rumble;
      const value = (soft - low) * Math.pow(10, (-3 * t) / decay);
      data[i] = value;
      energy += value * value;
    }
    const scale = 1 / Math.sqrt(energy);
    for (let i = start; i < length; i++) data[i] *= scale;
  }
  return impulse;
}
