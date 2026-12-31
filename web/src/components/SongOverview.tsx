import { useEffect, useRef } from 'react';
import type { SongOutline } from '../audio/song.ts';
import { Scrubber } from './Scrubber.tsx';
import { prepareCanvas } from './canvas.ts';
import { useCanvasSize } from './useCanvasSize.ts';

/** How far an arrow key moves through the song. */
const STEP = 0.02;
const MARGIN = 4;

interface SongOverviewProps {
  outline: SongOutline;
  /** 0...1 through the song. */
  progress: number;
  /** How much of the song the staff shows at once, as a fraction of its length. */
  windowFraction: number;
  onSeek: (fraction: number) => void;
  onRelease: () => void;
}

/**
 * The whole song in miniature. The notes are drawn once for each song; the place
 * it has reached is a layer above them, so playing does not redraw anything.
 */
export function SongOverview(props: SongOverviewProps) {
  const { outline, progress, windowFraction, onSeek, onRelease } = props;
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const size = useCanvasSize(canvasRef);

  useEffect(() => {
    const surface = prepareCanvas(canvasRef.current);
    if (!surface) return;
    const { ctx, width, height } = surface;
    ctx.fillStyle = '#ffffff';
    ctx.fillRect(0, 0, width, height);

    const span = Math.max(12, outline.highest - outline.lowest);
    const room = height - 2 * MARGIN;
    const rowHeight = Math.max(1.5, room / span);
    ctx.fillStyle = '#000000';
    for (const mark of outline.marks) {
      const y = MARGIN + room * (1 - (mark.midi - outline.lowest) / span) - rowHeight / 2;
      ctx.fillRect(mark.start * width, y, Math.max(1, (mark.end - mark.start) * width), rowHeight);
    }
  }, [outline, size]);

  const seen = Math.min(progress, windowFraction);
  return (
    <Scrubber
      className="song-overview"
      label="Place in the song"
      value={Math.round(progress * 100)}
      max={100}
      valueText={`${Math.round(progress * 100)}%`}
      onDrag={onSeek}
      onRelease={onRelease}
      onStep={(direction) => {
        onSeek(Math.min(1, Math.max(0, progress + direction * STEP)));
        onRelease();
      }}
    >
      <canvas ref={canvasRef} />
      <div className="song-played" style={{ width: `${progress * 100}%` }} />
      <div
        className="song-window"
        style={{ left: `${(progress - seen) * 100}%`, width: `${seen * 100}%` }}
      />
    </Scrubber>
  );
}
