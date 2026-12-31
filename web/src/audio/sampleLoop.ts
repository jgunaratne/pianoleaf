/** A recording, ready to play. */
export interface Sample {
  readonly buffer: AudioBuffer;
  readonly root: number;
  readonly loop: AudioBuffer | null;
  /** A gain that matches this recording's loudness to the one it stands in for; 1 when absent. */
  readonly gain?: number;
}

/**
 * Splits a held note into its beginning and a stretch that repeats without a
 * click, so it can last for as long as the key is down. The stretch is a whole
 * number of the note's periods, evened out in loudness and crossfaded into itself.
 */
export function buildLoopedSample(
  ctx: AudioContext,
  buffer: AudioBuffer,
  root: number,
  ensemble: boolean,
): Sample {
  const whole: Sample = { buffer, root, loop: null };
  const rate = buffer.sampleRate;
  const channels = buffer.numberOfChannels;
  const count = buffer.length;
  const fade = Math.floor(rate * 0.25);
  const start = Math.floor(count * 0.35);
  const room = Math.floor(count * 0.9) - start - fade;
  const period = rate / (440 * Math.pow(2, (root - 69) / 12));
  const periods = Math.floor(room / period);
  const length = Math.round(periods * period);
  if (periods < 8 || length <= fade * 2 || start + length + fade > count) {
    return whole;
  }

  const attack = ctx.createBuffer(channels, start + length, rate);
  const loop = ctx.createBuffer(channels, length, rate);

  const sources: Float32Array[] = [];
  for (let c = 0; c < channels; c++) sources.push(buffer.getChannelData(c));

  const level = (from: number): number => {
    let sum = 0;
    for (let c = 0; c < channels; c++) {
      const input = sources[c];
      for (let i = from; i < from + fade; i++) {
        sum += input[i] * input[i];
      }
    }
    return Math.sqrt(sum / (fade * channels));
  };

  const first = level(start);
  const last = level(start + length);
  const drift = first > 0 && last > 0 ? Math.min(2, Math.max(0.5, first / last)) : 1;

  for (let c = 0; c < channels; c++) {
    const input = sources[c];
    const head = attack.getChannelData(c);
    const body = loop.getChannelData(c);
    for (let i = 0; i < start; i++) head[i] = input[i];
    for (let i = 0; i < length; i++) {
      const gain = 1 + ((drift - 1) * i) / length;
      const value = input[start + i] * gain;
      head[start + i] = value;
      if (i < fade) {
        const weight = i / fade;
        const fadeIn = ensemble ? Math.sqrt(weight) : weight;
        const fadeOut = ensemble ? Math.sqrt(1 - weight) : 1 - weight;
        body[i] = value * fadeIn + input[start + length + i] * drift * fadeOut;
      } else {
        body[i] = value;
      }
    }
  }

  return { buffer: attack, root, loop };
}
