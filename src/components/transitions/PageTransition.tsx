import { useEffect, useRef, type ReactNode } from 'react';
import { useLocation } from 'react-router-dom';

interface PageTransitionProps { children: ReactNode }
type Direction = 'initial' | 'forward' | 'back' | 'lateral';

/**
 * CSS route transition with direction-aware motion; avoids experimental React ViewTransition exports.
 * Keys on the top-level route group so query-string changes and intra-workspace navigation
 * never remount persistent sidebars or steal focus from search/filter inputs.
 */
export function PageTransition({ children }: PageTransitionProps) {
  const location = useLocation();
  const previous = useRef<{ pathname: string; depth: number } | null>(null);
  const segments = location.pathname.split('/').filter(Boolean);
  const depth = segments.length;
  const routeGroup = segments[0] ?? 'public';
  const direction: Direction = !previous.current
    ? 'initial'
    : depth > previous.current.depth
      ? 'forward'
      : depth < previous.current.depth
        ? 'back'
        : 'lateral';

  useEffect(() => {
    previous.current = { pathname: location.pathname, depth };
    document.documentElement.dataset.navigationDirection = direction;
  }, [location.pathname, depth, direction]);

  return (
    <div
      key={routeGroup}
      className="page-transition"
      data-route-depth={depth}
      data-navigation-direction={direction}
    >
      {children}
    </div>
  );
}

export function useNavigationDirection() {
  const location = useLocation();
  const segments = location.pathname.split('/').filter(Boolean);
  return {
    depth: segments.length,
    isLanding: segments.length === 0,
    isAuth: segments.length === 1 && (segments[0] === 'login' || segments[0] === 'get-started'),
    isDashboard: segments.length >= 1 && (segments[0] === 'student' || segments[0] === 'admin'),
  };
}
