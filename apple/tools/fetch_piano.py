#!/usr/bin/env python3
"""Fetches a real grand piano and writes it to Pianoleaf/Samples as the "grand" instrument.

    python3 tools/fetch_piano.py

The recordings are the Salamander Grand Piano V3 by Alexander Holm (a Yamaha C5),
licensed CC BY 3.0: https://github.com/sfzinstruments/SalamanderGrandPiano
Keep the credit in README.md when you ship the app.

The full set is 480 recordings (about 730 MB). This takes 90 of them: every third note
from A0 to C8, at three of its sixteen loudness levels (soft, medium, loud). Each is cut
to the length a note is realistically held, reduced to one channel and stored as AAC, about 8 MB
in total. The originals are kept in tools/.cache so that a re-run downloads nothing.

Needs python3 and ffmpeg.
"""

import json
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

# ffmpeg's default AAC coder occasionally mangles a sharp attack (a hammer strike came out
# 4 dB too loud and distorted); its "fast" coder does not, at the same size.
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Pianoleaf" / "Samples"
CACHE = ROOT / "tools" / ".cache" / "salamander"
MANIFEST = OUT / "manifest.json"
SOURCE = "https://raw.githubusercontent.com/sfzinstruments/SalamanderGrandPiano/master/Samples"
INSTRUMENT = "grand"

NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
# Every minor third from A0 (MIDI 21) to C8 (108), as the piano was recorded.
NOTES = list(range(21, 109, 3))
# Salamander loudness level -> the hardest touch (0...1) that recording is used for.
LAYERS = {4: 0.5, 9: 0.88, 14: 1.0}
# Quiet levels are brought half-way up toward the loud one: the app also turns soft notes
# down, and the full recorded difference on top of that would make them inaudible.
LEVEL_COMPENSATION = 0.5


def note_name(midi):
    return f"{NAMES[midi % 12]}{midi // 12 - 1}"


def seconds_to_keep(midi):
    """Low strings ring far longer than high ones."""
    if midi < 48:
        return 10.0
    if midi < 72:
        return 8.0
    if midi < 90:
        return 6.0
    return 4.0


def download(name):
    target = CACHE / name
    if target.exists() and target.stat().st_size > 1000:
        return target
    CACHE.mkdir(parents=True, exist_ok=True)
    url = f"{SOURCE}/{urllib.request.quote(name)}"
    try:
        with urllib.request.urlopen(url, timeout=120) as response:
            data = response.read()
    except (urllib.error.URLError, OSError) as error:
        raise RuntimeError(f"could not download {name}: {error}") from None
    if not data.startswith(b"fLaC"):
        raise RuntimeError(f"{name} is not a FLAC file ({len(data)} bytes)")
    target.write_bytes(data)
    return target


def ffmpeg_stderr(args):
    return subprocess.run(["ffmpeg", "-hide_banner", "-nostdin", *args],
                          check=True, capture_output=True, text=True).stderr


def peak_db(path):
    """Peak level of the left channel, in dBFS."""
    stderr = ffmpeg_stderr(["-i", str(path), "-af", "pan=mono|c0=c0,volumedetect", "-f", "null", "-"])
    return float(re.search(r"max_volume: (-?[\d.]+) dB", stderr).group(1))


def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                         check=True, capture_output=True, text=True).stdout
    return float(out)


def main():
    files = {(midi, level): f"{note_name(midi)}v{level}.flac" for midi in NOTES for level in LAYERS}
    print(f"Downloading {len(files)} recordings (cached in {CACHE.relative_to(ROOT)})")
    sources = {}
    for index, (key, name) in enumerate(sorted(files.items()), 1):
        sources[key] = download(name)
        if index % 15 == 0:
            print(f"  {index}/{len(files)}")

    # One gain per loudness level, so the notes of a level keep their natural balance.
    peaks = {level: sorted(peak_db(sources[(midi, level)]) for midi in NOTES) for level in LAYERS}
    loudest = max(LAYERS)
    top_peak = peaks[loudest][-1]
    median = {level: values[len(values) // 2] for level, values in peaks.items()}
    gains = {}
    for level in LAYERS:
        lift = LEVEL_COMPENSATION * (median[loudest] - median[level])
        # Never let the loudest note of this level clip. AAC encoding overshoots the peak
        # by a decibel or two, so aim for -3 dBFS.
        gains[level] = min(-3.0 - top_peak + lift, -3.0 - peaks[level][-1])
        print(f"  level {level}: median peak {median[level]:.1f} dBFS, gain {gains[level]:+.1f} dB")

    OUT.mkdir(parents=True, exist_ok=True)
    entries = []
    total = 0
    for (midi, level), source in sorted(sources.items()):
        keep = min(seconds_to_keep(midi), duration(source))
        fade = min(1.5, keep / 3)
        name = f"{INSTRUMENT}_{midi}_{level}.m4a"
        subprocess.run(
            ["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(source), "-t", f"{keep:.3f}",
             # Cut the silence before the hammer strikes, so the note sounds the moment the key is touched.
             # Keep the left microphone only. The two are far apart, and adding them
             # together cancels some frequencies, which makes the piano sound hollow.
             "-af", f"pan=mono|c0=c0,silenceremove=start_periods=1:start_threshold=-55dB,"
                    f"volume={gains[level]:.2f}dB,afade=t=out:st={keep - fade:.3f}:d={fade:.3f}",
             "-ar", "44100", "-c:a", "aac", "-aac_coder", "fast", "-b:a", "96k", str(OUT / name)],
            check=True, capture_output=True)
        total += (OUT / name).stat().st_size
        entries.append({"file": name, "root": float(midi), "layer": LAYERS[level]})

    try:
        manifest = json.loads(MANIFEST.read_text())
    except (OSError, ValueError):
        manifest = {}
    manifest.setdefault("instruments", {})[INSTRUMENT] = entries
    MANIFEST.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    print(f"Wrote {len(entries)} recordings, {total / 1e6:.1f} MB, and updated {MANIFEST.relative_to(ROOT)}")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f"Failed: {error}")
