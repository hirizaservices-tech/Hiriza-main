import { useEffect, useMemo, useState } from 'react';
import { useCompany } from '../CompanyProvider';
import { VerificationRequired } from '../CompanyShell';
import { openResume, useRpcAction, useRpcQuery } from '../useRpc';
import { supabase } from '../../lib/supabase';
import {
  Avatar,
  Card,
  Chip,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  Form,
  FormRow,
  IconDoc,
  IconExternal,
  IconSearch,
  Loading,
  PageHeader,
  Pager,
  formatDate,
} from '../components/kit';
import { parseSkills } from '../../lib/companyValidation';
import type {
  CandidateProfile,
  CandidateSearchRow,
  TalentPool,
} from '../../types/domain';

const PAGE = 20;

interface Track {
  id: string;
  name: string;
}

/**
 * Candidate discovery.
 *
 * This screen can only show candidates who have deliberately turned employer
 * visibility ON and have a real assessment result, and only to a verified
 * organization with a recruiting role. All three conditions are enforced by
 * company_search_candidates(); none of them are decided here.
 *
 * The rows are deliberately thin. No email, no phone, no resume link, because
 * consenting to be discovered is not the same as handing over contact details.
 * Those are released once the candidate applies to one of your vacancies.
 */
export default function Candidates() {
  const { org, can, isVerified } = useCompany();
  const { run, busy } = useRpcAction();

  const [query, setQuery] = useState('');
  const [debounced, setDebounced] = useState('');
  const [track, setTrack] = useState('');
  const [skillsText, setSkillsText] = useState('');
  const [location, setLocation] = useState('');
  const [minYear, setMinYear] = useState('');
  const [minScore, setMinScore] = useState('');
  const [offset, setOffset] = useState(0);
  const [tracks, setTracks] = useState<Track[]>([]);
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [viewing, setViewing] = useState<CandidateSearchRow | null>(null);
  const [saving, setSaving] = useState<CandidateSearchRow | null>(null);

  const skills = useMemo(() => parseSkills(skillsText), [skillsText]);
  const skillsKey = skills.join('|');

  useEffect(() => {
    const t = setTimeout(() => setDebounced(query), 300);
    return () => clearTimeout(t);
  }, [query]);

  useEffect(() => setOffset(0), [debounced, track, skillsKey, location, minYear, minScore]);

  useEffect(() => {
    if (!supabase) return;
    void supabase
      .from('career_tracks')
      .select('id, name')
      .eq('is_active', true)
      .order('sort_order')
      .then(({ data }) => setTracks((data as Track[] | null) ?? []));
  }, []);

  const results = useRpcQuery<CandidateSearchRow[]>(
    'company_search_candidates',
    {
      p_org: org?.org_id,
      p_query: debounced || null,
      p_track: track || null,
      p_skills: skills.length > 0 ? skills : null,
      p_location: location || null,
      p_min_graduation_year: minYear ? Number(minYear) : null,
      p_max_graduation_year: null,
      p_min_score: minScore ? Number(minScore) : null,
      p_limit: PAGE,
      p_offset: offset,
    },
    { skip: !org || !isVerified || !can('candidate.search') },
  );

  const pools = useRpcQuery<TalentPool[]>(
    'company_list_pools',
    { p_org: org?.org_id },
    { skip: !org || !can('pool.write') },
  );

  if (!can('candidate.search')) {
    return (
      <ErrorState message="Candidate search is available to recruiters, owners and company admins. Ask one of them if you need it." />
    );
  }
  if (!isVerified) return <VerificationRequired what="search candidates" />;

  const rows = results.data ?? [];
  const total = Number(rows[0]?.total_count ?? 0);
  const hasFilters = Boolean(debounced || track || skills.length || location || minYear || minScore);

  async function saveToPool(candidate: CandidateSearchRow, poolId: string, note: string) {
    const res = await run(
      'company_add_to_pool',
      { p_pool: poolId, p_candidate: candidate.candidate_id, p_note: note || null },
      'We could not save that candidate.',
    );
    setSaving(null);
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: `Saved ${candidate.full_name ?? 'the candidate'} to your shortlist.` });
    results.reload();
  }

  function clearFilters() {
    setQuery('');
    setTrack('');
    setSkillsText('');
    setLocation('');
    setMinYear('');
    setMinScore('');
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="Find candidates"
        subtitle="Candidates who have chosen to be visible to employers and have completed a real Hiriza assessment."
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      <div className="banner banner-info">
        <span className="banner-grow">
          <strong className="block">Why some candidates are not here</strong>
          Nobody appears in this search unless they have switched employer visibility on themselves.
          If they switch it off, they disappear from it immediately. Contact details stay private
          until they apply to one of your vacancies.
        </span>
      </div>

      <div className="filter-bar">
        <div className="filter-field filter-grow">
          <label htmlFor="c-q">Search</label>
          <input
            id="c-q"
            className="input"
            placeholder="Name, college, degree or skill"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
          />
        </div>
        <div className="filter-field">
          <label htmlFor="c-track">Career track</label>
          <select id="c-track" className="input" value={track} onChange={(e) => setTrack(e.target.value)}>
            <option value="">Any track</option>
            {tracks.map((t) => (
              <option key={t.id} value={t.id}>
                {t.name}
              </option>
            ))}
          </select>
        </div>
        <div className="filter-field">
          <label htmlFor="c-skills">Skills</label>
          <input
            id="c-skills"
            className="input"
            placeholder="Python, React"
            value={skillsText}
            onChange={(e) => setSkillsText(e.target.value)}
          />
        </div>
        <div className="filter-field">
          <label htmlFor="c-loc">Location</label>
          <input
            id="c-loc"
            className="input"
            value={location}
            onChange={(e) => setLocation(e.target.value)}
          />
        </div>
        <div className="filter-field" style={{ minWidth: '7.5rem' }}>
          <label htmlFor="c-year">Graduating from</label>
          <input
            id="c-year"
            type="number"
            min={2000}
            max={2040}
            className="input"
            value={minYear}
            onChange={(e) => setMinYear(e.target.value)}
          />
        </div>
        <div className="filter-field" style={{ minWidth: '7.5rem' }}>
          <label htmlFor="c-score">Minimum score</label>
          <input
            id="c-score"
            type="number"
            min={0}
            max={100}
            className="input"
            value={minScore}
            onChange={(e) => setMinScore(e.target.value)}
          />
        </div>
        {hasFilters && (
          <button className="btn-quiet btn-sm" onClick={clearFilters}>
            Clear
          </button>
        )}
      </div>

      {skills.length > 0 && (
        <div className="row">
          <span className="muted-sm">Matching any of:</span>
          {skills.map((s) => (
            <Chip key={s} tone="info">
              {s}
            </Chip>
          ))}
        </div>
      )}

      {results.loading && rows.length === 0 ? (
        <Loading label="Searching candidates" rows={4} />
      ) : results.error ? (
        <ErrorState message={results.error} onRetry={results.reload} />
      ) : rows.length === 0 ? (
        <EmptyState
          icon={<IconSearch />}
          title={hasFilters ? 'Nothing matches those filters' : 'No discoverable candidates yet'}
          text={
            hasFilters
              ? 'Try fewer filters, or a different track.'
              : 'Candidates appear here once they switch employer visibility on and complete a scored assessment.'
          }
          action={
            hasFilters ? (
              <button className="btn-secondary btn-sm" onClick={clearFilters}>
                Clear filters
              </button>
            ) : undefined
          }
        />
      ) : (
        <>
          <p className="muted-sm" aria-live="polite">
            {total} candidate{total === 1 ? '' : 's'} match.
          </p>
          <div className="stack-sm">
            {rows.map((c) => (
              <article key={c.candidate_id} className="listing">
                <div className="row justify-between gap-3">
                  <div className="row min-w-0 items-start">
                    <Avatar name={c.full_name} size={46} />
                    <div className="min-w-0">
                      <h2 className="listing-title truncate-1">{c.full_name ?? 'Candidate'}</h2>
                      {c.headline && <p className="muted-sm">{c.headline}</p>}
                      <p className="listing-meta">
                        {c.location && <span>{c.location}</span>}
                        {c.college && <span>{c.college}</span>}
                        {c.graduation_year && <span>Class of {c.graduation_year}</span>}
                        {c.project_count > 0 && <span>{c.project_count} project(s)</span>}
                        {c.experience_count > 0 && <span>{c.experience_count} role(s)</span>}
                      </p>
                      {c.skills.length > 0 && (
                        <div className="row mt-2">
                          {c.skills.slice(0, 8).map((s) => (
                            <Chip key={s} tone="info">
                              {s}
                            </Chip>
                          ))}
                          {c.skills.length > 8 && <span className="muted-sm">+{c.skills.length - 8}</span>}
                        </div>
                      )}
                    </div>
                  </div>
                  <div className="shrink-0 text-right">
                    {c.best_ai_score != null && (
                      <>
                        <p className="font-display text-xl font-bold">{Math.round(c.best_ai_score)}</p>
                        <p className="muted-sm" style={{ fontSize: '.66rem' }}>
                          AI interview
                        </p>
                      </>
                    )}
                    <div className="row mt-2 justify-end">
                      {c.already_applied && <Chip tone="good">Applied to you</Chip>}
                      {c.in_talent_pool && <Chip tone="violet">Saved</Chip>}
                    </div>
                  </div>
                </div>

                <div className="row mt-3 justify-end border-t border-line pt-3">
                  <button className="btn-secondary btn-sm" onClick={() => setViewing(c)}>
                    View profile
                  </button>
                  {can('pool.write') && !c.in_talent_pool && (
                    <button className="btn-primary btn btn-sm" onClick={() => setSaving(c)}>
                      Save to shortlist
                    </button>
                  )}
                </div>
              </article>
            ))}
          </div>
          <Pager offset={offset} limit={PAGE} total={total} onChange={setOffset} />
        </>
      )}

      {viewing && org && (
        <CandidateProfileDialog
          orgId={org.org_id}
          candidate={viewing}
          onClose={() => setViewing(null)}
          onError={(text) => setFlash({ tone: 'error', text })}
        />
      )}

      {saving && (
        <SaveToPoolDialog
          candidate={saving}
          pools={pools.data ?? []}
          busy={busy}
          onClose={() => setSaving(null)}
          onSave={(poolId, note) => void saveToPool(saving, poolId, note)}
          onPoolCreated={() => pools.reload()}
        />
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Candidate profile
// ---------------------------------------------------------------------------

function CandidateProfileDialog({
  orgId,
  candidate,
  onClose,
  onError,
}: {
  orgId: string;
  candidate: CandidateSearchRow;
  onClose: () => void;
  onError: (message: string) => void;
}) {
  const [resumeBusy, setResumeBusy] = useState(false);
  const profile = useRpcQuery<CandidateProfile>('company_get_candidate', {
    p_org: orgId,
    p_candidate: candidate.candidate_id,
  });

  async function viewResume() {
    setResumeBusy(true);
    const res = await openResume(orgId, candidate.candidate_id);
    setResumeBusy(false);
    if (!res.ok) {
      onError(res.message);
      return;
    }
    window.open(res.url, '_blank', 'noopener,noreferrer');
  }

  const p = profile.data;

  return (
    <Dialog
      open
      wide
      title={candidate.full_name ?? 'Candidate'}
      description={candidate.headline ?? undefined}
      onClose={onClose}
    >
      {profile.loading ? (
        <Loading label="Loading profile" rows={4} />
      ) : profile.error ? (
        <ErrorState message={profile.error} onRetry={profile.reload} />
      ) : p ? (
        <div className="stack">
          {!p.contact_released && (
            <div className="banner banner-info">
              <span className="banner-grow">
                Their email and phone number are released once they apply to one of your vacancies
                and you shortlist them. You can message them through Hiriza in the meantime.
              </span>
            </div>
          )}

          <dl className="grid gap-4 sm:grid-cols-2">
            {p.contact_released && <Row label="Email" value={p.email} />}
            {p.contact_released && <Row label="Phone" value={p.phone} />}
            <Row label="Location" value={p.location} />
            <Row label="College" value={p.college} />
            <Row label="Degree" value={[p.degree, p.branch].filter(Boolean).join(' · ')} />
            <Row label="Graduating" value={p.graduation_year?.toString()} />
            <Row label="Career track" value={p.career_track} />
          </dl>

          {p.bio && <p className="whitespace-pre-wrap text-sm text-muted">{p.bio}</p>}

          <div className="row">
            {[
              ['GitHub', p.github_url],
              ['LinkedIn', p.linkedin_url],
              ['Portfolio', p.portfolio_url],
            ]
              .filter(([, url]) => url)
              .map(([label, url]) => (
                <a
                  key={label as string}
                  className="btn-quiet btn-sm"
                  href={url as string}
                  target="_blank"
                  rel="noopener noreferrer nofollow"
                >
                  {label} <IconExternal />
                </a>
              ))}
            {p.has_resume && (
              <button className="btn-secondary btn-sm" disabled={resumeBusy} onClick={() => void viewResume()}>
                <IconDoc /> {resumeBusy ? 'Opening…' : 'Resume'}
              </button>
            )}
          </div>

          {p.skills.length > 0 && (
            <div>
              <p className="tile-label">Skills</p>
              <div className="row mt-2">
                {p.skills.map((s) => (
                  <Chip key={s} tone="info">
                    {s}
                  </Chip>
                ))}
              </div>
            </div>
          )}

          {p.assessments.length > 0 && (
            <section>
              <h3 className="font-display text-base font-bold">Assessment results</h3>
              <ul className="stack-sm mt-2">
                {p.assessments.map((a, i) => (
                  <li key={i} className="row justify-between rounded-xl border border-line p-3">
                    <span>
                      <strong className="text-sm">
                        {a.kind === 'ai_interview' ? 'AI interview' : 'Online assessment'}
                      </strong>
                      {a.track && <span className="muted-sm"> · {a.track}</span>}
                      <span className="muted-sm block">{formatDate(a.created_at)}</span>
                    </span>
                    <Chip tone={(a.score ?? 0) >= 70 ? 'good' : 'neutral'}>
                      {a.score != null ? `${Math.round(a.score)} / 100` : '—'}
                    </Chip>
                  </li>
                ))}
              </ul>
            </section>
          )}

          {p.experiences.length > 0 && (
            <section>
              <h3 className="font-display text-base font-bold">Experience</h3>
              <ul className="stack-sm mt-2">
                {p.experiences.map((e, i) => (
                  <li key={i} className="rounded-xl border border-line p-3">
                    <p className="text-sm font-semibold">
                      {e.role_title} · {e.organization}
                    </p>
                    <p className="muted-sm">
                      {formatDate(e.start_date)} – {e.end_date ? formatDate(e.end_date) : 'present'}
                    </p>
                    {e.description && <p className="mt-1 whitespace-pre-wrap text-sm text-muted">{e.description}</p>}
                  </li>
                ))}
              </ul>
            </section>
          )}

          {p.projects.length > 0 && (
            <section>
              <h3 className="font-display text-base font-bold">Projects</h3>
              <ul className="stack-sm mt-2">
                {p.projects.map((pr, i) => (
                  <li key={i} className="rounded-xl border border-line p-3">
                    <p className="text-sm font-semibold">{pr.title}</p>
                    {pr.description && <p className="mt-1 whitespace-pre-wrap text-sm text-muted">{pr.description}</p>}
                    {pr.url && (
                      <a
                        className="mt-1.5 inline-flex items-center gap-1 text-sm text-brand underline"
                        href={pr.url}
                        target="_blank"
                        rel="noopener noreferrer nofollow"
                      >
                        View <IconExternal />
                      </a>
                    )}
                  </li>
                ))}
              </ul>
            </section>
          )}

          {p.applications.length > 0 && (
            <section>
              <h3 className="font-display text-base font-bold">Applications to you</h3>
              <ul className="stack-sm mt-2">
                {p.applications.map((a) => (
                  <li key={a.application_id} className="row justify-between rounded-xl border border-line p-3">
                    <span className="text-sm">{a.job_title}</span>
                    <span className="muted-sm">{formatDate(a.applied_at)}</span>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </div>
      ) : null}
    </Dialog>
  );
}

function Row({ label, value }: { label: string; value?: string | null }) {
  return (
    <div>
      <dt className="tile-label">{label}</dt>
      <dd className="mt-0.5 text-sm">{value || '—'}</dd>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Save to shortlist
// ---------------------------------------------------------------------------

function SaveToPoolDialog({
  candidate,
  pools,
  busy,
  onClose,
  onSave,
  onPoolCreated,
}: {
  candidate: CandidateSearchRow;
  pools: TalentPool[];
  busy: boolean;
  onClose: () => void;
  onSave: (poolId: string, note: string) => void;
  onPoolCreated: () => void;
}) {
  const { org } = useCompany();
  const { run, busy: creating } = useRpcAction();
  const [poolId, setPoolId] = useState(pools[0]?.pool_id ?? '');
  const [note, setNote] = useState('');
  const [newName, setNewName] = useState('');
  const [message, setMessage] = useState<string | null>(null);

  async function createPool() {
    const res = await run<string>(
      'company_create_pool',
      { p_org: org?.org_id, p_name: newName, p_description: null, p_colour: null },
      'We could not create that shortlist.',
    );
    if (!res.ok) {
      setMessage(res.message);
      return;
    }
    setPoolId(res.data);
    setNewName('');
    onPoolCreated();
  }

  return (
    <Dialog
      open
      title={`Save ${candidate.full_name ?? 'this candidate'}`}
      description="Saved candidates stay on your shortlist even if they later turn visibility off, and they are flagged when that happens."
      onClose={onClose}
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button
            className="btn-primary btn btn-sm"
            disabled={busy || !poolId}
            onClick={() => onSave(poolId, note)}
          >
            {busy ? 'Saving…' : 'Save'}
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
      <Form onSubmit={() => poolId && onSave(poolId, note)}>
        {pools.length > 0 ? (
          <FormRow label="Shortlist" htmlFor="p-pool" required>
            <select id="p-pool" className="input" value={poolId} onChange={(e) => setPoolId(e.target.value)}>
              {pools.map((p) => (
                <option key={p.pool_id} value={p.pool_id}>
                  {p.name} ({p.member_count})
                </option>
              ))}
            </select>
          </FormRow>
        ) : (
          <p className="muted-sm">You have no shortlists yet. Create one below.</p>
        )}

        <Card title="Or create a new shortlist">
          <div className="row">
            <input
              className="input flex-1"
              placeholder="Platform 2026"
              aria-label="New shortlist name"
              value={newName}
              onChange={(e) => setNewName(e.target.value)}
            />
            <button
              type="button"
              className="btn-secondary btn-sm"
              disabled={creating || newName.trim().length === 0}
              onClick={() => void createPool()}
            >
              {creating ? 'Creating…' : 'Create'}
            </button>
          </div>
        </Card>

        <FormRow label="Note (optional)" htmlFor="p-note" hint="Why you saved them. Your team can see this.">
          <textarea
            id="p-note"
            className="input"
            rows={3}
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
        </FormRow>
      </Form>
    </Dialog>
  );
}
