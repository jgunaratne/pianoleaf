import { type RefObject, useEffect, useState } from 'react';

/** Changes whenever the canvas changes size, so that an effect can redraw it. */
export function useCanvasSize(ref: RefObject<HTMLCanvasElement | null>): string {
  const [size, setSize] = useState('');
  useEffect(() => {
    const canvas = ref.current;
    if (!canvas) return;
    const observer = new ResizeObserver(() => setSize(`${canvas.clientWidth}x${canvas.clientHeight}`));
    observer.observe(canvas);
    return () => observer.disconnect();
  }, [ref]);
  return size;
}
