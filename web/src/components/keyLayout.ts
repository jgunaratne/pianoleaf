import { isBlack } from '../audio/musicTheory.ts';

/** A key and where it is drawn, in CSS pixels. */
export interface KeyRect {
  readonly midi: number;
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
}

/** Places `whiteKeysCount` white keys across `width`, with the black keys between them. */
export function layoutKeys(
  width: number,
  height: number,
  firstMidi: number,
  whiteKeysCount: number,
): { white: KeyRect[]; black: KeyRect[] } {
  const keyW = width / Math.max(1, whiteKeysCount);
  const white: KeyRect[] = [];
  let midi = firstMidi;
  while (white.length < whiteKeysCount) {
    if (!isBlack(midi)) {
      white.push({
        midi,
        x: white.length * keyW,
        y: 0,
        w: keyW,
        h: height,
      });
    }
    midi += 1;
  }

  const black: KeyRect[] = [];
  const blackW = keyW * 0.62;
  const blackH = height * 0.62;
  for (let i = 0; i < white.length - 1; i++) {
    const candidate = white[i].midi + 1;
    if (isBlack(candidate)) {
      black.push({
        midi: candidate,
        x: (i + 1) * keyW - blackW / 2,
        y: 0,
        w: blackW,
        h: blackH,
      });
    }
  }
  return { white, black };
}

/** The key under a point; black keys lie on top of white ones. */
export function keyAt(keys: ReturnType<typeof layoutKeys>, x: number, y: number): KeyRect | undefined {
  const contains = (k: KeyRect): boolean => x >= k.x && x <= k.x + k.w && y >= k.y && y <= k.y + k.h;
  return keys.black.find(contains) ?? keys.white.find(contains);
}
