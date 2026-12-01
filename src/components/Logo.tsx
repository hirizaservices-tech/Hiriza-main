import { useId } from 'react';

export function LogoMark({ size = 34 }: { size?: number }) {
  const gradientId = useId().replace(/:/g, '');
  return (
    <svg width={size} height={size} viewBox="0 0 36 36" aria-hidden="true" className="shrink-0 drop-shadow-sm">
      <defs><linearGradient id={gradientId} x1="0" y1="0" x2="1" y2="1"><stop stopColor="#78ddd5"/><stop offset="1" stopColor="#6fa9e8"/></linearGradient></defs>
      <rect width="36" height="36" rx="11" fill="#0b263d" />
      <path d="M8 26V10h5.2l4.8 7 4.8-7H28v16h-5.2v-8.2L18 24.5l-4.8-6.7V26z" fill={`url(#${gradientId})`} />
      <circle cx="28.5" cy="7.5" r="3" fill="#efbd70" />
    </svg>
  );
}

interface LogoProps { light?: boolean; sharedName?: string }

export function Logo({ light = false, sharedName }: LogoProps) {
  return (
    <span className="inline-flex items-center gap-2.5" data-shared-element={sharedName}>
      <LogoMark />
      <span className={`font-display text-[1.28rem] font-bold tracking-[-.055em] ${light ? 'text-white' : 'text-navy'}`}>hiriza<span className="ml-0.5 text-brand">.</span></span>
    </span>
  );
}
