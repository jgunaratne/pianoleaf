#!/usr/bin/env python3
"""Synthesises the 1980s synth instruments and writes them to Pianoleaf/Samples.

    python3 tools/make_synths.py            # all four
    python3 tools/make_synths.py synthpad   # just one

These are made from scratch here, the way the hardware made them, so there is nothing to
download and nothing to credit:

  synthbrass  two detuned sawtooth oscillators through a low-pass filter that snaps open
              on each note (the polysynth brass stab)
  synthpad    three detuned sawtooths with a slow attack and a filter that opens gradually
  synthlead   a pulse wave with a resonant filter and vibrato that comes in after a moment
  fmpiano     two pairs of FM operators: a bell-like tine and a mellow body
              (the FM electric piano)

Each instrument is rendered every six semitones from C1 to C7 and stored as mono AAC,
about 3.5 MB in total. Needs python3 and ffmpeg. Takes a couple of minutes.
"""

import array
import json
import math
import multiprocessing
import subprocess
import sys
import wave
from pathlib import Path

# ffmpeg's default AAC coder occasionally mangles a sharp attack (a hammer strike came out
# 4 dB too loud and distorted); its "fast" coder does not, at the same size.
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Pianoleaf" / "Samples"
MANIFEST = OUT / "manifest.json"
RATE = 44100
TWO_PI = 2 * math.pi
NOTES = list(range(24, 97, 6))


def frequency(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def line(points, t):
    """Piecewise-linear envelope through (time, value) points."""
    if t <= points[0][0]:
        return points[0][1]
    for (t0, v0), (t1, v1) in zip(points, points[1:]):
        if t < t1:
            return v0 + (v1 - v0) * (t - t0) / (t1 - t0)
    return points[-1][1]


def analog(midi, seconds, oscillators, cutoff, resonance, attack, vibrato=None):
    """Sawtooth oscillators into a four-pole resonant low-pass filter.

    oscillators: (detune in cents, level, starting phase 0...1). Two oscillators at the
        same pitch with opposite levels and different phases make a pulse wave.
    cutoff: (time, Hz) points for the filter, at middle C; it tracks the keyboard a little.
    vibrato: (seconds before it starts, seconds to reach full depth, depth in cents) or None.
    """
    base = frequency(midi)
    track = (base / 261.63) ** 0.35
    steps = [base * 2 ** (cents / 1200) / RATE for cents, _, _ in oscillators]
    levels = [level for _, level, _ in oscillators]
    phases = [phase for _, _, phase in oscillators]
    count = len(oscillators)
    total = int(seconds * RATE)
    out = [0.0] * total
    y1 = y2 = y3 = y4 = 0.0
    gain = amp = 0.0
    bend = 1.0
    feedback = 4.0 * resonance
    for i in range(total):
        if i % 32 == 0:
            # Envelopes change slowly; update them every 32 samples (under a millisecond).
            t = i / RATE
            hz = min(16000.0, line(cutoff, t) * track)
            gain = 1.0 - math.exp(-TWO_PI * hz / RATE)
            amp = min(1.0, t / attack)
            if vibrato:
                delay, rise, depth = vibrato
                amount = depth * min(1.0, max(0.0, (t - delay) / rise))
                bend = 2 ** (amount * math.sin(TWO_PI * 5.5 * t) / 1200)
        mix = 0.0
        for k in range(count):
            step = steps[k] * bend
            phase = phases[k] + step
            if phase >= 1.0:
                phase -= 1.0
            phases[k] = phase
            value = 2.0 * phase - 1.0
            # Round off the sawtooth's jump so it does not alias (polyBLEP).
            if phase < step:
                x = phase / step
                value -= x + x - x * x - 1.0
            elif phase > 1.0 - step:
                x = (phase - 1.0) / step
                value -= x * x + x + x + 1.0
            mix += value * levels[k]
        x = mix - feedback * y4
        y1 += gain * (x - y1)
        y2 += gain * (y1 - y2)
        y3 += gain * (y2 - y3)
        y4 += gain * (y3 - y4)
        out[i] = y4 * amp
    return out


def synthbrass(midi):
    return analog(midi, 6.0,
                  oscillators=[(-6, 0.5, 0.0), (6, 0.5, 0.37)],
                  cutoff=[(0.0, 350), (0.045, 5200), (0.5, 2300), (6.0, 2000)],
                  resonance=0.12, attack=0.012)


def synthpad(midi):
    return analog(midi, 7.0,
                  oscillators=[(-11, 0.36, 0.0), (0, 0.3, 0.31), (9, 0.36, 0.67)],
                  cutoff=[(0.0, 500), (1.4, 2300), (7.0, 2000)],
                  resonance=0.08, attack=0.35)


def synthlead(midi):
    # Two sawtooths of opposite sign, 0.36 of a cycle apart, make a 36% pulse wave.
    return analog(midi, 6.0,
                  oscillators=[(0, 0.6, 0.0), (0, -0.6, 0.36), (5, 0.25, 0.5)],
                  cutoff=[(0.0, 1500), (0.02, 5200), (0.4, 3800), (6.0, 3600)],
                  resonance=0.28, attack=0.004,
                  vibrato=(0.35, 0.5, 11))


def fmpiano(midi):
    base = frequency(midi)
    body = base * 1.0012  # the body is a shade sharp of the tine, which gives a slow shimmer
    total = int(5.0 * RATE)
    # The tine's modulator is 14 times the note; leave it out where that would be too high to render cleanly.
    tine_level = 0.45 if base * 14 < 15000 else 0.0
    body_decay = 0.9 + base / 900
    out = [0.0] * total
    sin = math.sin
    exp = math.exp
    for i in range(total):
        t = i / RATE
        tine = sin(TWO_PI * base * t + 2.2 * exp(-t * 9) * sin(TWO_PI * base * 14 * t))
        mellow = sin(TWO_PI * body * t + 1.4 * exp(-t * 2.2) * sin(TWO_PI * body * t))
        out[i] = (tine_level * exp(-t * 6) * tine + exp(-t * body_decay) * mellow) * min(1.0, t / 0.002)
    return out


INSTRUMENTS = {"synthbrass": synthbrass, "synthpad": synthpad, "synthlead": synthlead, "fmpiano": fmpiano}


def render(job):
    name, midi = job
    samples = INSTRUMENTS[name](midi)
    # Remove any constant offset (a pulse wave has one), then normalise and fade the end.
    mean = sum(samples) / len(samples)
    samples = [value - mean for value in samples]
    peak = max(abs(value) for value in samples)
    # Leave headroom: AAC encoding overshoots the peak by a decibel or two.
    scale = 0.6 / peak
    fade = int(0.3 * RATE)
    pcm = array.array("h")
    for index, value in enumerate(samples):
        remaining = len(samples) - 1 - index
        if remaining < fade:
            value *= remaining / fade
        pcm.append(int(round(value * scale * 32767)))
    if sys.byteorder == "big":
        pcm.byteswap()
    scratch = OUT / f"{name}_{midi}.wav"
    target = OUT / f"{name}_{midi}.m4a"
    with wave.open(str(scratch), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(pcm.tobytes())
    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(scratch),
                    "-c:a", "aac", "-aac_coder", "fast", "-b:a", "96k", str(target)], check=True, capture_output=True)
    scratch.unlink()
    return name, midi, target.name, target.stat().st_size


def main():
    names = sys.argv[1:] or list(INSTRUMENTS)
    unknown = [name for name in names if name not in INSTRUMENTS]
    if unknown:
        sys.exit(f"Unknown instrument: {', '.join(unknown)}. Choose from {', '.join(INSTRUMENTS)}.")
    OUT.mkdir(parents=True, exist_ok=True)
    jobs = [(name, midi) for name in names for midi in NOTES]
    print(f"Rendering {len(jobs)} notes")
    with multiprocessing.Pool() as pool:
        results = pool.map(render, jobs)

    try:
        manifest = json.loads(MANIFEST.read_text())
    except (OSError, ValueError):
        manifest = {}
    instruments = manifest.setdefault("instruments", {})
    for name in names:
        instruments[name] = [{"file": file, "root": float(midi)} for n, midi, file, _ in results if n == name]
    MANIFEST.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    total = sum(size for _, _, _, size in results)
    print(f"Wrote {len(results)} recordings, {total / 1e6:.1f} MB, and updated {MANIFEST.relative_to(ROOT)}")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f"Failed: {error.stderr or error}")
