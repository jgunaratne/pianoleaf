#!/usr/bin/env python3
"""Fetches the grand piano and writes it to public/samples as the "grand" instrument.

    python3 tools/fetch_piano.py

The recordings are the Salamander Grand Piano V3 by Alexander Holm (a Yamaha C5),
licensed CC BY 3.0: https://github.com/sfzinstruments/SalamanderGrandPiano
Keep the credit in README.md when you ship the app.

This takes every third note from A0 to C8 at eight of the sixteen loudness
levels, in stereo, and the key-release sound of all 88 keys. Each note is
centred between the speakers, cut to the length a note is realistically held
and stored as AAC. The originals are kept in tools/.cache so that a re-run
downloads nothing.

Needs python3 and ffmpeg.
"""

import array
import concurrent.futures
import json
import math
import pathlib
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "public" / "samples"
CACHE = ROOT / "tools" / ".cache" / "salamander"
MANIFEST = OUT / "manifest.json"
SOURCE = (
    "https://raw.githubusercontent.com/sfzinstruments/SalamanderGrandPiano"
    "/master/Samples"
)
INSTRUMENT = "grand"

NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
# Every minor third from A0 (MIDI 21) to C8 (108), as the piano was recorded.
NOTES = list(range(21, 109, 3))
# Salamander loudness level -> the hardest touch (0...1) that recording is used
# for. Levels 4, 9 and 14 keep the touch they had when they were the only three.
LAYERS = {2: 0.35, 4: 0.5, 6: 0.65, 8: 0.8, 9: 0.88, 11: 0.93, 13: 0.98, 14: 1.0}
# The levels the app reads ahead; it fetches the others when they are first needed.
CORE_LEVELS = (4, 9, 14)
# Quiet levels are brought half-way up toward the loud one: the app also turns
# soft notes down, and the full recorded difference on top of that would make
# them inaudible.
LEVEL_COMPENSATION = 0.5
# The key-release sounds are rel1 (A0) to rel88 (C8).
RELEASE_KEYS = list(range(21, 109))
# How loud the library plays a release sound against a note, in decibels.
RELEASE_VOLUME_DB = -37.0
NOTE_BITRATE = "192k"
RELEASE_BITRATE = "96k"
WORKERS = 8
# The two microphones sat close above the strings, so from note to note one or
# the other is much the louder and the piano would jump from side to side. Each
# note is therefore centred; this is the most either channel is turned up or down.
MAX_BALANCE_DB = 9.0
BALANCE_SECONDS = 3
BALANCE_RATE = 12000


def note_name(midi: int) -> str:
  """Returns the library's name for a MIDI note, such as C4 for 60."""
  return f"{NAMES[midi % 12]}{midi // 12 - 1}"


def seconds_to_keep(midi: int) -> float:
  """Returns how much of a note to keep; low strings ring far longer."""
  if midi < 48:
    return 10.0
  if midi < 72:
    return 8.0
  if midi < 90:
    return 6.0
  return 4.0


def download(name: str) -> pathlib.Path:
  """Downloads one recording into the cache unless it is already there."""
  target = CACHE / name
  if target.exists() and target.stat().st_size > 1000:
    return target
  CACHE.mkdir(parents=True, exist_ok=True)
  url = f"{SOURCE}/{urllib.parse.quote(name)}"
  try:
    with urllib.request.urlopen(url, timeout=120) as response:
      data = response.read()
  except (urllib.error.URLError, OSError) as error:
    raise RuntimeError(f"could not download {name}: {error}") from None
  if not data.startswith(b"fLaC"):
    raise RuntimeError(f"{name} is not a FLAC file ({len(data)} bytes)")
  target.write_bytes(data)
  return target


def balance(path: pathlib.Path) -> str:
  """Returns the ffmpeg filter that centres a note between the speakers.

  Both channels are brought to the same loudness without changing the loudness
  of the two together. Where the channels mostly oppose each other, one is
  turned over, so that they do not cancel when heard through one speaker.

  Args:
    path: The stereo recording to measure.
  """
  raw = subprocess.run(
      ["ffmpeg", "-v", "error", "-nostdin", "-i", str(path),
       "-t", str(BALANCE_SECONDS), "-f", "s16le", "-ac", "2",
       "-ar", str(BALANCE_RATE), "-"],
      check=True, capture_output=True).stdout
  samples = array.array("h")
  samples.frombytes(raw[:len(raw) // 4 * 4])
  if sys.byteorder == "big":
    samples.byteswap()
  left = samples[0::2]
  right = samples[1::2]
  left_power = sum(v * v for v in left)
  right_power = sum(v * v for v in right)
  if left_power == 0 or right_power == 0:
    raise RuntimeError(f"{path.name} has a silent channel")
  together = sum(a * b for a, b in zip(left, right))
  mean = (left_power + right_power) / 2
  limit = 10 ** (MAX_BALANCE_DB / 20)
  left_gain = min(limit, max(1 / limit, math.sqrt(mean / left_power)))
  right_gain = min(limit, max(1 / limit, math.sqrt(mean / right_power)))
  if together < 0:
    right_gain = -right_gain
  return f"pan=stereo|c0={left_gain:.4f}*c0|c1={right_gain:.4f}*c1"


def strike_loudness(path: pathlib.Path) -> float:
  """Returns how loud the start of an encoded note is, in dBFS.

  It is measured over the first half second, which is what is heard when a key
  is struck again and again.

  Args:
    path: The encoded note, which begins as the hammer strikes.
  """
  raw = subprocess.run(
      ["ffmpeg", "-v", "error", "-nostdin", "-i", str(path), "-t", "0.5",
       "-f", "s16le", "-ac", "2", "-ar", str(BALANCE_RATE), "-"],
      check=True, capture_output=True).stdout
  samples = array.array("h")
  samples.frombytes(raw[:len(raw) // 2 * 2])
  if sys.byteorder == "big":
    samples.byteswap()
  power = sum(v * v for v in samples) / max(1, len(samples))
  return 10 * math.log10(max(1.0, power) / 32768 ** 2)


def peak_db(path: pathlib.Path, centred: str) -> float:
  """Returns the peak level across both channels once centred, in dBFS."""
  stderr = subprocess.run(
      ["ffmpeg", "-hide_banner", "-nostdin", "-i", str(path),
       "-af", f"{centred},volumedetect", "-f", "null", "-"],
      check=True, capture_output=True, text=True).stderr
  match = re.search(r"max_volume: (-?[\d.]+) dB", stderr)
  if match is None:
    raise RuntimeError(f"could not measure {path.name}")
  return float(match.group(1))


def duration(path: pathlib.Path) -> float:
  """Returns the length of a recording in seconds."""
  out = subprocess.run(
      ["ffprobe", "-v", "error", "-show_entries", "format=duration",
       "-of", "csv=p=0", str(path)],
      check=True, capture_output=True, text=True).stdout
  return float(out)


def encode_note(source: pathlib.Path, target: pathlib.Path, midi: int,
                centred: str, gain: float) -> None:
  """Writes one note in stereo, centred, trimmed, levelled and faded out."""
  keep = min(seconds_to_keep(midi), duration(source))
  fade = min(1.5, keep / 3)
  # Cut the silence before the hammer strikes, so the note sounds the moment
  # the key is touched. ffmpeg's default AAC coder occasionally mangles a sharp
  # attack; its "fast" coder does not, at the same size.
  filters = (
      f"{centred},silenceremove=start_periods=1:start_threshold=-55dB,"
      f"volume={gain:.2f}dB,afade=t=out:st={keep - fade:.3f}:d={fade:.3f}")
  subprocess.run(
      ["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(source),
       "-t", f"{keep:.3f}", "-af", filters, "-ac", "2", "-c:a", "aac",
       "-aac_coder", "fast", "-b:a", NOTE_BITRATE, str(target)],
      check=True, capture_output=True)


def encode_release(source: pathlib.Path, target: pathlib.Path) -> None:
  """Writes one key-release sound as recorded."""
  subprocess.run(
      ["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(source),
       "-ac", "2", "-c:a", "aac", "-aac_coder", "fast",
       "-b:a", RELEASE_BITRATE, str(target)],
      check=True, capture_output=True)


def main() -> None:
  """Downloads, encodes and lists the piano in the manifest."""
  notes = {(midi, level): f"{note_name(midi)}v{level}.flac"
           for midi in NOTES for level in LAYERS}
  releases = {midi: f"rel{midi - 20}.flac" for midi in RELEASE_KEYS}
  names = sorted(set(notes.values()) | set(releases.values()))
  print(f"Downloading {len(names)} recordings "
        f"(cached in {CACHE.relative_to(ROOT)})")
  with concurrent.futures.ThreadPoolExecutor(WORKERS) as pool:
    paths = dict(zip(names, pool.map(download, names)))
    sources = {key: paths[name] for key, name in notes.items()}

    # One gain per loudness level, so the notes of a level keep their balance.
    keys = sorted(sources)
    centred = dict(zip(keys, pool.map(balance, [sources[k] for k in keys])))
    measured = dict(zip(keys, pool.map(
        peak_db, [sources[k] for k in keys], [centred[k] for k in keys])))
    peaks = {level: sorted(measured[(midi, level)] for midi in NOTES)
             for level in LAYERS}
    loudest = max(LAYERS)
    top_peak = peaks[loudest][-1]
    median = {level: values[len(values) // 2]
              for level, values in peaks.items()}
    gains = {}
    for level in sorted(LAYERS):
      lift = LEVEL_COMPENSATION * (median[loudest] - median[level])
      # Never let the loudest note of this level clip. AAC encoding overshoots
      # the peak by a decibel or two, so aim for -3 dBFS.
      gains[level] = min(-3.0 - top_peak + lift, -3.0 - peaks[level][-1])
      print(f"  level {level}: median peak {median[level]:.1f} dBFS, "
            f"gain {gains[level]:+.1f} dB")

    OUT.mkdir(parents=True, exist_ok=True)
    # Earlier runs may have written levels that are no longer used.
    for stale in OUT.glob(f"{INSTRUMENT}_*.m4a"):
      stale.unlink()
    jobs = []
    entries = []
    for midi, level in keys:
      name = f"{INSTRUMENT}_{midi}_{level}.m4a"
      jobs.append(pool.submit(encode_note, sources[(midi, level)], OUT / name,
                              midi, centred[(midi, level)], gains[level]))
      entry = {"file": name, "root": float(midi), "layer": LAYERS[level]}
      if level in CORE_LEVELS:
        entry["core"] = True
      entries.append(entry)
    release_entries = []
    for midi in RELEASE_KEYS:
      name = f"{INSTRUMENT}_release_{midi}.m4a"
      jobs.append(pool.submit(encode_release, paths[releases[midi]],
                              OUT / name))
      release_entries.append({"file": name, "key": midi})
    for job in jobs:
      job.result()
    # The app uses the loudness to match a neighbouring note's recording to a
    # note's own when it plays the neighbour in its place on a repeated strike.
    measured_loudness = pool.map(strike_loudness,
                                 [OUT / entry["file"] for entry in entries])
    for entry, loudness in zip(entries, measured_loudness):
      entry["loudness"] = round(loudness, 1)

  try:
    manifest = json.loads(MANIFEST.read_text())
  except (OSError, ValueError):
    manifest = {}
  manifest.setdefault("instruments", {})[INSTRUMENT] = entries
  # The release sounds are stored at full level. A note is played with the
  # loudest level's gain, so the release sound gets that gain too.
  manifest.setdefault("releases", {})[INSTRUMENT] = {
      "gainDb": round(RELEASE_VOLUME_DB + gains[loudest], 2),
      "files": release_entries,
  }
  MANIFEST.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
  note_bytes = sum((OUT / e["file"]).stat().st_size for e in entries)
  core_bytes = sum((OUT / e["file"]).stat().st_size
                   for e in entries if e.get("core"))
  release_bytes = sum((OUT / e["file"]).stat().st_size
                      for e in release_entries)
  print(f"Wrote {len(entries)} notes, {note_bytes / 1e6:.1f} MB "
        f"({core_bytes / 1e6:.1f} MB read ahead), and "
        f"{len(release_entries)} release sounds, {release_bytes / 1e6:.1f} MB")


if __name__ == "__main__":
  try:
    main()
  except (RuntimeError, subprocess.CalledProcessError) as error:
    sys.exit(f"Failed: {error}")
