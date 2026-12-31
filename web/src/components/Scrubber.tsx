import { type ReactNode, useRef } from 'react';

interface ScrubberProps {
  className: string;
  label: string;
  /** The value read out by screen readers, from 0 to `max`. */
  value: number;
  max: number;
  valueText?: string;
  /** Called with the place under the pointer, 0...1, while it is down. */
  onDrag: (fraction: number) => void;
  onRelease?: () => void;
  /** Called with -1 or 1 for the left and right arrow keys. */
  onStep: (direction: -1 | 1) => void;
  children: ReactNode;
}

/** A strip that is dragged along, or moved with the arrow keys. */
export function Scrubber(props: ScrubberProps) {
  const { className, label, value, max, valueText, onDrag, onRelease, onStep, children } = props;
  const dragging = useRef(false);

  const drag = (e: React.PointerEvent<HTMLDivElement>): void => {
    const rect = e.currentTarget.getBoundingClientRect();
    onDrag(Math.min(1, Math.max(0, (e.clientX - rect.left) / Math.max(1, rect.width))));
  };
  const release = (): void => {
    if (!dragging.current) return;
    dragging.current = false;
    onRelease?.();
  };

  return (
    <div
      className={className}
      role="slider"
      aria-label={label}
      aria-valuemin={0}
      aria-valuemax={max}
      aria-valuenow={value}
      aria-valuetext={valueText}
      tabIndex={0}
      onKeyDown={(e) => {
        if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
        e.preventDefault();
        onStep(e.key === 'ArrowLeft' ? -1 : 1);
      }}
      onPointerDown={(e) => {
        dragging.current = true;
        e.currentTarget.setPointerCapture(e.pointerId);
        drag(e);
      }}
      onPointerMove={(e) => {
        if (dragging.current) drag(e);
      }}
      onPointerUp={release}
      onPointerCancel={release}
    >
      {children}
    </div>
  );
}
