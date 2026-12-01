import { useCallback, type ReactNode } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';

interface DirectionalTransitionProps { children: ReactNode }

export function DirectionalTransition({ children }: DirectionalTransitionProps) {
  const location = useLocation();
  return <div key={location.pathname} className="page-transition directional-transition">{children}</div>;
}

export function useDirectionalTransition() {
  const navigate = useNavigate();
  const location = useLocation();
  const navigateWithTransition = useCallback((to: string, options?: { replace?: boolean; state?: unknown }) => {
    const currentDepth = location.pathname.split('/').filter(Boolean).length;
    const targetDepth = to.split('/').filter(Boolean).length;
    document.documentElement.dataset.navigationDirection = targetDepth < currentDepth ? 'back' : targetDepth > currentDepth ? 'forward' : 'lateral';
    navigate(to, options);
  }, [navigate, location.pathname]);
  return { navigateWithTransition };
}
