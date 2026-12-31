import { describe, expect, it } from 'vitest';
import { keyAt, layoutKeys } from '../keyLayout.ts';

describe('keyLayout', () => {
  const keys = layoutKeys(3600, 100, 36, 36);

  it('lays out all 61 keys', () => {
    expect(keys.white).toHaveLength(36);
    expect(keys.black).toHaveLength(25);
    expect(keys.white[35].midi).toBe(96);
  });

  it('finds black keys on top of white ones', () => {
    expect(keyAt(keys, 100, 10)?.midi).toBe(37);
    expect(keyAt(keys, 90, 90)?.midi).toBe(36);
    expect(keyAt(keys, 110, 90)?.midi).toBe(38);
    expect(keyAt(keys, -1, 10)).toBeUndefined();
  });
});
