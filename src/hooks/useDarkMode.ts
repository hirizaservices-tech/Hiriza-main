import { useCallback, useEffect, useState } from 'react';

type Theme = 'light' | 'dark';
interface UseDarkModeReturn { theme: Theme; toggleTheme: () => void; setTheme: (theme: Theme) => void; resolvedTheme: Theme }

function readPreference(): Theme | null {
  try {
    const value = localStorage.getItem('theme');
    return value === 'light' || value === 'dark' ? value : null;
  } catch {
    return null;
  }
}

function systemTheme(): Theme {
  return typeof window !== 'undefined' && window.matchMedia?.('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
}

/** Theme state with cross-tab sync and a system preference until the user makes a choice. */
export function useDarkMode(): UseDarkModeReturn {
  const [theme, setThemeState] = useState<Theme>(() => readPreference() ?? systemTheme());
  const [explicit, setExplicit] = useState(() => readPreference() !== null);

  useEffect(() => {
    const root = document.documentElement;
    root.classList.toggle('dark', theme === 'dark');
    root.classList.toggle('light', theme === 'light');
    try {
      if (explicit) localStorage.setItem('theme', theme);
      else localStorage.removeItem('theme');
    } catch { /* Theme still works for this tab when storage is unavailable. */ }
  }, [theme, explicit]);

  useEffect(() => {
    const media = window.matchMedia('(prefers-color-scheme: dark)');
    const onSystemChange = (event: MediaQueryListEvent) => {
      if (!readPreference()) setThemeState(event.matches ? 'dark' : 'light');
    };
    const onStorage = (event: StorageEvent) => {
      if (event.key === 'theme') {
        const next = event.newValue === 'dark' || event.newValue === 'light' ? event.newValue : systemTheme();
        setExplicit(event.newValue === 'dark' || event.newValue === 'light');
        setThemeState(next);
      }
    };
    media.addEventListener('change', onSystemChange);
    window.addEventListener('storage', onStorage);
    return () => { media.removeEventListener('change', onSystemChange); window.removeEventListener('storage', onStorage); };
  }, []);

  const toggleTheme = useCallback(() => {
    setExplicit(true);
    setThemeState((current) => current === 'dark' ? 'light' : 'dark');
  }, []);
  const setTheme = useCallback((next: Theme) => { setExplicit(true); setThemeState(next); }, []);

  return { theme, toggleTheme, setTheme, resolvedTheme: theme };
}
