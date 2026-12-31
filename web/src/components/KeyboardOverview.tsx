import { memo, useEffect, useRef } from 'react';
import { WHITE_KEYS, isBlack, noteName } from '../audio/musicTheory.ts';
import { Scrubber } from './Scrubber.tsx';
import { prepareCanvas } from './canvas.ts';
import { useCanvasSize } from './useCanvasSize.ts';

interface KeyboardOverviewProps {
  firstWhite: number;
  visibleWhites: number;
  held: ReadonlySet<number>;
  songKeys: ReadonlySet<number>;
  /** Called with the white key that should be leftmost. */
  onMove: (firstWhite: number) => void;
}

/** The whole keyboard in miniature. The bright part is what the big keys show. */
export const KeyboardOverview = memo(function KeyboardOverview(props: KeyboardOverviewProps) {
  const { firstWhite, visibleWhites, held, songKeys, onMove } = props;
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const size = useCanvasSize(canvasRef);

  useEffect(() => {
    const surface = prepareCanvas(canvasRef.current);
    if (!surface) return;
    const { ctx, width: w, height: h } = surface;
    ctx.fillStyle = '#141414';
    ctx.fillRect(0, 0, w, h);

    const keyW = w / WHITE_KEYS.length;
    const colorOf = (midi: number, rest: string): string => {
      if (held.has(midi)) return '#8c8c8c';
      if (songKeys.has(midi)) return '#bfbfbf';
      return rest;
    };

    for (let i = 0; i < WHITE_KEYS.length; i++) {
      ctx.fillStyle = colorOf(WHITE_KEYS[i], 'rgba(255, 255, 255, 0.85)');
      ctx.fillRect(i * keyW + 0.5, 0, keyW - 1, h);
    }
    for (let i = 0; i < WHITE_KEYS.length - 1; i++) {
      const m = WHITE_KEYS[i] + 1;
      if (isBlack(m)) {
        ctx.fillStyle = colorOf(m, '#000000');
        ctx.fillRect((i + 1) * keyW - keyW * 0.3, 0, keyW * 0.6, h * 0.58);
      }
    }

    const winX = firstWhite * keyW;
    const winW = visibleWhites * keyW;
    ctx.fillStyle = 'rgba(0, 0, 0, 0.55)';
    ctx.fillRect(0, 0, winX, h);
    ctx.fillRect(winX + winW, 0, w - (winX + winW), h);

    ctx.strokeStyle = '#e5e5e5';
    ctx.lineWidth = 2;
    ctx.strokeRect(winX + 1, 1, winW - 2, h - 2);
  }, [firstWhite, visibleWhites, held, songKeys, size]);

  return (
    <Scrubber
      className="keyboard-overview"
      label="Keyboard position"
      value={firstWhite}
      max={WHITE_KEYS.length - visibleWhites}
      valueText={`From ${noteName(WHITE_KEYS[firstWhite])}`}
      onDrag={(f) => onMove(Math.floor(f * WHITE_KEYS.length) - Math.floor(visibleWhites / 2))}
      onStep={(direction) => onMove(firstWhite + direction)}
    >
      <canvas ref={canvasRef} />
    </Scrubber>
  );
});
