import type { ReactElement, ReactNode } from 'react';

interface SharedTransitionProps {
  name: string;
  children: ReactElement | ReactNode;
  fallback?: ReactNode;
}

/** CSS-based shared-element entrance; does not rely on experimental React ViewTransition exports. */
export function SharedTransition({ name, children, fallback }: SharedTransitionProps) {
  if (children === null || children === undefined || typeof children === 'boolean') {
    return <>{fallback ?? children}</>;
  }
  return (
    <div className="shared-transition" data-shared-element={name}>
      {children}
    </div>
  );
}

export function useSharedTransition(name: string) {
  return { 'data-shared-element': name, className: 'shared-transition' };
}
