import { useEffect, useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { useRpcQuery } from '../../company/useRpc';
import { getActiveCareerTracks } from '../../lib/referenceData';
import {
  Chip,
  EmptyState,
  ErrorState,
  IconBriefcase,
  IconSearch,
  Loading,
  PageHeader,
  Pager,
  formatBusinessDate,
  formatPlace,
  formatSalary,
  relativeTime,
} from '../../company/components/kit';
import {
  EMPLOYMENT_TYPE_LABEL,
  EXPERIENCE_LEVEL_LABEL,
  WORK_ARRANGEMENT_LABEL,
  type EmploymentType,
  type ExperienceLevel,
  type JobSearchRow,
  type WorkArrangement,
} from '../../types/domain';

const PAGE = 10;

interface Track {
  id: string;
  name: string;
}

/**
 * Job discovery for candidates.
 *
 * This reads search_jobs(), the very same function and the very same rows the
 * Company Side writes. A vacancy appears here the moment a verified employer
 * publishes it, and disappears the moment they pause or close it. There is no
 * second copy of the data anywhere.
 */
export default function Jobs() {
  const [params, setParams] = useSearchParams();
  const [query, setQuery] = useState(params.get('q') ?? '');
  const [debounced, setDebounced] = useState(query);
  const [track, setTrack] = useState('');
  const [employment, setEmployment] = useState<'' | EmploymentType>('');
  const [arrangement, setArrangement] = useState<'' | WorkArrangement>('');
  const [level, setLevel] = useState<'' | ExperienceLevel>('');
  const [location, setLocation] = useState('');
  const [offset, setOffset] = useState(0);
  const [tracks, setTracks] = useState<Track[]>([]);

  useEffect(() => {
    const t = setTimeout(() => setDebounced(query), 300);
    return () => clearTimeout(t);
  }, [query]);

  useEffect(() => setOffset(0), [debounced, track, employment, arrangement, level, location]);

  useEffect(() => {
    let cancelled = false;
    void getActiveCareerTracks()
      .then((data) => {
        if (!cancelled) setTracks(data);
      })
      .catch(() => {
        if (!cancelled) setTracks([]);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  const results = useRpcQuery<JobSearchRow[]>('search_jobs', {
    p_query: debounced || null,
    p_track: track || null,
    p_employment: employment || null,
    p_arrangement: arrangement || null,
    p_level: level || null,
    p_location: location || null,
    p_limit: PAGE,
    p_offset: offset,
  });

  const rows = results.data ?? [];
  const total = Number(rows[0]?.total_count ?? 0);
  const hasFilters = useMemo(
    () => Boolean(debounced || track || employment || arrangement || level || location),
    [debounced, track, employment, arrangement, level, location],
  );

  function clearAll() {
    setQuery('');
    setTrack('');
    setEmployment('');
    setArrangement('');
    setLevel('');
    setLocation('');
    setParams(new URLSearchParams(), { replace: true });
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="Jobs"
        subtitle="Openings from employers Hiriza has verified. Apply with the profile and resume you already have."
      />

      <div className="filter-bar">
        <div className="filter-field filter-grow">
          <label htmlFor="sj-q">Search</label>
          <input
            id="sj-q"
            className="input"
            placeholder="Job title or skill"
            value={query}
            onChange={(e) => {
              setQuery(e.target.value);
              const next = new URLSearchParams(params);
              if (e.target.value) next.set('q', e.target.value);
              else next.delete('q');
              setParams(next, { replace: true });
            }}
          />
        </div>
        <div className="filter-field">
          <label htmlFor="sj-track">Career track</label>
          <select id="sj-track" className="input" value={track} onChange={(e) => setTrack(e.target.value)}>
            <option value="">Any track</option>
            {tracks.map((t) => (
              <option key={t.id} value={t.id}>
                {t.name}
              </option>
            ))}
          </select>
        </div>
        <div className="filter-field">
          <label htmlFor="sj-type">Type</label>
          <select
            id="sj-type"
            className="input"
            value={employment}
            onChange={(e) => setEmployment(e.target.value as '' | EmploymentType)}
          >
            <option value="">Any type</option>
            {(Object.keys(EMPLOYMENT_TYPE_LABEL) as EmploymentType[]).map((t) => (
              <option key={t} value={t}>
                {EMPLOYMENT_TYPE_LABEL[t]}
              </option>
            ))}
          </select>
        </div>
        <div className="filter-field">
          <label htmlFor="sj-arr">Arrangement</label>
          <select
            id="sj-arr"
            className="input"
            value={arrangement}
            onChange={(e) => setArrangement(e.target.value as '' | WorkArrangement)}
          >
            <option value="">Anywhere</option>
            {(Object.keys(WORK_ARRANGEMENT_LABEL) as WorkArrangement[]).map((t) => (
              <option key={t} value={t}>
                {WORK_ARRANGEMENT_LABEL[t]}
              </option>
            ))}
          </select>
        </div>
        <div className="filter-field">
          <label htmlFor="sj-level">Level</label>
          <select
            id="sj-level"
            className="input"
            value={level}
            onChange={(e) => setLevel(e.target.value as '' | ExperienceLevel)}
          >
            <option value="">Any level</option>
            {(Object.keys(EXPERIENCE_LEVEL_LABEL) as ExperienceLevel[]).map((t) => (
              <option key={t} value={t}>
                {EXPERIENCE_LEVEL_LABEL[t]}
              </option>
            ))}
          </select>
        </div>
        <div className="filter-field">
          <label htmlFor="sj-loc">Location</label>
          <input id="sj-loc" className="input" value={location} onChange={(e) => setLocation(e.target.value)} />
        </div>
        {hasFilters && (
          <button className="btn-quiet btn-sm" onClick={clearAll}>
            Clear
          </button>
        )}
      </div>

      {results.loading && rows.length === 0 ? (
        <Loading label="Searching jobs" rows={4} />
      ) : results.error ? (
        <ErrorState message={results.error} onRetry={results.reload} />
      ) : rows.length === 0 ? (
        <EmptyState
          icon={hasFilters ? <IconSearch /> : <IconBriefcase />}
          title={hasFilters ? 'Nothing matches those filters' : 'No openings right now'}
          text={
            hasFilters
              ? 'Try fewer filters, a different track, or a broader location.'
              : 'There are no published vacancies from verified employers at the moment. Check back soon.'
          }
          action={
            hasFilters ? (
              <button className="btn-secondary btn-sm" onClick={clearAll}>
                Clear filters
              </button>
            ) : undefined
          }
        />
      ) : (
        <>
          <p className="muted-sm" aria-live="polite">
            {total} opening{total === 1 ? '' : 's'}.
          </p>
          <div className="stack-sm">
            {rows.map((j) => {
              const pay = formatSalary(j.salary_min, j.salary_max, j.salary_currency, j.salary_period);
              return (
                <article key={j.job_id} className="listing">
                  <Link to={`/student/jobs/${j.job_id}`} className="block">
                    <div className="row justify-between gap-3">
                      <div className="min-w-0">
                        <h2 className="listing-title truncate-1">{j.title}</h2>
                        <p className="mt-0.5 text-sm font-semibold text-brand">{j.org_name}</p>
                        <p className="listing-meta">
                          <span>{EMPLOYMENT_TYPE_LABEL[j.employment_type]}</span>
                          <span>{WORK_ARRANGEMENT_LABEL[j.work_arrangement]}</span>
                          <span>{formatPlace(j.location_city, j.location_country)}</span>
                          <span>{EXPERIENCE_LEVEL_LABEL[j.experience_level]}</span>
                          {j.track_name && <span>{j.track_name}</span>}
                        </p>
                        {pay && <p className="mt-1.5 text-sm font-semibold text-ink">{pay}</p>}
                        {j.skills.length > 0 && (
                          <div className="row mt-2">
                            {j.skills.slice(0, 7).map((s) => (
                              <Chip key={s} tone="info">
                                {s}
                              </Chip>
                            ))}
                            {j.skills.length > 7 && <span className="muted-sm">+{j.skills.length - 7}</span>}
                          </div>
                        )}
                      </div>
                      <div className="shrink-0 text-right">
                        <p className="muted-sm">{j.published_at ? relativeTime(j.published_at) : ''}</p>
                        {j.application_deadline && (
                          <p className="muted-sm mt-1">Closes {formatBusinessDate(j.application_deadline)}</p>
                        )}
                        <p className="muted-sm mt-1">
                          {j.applicant_count} applicant{j.applicant_count === 1 ? '' : 's'}
                        </p>
                      </div>
                    </div>
                  </Link>
                  <div className="row mt-3 justify-end border-t border-line pt-3">
                    <Link className="btn-primary btn-sm" to={`/student/jobs/${j.job_id}`}>
                      View and apply
                    </Link>
                  </div>
                </article>
              );
            })}
          </div>
          <Pager offset={offset} limit={PAGE} total={total} onChange={setOffset} />
        </>
      )}
    </div>
  );
}
