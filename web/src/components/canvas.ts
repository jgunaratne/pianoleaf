interface Surface {
  readonly ctx: CanvasRenderingContext2D;
  readonly width: number;
  readonly height: number;
}

/**
 * Matches the canvas to its size on the page and the screen's pixel density, and
 * returns a context measured in CSS pixels.
 */
export function prepareCanvas(canvas: HTMLCanvasElement | null): Surface | null {
  const ctx = canvas?.getContext('2d');
  if (!canvas || !ctx) return null;
  const density = window.devicePixelRatio || 1;
  const width = Math.max(1, canvas.clientWidth);
  const height = Math.max(1, canvas.clientHeight);
  const pixelWidth = Math.round(width * density);
  const pixelHeight = Math.round(height * density);
  if (canvas.width !== pixelWidth || canvas.height !== pixelHeight) {
    canvas.width = pixelWidth;
    canvas.height = pixelHeight;
  }
  ctx.setTransform(density, 0, 0, density, 0, 0);
  return { ctx, width, height };
}
