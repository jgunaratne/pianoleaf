import { useEffect, useRef } from 'react';
import {
  type PlayedNote,
  hasStem,
  isBlack,
  isHollowNote,
  noteValueFromBeats,
  staffStep,
} from '../audio/musicTheory.ts';
import { prepareCanvas } from './canvas.ts';

interface StaffViewProps {
  getNotes: () => readonly PlayedNote[];
}

interface Chord {
  readonly start: number;
  readonly treble: boolean;
  readonly fromSong: boolean;
  readonly notes: PlayedNote[];
}

const SPACES_PER_SECOND = 24;
const STAFF_LINE_STEPS = [18, 20, 22, 24, 26, 30, 32, 34, 36, 38] as const;

function groupChords(notes: readonly PlayedNote[]): Chord[] {
  const result: Chord[] = [];
  let latestTreble = -1;
  let latestBass = -1;

  for (const note of notes) {
    const treble = staffStep(note.midi) >= 28;
    const latestIdx = treble ? latestTreble : latestBass;
    if (
      latestIdx !== -1 &&
      note.start - result[latestIdx].start < 0.035 &&
      result[latestIdx].fromSong === note.fromSong
    ) {
      result[latestIdx].notes.push(note);
    } else {
      const idx = result.length;
      if (treble) latestTreble = idx;
      else latestBass = idx;
      result.push({ start: note.start, treble, fromSong: note.fromSong, notes: [note] });
    }
  }
  return result;
}

function ledgerStepsFor(step: number): number[] {
  const out: number[] = [];
  if (step >= 40) {
    for (let s = 40; s <= step; s += 2) out.push(s);
  } else if (step <= 16) {
    for (let s = 16; s >= step; s -= 2) out.push(s);
  } else if (step === 28) {
    out.push(28);
  }
  return out;
}

const UI_FONT = '-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif';
const MUSIC_FONT = '"Apple Symbols", "Segoe UI Symbol", "Noto Music", serif';

/**
 * Draws a clef to fill the height between `top` and `bottom`, with its left edge
 * at `x`. Music fonts differ in the size and position of their glyphs, so the
 * clef is measured rather than placed by font size.
 */
function drawClef(
  ctx: CanvasRenderingContext2D,
  glyph: string,
  x: number,
  top: number,
  bottom: number,
): void {
  ctx.fillStyle = '#000000';
  ctx.textAlign = 'left';
  ctx.textBaseline = 'alphabetic';
  ctx.font = `100px ${MUSIC_FONT}`;
  const m = ctx.measureText(glyph);
  const scale = (bottom - top) / Math.max(1, m.actualBoundingBoxAscent + m.actualBoundingBoxDescent);
  ctx.save();
  ctx.translate(x + m.actualBoundingBoxLeft * scale, bottom - m.actualBoundingBoxDescent * scale);
  ctx.scale(scale, scale);
  ctx.fillText(glyph, 0, 0);
  ctx.restore();
}

export function StaffView({ getNotes }: StaffViewProps) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    let rafId = 0;
    let drawn = '';

    const draw = (): void => {
      rafId = window.requestAnimationFrame(draw);
      const surface = prepareCanvas(canvasRef.current);
      if (!surface) return;
      const { ctx, width: w, height: h } = surface;
      const half = h / 46;
      const yOf = (step: number): number => h / 2 - (step - 28) * half;
      const speed = half * 2 * SPACES_PER_SECOND;
      const left = 22;
      const right = w - 22;
      const clefEdge = left + half * 10;
      const nowX = w - half * 8;

      const notes = getNotes();
      const now = performance.now() / 1000;
      const newest = notes[notes.length - 1];
      const moving = newest !== undefined && nowX - (now - newest.start) * speed > clefEdge;
      // A staff with nothing scrolling along it is only drawn once.
      const picture = `${w}x${h}@${window.devicePixelRatio} ${notes.length === 0}`;
      if (!moving && picture === drawn) return;
      drawn = moving ? '' : picture;

      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, w, h);

      // Staff lines
      ctx.strokeStyle = '#000000';
      ctx.lineWidth = 1;
      ctx.beginPath();
      for (const step of STAFF_LINE_STEPS) {
        const y = Math.round(yOf(step)) + 0.5;
        ctx.moveTo(left, y);
        ctx.lineTo(right, y);
      }
      ctx.stroke();

      // Bar line joining the two staves
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(left, yOf(38));
      ctx.lineTo(left, yOf(18));
      ctx.stroke();

      drawClef(ctx, '𝄞', left + half * 1.6, yOf(41.2), yOf(26.8));
      drawClef(ctx, '𝄢', left + half * 1.6, yOf(26), yOf(19.4));

      // Dashed playhead marker
      ctx.save();
      ctx.strokeStyle = 'rgba(0, 0, 0, 0.3)';
      ctx.lineWidth = 1;
      ctx.setLineDash([4, 4]);
      ctx.beginPath();
      ctx.moveTo(nowX, yOf(42));
      ctx.lineTo(nowX, yOf(14));
      ctx.stroke();
      ctx.restore();

      if (notes.length === 0) {
        ctx.fillStyle = 'rgba(0, 0, 0, 0.6)';
        ctx.font = `15px ${UI_FONT}`;
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText('Play a key or choose a song', w / 2, Math.min(h - 16, yOf(11)));
      } else {
        const chords = groupChords(notes);
        for (const chord of chords) {
          const x = nowX - (now - chord.start) * speed;
          if (x <= clefEdge) continue;

          const steps = chord.notes.map((n) => staffStep(n.midi));
          let lowest = steps[0];
          let highest = steps[0];
          for (const s of steps) {
            if (s < lowest) lowest = s;
            if (s > highest) highest = s;
          }

          ctx.save();
          ctx.globalAlpha = Math.min(1, (x - clefEdge) / (half * 8));

          let minBeats = Infinity;
          for (const n of chord.notes) {
            const b = ((n.end ?? now) - n.start) / Math.max(0.05, n.beat);
            if (b < minBeats) minBeats = b;
          }
          const value = noteValueFromBeats(minBeats === Infinity ? 1 : minBeats);
          const hollow = isHollowNote(value);

          // Ledger lines
          const ledgers = new Set<number>();
          for (const s of steps) {
            for (const l of ledgerStepsFor(s)) ledgers.add(l);
          }
          if (ledgers.size > 0) {
            ctx.strokeStyle = '#000000';
            ctx.lineWidth = 1;
            ctx.beginPath();
            for (const l of ledgers) {
              const ly = yOf(l);
              ctx.moveTo(x - half * 1.9, ly);
              ctx.lineTo(x + half * 1.9, ly);
            }
            ctx.stroke();
          }

          // Note heads & sharps
          for (let i = 0; i < chord.notes.length; i++) {
            const note = chord.notes[i];
            const step = steps[i];
            const ny = yOf(step);

            ctx.save();
            ctx.translate(x, ny);
            ctx.rotate((-20 * Math.PI) / 180);
            const rx = half * 1.3;
            const ry = half * 0.875;
            ctx.beginPath();
            ctx.ellipse(0, 0, rx, ry, 0, 0, Math.PI * 2);
            if (hollow) {
              ctx.strokeStyle = '#000000';
              ctx.lineWidth = half * 0.45;
              ctx.stroke();
            } else {
              ctx.fillStyle = '#000000';
              ctx.fill();
            }
            ctx.restore();

            if (isBlack(note.midi)) {
              ctx.fillStyle = '#000000';
              ctx.font = `600 ${half * 3.4}px -apple-system, BlinkMacSystemFont, sans-serif`;
              ctx.textAlign = 'center';
              ctx.textBaseline = 'middle';
              ctx.fillText('♯', x - half * 3.1, ny);
            }
          }

          // Lyrics
          let lyricWord: string | null = null;
          let singing = false;
          for (const n of chord.notes) {
            if (n.lyric !== null) {
              if (lyricWord === null) lyricWord = n.lyric;
              if (n.end === null) singing = true;
            }
          }
          if (lyricWord !== null) {
            ctx.fillStyle = singing ? '#000000' : 'rgba(0, 0, 0, 0.55)';
            ctx.font = `${singing ? 700 : 400} ${half * 3.2}px Georgia, "Times New Roman", serif`;
            ctx.textAlign = 'center';
            ctx.textBaseline = 'middle';
            ctx.fillText(lyricWord, x, yOf(9));
          }

          // Stem
          if (hasStem(value)) {
            const middle = chord.treble ? 34 : 22;
            const up = Math.floor((lowest + highest) / 2) < middle;
            const direction = up ? -1 : 1;
            const fromY = yOf(up ? lowest : highest);
            const pastY = yOf(up ? highest : lowest);
            const stemX = x - direction * half * 2.6 * 0.44;
            const stemEnd = pastY + direction * half * 7;

            ctx.strokeStyle = '#000000';
            ctx.lineWidth = Math.max(1.2, half * 0.26);
            ctx.lineCap = 'round';
            ctx.beginPath();
            ctx.moveTo(stemX, fromY + direction * half * 0.35);
            ctx.lineTo(stemX, stemEnd);
            ctx.stroke();
          }

          ctx.restore();
        }
      }

    };

    rafId = window.requestAnimationFrame(draw);
    return () => window.cancelAnimationFrame(rafId);
  }, [getNotes]);

  return (
    <div className="staff">
      <canvas ref={canvasRef} role="img" aria-label="The notes being played, on a staff" />
    </div>
  );
}
