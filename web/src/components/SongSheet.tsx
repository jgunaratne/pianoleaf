import { useRef, useState } from 'react';
import { Check, Search, Trash2, Upload, Volume2 } from 'lucide-react';
import type { Song } from '../audio/song.ts';
import {
  ALL_MUSIC_MOODS,
  ALL_MUSIC_STYLES,
  MUSIC_MOOD_TITLES,
  MUSIC_STYLE_TITLES,
  type MusicMood,
  type MusicStyle,
} from '../audio/musicGenerator.ts';
import type { PianoController, PianoSnapshot } from '../state/pianoController.ts';
import { Sheet } from './Sheet.tsx';

interface SongSheetProps {
  controller: PianoController;
  state: PianoSnapshot;
  onClose: () => void;
}

/** Public domain sources are credited once, under the list; other licences stay on the song. */
function shortDetail(detail: string): string {
  return detail.replace(/( ·|,) Mutopia Project, public domain$/, '').replace(/, public domain$/, '');
}

export function SongSheet({ controller, state, onClose }: SongSheetProps) {
  const [style, setStyle] = useState<MusicStyle>('ballad');
  const [mood, setMood] = useState<MusicMood>('happy');
  const [query, setQuery] = useState('');
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  const wanted = query.trim().toLowerCase();
  const matches = (s: Song): boolean => `${s.title} ${s.detail}`.toLowerCase().includes(wanted);
  const included = state.songs.filter((s) => !s.isImported && matches(s));
  const yours = state.songs.filter((s) => s.isImported && matches(s));

  const row = (song: Song) => (
    <li key={song.id}>
      <button
        type="button"
        className="row"
        aria-current={song.id === state.currentSongId || undefined}
        onClick={() => {
          void controller.selectSong(song);
          onClose();
        }}
      >
        <span className="row-text">
          <span className="row-title">{song.title}</span>
          <span className="row-detail">{shortDetail(song.detail)}</span>
        </span>
        {song.id === state.currentSongId &&
          (state.songPlaying ? (
            <Volume2 size={16} aria-label="Playing" />
          ) : (
            <Check size={16} aria-label="Selected" />
          ))}
      </button>
      {song.isImported && (
        <button
          type="button"
          className="btn icon"
          onClick={() => void controller.removeSong(song)}
          aria-label={`Remove ${song.title}`}
          title="Remove"
        >
          <Trash2 size={16} />
        </button>
      )}
    </li>
  );

  return (
    <Sheet title="Songs" onClose={onClose}>
      <div className="song-tools">
        <label className="search">
          <Search size={16} aria-hidden="true" />
          <input
            type="search"
            placeholder="Title or composer"
            aria-label="Search songs"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </label>
        <button type="button" className="btn" onClick={() => fileInputRef.current?.click()}>
          <Upload size={16} />
          Import MIDI
        </button>
      </div>

      {wanted === '' && (
        <section className="compose">
          <h3>Write a new song</h3>
          <div className="compose-controls">
            <select aria-label="Style" value={style} onChange={(e) => setStyle(e.target.value as MusicStyle)}>
              {ALL_MUSIC_STYLES.map((s) => (
                <option key={s} value={s}>
                  {MUSIC_STYLE_TITLES[s]}
                </option>
              ))}
            </select>
            <select aria-label="Mood" value={mood} onChange={(e) => setMood(e.target.value as MusicMood)}>
              {ALL_MUSIC_MOODS.map((m) => (
                <option key={m} value={m}>
                  {MUSIC_MOOD_TITLES[m]}
                </option>
              ))}
            </select>
            <button
              type="button"
              className="btn primary"
              onClick={() => {
                void controller.generateAndPlaySong(style, mood);
                onClose();
              }}
            >
              Write and play
            </button>
          </div>
        </section>
      )}

      {yours.length > 0 && (
        <section>
          <h3>Your songs</h3>
          <ul className="rows">{yours.map(row)}</ul>
        </section>
      )}

      {included.length > 0 && (
        <section>
          <h3>Included songs</h3>
          <ul className="rows">{included.map(row)}</ul>
          <p className="note">
            Most of these are public domain scores from the Mutopia Project. Other licences are shown
            with the song.
          </p>
        </section>
      )}

      {included.length === 0 && yours.length === 0 && (
        <p className="note">No songs match “{query.trim()}”.</p>
      )}

      <input
        ref={fileInputRef}
        type="file"
        accept=".mid,.midi,.kar,audio/midi"
        hidden
        onChange={(e) => {
          const file = e.target.files?.[0];
          e.target.value = '';
          if (file) {
            void controller.importSongFile(file);
            onClose();
          }
        }}
      />
    </Sheet>
  );
}
