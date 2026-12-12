import { useId } from 'react';

/** Round brand mark: the magenta → violet gradient (135deg) with a white "H". */
export function LogoMark({ size = 34 }: { size?: number }) {
  const gradientId = useId().replace(/:/g, '');
  return (
    <svg width={size} height={size} viewBox="0 0 36 36" aria-hidden="true" className="shrink-0">
      <defs>
        <linearGradient id={gradientId} x1="0" y1="0" x2="1" y2="1">
          <stop stopColor="#C026C8" />
          <stop offset="1" stopColor="#6D3AD6" />
        </linearGradient>
      </defs>
      <circle cx="18" cy="18" r="18" fill={`url(#${gradientId})`} />
      <path d="M13.2 10.5h3.3l-1.1 5.6h5.4l1.1-5.6h3.3l-3 15h-3.3l1.3-6.4h-5.4l-1.3 6.4H10.2z" fill="#FFFFFF" />
    </svg>
  );
}

interface LogoProps { light?: boolean; sharedName?: string }

/** Logo text is Ink Navy (#0B1230); the round icon keeps its gradient (PDF p.7, item 2). */
export function Logo({ light = false, sharedName }: LogoProps) {
  return (
    <span className="inline-flex items-center gap-2.5" data-shared-element={sharedName}>
      <LogoMark />
      <span className={`font-display text-[1.3rem] font-bold tracking-[-.02em] ${light ? 'text-white' : 'text-ink'}`}>Hiriza</span>
    </span>
  );
}
