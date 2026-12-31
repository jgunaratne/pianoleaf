"""Measures the pitch of a recorded note. Shared by the fetch scripts."""

import math

RATE = 44100


def pitch_at(samples, start, target):
    """Measures the pitch of the sound beginning at sample `start` by autocorrelation.

    `target` (a MIDI note) only sets the search range: about an octave and a half either
    side, so a note the model played in the wrong octave is still measured correctly.
    Returns a fractional MIDI note, or None when the sound has no clear pitch there.
    """
    expected = 440.0 * 2 ** ((target - 69) / 12)
    shortest = max(8, int(RATE / (expected * 3.2)))
    longest = int(RATE / (expected / 3.2)) + 1
    window = 4096
    segment = samples[start:start + window + longest + 2]
    if len(segment) < window + longest + 2:
        return None
    energy = sum(value * value for value in segment[:window])
    if energy <= 0:
        return None

    scores = []
    for lag in range(shortest, longest + 1):
        shifted = segment[lag:lag + window]
        cross = sum(a * b for a, b in zip(segment, shifted))
        shifted_energy = sum(value * value for value in shifted)
        scores.append(cross / math.sqrt(energy * shifted_energy) if shifted_energy > 0 else 0.0)

    strongest = max(scores)
    if strongest < 0.6:
        return None
    # A periodic sound correlates equally well at two, three, ... periods. The pitch is the
    # shortest lag with a peak nearly as strong as the strongest one.
    best = next((index for index in range(1, len(scores) - 1)
                 if scores[index] >= 0.9 * strongest
                 and scores[index] >= scores[index - 1] and scores[index] > scores[index + 1]), None)
    if best is None:
        return None
    # Fit a parabola through the peak and its neighbours for a sub-sample period.
    before, peak, after = scores[best - 1], scores[best], scores[best + 1]
    curvature = before - 2 * peak + after
    period = shortest + best + (0.5 * (before - after) / curvature if curvature != 0 else 0.0)
    return 69 + 12 * math.log2(RATE / period / 440.0)
