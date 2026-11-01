import { Suspense, type ReactNode } from 'react';

interface SuspenseRevealProps {
  children: ReactNode;
  fallback?: ReactNode;
  name?: string;
}

export function SuspenseReveal({ children, fallback, name = 'suspense-reveal' }: SuspenseRevealProps) {
  return (
    <div className="suspense-reveal" data-reveal-name={name}>
      <Suspense fallback={fallback}>{children}</Suspense>
    </div>
  );
}
