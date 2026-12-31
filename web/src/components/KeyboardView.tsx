import { memo, useCallback, useEffect, useRef } from 'react';
import { NOTE_NAMES, noteName, pitchClass } from '../audio/musicTheory.ts';
import { prepareCanvas } from './canvas.ts';
import { keyAt, layoutKeys } from './keyLayout.ts';
import { useCanvasSize } from './useCanvasSize.ts';
import { useTypedKeys } from './useTypedKeys.ts';

function drawBottomRoundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
): void {
  const radius = Math.min(r, w / 2, h / 2);
  ctx.beginPath();
  ctx.moveTo(x, y);
  ctx.lineTo(x + w, y);
  ctx.lineTo(x + w, y + h - radius);
  ctx.quadraticCurveTo(x + w, y + h, x + w - radius, y + h);
  ctx.lineTo(x + radius, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - radius);
  ctx.closePath();
}

interface KeyboardViewProps {
  firstMidi: number;
  whiteKeys: number;
  /** Keys the person is holding. */
  held: ReadonlySet<number>;
  /** Keys the song is sounding. */
  songKeys: ReadonlySet<number>;
  noteOn: (midi: number, velocity: number) => void;
  noteOff: (midi: number) => void;
  /** The note the computer keyboard's A key plays. */
  typedBase: number;
  onTypedBaseChange: (midi: number) => void;
}

export const KeyboardView = memo(function KeyboardView(props: KeyboardViewProps) {
  const { firstMidi, whiteKeys, held, songKeys, noteOn, noteOff, typedBase, onTypedBaseChange } =
    props;
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const size = useCanvasSize(canvasRef);
  /** The key under each pointer that is down. */
  const pointers = useRef(new Map<number, number>());
  /** How many fingers and letters hold each key; it sounds until the last lets go. */
  const holds = useRef(new Map<number, number>());

  const press = useCallback(
    (midi: number, velocity: number): void => {
      const count = holds.current.get(midi) ?? 0;
      holds.current.set(midi, count + 1);
      if (count === 0) noteOn(midi, velocity);
    },
    [noteOn],
  );
  const release = useCallback(
    (midi: number): void => {
      const count = holds.current.get(midi) ?? 0;
      if (count > 1) {
        holds.current.set(midi, count - 1);
      } else if (holds.current.delete(midi)) {
        noteOff(midi);
      }
    },
    [noteOff],
  );
  useTypedKeys({ base: typedBase, onBaseChange: onTypedBaseChange, onDown: press, onUp: release });

  // Moving the keyboard releases every note, so forget what was holding them.
  useEffect(() => {
    pointers.current.clear();
    holds.current.clear();
  }, [firstMidi, whiteKeys]);

  useEffect(() => {
    const surface = prepareCanvas(canvasRef.current);
    if (!surface) return;
    const { ctx, width, height } = surface;
    ctx.fillStyle = '#0d0d0d';
    ctx.fillRect(0, 0, width, height);
    const { white, black } = layoutKeys(width, height, firstMidi, whiteKeys);

    const whiteHighlightOf = (midi: number): string | null => {
      if (held.has(midi)) return '#5c5c5c';
      if (songKeys.has(midi)) return '#b4b4b4';
      return null;
    };
    const blackHighlightOf = (midi: number): string | null => {
      if (held.has(midi)) return '#d6d6d6';
      if (songKeys.has(midi)) return '#858585';
      return null;
    };

    ctx.textAlign = 'center';
    ctx.textBaseline = 'bottom';

    for (const key of white) {
      drawBottomRoundedRect(ctx, key.x + 1, key.y, key.w - 2, key.h, 6);
      const hl = whiteHighlightOf(key.midi);
      ctx.fillStyle = hl ?? '#f7f7f7';
      ctx.fill();

      const isC = pitchClass(key.midi) === 0;
      const label = isC ? noteName(key.midi) : NOTE_NAMES[pitchClass(key.midi)];
      const fontSize = Math.min(15, Math.max(10, key.w * 0.36));
      ctx.font = `600 ${fontSize}px -apple-system, BlinkMacSystemFont, sans-serif`;
      ctx.fillStyle = held.has(key.midi) ? '#ffffff' : hl ? '#141414' : isC ? '#262626' : '#6b6b6b';
      ctx.fillText(label, key.x + key.w / 2, key.y + key.h - 10);
    }

    for (const key of black) {
      drawBottomRoundedRect(ctx, key.x, key.y, key.w, key.h, 4);
      const hl = blackHighlightOf(key.midi);
      ctx.fillStyle = hl ?? '#1a1a1a';
      ctx.fill();

      // Too narrow to label legibly.
      if (key.w < 20) continue;
      const fontSize = Math.min(13, Math.max(9, key.w * 0.4));
      ctx.font = `600 ${fontSize}px -apple-system, BlinkMacSystemFont, sans-serif`;
      ctx.fillStyle = held.has(key.midi) ? '#141414' : hl ? '#ffffff' : '#cccccc';
      ctx.fillText(NOTE_NAMES[pitchClass(key.midi)], key.x + key.w / 2, key.y + key.h - 8);
    }

  }, [firstMidi, whiteKeys, held, songKeys, size]);

  /** Follows a pointer from key to key, so that a slide plays each one. */
  const track = (e: React.PointerEvent<HTMLCanvasElement>): void => {
    const rect = e.currentTarget.getBoundingClientRect();
    const y = e.clientY - rect.top;
    const key = keyAt(
      layoutKeys(rect.width, rect.height, firstMidi, whiteKeys),
      e.clientX - rect.left,
      y,
    );
    const old = pointers.current.get(e.pointerId);
    if (key?.midi === old) return;
    lift(e.pointerId);
    if (!key) return;
    pointers.current.set(e.pointerId, key.midi);
    // Struck near its front edge, a key plays louder.
    press(key.midi, 0.5 + 0.5 * Math.min(1, Math.max(0, y / Math.max(1, key.h))));
  };
  const lift = (pointerId: number): void => {
    const midi = pointers.current.get(pointerId);
    if (midi === undefined) return;
    pointers.current.delete(pointerId);
    release(midi);
  };

  return (
    <div className="keyboard">
      <canvas
        ref={canvasRef}
        role="img"
        aria-label="Piano keyboard"
        onPointerDown={(e) => {
          e.currentTarget.setPointerCapture(e.pointerId);
          track(e);
        }}
        onPointerMove={(e) => {
          if (pointers.current.has(e.pointerId) || e.buttons !== 0) track(e);
        }}
        onPointerUp={(e) => lift(e.pointerId)}
        onPointerCancel={(e) => lift(e.pointerId)}
      />
    </div>
  );
});
