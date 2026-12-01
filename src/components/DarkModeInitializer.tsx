import type { ReactNode } from 'react';
import { useDarkMode } from '../hooks/useDarkMode';

export function DarkModeInitializer({ children }: { children: ReactNode }) {
  useDarkMode();
  return <>{children}</>;
}
