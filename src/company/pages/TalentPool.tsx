import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import {
  Avatar,
  Chip,
  ConfirmDialog,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  Form,
  FormRow,
  IconBookmark,
  IconPlus,
  Loading,
  PageHeader,
  relativeTime,
} from '../components/kit';
import { poolSchema } from '../../lib/companyValidation';
import { fieldErrors } from '../../lib/validation';
import type { TalentPool as Pool, TalentPoolCandidate } from '../../types/domain';

/**
 * Saved candidates, organised into shortlists.
 *
 * A candidate who later withdraws employer visibility stays on the shortlist but
 * is flagged, rather than vanishing. Silently removing them would leave the team
 * wondering what happened; flagging them says plainly that the information is
 * now stale and should not be acted on.
 */
export default function TalentPool() {
  const { org, can } = useCompany();
  const { run, busy } = useRpcAction();
  const [activePool, setActivePool] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [deleting, setDeleting] = useState<Pool | null>(null);
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);

  const pools = useRpcQuery<Pool[]>('company_list_pools', { p_org: org?.org_id }, { skip: !org });
  const list = pools.data ?? [];
  const current = list.find((p) => p.pool_id === activePool) ?? list[0] ?? null;

  const members = useRpcQuery<TalentPoolCandidate[]>(
    'company_list_pool_candidates',
    { p_pool: current?.pool_id },
    { skip: !current },
  );

  async function removeCandidate(candidateId: string, name: string | null) {
    if (!current) return;
    const res = await run(
      'company_remove_from_pool',
      { p_pool: current.pool_id, p_candidate: candidateId },
      'We could not remove that candidate.',
    );
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: `Removed ${name ?? 'the candidate'} from ${current.name}.` });
    members.reload();
    pools.reload();
  }

  async function deletePool() {
    if (!deleting) return;
    const res = await run('company_delete_pool', { p_pool: deleting.pool_id }, 'We could not delete that shortlist.');
    setDeleting(null);
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: `Deleted "${deleting.name}".` });
    setActivePool(null);
    pools.reload();
  }

  if (!can('pool.write') && !can('applicant.view')) {
    return <ErrorState message="Your role does not include the talent pool." />;
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="Talent pool"
        subtitle="Candidates your team has saved, grouped into shortlists you can come back to."
        actions={
          can('pool.write') ? (
            <button className="btn-primary btn-sm" onClick={() => setCreating(true)}>
              <IconPlus /> New shortlist
            </button>
          ) : undefined
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {pools.loading && list.length === 0 ? (
        <Loading label="Loading shortlists" rows={3} />
      ) : pools.error ? (
        <ErrorState message={pools.error} onRetry={pools.reload} />
      ) : list.length === 0 ? (
        <EmptyState
          icon={<IconBookmark />}
          title="No shortlists yet"
          text="Create a shortlist, then save candidates to it from candidate search or from an application."
          action={
            can('pool.write') ? (
              <>
                <button className="btn-primary btn-sm" onClick={() => setCreating(true)}>
                  New shortlist
                </button>
                {can('candidate.search') && (
                  <Link className="btn-secondary btn-sm" to="/company/candidates">
                    Find candidates
                  </Link>
                )}
              </>
            ) : undefined
          }
        />
      ) : (
        <div className="grid gap-5 lg:grid-cols-[minmax(0,15rem)_minmax(0,1fr)]">
          {/* Shortlists */}
          <nav aria-label="Shortlists">
            <ul className="stack-sm">
              {list.map((p) => {
                const active = p.pool_id === current?.pool_id;
                return (
                  <li key={p.pool_id}>
                    <button
                      className="listing w-full text-left"
                      data-selected={active}
                      aria-current={active ? 'true' : undefined}
                      onClick={() => setActivePool(p.pool_id)}
                    >
                      <span className="row justify-between">
                        <span className="row min-w-0">
                          {p.colour && (
                            <span
                              aria-hidden="true"
                              style={{
                                width: '.6rem',
                                height: '.6rem',
                                borderRadius: '50%',
                                background: p.colour,
                                flex: 'none',
                              }}
                            />
                          )}
                          <strong className="truncate text-sm">{p.name}</strong>
                        </span>
                        <Chip tone={p.member_count > 0 ? 'info' : 'neutral'}>{p.member_count}</Chip>
                      </span>
                      {p.description && <span className="muted-sm mt-1 block truncate-2">{p.description}</span>}
                    </button>
                  </li>
                );
              })}
            </ul>
          </nav>

          {/* Saved candidates */}
          <div className="stack">
            {current && (
              <div className="row justify-between">
                <div className="min-w-0">
                  <h2 className="font-display text-lg font-bold">{current.name}</h2>
                  <p className="muted-sm">
                    {current.member_count} candidate{current.member_count === 1 ? '' : 's'} · created{' '}
                    {relativeTime(current.created_at)}
                  </p>
                </div>
                {can('pool.write') && (
                  <button className="btn-quiet btn-sm" onClick={() => setDeleting(current)}>
                    Delete shortlist
                  </button>
                )}
              </div>
            )}

            {members.loading && !members.data ? (
              <Loading label="Loading saved candidates" rows={3} />
            ) : members.error ? (
              <ErrorState message={members.error} onRetry={members.reload} />
            ) : (members.data ?? []).length === 0 ? (
              <EmptyState
                title="Nobody saved here yet"
                text="Save candidates to this shortlist from candidate search."
                action={
                  can('candidate.search') ? (
                    <Link className="btn-primary btn-sm" to="/company/candidates">
                      Find candidates
                    </Link>
                  ) : undefined
                }
              />
            ) : (
              <div className="stack-sm">
                {(members.data ?? []).map((m) => (
                  <article key={m.candidate_id} className="listing">
                    <div className="row justify-between gap-3">
                      <div className="row min-w-0 items-start">
                        <Avatar name={m.full_name} size={42} />
                        <div className="min-w-0">
                          <h3 className="listing-title truncate-1">{m.full_name ?? 'Candidate'}</h3>
                          <p className="listing-meta">
                            {m.track_name && <span>{m.track_name}</span>}
                            {m.location && <span>{m.location}</span>}
                            {m.college && <span>{m.college}</span>}
                          </p>
                          {m.skills.length > 0 && (
                            <div className="row mt-2">
                              {m.skills.slice(0, 6).map((s) => (
                                <Chip key={s} tone="info">
                                  {s}
                                </Chip>
                              ))}
                            </div>
                          )}
                          {m.note && <p className="muted-sm mt-2">“{m.note}”</p>}
                          <p className="muted-sm mt-1">
                            Saved {relativeTime(m.added_at)}
                            {m.added_by_name ? ` by ${m.added_by_name}` : ''}
                          </p>
                        </div>
                      </div>
                      <div className="shrink-0 text-right">
                        {m.best_ai_score != null && (
                          <>
                            <p className="font-display text-lg font-bold">{Math.round(m.best_ai_score)}</p>
                            <p className="muted-sm" style={{ fontSize: '.66rem' }}>
                              Best score
                            </p>
                          </>
                        )}
                        <div className="row mt-2 justify-end">
                          {m.already_applied && <Chip tone="good">Applied</Chip>}
                        </div>
                      </div>
                    </div>

                    {!m.still_discoverable && !m.already_applied && (
                      <div className="banner banner-warn mt-3" style={{ padding: '.6rem .75rem', fontSize: '.78rem' }}>
                        <span className="banner-grow">
                          This candidate has since turned employer visibility off. Their saved
                          details may be out of date, and you can no longer open their resume or
                          message them unless they apply to you.
                        </span>
                      </div>
                    )}

                    {can('pool.write') && (
                      <div className="row mt-3 justify-end border-t border-line pt-3">
                        <button
                          className="btn-quiet btn-sm"
                          disabled={busy}
                          onClick={() => void removeCandidate(m.candidate_id, m.full_name)}
                        >
                          Remove from shortlist
                        </button>
                      </div>
                    )}
                  </article>
                ))}
              </div>
            )}
          </div>
        </div>
      )}

      <CreatePoolDialog
        open={creating}
        onClose={() => setCreating(false)}
        onCreated={(name) => {
          setCreating(false);
          setFlash({ tone: 'success', text: `Created "${name}".` });
          pools.reload();
        }}
      />

      <ConfirmDialog
        open={deleting !== null}
        title="Delete this shortlist?"
        body={
          <>
            <p>
              <strong>{deleting?.name}</strong> and its {deleting?.member_count ?? 0} saved
              candidate(s) will be removed from your talent pool.
            </p>
            <p className="text-muted">
              The candidates themselves are not affected in any way, and any applications they have
              made to you stay exactly as they are.
            </p>
          </>
        }
        confirmLabel="Delete shortlist"
        danger
        busy={busy}
        requireText="delete"
        onConfirm={() => void deletePool()}
        onClose={() => setDeleting(null)}
      />
    </div>
  );
}

function CreatePoolDialog({
  open,
  onClose,
  onCreated,
}: {
  open: boolean;
  onClose: () => void;
  onCreated: (name: string) => void;
}) {
  const { org } = useCompany();
  const { run, busy } = useRpcAction();
  const [name, setName] = useState('');
  const [description, setDescription] = useState('');
  const [colour, setColour] = useState('#176b88');
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<string | null>(null);

  async function submit() {
    setMessage(null);
    const parsed = poolSchema.safeParse({ name, description, colour });
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      return;
    }
    setErrors({});
    const res = await run(
      'company_create_pool',
      {
        p_org: org?.org_id,
        p_name: name,
        p_description: description || null,
        p_colour: colour || null,
      },
      'We could not create that shortlist.',
    );
    if (!res.ok) {
      setMessage(res.message);
      return;
    }
    setName('');
    setDescription('');
    onCreated(parsed.data.name);
  }

  return (
    <Dialog
      open={open}
      title="New shortlist"
      description="A shortlist groups candidates you want to come back to, for a role or a cohort."
      onClose={onClose}
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void submit()}>
            {busy ? 'Creating…' : 'Create'}
          </button>
        </>
      }
    >
      {message && (
        <div className="mb-4">
          <Flash tone="error" onDismiss={() => setMessage(null)}>
            {message}
          </Flash>
        </div>
      )}
      <Form onSubmit={submit}>
        <FormRow label="Name" htmlFor="np-name" required error={errors.name}>
          <input
            id="np-name"
            className="input"
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="Platform engineers 2026"
          />
        </FormRow>
        <FormRow label="Description" htmlFor="np-desc" error={errors.description}>
          <textarea
            id="np-desc"
            className="input"
            rows={2}
            value={description}
            onChange={(e) => setDescription(e.target.value)}
          />
        </FormRow>
        <FormRow label="Colour" htmlFor="np-colour" error={errors.colour} hint="Helps tell shortlists apart.">
          <input
            id="np-colour"
            type="color"
            className="input"
            style={{ height: '2.6rem', padding: '.2rem' }}
            value={colour}
            onChange={(e) => setColour(e.target.value)}
          />
        </FormRow>
      </Form>
    </Dialog>
  );
}
