import { describe, expect, it } from 'vitest';
import { createImpulseResponse } from '../reverb.ts';

const RATE = 8000;

/** Just enough of an audio context to hold samples. */
const context = {
  sampleRate: RATE,
  createBuffer: (channels: number, length: number) => {
    const data = Array.from({ length: channels }, () => new Float32Array(length));
    return { length, duration: length / RATE, getChannelData: (c: number) => data[c] };
  },
} as unknown as BaseAudioContext;

const energy = (samples: Float32Array): number => samples.reduce((sum, v) => sum + v * v, 0);

describe('createImpulseResponse', () => {
  it.each(['room', 'hall', 'cathedral'] as const)('%s adds no loudness of its own', (room) => {
    const impulse = createImpulseResponse(context, room);
    expect(energy(impulse.getChannelData(0))).toBeCloseTo(1, 2);
    expect(energy(impulse.getChannelData(1))).toBeCloseTo(1, 2);
  });

  it('rings longer in bigger rooms and dies away', () => {
    const [room, hall, cathedral] = (['room', 'hall', 'cathedral'] as const).map((r) =>
      createImpulseResponse(context, r),
    );
    expect(room.duration).toBeLessThan(hall.duration);
    expect(hall.duration).toBeLessThan(cathedral.duration);
    const samples = hall.getChannelData(0);
    const third = Math.floor(samples.length / 3);
    expect(energy(samples.subarray(0, third))).toBeGreaterThan(100 * energy(samples.subarray(2 * third)));
  });
});
