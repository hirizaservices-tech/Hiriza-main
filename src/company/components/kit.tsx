import {
  useEffect,
  useId,
  useRef,
  useState,
  type FormEvent,
  type ReactNode,
} from 'react';
import { Link } from 'react-router-dom';
import {
  JOB_STATUS_LABEL,
  APPLICATION_STATUS_LABEL,
  APPLICATION_STATUS_TONE,
  type ApplicationStatus,
  type InterviewStatus,
  type JobStatus,
  type OrgVerificationStatus,
} from '../../types/domain';

/* ===========================================================================
   Shared building blocks for the Company Side.
   Everything is keyboard reachable and announces its state, because a
   recruitment workspace is used all day and often with a screen reader.
   =========================================================================== */

// ---------------------------------------------------------------------------
// Page scaffolding
// ---------------------------------------------------------------------------

export function PageHeader({
  title,
  subtitle,
  actions,
}: {
  title: string;
  subtitle?: string;
  actions?: ReactNode;
}) {
  return (
    <header className="page-head">
      <div className="min-w-0">
        <h1 className="page-title">{title}</h1>
        {subtitle && <p className="page-sub">{subtitle}</p>}
      </div>
      {actions && <div className="row">{actions}</div>}
    </header>
  );
}

export function Card({
  title,
  action,
  children,
  className = '',
}: {
  title?: string;
  action?: ReactNode;
  children: ReactNode;
  className?: string;
}) {
  return (
    <section className={`card ${className}`}>
      {(title || action) && (
        <div className="card-head">
          {title && <h2 className="card-title">{title}</h2>}
          {action}
        </div>
      )}
      <div className="card-pad">{children}</div>
    </section>
  );
}

// ---------------------------------------------------------------------------
// States: loading, empty, error
// ---------------------------------------------------------------------------

export function Loading({ label = 'Loading…', rows = 3 }: { label?: string; rows?: number }) {
  return (
    <div role="status" aria-live="polite" aria-busy="true">
      <span className="sr-only">{label}</span>
      <div className="stack-sm">
        {Array.from({ length: rows }, (_, i) => (
          <div key={i} className="skeleton" style={{ height: i === 0 ? '2.4rem' : '3.6rem' }} />
        ))}
      </div>
    </div>
  );
}

export function TileSkeleton({ count = 4 }: { count?: number }) {
  return (
    <div className="tile-grid" aria-busy="true">
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className="skeleton" style={{ height: '6.1rem' }} />
      ))}
    </div>
  );
}

export function EmptyState({
  title,
  text,
  action,
  icon,
}: {
  title: string;
  text?: string;
  action?: ReactNode;
  icon?: ReactNode;
}) {
  return (
    <div className="state-block">
      <span className="state-icon" aria-hidden="true">
        {icon ?? <IconInbox />}
      </span>
      <p className="state-title">{title}</p>
      {text && <p className="state-text">{text}</p>}
      {action && <div className="row mt-2 justify-center">{action}</div>}
    </div>
  );
}

export function ErrorState({
  message,
  onRetry,
}: {
  message: string;
  onRetry?: () => void;
}) {
  return (
    <div className="state-block" role="alert">
      <span className="state-icon" aria-hidden="true" style={{ color: 'var(--error)', background: 'var(--error-bg)' }}>
        <IconAlert />
      </span>
      <p className="state-title">Something went wrong</p>
      <p className="state-text">{message}</p>
      {onRetry && (
        <button className="btn-secondary btn-sm mt-2" onClick={onRetry}>
          Try again
        </button>
      )}
    </div>
  );
}

/** A short, polite success or failure line that announces itself. */
export function Flash({
  tone,
  children,
  onDismiss,
}: {
  tone: 'success' | 'error' | 'info';
  children: ReactNode;
  onDismiss?: () => void;
}) {
  const cls = tone === 'error' ? 'banner-bad' : tone === 'success' ? 'banner-good' : 'banner-info';
  return (
    <div className={`banner ${cls}`} role={tone === 'error' ? 'alert' : 'status'}>
      <span className="banner-grow">{children}</span>
      {onDismiss && (
        <button className="btn-quiet btn-sm" onClick={onDismiss}>
          Dismiss
        </button>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Chips
// ---------------------------------------------------------------------------

type Tone = 'neutral' | 'info' | 'good' | 'warn' | 'bad' | 'violet';

export function Chip({ tone = 'neutral', dot, children }: { tone?: Tone; dot?: boolean; children: ReactNode }) {
  return (
    <span className={`chip chip-${tone}`}>
      {dot && <span className="chip-dot" aria-hidden="true" />}
      {children}
    </span>
  );
}

export function ApplicationStatusChip({
  status,
  label,
}: {
  status: ApplicationStatus;
  label?: string;
}) {
  return (
    <Chip tone={APPLICATION_STATUS_TONE[status]} dot>
      {label ?? APPLICATION_STATUS_LABEL[status]}
    </Chip>
  );
}

const JOB_TONE: Record<JobStatus, Tone> = {
  draft: 'neutral',
  pending_review: 'violet',
  rejected: 'warn', // needs attention (fixable), never red
  published: 'good',
  paused: 'warn',
  closed: 'neutral',
  expired: 'warn',
};

export function JobStatusChip({ status }: { status: JobStatus }) {
  return (
    <Chip tone={JOB_TONE[status]} dot>
      {JOB_STATUS_LABEL[status]}
    </Chip>
  );
}

const INTERVIEW_TONE: Record<InterviewStatus, Tone> = {
  scheduled: 'info',
  rescheduled: 'warn',
  completed: 'good',
  cancelled: 'neutral',
  no_show: 'neutral',
};

export function InterviewStatusChip({ status }: { status: InterviewStatus }) {
  const label = {
    scheduled: 'Scheduled',
    rescheduled: 'Rescheduled',
    completed: 'Completed',
    cancelled: 'Cancelled',
    no_show: 'No show',
  }[status];
  return <Chip tone={INTERVIEW_TONE[status]}>{label}</Chip>;
}

export function VerificationChip({ status }: { status: OrgVerificationStatus }) {
  const map: Record<OrgVerificationStatus, { tone: Tone; label: string }> = {
    verified: { tone: 'good', label: 'Verified' },
    pending: { tone: 'warn', label: 'Awaiting review' },
    rejected: { tone: 'warn', label: 'Needs attention' },
    unverified: { tone: 'neutral', label: 'Not verified' },
  };
  const { tone, label } = map[status];
  return (
    <Chip tone={tone} dot>
      {label}
    </Chip>
  );
}

// ---------------------------------------------------------------------------
// Metric tile
// ---------------------------------------------------------------------------

export function Tile({
  label,
  value,
  note,
  to,
}: {
  label: string;
  value: ReactNode;
  note?: string;
  accent?: 'brand' | 'violet' | 'amber' | 'success';
  to?: string;
}) {
  const inner = (
    <>
      <p className="tile-label">{label}</p>
      <p className="tile-value">{value}</p>
      {note && <p className="tile-note">{note}</p>}
    </>
  );
  if (to) {
    return (
      <Link to={to} className="tile block">
        {inner}
      </Link>
    );
  }
  return <div className="tile">{inner}</div>;
}

export function CopyButton({
  value,
  label = 'Copy',
}: {
  value: string;
  label?: string;
}) {
  const [copied, setCopied] = useState(false);

  async function onCopy() {
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
      setTimeout(() => setCopied(false), 1800);
    } catch {
      /* Clipboard API may be unavailable in insecure contexts. */
    }
  }

  return (
    <button
      type="button"
      className="btn-quiet btn-sm"
      onClick={() => void onCopy()}
      aria-label={copied ? 'Copied to clipboard' : label}
    >
      {copied ? 'Copied' : label}
    </button>
  );
}

export function BackToTop() {
  const [visible, setVisible] = useState(false);

  useEffect(() => {
    const onScroll = () => setVisible(window.scrollY > 480);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  if (!visible) return null;

  return (
    <button
      type="button"
      onClick={() => window.scrollTo({ top: 0, behavior: 'smooth' })}
      aria-label="Back to top"
      className="back-to-top btn-secondary btn-sm fixed bottom-5 right-5 z-30 shadow-md"
    >
      Back to top
    </button>
  );
}

// ---------------------------------------------------------------------------
// Avatar
// ---------------------------------------------------------------------------

export function initialsOf(name: string | null | undefined, fallback = '?'): string {
  const parts = (name ?? '').trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return fallback;
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
}

export function Avatar({
  name,
  size = 38,
}: {
  name: string | null | undefined;
  size?: number;
}) {
  return (
    <span
      className="avatar-initials"
      aria-hidden="true"
      style={{ width: size, height: size, fontSize: size * 0.38 }}
    >
      {initialsOf(name)}
    </span>
  );
}

// ---------------------------------------------------------------------------
// Dialog
// ---------------------------------------------------------------------------

/**
 * A modal that traps focus, restores it on close, closes on Escape, and labels
 * itself. Rendered inline rather than through a portal, which keeps it inside
 * the route transition and avoids a second stacking context.
 */
export function Dialog({
  open,
  title,
  description,
  onClose,
  children,
  footer,
  wide,
}: {
  open: boolean;
  title: string;
  description?: string;
  onClose: () => void;
  children: ReactNode;
  footer?: ReactNode;
  wide?: boolean;
}) {
  const titleId = useId();
  const descId = useId();
  const ref = useRef<HTMLDivElement>(null);
  const previouslyFocused = useRef<HTMLElement | null>(null);

  useEffect(() => {
    if (!open) return;
    previouslyFocused.current = document.activeElement as HTMLElement | null;
    const node = ref.current;
    // Focus the first control so keyboard users land inside the dialog.
    const focusable = node?.querySelectorAll<HTMLElement>(
      'button, [href], input, select, textarea, [tabindex]:not([tabindex="-1"])',
    );
    focusable?.[0]?.focus();

    function onKeyDown(e: KeyboardEvent) {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onClose();
        return;
      }
      if (e.key !== 'Tab' || !node) return;
      const items = Array.from(
        node.querySelectorAll<HTMLElement>(
          'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])',
        ),
      ).filter((el) => el.offsetParent !== null);
      if (items.length === 0) return;
      const first = items[0];
      const last = items[items.length - 1];
      if (e.shiftKey && document.activeElement === first) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && document.activeElement === last) {
        e.preventDefault();
        first.focus();
      }
    }

    document.addEventListener('keydown', onKeyDown, true);
    const prevOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.removeEventListener('keydown', onKeyDown, true);
      document.body.style.overflow = prevOverflow;
      previouslyFocused.current?.focus();
    };
  }, [open, onClose]);

  if (!open) return null;

  return (
    <div
      className="dialog-backdrop"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div
        ref={ref}
        className={`dialog ${wide ? 'dialog-wide' : ''}`}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        aria-describedby={description ? descId : undefined}
      >
        <div className="dialog-head">
          <div className="min-w-0">
            <h2 id={titleId} className="card-title">
              {title}
            </h2>
            {description && (
              <p id={descId} className="muted-sm mt-1">
                {description}
              </p>
            )}
          </div>
          <button className="btn-quiet btn-sm" onClick={onClose} aria-label="Close">
            Close
          </button>
        </div>
        <div className="dialog-body">{children}</div>
        {footer && <div className="dialog-foot">{footer}</div>}
      </div>
    </div>
  );
}

/**
 * A confirmation step for anything that is awkward to undo. `danger` turns the
 * confirm button red; `requireText` makes the person type a word, which is the
 * right friction for closing a vacancy or deleting a shortlist.
 */
export function ConfirmDialog({
  open,
  title,
  body,
  confirmLabel = 'Confirm',
  danger,
  busy,
  requireText,
  onConfirm,
  onClose,
}: {
  open: boolean;
  title: string;
  body: ReactNode;
  confirmLabel?: string;
  danger?: boolean;
  busy?: boolean;
  requireText?: string;
  onConfirm: () => void;
  onClose: () => void;
}) {
  const [typed, setTyped] = useState('');
  const inputId = useId();
  useEffect(() => {
    if (open) setTyped('');
  }, [open]);

  const ready = !requireText || typed.trim().toLowerCase() === requireText.toLowerCase();

  return (
    <Dialog
      open={open}
      title={title}
      onClose={onClose}
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button
            className={`${danger ? 'btn-danger' : 'btn-primary'} btn btn-sm`}
            onClick={onConfirm}
            disabled={busy || !ready}
          >
            {busy ? 'Working…' : confirmLabel}
          </button>
        </>
      }
    >
      <div className="stack-sm text-sm">
        {typeof body === 'string' ? <p>{body}</p> : body}
        {requireText && (
          <div>
            <label htmlFor={inputId} className="mb-1 block text-sm font-medium">
              Type <strong>{requireText}</strong> to confirm
            </label>
            <input
              id={inputId}
              className="input"
              value={typed}
              onChange={(e) => setTyped(e.target.value)}
              autoComplete="off"
            />
          </div>
        )}
      </div>
    </Dialog>
  );
}

// ---------------------------------------------------------------------------
// Form helpers
// ---------------------------------------------------------------------------

export function FormRow({
  label,
  htmlFor,
  error,
  hint,
  required,
  children,
}: {
  label: string;
  htmlFor: string;
  error?: string;
  hint?: string;
  required?: boolean;
  children: ReactNode;
}) {
  const hintId = `${htmlFor}-hint`;
  const errId = `${htmlFor}-error`;
  return (
    <div>
      <label htmlFor={htmlFor} className="mb-1 block text-sm font-medium">
        {label}
        {required && (
          <span className="text-brand" aria-hidden="true">
            {' '}
            *
          </span>
        )}
        {required && <span className="sr-only"> (required)</span>}
      </label>
      {children}
      {hint && !error && (
        <p id={hintId} className="mt-1 text-xs text-muted">
          {hint}
        </p>
      )}
      {error && (
        <p id={errId} className="mt-1 text-xs font-medium text-danger" role="alert">
          {error}
        </p>
      )}
    </div>
  );
}

/** Two-column form grid that collapses on small screens. */
export function FormGrid({ children }: { children: ReactNode }) {
  return <div className="grid gap-4 sm:grid-cols-2">{children}</div>;
}

export function Fieldset({ legend, children }: { legend: string; children: ReactNode }) {
  return (
    <fieldset className="stack">
      <legend className="font-display text-sm font-bold">{legend}</legend>
      {children}
    </fieldset>
  );
}

/** A form that calls `onSubmit` and never reloads the page. */
export function Form({
  onSubmit,
  children,
  className = 'stack',
}: {
  onSubmit: () => void;
  children: ReactNode;
  className?: string;
}) {
  return (
    <form
      className={className}
      noValidate
      onSubmit={(e: FormEvent) => {
        e.preventDefault();
        onSubmit();
      }}
    >
      {children}
    </form>
  );
}

// ---------------------------------------------------------------------------
// Tabs
// ---------------------------------------------------------------------------

export function Tabs<T extends string>({
  tabs,
  active,
  onChange,
  label,
}: {
  tabs: { key: T; label: string; count?: number }[];
  active: T;
  onChange: (key: T) => void;
  label: string;
}) {
  return (
    <div className="tabs" role="tablist" aria-label={label}>
      {tabs.map((t) => (
        <button
          key={t.key}
          role="tab"
          type="button"
          aria-selected={active === t.key}
          className="tab"
          onClick={() => onChange(t.key)}
        >
          {t.label}
          {typeof t.count === 'number' && <span className="muted-sm"> ({t.count})</span>}
        </button>
      ))}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Pagination
// ---------------------------------------------------------------------------

export function Pager({
  offset,
  limit,
  total,
  onChange,
}: {
  offset: number;
  limit: number;
  total: number;
  onChange: (next: number) => void;
}) {
  if (total <= limit) return null;
  const from = offset + 1;
  const to = Math.min(offset + limit, total);
  return (
    <div className="row justify-between">
      <p className="muted-sm" aria-live="polite">
        Showing {from}–{to} of {total}
      </p>
      <div className="row">
        <button
          className="btn-secondary btn-sm"
          disabled={offset === 0}
          onClick={() => onChange(Math.max(0, offset - limit))}
        >
          Previous
        </button>
        <button
          className="btn-secondary btn-sm"
          disabled={to >= total}
          onClick={() => onChange(offset + limit)}
        >
          Next
        </button>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Charts, drawn as accessible markup rather than images
// ---------------------------------------------------------------------------

export function FunnelChart({
  stages,
}: {
  stages: { key: string; label: string; count: number }[];
}) {
  const max = Math.max(1, ...stages.map((s) => s.count));
  return (
    <div className="funnel">
      {stages.map((s, i) => {
        const pct = Math.round((s.count / max) * 100);
        const previous = i > 0 ? stages[i - 1].count : null;
        const rate = previous && previous > 0 ? Math.round((s.count / previous) * 100) : null;
        return (
          <div key={s.key} className="funnel-row">
            <span className="funnel-label">{s.label}</span>
            <div
              className="funnel-track"
              role="img"
              aria-label={`${s.label}: ${s.count}${rate != null ? `, ${rate}% of the previous stage` : ''}`}
            >
              <div
                className="funnel-fill"
                data-tone={i >= 4 ? 'violet' : undefined}
                style={{ width: `${Math.max(pct, s.count > 0 ? 6 : 0)}%` }}
              >
                {rate != null && pct > 22 ? `${rate}%` : ''}
              </div>
            </div>
            <span className="funnel-value">{s.count.toLocaleString()}</span>
          </div>
        );
      })}
    </div>
  );
}

export function BarChart({
  points,
  primaryLabel,
  secondaryLabel,
}: {
  points: { day: string; primary: number; secondary: number }[];
  primaryLabel: string;
  secondaryLabel: string;
}) {
  const max = Math.max(1, ...points.map((p) => Math.max(p.primary, p.secondary)));
  const first = points[0]?.day;
  const last = points[points.length - 1]?.day;
  return (
    <div>
      <div className="chart" role="img" aria-label={`${primaryLabel} and ${secondaryLabel} per day`}>
        {points.map((p) => (
          <div key={p.day} className="chart-col" title={`${p.day}: ${p.primary} ${primaryLabel}, ${p.secondary} ${secondaryLabel}`}>
            <div
              className="chart-bar chart-bar-secondary"
              style={{ height: `${(p.secondary / max) * 100}%` }}
            />
            <div className="chart-bar" style={{ height: `${(p.primary / max) * 100}%` }} />
          </div>
        ))}
      </div>
      <div className="chart-axis">
        <span>{first ? formatShortDate(first) : ''}</span>
        <span>{last ? formatShortDate(last) : ''}</span>
      </div>
      <div className="chart-legend">
        <span className="chart-key">
          <span className="chart-swatch" style={{ background: 'var(--color-brand)' }} aria-hidden="true" />
          {primaryLabel}
        </span>
        <span className="chart-key">
          <span
            className="chart-swatch"
            style={{ background: 'var(--violet-100)' }}
            aria-hidden="true"
          />
          {secondaryLabel}
        </span>
      </div>
      {/* The same numbers as text, for anyone who cannot use the chart. */}
      <details className="mt-3">
        <summary className="muted-sm cursor-pointer">View these figures as a table</summary>
        <div className="table-wrap mt-2">
          <table className="dtable">
            <caption className="sr-only">{primaryLabel} and {secondaryLabel} per day</caption>
            <thead>
              <tr>
                <th scope="col">Day</th>
                <th scope="col" className="dtable-num">{primaryLabel}</th>
                <th scope="col" className="dtable-num">{secondaryLabel}</th>
              </tr>
            </thead>
            <tbody>
              {points.map((p) => (
                <tr key={p.day}>
                  <td>{formatShortDate(p.day)}</td>
                  <td className="dtable-num">{p.primary}</td>
                  <td className="dtable-num">{p.secondary}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </details>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Formatting
// ---------------------------------------------------------------------------

export function formatShortDate(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleDateString(undefined, { day: 'numeric', month: 'short' });
}

export function formatDate(iso: string | null | undefined): string {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '—';
  return d.toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' });
}

/** Returns the India business-calendar date as a stable YYYY-MM-DD key. */
export function businessDateKey(now: Date = new Date()): string {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Asia/Kolkata',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(now);
  const values = Object.fromEntries(parts.map((part) => [part.type, part.value]));
  return `${values.year}-${values.month}-${values.day}`;
}

/** Formats a YYYY-MM-DD business date without shifting it through browser-local time. */
export function formatBusinessDate(iso: string | null | undefined): string {
  if (!iso) return '—';
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso);
  if (!match) return formatDate(iso);
  const d = new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3])));
  if (Number.isNaN(d.getTime())) return '—';
  return d.toLocaleDateString(undefined, {
    timeZone: 'UTC',
    day: 'numeric',
    month: 'short',
    year: 'numeric',
  });
}

export function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '—';
  return d.toLocaleString(undefined, {
    day: 'numeric',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
}

/** "3 days ago", "in 2 hours". Falls back to a date when it is far away. */
export function relativeTime(iso: string | null | undefined): string {
  if (!iso) return '—';
  const then = new Date(iso).getTime();
  if (Number.isNaN(then)) return '—';
  const diffMs = then - Date.now();
  const abs = Math.abs(diffMs);
  const minute = 60_000;
  const hour = 3_600_000;
  const day = 86_400_000;
  if (abs < minute) return 'just now';
  if (abs > 30 * day) return formatDate(iso);
  const rtf = new Intl.RelativeTimeFormat(undefined, { numeric: 'auto' });
  if (abs < hour) return rtf.format(Math.round(diffMs / minute), 'minute');
  if (abs < day) return rtf.format(Math.round(diffMs / hour), 'hour');
  return rtf.format(Math.round(diffMs / day), 'day');
}

export function formatSalary(
  min: number | null,
  max: number | null,
  currency: string | null,
  period: string | null,
): string | null {
  if (min == null && max == null) return null;
  const code = currency || 'INR';
  const fmt = (n: number) => {
    try {
      return new Intl.NumberFormat(undefined, {
        style: 'currency',
        currency: code,
        maximumFractionDigits: 0,
        notation: n >= 100_000 ? 'compact' : 'standard',
      }).format(n);
    } catch {
      return `${code} ${Math.round(n).toLocaleString()}`;
    }
  };
  const per = period ? ` / ${period}` : '';
  if (min != null && max != null) return `${fmt(min)} – ${fmt(max)}${per}`;
  if (min != null) return `From ${fmt(min)}${per}`;
  return `Up to ${fmt(max as number)}${per}`;
}

export function formatPlace(city: string | null, country: string | null): string {
  return [city, country].filter(Boolean).join(', ') || '—';
}

// ---------------------------------------------------------------------------
// Icons. Inline so there is no icon dependency and they inherit currentColor.
// ---------------------------------------------------------------------------

const ICON = {
  width: 18,
  height: 18,
  viewBox: '0 0 24 24',
  fill: 'none',
  stroke: 'currentColor',
  strokeWidth: 1.8,
  strokeLinecap: 'round' as const,
  strokeLinejoin: 'round' as const,
  'aria-hidden': true,
};

export const IconGrid = () => (
  <svg {...ICON}>
    <rect x="3" y="3" width="7" height="7" rx="1.5" />
    <rect x="14" y="3" width="7" height="7" rx="1.5" />
    <rect x="3" y="14" width="7" height="7" rx="1.5" />
    <rect x="14" y="14" width="7" height="7" rx="1.5" />
  </svg>
);
export const IconBriefcase = () => (
  <svg {...ICON}>
    <rect x="2.5" y="7" width="19" height="13" rx="2" />
    <path d="M8.5 7V5.5A1.5 1.5 0 0 1 10 4h4a1.5 1.5 0 0 1 1.5 1.5V7M2.5 12h19" />
  </svg>
);
export const IconUsers = () => (
  <svg {...ICON}>
    <path d="M16 19v-1.5a3.5 3.5 0 0 0-3.5-3.5h-5A3.5 3.5 0 0 0 4 17.5V19" />
    <circle cx="10" cy="8" r="3.2" />
    <path d="M20 19v-1.5a3.5 3.5 0 0 0-2.6-3.4M15.5 5.2a3.2 3.2 0 0 1 0 5.6" />
  </svg>
);
export const IconSearch = () => (
  <svg {...ICON}>
    <circle cx="11" cy="11" r="6.5" />
    <path d="m16 16 4.5 4.5" />
  </svg>
);
export const IconBookmark = () => (
  <svg {...ICON}>
    <path d="M6 4h12v16l-6-4-6 4V4Z" />
  </svg>
);
export const IconCalendar = () => (
  <svg {...ICON}>
    <rect x="3" y="5" width="18" height="16" rx="2" />
    <path d="M3 10h18M8 3v4M16 3v4" />
  </svg>
);
export const IconChat = () => (
  <svg {...ICON}>
    <path d="M20 14.5A2.5 2.5 0 0 1 17.5 17H8l-4 3.5V6.5A2.5 2.5 0 0 1 6.5 4h11A2.5 2.5 0 0 1 20 6.5Z" />
  </svg>
);
export const IconChart = () => (
  <svg {...ICON}>
    <path d="M4 20V4M4 20h16M8 20v-6M12.5 20V9M17 20v-8" />
  </svg>
);
export const IconBuilding = () => (
  <svg {...ICON}>
    <path d="M4 21V5a1 1 0 0 1 1-1h8a1 1 0 0 1 1 1v16M14 21V10h5a1 1 0 0 1 1 1v10M4 21h16M7.5 8h3M7.5 12h3M7.5 16h3M17 14h0M17 17.5h0" />
  </svg>
);
export const IconCog = () => (
  <svg {...ICON}>
    <circle cx="12" cy="12" r="3.2" />
    <path d="M19.4 15a1.6 1.6 0 0 0 .3 1.8l.1.1a1.9 1.9 0 1 1-2.7 2.7l-.1-.1a1.6 1.6 0 0 0-1.8-.3 1.6 1.6 0 0 0-1 1.5v.2a1.9 1.9 0 1 1-3.8 0v-.1a1.6 1.6 0 0 0-1-1.5 1.6 1.6 0 0 0-1.8.3l-.1.1a1.9 1.9 0 1 1-2.7-2.7l.1-.1a1.6 1.6 0 0 0 .3-1.8 1.6 1.6 0 0 0-1.5-1H2.6a1.9 1.9 0 1 1 0-3.8h.2a1.6 1.6 0 0 0 1.5-1 1.6 1.6 0 0 0-.3-1.8l-.1-.1a1.9 1.9 0 1 1 2.7-2.7l.1.1a1.6 1.6 0 0 0 1.8.3h.1a1.6 1.6 0 0 0 1-1.5V2.6a1.9 1.9 0 1 1 3.8 0v.2a1.6 1.6 0 0 0 1 1.5 1.6 1.6 0 0 0 1.8-.3l.1-.1a1.9 1.9 0 1 1 2.7 2.7l-.1.1a1.6 1.6 0 0 0-.3 1.8v.1a1.6 1.6 0 0 0 1.5 1h.2a1.9 1.9 0 1 1 0 3.8h-.2a1.6 1.6 0 0 0-1.5 1Z" />
  </svg>
);
export const IconInbox = () => (
  <svg {...ICON} width="22" height="22">
    <path d="M4 13 6.2 5.6A2 2 0 0 1 8.1 4h7.8a2 2 0 0 1 1.9 1.6L20 13v5a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2v-5Z" />
    <path d="M4 13h4l1.2 2h5.6L16 13h4" />
  </svg>
);
export const IconAlert = () => (
  <svg {...ICON} width="22" height="22">
    <path d="M12 3.8 2.8 20h18.4L12 3.8ZM12 10v4.3M12 17.3h0" />
  </svg>
);
export const IconCheck = () => (
  <svg {...ICON}>
    <path d="m4.5 12.8 5 5L19.5 6.5" />
  </svg>
);
export const IconPlus = () => (
  <svg {...ICON}>
    <path d="M12 5v14M5 12h14" />
  </svg>
);
export const IconExternal = () => (
  <svg {...ICON} width="15" height="15">
    <path d="M14 4h6v6M20 4 10.5 13.5M18 14v4a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h4" />
  </svg>
);
export const IconBell = () => (
  <svg {...ICON}>
    <path d="M18 9A6 6 0 1 0 6 9c0 5-2 6.5-2 6.5h16S18 14 18 9ZM10.3 19.5a2 2 0 0 0 3.4 0" />
  </svg>
);
export const IconShield = () => (
  <svg {...ICON}>
    <path d="M12 3.5 5 6v6c0 4.3 3 7.3 7 8.5 4-1.2 7-4.2 7-8.5V6l-7-2.5Z" />
    <path d="m9 12 2.2 2.2L15.5 10" />
  </svg>
);
export const IconDoc = () => (
  <svg {...ICON}>
    <path d="M13.5 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8.5L13.5 3Z" />
    <path d="M13.5 3v5.5H19M8.5 13h7M8.5 16.5h5" />
  </svg>
);
