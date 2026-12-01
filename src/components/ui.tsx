import type { ReactNode } from 'react';
import { Link } from 'react-router-dom';

export function Field({
  label, error, hint, htmlFor, children,
}: { label: string; error?: string; hint?: string; htmlFor: string; children: ReactNode }) {
  return (
    <div>
      <label htmlFor={htmlFor} className="mb-1 block text-sm font-medium text-ink">{label}</label>
      {children}
      {hint && !error && <p className="mt-1 text-xs text-muted">{hint}</p>}
      {error && <p className="mt-1 text-xs font-medium text-red-700" role="alert">{error}</p>}
    </div>
  );
}

const noticeStyles = {
  info: 'border-brand/30 bg-brand-50 text-navy',
  warn: 'border-amber/50 bg-amber-100 text-ink',
  error: 'border-red-300 bg-red-50 text-red-900',
  success: 'border-success/40 bg-success-100 text-success',
} as const;

export function Notice({ tone = 'info', children }: { tone?: keyof typeof noticeStyles; children: ReactNode }) {
  return (
    <div className={`rounded-lg border px-4 py-3 text-sm ${noticeStyles[tone]}`} role={tone === 'error' ? 'alert' : 'status'}>
      {children}
    </div>
  );
}

export function StatusTag({ kind }: { kind: 'available' | 'building' }) {
  return kind === 'available' ? (
    <span className="rounded-full bg-success-100 px-2.5 py-0.5 text-xs font-semibold text-success">Available</span>
  ) : (
    <span className="rounded-full bg-amber-100 px-2.5 py-0.5 text-xs font-semibold text-ink">In development</span>
  );
}

export function BackendNotConfigured() {
  return (
    <div>
      <h1 className="text-2xl font-bold">The backend isn’t connected yet</h1>
      <p className="mt-3 max-w-xl text-muted">
        Sign-in and saved data need a Supabase project. Add <code className="rounded bg-mist px-1">VITE_SUPABASE_URL</code> and{' '}
        <code className="rounded bg-mist px-1">VITE_SUPABASE_ANON_KEY</code> to the root <code className="rounded bg-mist px-1">.env</code> or <code className="rounded bg-mist px-1">.env.local</code>, then restart the dev server. Find the Project URL and publishable key in Supabase Dashboard → Project Settings → API.
      </p>
    </div>
  );
}

export function PageShell({ title, intro, children }: { title: string; intro?: string; children: ReactNode }) {
  return (
    <main className="mx-auto max-w-3xl px-5 py-14">
      <h1 className="text-3xl font-bold">{title}</h1>
      {intro && <p className="mt-3 max-w-xl text-muted">{intro}</p>}
      <div className="mt-8">{children}</div>
      <p className="mt-10 text-sm"><Link className="text-brand underline" to="/">Back to the home page</Link></p>
    </main>
  );
}
