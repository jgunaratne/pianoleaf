# Pianoleaf

A 61-key piano that writes what you play on a staff. Choose one of 42 songs and it plays
along, lighting each key as it sounds. There is a web version, and an app for iPhone, iPad
and Mac.

![The web version playing a song](docs/screenshot.png)

- Play by touch, mouse or computer keyboard (`A` to `;`, with `Z` and `X` to change octave).
- 18 instruments: a grand piano, harpsichord, church organ, strings, woodwind, brass, harp
  and 1980s synthesisers.
- Slow songs down, jump to any place in them, and choose an instrument for each part.
- Import your own MIDI files, or have a new 32-bar song written for you.
- The app also has drums and bass, backing tracks, and voice recording that is tuned to the
  song.

## Web

Needs Node.js 22 or later.

```bash
cd web
npm install
npm run dev
```

`npm run build` writes a static site to `web/dist` that works from any folder on any web
server. `npm run check` runs the linter, the tests and a build, as GitHub does for every push.

| Folder | Contents |
|---|---|
| `src/audio/` | MIDI files, recordings, playback, reverb and the song writer |
| `src/state/` | The keyboard and song player, the song library, and saved choices |
| `src/components/` | The controls, staff and keyboard |

## iPhone, iPad and Mac

Open `apple/Pianoleaf.xcodeproj` in Xcode 16 or later, choose an iPhone, an iPad or
**My Mac (Mac Catalyst)**, and press Run. To run on a real device, set your team under
Signing & Capabilities. It needs iOS 17, iPadOS 17 or macOS 14.

Drums and bass are synthesised. No backing tracks are included; import your own audio files.

Press Command-U to run the tests. New files are added to the project by putting them in a folder.

| Folder | Contents |
|---|---|
| `Pianoleaf/App/` | The app itself, and the model that connects the parts below |
| `Pianoleaf/Audio/` | The sound engine, instruments, recordings and reverb |
| `Pianoleaf/Keyboard/` | The keys being played and the notes on the staff |
| `Pianoleaf/Songs/` | MIDI files, the song library, the player and the song writer |
| `Pianoleaf/PlayAlong/` | The beat, backing tracks and voice recording |
| `Pianoleaf/Views/` | Everything on screen |

## Layout

| Folder | Contents |
|---|---|
| `web/` | The web version: TypeScript, React and Web Audio |
| `apple/` | The iPhone, iPad and Mac app: SwiftUI and AVFoundation, no packages |
| `shared/Songs/` | The songs, used by both. `web/public/songs` is a link to this folder. |

To add a song for everyone, put a `.mid` file in `shared/Songs` and describe it in
`songs.json`. `sections` there sets the speed from a given second of the file, because many
of the scores are not at their usual tempo.

On Windows, turn on Git's `core.symlinks` before cloning, or the web version will have no
songs.

## Rebuilding the recordings

The recordings are included. These scripts recreate them, and need Python 3 and ffmpeg:

| Script | Makes |
|---|---|
| `web/tools/fetch_piano.py` | The web grand piano: stereo, eight loudness levels, 37 MB |
| `apple/tools/fetch_piano.py` | The app's grand piano: mono, three loudness levels, 8 MB |
| `apple/tools/fetch_instruments.py` | Harpsichord, organ, strings, woodwind, brass and harp |
| `apple/tools/make_synths.py` | The synthesisers |

The last two write to `apple/Samples`; the web version uses copies of the same files.

To check the sound without speakers, run `npm run dev` and open `/tools/soundcheck.html`. It
reports loudness and stereo balance for a set of test notes.

## Licence

The code is under the [MIT License](LICENSE). The recordings and songs have their own
licences, listed in [CREDITS.md](CREDITS.md).

This is a personal project. The views, code and opinions expressed here are my own and do not
represent those of my current or past employers.
