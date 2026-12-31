#!/usr/bin/env python3
"""Fetches real recorded instruments and writes them to Pianoleaf/Samples.

    python3 tools/fetch_instruments.py                 # all of them
    python3 tools/fetch_instruments.py harpsichord     # just one

The recordings are from two libraries by Versilian Studios, both released under CC0
(public domain), so no credit is required:
  VSCO 2 Community Edition  https://github.com/sgossner/VSCO-2-CE
  VCSL                      https://github.com/sgossner/VCSL

  orchestra    the sustained violin, viola and cello sections, each covering the part of
               the keyboard it plays in an orchestra: cellos at the bottom, violas in the
               middle, violins on top
  violin       a solo violin, bowed with vibrato, from its lowest note (G3) up to C7
  harpsichord  a French double-manual harpsichord
  churchorgan  a church pipe organ, full registration (sampled by Simon Dalzell of Ivy Audio)
  flute, oboe, clarinet, bassoon        solo woodwinds, sustained
  trumpet, horn, trombone, tuba         solo brass, sustained
  harp         a concert harp
  orchestrashort, violinshort           the same strings playing short, bounced bow strokes
               (spiccato); the app uses these for fast notes in a song

Downloads (about 400 MB in all) are kept in tools/.cache. Each recording is cut to a few
seconds, reduced to one channel and stored as AAC, about 15 MB in the app.

The bowed recordings are performances, not machine-made tones: the players swell into
each note, drift louder and softer while holding it, and no two notes are equally loud.
Played from a keyboard that sounds uneven and slow to speak, so each bowed recording is
shaped here: the slow swell at the start is cut, the level is evened out across the held
part, the note is cut where the players stop, and every note is brought to the same
loudness. The app then loops the steady part for as long as the key is held.

Needs python3 and ffmpeg.
"""

import array
import json
import math
import multiprocessing
import re
import subprocess
import sys
import urllib.error
import urllib.request
import wave
from pathlib import Path

from pitch import pitch_at

# ffmpeg's default AAC coder occasionally mangles a sharp attack (a hammer strike came out
# 4 dB too loud and distorted); its "fast" coder does not, at the same size.
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Pianoleaf" / "Samples"
CACHE = ROOT / "tools" / ".cache"
MANIFEST = OUT / "manifest.json"

NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
SECTION_FILE = r"_(?P<note>[A-G]#?)(?P<octave>\d)_(?P<tag>v\d)(?:_1)?\.wav$"

# Each instrument is built from one or more folders. For each folder:
#   low, high  the MIDI notes taken from it (G3 is 55, G4 is 67)
#   c0         the MIDI number of the note its file names call C0. Libraries differ: the
#              usual numbering makes it 12 (C4 = middle C = 60); these section recordings
#              and the harpsichord number octaves one lower, making it 24. None means
#              "measure a few recordings and work it out".
# `tags` lists a folder's loudness levels in order of preference; each note uses the first
# one it was recorded at.
#   file       a pattern for the file name with groups `note`, `octave` and, when the
#              folder has more than one loudness level, `tag`
SHORT_FILE = r"_(?P<note>[A-G]#?)(?P<octave>\d)_(?P<tag>v\d)_(?:rr1|RR1)\.wav$"
WIND_FILE = r"_(?P<note>[A-G]#?)(?P<octave>\d)_(?P<tag>v\d)_(?:1|rr1|Main|rr1_sum|rr1_Mid)\.wav$"


def sustained(path, tags):
    """A solo wind or brass instrument: sustained notes, shaped like the bowed strings."""
    return {"repo": "sgossner/VSCO-2-CE", "seconds": 8.0, "bowed": True, "tags": tags,
            "folders": [{"path": path, "low": 0, "high": 127, "c0": None, "file": WIND_FILE}]}


INSTRUMENTS = {
    "orchestra": {
        "repo": "sgossner/VSCO-2-CE", "seconds": 8.0, "bowed": True, "tags": ["v3", "v2"],
        "folders": [
            {"path": "Strings/Cello Section/susvib", "low": 0, "high": 54, "c0": 24, "file": SECTION_FILE},
            {"path": "Strings/Viola Section/susvib", "low": 55, "high": 66, "c0": 24, "file": SECTION_FILE},
            {"path": "Strings/Violin Section/susVib", "low": 67, "high": 127, "c0": 24, "file": SECTION_FILE},
        ],
    },
    "violin": {
        "repo": "sgossner/VSCO-2-CE", "seconds": 8.0, "bowed": True, "tags": ["f"],
        "folders": [
            {"path": "Strings/Solo Violin/Arco Vib", "low": 0, "high": 127, "c0": 12,
             "file": r"_(?P<note>[A-G]#?)(?P<octave>\d)_(?P<tag>[fp])\.wav$"},
        ],
    },
    "harpsichord": {
        "repo": "sgossner/VCSL", "seconds": 6.0, "bowed": False, "tags": [None],
        "folders": [
            {"path": "Chordophones/Zithers/Harpsichord, French/Sustains", "low": 0, "high": 127, "c0": 24,
             "file": r"_Normal_(?P<note>[A-G]#?)(?P<octave>\d)_rr1_Main\.wav$"},
        ],
    },
    "flute": sustained("Woodwinds/Flute/susvib", ["v1"]),
    "oboe": sustained("Woodwinds/Oboe/Vib", ["v3", "v2", "v1"]),
    "clarinet": sustained("Woodwinds/Clarinet/susLong", ["v3", "v2", "v1"]),
    "bassoon": sustained("Woodwinds/Bassoon/sus", ["v2", "v1"]),
    # The loudest brass recordings are harsh; prefer the medium ones.
    "trumpet": sustained("Brass/Trumpet/sus", ["v2", "v3", "v1"]),
    "horn": sustained("Brass/F Horn/sus", ["v2", "v3", "v1"]),
    "trombone": sustained("Brass/Tenor Trombone/sus", ["v2", "v3", "v1"]),
    "tuba": sustained("Brass/Tuba/sus", ["v2", "v3", "v1"]),
    "harp": {
        "repo": "sgossner/VSCO-2-CE", "seconds": 6.0, "bowed": False, "tags": ["mf", "f", "mp"],
        "folders": [{"path": "Strings/Harp", "low": 0, "high": 127, "c0": None,
                     "file": r"KSHarp_(?P<note>[A-G]#?)(?P<octave>\d)_(?P<tag>mf|f|mp)\.wav$"}],
    },
    # Short bow strokes. Quieter than a plucked note at the same peak would suggest, so that
    # they sit level with the sustained strings.
    "orchestrashort": {
        "repo": "sgossner/VSCO-2-CE", "seconds": 1.5, "bowed": False, "tags": ["v2", "v1"], "peak": 0.5, "trim": 0.15,
        "folders": [
            {"path": "Strings/Cello Section/spic", "low": 0, "high": 54, "c0": None, "file": SHORT_FILE},
            {"path": "Strings/Viola Section/spic", "low": 55, "high": 66, "c0": None, "file": SHORT_FILE},
            {"path": "Strings/Violin Section/Spic", "low": 67, "high": 127, "c0": None, "file": SHORT_FILE},
        ],
    },
    "violinshort": {
        "repo": "sgossner/VSCO-2-CE", "seconds": 1.5, "bowed": False, "tags": ["v2", "v1"], "peak": 0.5, "trim": 0.15,
        "folders": [{"path": "Strings/Solo Violin/spic", "low": 0, "high": 127, "c0": None, "file": SHORT_FILE}],
    },
    "churchorgan": {
        # An organ sounds several ranks of pipes an octave apart on every key, so its pitch
        # can read an octave out; only the fine tuning of the reading is used.
        "repo": "sgossner/VCSL", "seconds": 7.0, "bowed": False, "tags": [None], "ranks": True,
        "folders": [
            {"path": "Aerophones/Edge-blown Aerophones/Pipe Organ/Loud", "low": 0, "high": 127, "c0": 24,
             "file": r"Rode_Man3Open_(?P<note>[A-G]#?)(?P<octave>\d)\.wav$"},
        ],
    },
}
# `tags` picks the loudness level to use where a folder has several. The bowed instruments
# use only their loud recordings: the soft ones take up to two seconds to swell in, which
# is unplayable from a keyboard. The app makes a softer touch quieter and mellower instead.
RATE = 44100
# Loudness (RMS) every bowed note is brought to, in dBFS.
BOWED_LEVEL = -18.0



def fetch(url, timeout=180):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as response:
            return response.read()
    except (urllib.error.URLError, OSError) as error:
        raise RuntimeError(f"could not fetch {url}: {error}") from None


def library_files(repo):
    """Every file path in a library, from GitHub (cached)."""
    listing = CACHE / repo.split("/")[1] / "tree.json"
    if not listing.exists():
        listing.parent.mkdir(parents=True, exist_ok=True)
        listing.write_bytes(fetch(f"https://api.github.com/repos/{repo}/git/trees/master?recursive=1"))
    tree = json.loads(listing.read_text())
    if "tree" not in tree:
        listing.unlink()
        raise RuntimeError(f"GitHub did not list {repo}: {str(tree)[:200]}")
    return [entry["path"] for entry in tree["tree"] if entry["type"] == "blob"]


def download(repo, path):
    target = CACHE / repo.split("/")[1] / path.replace("/", "__").replace(" ", "_").replace(",", "")
    if target.exists() and target.stat().st_size > 1000:
        return target
    data = fetch(f"https://raw.githubusercontent.com/{repo}/master/{urllib.request.quote(path)}")
    if not data.startswith(b"RIFF"):
        raise RuntimeError(f"{path} is not a WAV file ({len(data)} bytes)")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(data)
    return target


def decode(path):
    """The left channel of an audio file as floats in -1...1.

    These recordings are stereo with the microphones far apart, so the two channels barely
    resemble each other. Adding them together to make mono cancels some frequencies and
    reinforces others, which makes an instrument sound hollow. One microphone on its own
    is a true mono recording.
    """
    out = subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-i", str(path), "-af", "pan=mono|c0=c0",
                          "-ar", str(RATE), "-f", "s16le", "-"], check=True, capture_output=True).stdout
    pcm = array.array("h")
    pcm.frombytes(out[:len(out) // 2 * 2])
    if sys.byteorder == "big":
        pcm.byteswap()
    return [value / 32768.0 for value in pcm]


def write_m4a(samples, target):
    pcm = array.array("h", (max(-32767, min(32767, int(round(value * 32767)))) for value in samples))
    if sys.byteorder == "big":
        pcm.byteswap()
    scratch = target.with_suffix(".wav")
    with wave.open(str(scratch), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(pcm.tobytes())
    subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(scratch),
                    "-c:a", "aac", "-aac_coder", "fast", "-b:a", "96k", str(target)], check=True, capture_output=True)
    scratch.unlink()


def db(ratio):
    return 20 * math.log10(max(ratio, 1e-9))


def loudness(samples, hop, window):
    """RMS level of `samples` in a window centred on every `hop`-th sample."""
    sums = [0.0]
    for value in samples:
        sums.append(sums[-1] + value * value)
    levels = []
    for centre in range(0, len(samples), hop):
        low = max(0, centre - window // 2)
        high = min(len(samples), centre + window // 2)
        levels.append(math.sqrt((sums[high] - sums[low]) / max(1, high - low)))
    return levels


def shape_bowed(samples, seconds):
    """Turns a bowed performance of one note into an even, immediate, loopable note.

    Returns (samples, report). See the top of this file for why.
    """
    hop = RATE // 100  # 10 ms
    fast = loudness(samples, hop, RATE // 20)
    loud = sorted(level for level in fast if level > max(fast) * 0.1)
    held = loud[len(loud) // 2]  # the typical level while the note is held

    # Start where the note has swelled to within 12 dB of its held level, less 15 ms.
    first = next(index for index, level in enumerate(fast) if level >= held * 0.25)
    start = max(0, first * hop - RATE * 15 // 1000)
    # End where it last was within 6 dB of its held level, but keep at most `seconds`.
    last = max(index for index, level in enumerate(fast) if level >= held * 0.5)
    end = min(len(samples), last * hop, start + int(seconds * RATE))
    cut = samples[start:end]

    # Even out slow swells: divide by the level measured over 600 ms, within +/-8 dB.
    # Anything quicker than that (the life in the bowing, the vibrato) is left alone.
    slow = loudness(cut, hop, RATE * 6 // 10)
    shaped = []
    for index, value in enumerate(cut):
        place = index / hop
        low = min(len(slow) - 1, int(place))
        high = min(len(slow) - 1, low + 1)
        level = slow[low] + (slow[high] - slow[low]) * (place - low)
        gain = min(2.5, max(0.4, held / level)) if level > 0 else 1.0
        shaped.append(value * gain)

    # Bring every note to the same loudness, without clipping.
    rms = math.sqrt(sum(value * value for value in shaped) / len(shaped))
    scale = 10 ** (BOWED_LEVEL / 20) / rms
    peak = max(abs(value) for value in shaped)
    scale = min(scale, 0.84 / peak)
    fade_in = RATE * 8 // 1000
    fade_out = RATE * 60 // 1000
    out = []
    for index, value in enumerate(shaped):
        value *= scale
        if index < fade_in:
            value *= index / fade_in
        remaining = len(shaped) - 1 - index
        if remaining < fade_out:
            value *= remaining / fade_out
        out.append(value)
    after = loudness(out, hop, RATE // 2)[50:-50] or [0.0]
    report = {"cut_start": start / RATE, "seconds": len(out) / RATE, "level": db(rms * scale),
              "spread": db(max(after) / max(min(after), 1e-9))}
    return out, report


def convert(job):
    """Builds one recording; returns its manifest entry and a report."""
    instrument, midi, source, seconds, bowed = job
    name = f"{instrument}_{midi}.m4a"
    target = OUT / name
    samples = decode(source)
    if bowed:
        samples, report = shape_bowed(samples, seconds)
    else:
        # A plucked or struck note: cut the silence before it, keep the first few seconds,
        # and bring its peak to -2 dBFS so every key is equally loud.
        peak = max(abs(value) for value in samples)
        # Short bow strokes begin with a moment of quiet bow noise; cut in closer to the
        # stroke itself (15% of the peak, less 3 ms) so that fast notes land on time.
        threshold = INSTRUMENTS[instrument].get("trim", 0.003)
        first = next(index for index, value in enumerate(samples) if abs(value) > peak * threshold)
        if threshold > 0.01:
            first = max(0, first - RATE * 3 // 1000)
        samples = samples[first:first + int(seconds * RATE)]
        scale = INSTRUMENTS[instrument].get("peak", 0.79) / peak
        fade = min(RATE // 2, max(1, len(samples) // 3))
        rise = RATE * 2 // 1000   # two milliseconds, so that a cut-in start does not click
        samples = [value * scale * min(1.0, (index + 1) / rise, (len(samples) - 1 - index) / fade)
                   for index, value in enumerate(samples)]
        report = {"cut_start": first / RATE, "seconds": len(samples) / RATE,
                  "level": db(math.sqrt(sum(v * v for v in samples) / len(samples))), "spread": 0.0}
    write_m4a(samples, target)

    # Real instruments are never exactly in tune. Use the measured pitch when it is clear
    # and close to the written note; otherwise trust the written note. A single reading can
    # catch a moment when an overtone dominates, so take the middle one of several.
    readings = [pitch_at(samples, int(len(samples) * place), midi) for place in (0.15, 0.3, 0.45, 0.6)]
    readings = sorted(reading for reading in readings if reading is not None)
    measured = readings[len(readings) // 2] if readings else None
    report.update(name=name, midi=midi, measured=measured, size=target.stat().st_size)
    return report


def detect_c0(repo, folder, paths):
    """Works out which MIDI note a folder's file names call C0, by measuring a few recordings."""
    matches = sorted(path for path in paths
                     if path.startswith(folder["path"] + "/") and re.search(folder["file"], path))
    votes = []
    for path in matches[len(matches) // 5::max(1, len(matches) // 5)][:5]:
        match = re.search(folder["file"], path)
        guess = 12 + NAMES.index(match["note"]) + 12 * int(match["octave"])
        samples = decode(download(repo, path))
        readings = [pitch_at(samples, int(len(samples) * place), guess) for place in (0.2, 0.35, 0.5)]
        readings = sorted(reading for reading in readings if reading is not None)
        if readings:
            votes.append(round((readings[len(readings) // 2] - guess) / 12))
    if not votes:
        raise RuntimeError(f"could not measure the pitch of any recording in {folder['path']}")
    c0 = 12 + 12 * sorted(votes)[len(votes) // 2]
    print(f"  {folder['path']}: file names call MIDI {c0} \"C0\" (votes {votes})")
    return c0


def build(instrument):
    config = INSTRUMENTS[instrument]
    repo = config["repo"]
    paths = library_files(repo)
    wanted = {}   # MIDI note -> (preference, path)
    for folder in config["folders"]:
        c0 = folder["c0"] if folder["c0"] is not None else detect_c0(repo, folder, paths)
        for path in paths:
            match = re.search(folder["file"], path) if path.startswith(folder["path"] + "/") else None
            if not match:
                continue
            midi = c0 + NAMES.index(match["note"]) + 12 * int(match["octave"])
            tag = match.groupdict().get("tag")
            if not folder["low"] <= midi <= folder["high"] or tag not in config["tags"]:
                continue
            preference = config["tags"].index(tag)
            if midi not in wanted or preference < wanted[midi][0]:
                wanted[midi] = (preference, path)
    if not wanted:
        raise RuntimeError(f"no recordings matched for {instrument}")
    print(f"{instrument}: downloading {len(wanted)} recordings (cached in {CACHE.relative_to(ROOT)})")
    jobs = [(instrument, midi, download(repo, path), config["seconds"], config["bowed"])
            for midi, (_, path) in sorted(wanted.items())]

    OUT.mkdir(parents=True, exist_ok=True)
    with multiprocessing.Pool() as pool:
        reports = pool.map(convert, jobs)

    entries = []
    unmeasured = 0
    for report in reports:
        midi, measured = report["midi"], report["measured"]
        # Where the octave was worked out by measuring, or an organ sounds several octaves
        # at once, only the fine tuning of each reading is used.
        if measured is not None and (config.get("ranks") or any(f["c0"] is None for f in config["folders"])):
            measured = midi + (measured - midi + 6) % 12 - 6
        if measured is not None and abs(abs(measured - midi) - 12) < 0.5:
            raise RuntimeError(f"{report['name']} sounds an octave from its file name (MIDI {measured:.2f}); "
                               f"`c0` for its folder is wrong")
        close = measured is not None and abs(measured - midi) < 0.5
        unmeasured += not close
        entries.append({"file": report["name"], "root": round(measured, 3) if close else float(midi)})
        print(f"  {report['name']:22s} {report['seconds']:4.1f} s, cut {report['cut_start'] * 1000:4.0f} ms from the start, "
              f"level {report['level']:5.1f} dBFS, varies {report['spread']:3.1f} dB while held, "
              f"MIDI {entries[-1]['root']:.2f}")

    try:
        manifest = json.loads(MANIFEST.read_text())
    except (OSError, ValueError):
        manifest = {}
    manifest.setdefault("instruments", {})[instrument] = entries
    # Remove recordings left over from an earlier run with a different selection.
    keep = {entry["file"] for entry in entries}
    for stale in OUT.glob(f"{instrument}_*.m4a"):
        if stale.name not in keep:
            stale.unlink()
    MANIFEST.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    total = sum(report["size"] for report in reports)
    offsets = [abs(entry["root"] - round(entry["root"])) * 100 for entry in entries]
    shortest = min(report["seconds"] for report in reports)
    print(f"  wrote {len(entries)} recordings, {total / 1e6:.1f} MB; notes MIDI {reports[0]['midi']} to {reports[-1]['midi']}; "
          f"shortest {shortest:.1f} s; tuning within {max(offsets):.0f} cents; "
          f"pitch not measurable for {unmeasured} (written note used)")


def main():
    names = sys.argv[1:] or list(INSTRUMENTS)
    unknown = [name for name in names if name not in INSTRUMENTS]
    if unknown:
        sys.exit(f"Unknown instrument: {', '.join(unknown)}. Choose from {', '.join(INSTRUMENTS)}.")
    for name in names:
        build(name)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f"Failed: {error}")
