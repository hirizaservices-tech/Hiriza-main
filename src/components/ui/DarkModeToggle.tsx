import { useDarkMode } from '../../hooks/useDarkMode';

interface DarkModeToggleProps {
  className?: string;
  size?: 'sm' | 'md' | 'lg';
  showLabel?: boolean;
}

/**
 * DarkModeToggle - A button component for toggling between light and dark mode.
 * 
 * Features:
 * - Animated icon transition (sun/moon)
 * - localStorage persistence
 * - System preference detection
 * - Keyboard accessible
 * - Respects reduced motion preference
 * 
 * Usage:
 * <DarkModeToggle size="md" showLabel={false} />
 */
export function DarkModeToggle({ 
  className = '', 
  size = 'md', 
  showLabel = false 
}: DarkModeToggleProps) {
  const { theme, toggleTheme } = useDarkMode();

  const sizeClasses = {
    sm: 'p-1.5',
    md: 'p-2',
    lg: 'p-3',
  };

  const iconSize = {
    sm: 'w-4 h-4',
    md: 'w-5 h-5',
    lg: 'w-6 h-6',
  };

  return (
    <button
      type="button"
      onClick={toggleTheme}
      className={`inline-flex items-center justify-center rounded-lg transition-all duration-200 
        bg-[var(--color-card)] hover:bg-[var(--color-card-hover)]
        border border-[var(--color-border)]
        focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[var(--color-brand)]
        ${sizeClasses[size]} ${className}`}
      aria-label={theme === 'light' ? 'Switch to dark mode' : 'Switch to light mode'}
      aria-pressed={theme === 'dark'}
    >
      {/* Sun icon (shown in dark mode) */}
      <svg
        className={`transition-all duration-300 ${theme === 'dark' ? 'rotate-0 scale-100 opacity-100' : '-rotate-90 scale-0 opacity-0'} ${iconSize[size]}`}
        fill="none"
        stroke="currentColor"
        viewBox="0 0 24 24"
        aria-hidden="true"
      >
        <circle cx="12" cy="12" r="5" strokeWidth="2" />
        <path d="M12 1v2M12 21v2M4.22 4.22l1.42 1.42M18.36 18.36l1.42 1.42M1 12h2M21 12h2M4.22 19.78l1.42-1.42M18.36 5.64l1.42-1.42" strokeWidth="2" strokeLinecap="round" />
      </svg>
      
      {/* Moon icon (shown in light mode) */}
      <svg
        className={`transition-all duration-300 ${theme === 'light' ? 'rotate-0 scale-100 opacity-100' : 'rotate-90 scale-0 opacity-0'} ${iconSize[size]}`}
        fill="none"
        stroke="currentColor"
        viewBox="0 0 24 24"
        aria-hidden="true"
      >
        <path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
      </svg>

      {showLabel && (
        <span className="ml-2 text-sm font-medium text-[var(--color-text-primary)] hidden sm:inline">
          {theme === 'light' ? 'Dark' : 'Light'}
        </span>
      )}
    </button>
  );
}
