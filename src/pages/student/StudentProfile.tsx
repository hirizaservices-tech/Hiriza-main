import type { ReactNode } from 'react';
import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react';
import { Field, Notice } from '../../components/ui';
import { useAuth } from '../../auth/AuthProvider';
import { supabase } from '../../lib/supabase';
import { getActiveCareerTracks } from '../../lib/referenceData';
import {
  experienceSchema, fieldErrors, projectSchema, skillSchema, studentProfileSchema, validateResumeFile,
} from '../../lib/validation';
import { completionPercent, profileChecklist } from '../../lib/profileCompletion';
import { AVATAR_TYPES, validateAvatarFile } from '../../lib/avatar';
import { Avatar, useStudentShell } from './StudentShell';
import type { MyDiscoveryStatus } from '../../types/domain';

interface Track { id: string; name: string }
interface Skill { id: string; skill: string }
interface Project { id: string; title: string; description: string | null; url: string | null }
interface Experience { id: string; organization: string; role_title: string; description: string | null }

interface Form {
  fullName: string; college: string; degree: string; branch: string; graduationYear: string;
  careerTrackId: string; location: string; bio: string; githubUrl: string; linkedinUrl: string; portfolioUrl: string;
}
const EMPTY_FORM: Form = {
  fullName: '', college: '', degree: '', branch: '', graduationYear: '', careerTrackId: '',
  location: '', bio: '', githubUrl: '', linkedinUrl: '', portfolioUrl: '',
};

type Msg = { tone: 'success' | 'error'; text: string } | null;
const nullIfEmpty = (v: string | undefined) => (v && v.trim() !== '' ? v.trim() : null);

export default function StudentProfile() {
  const { session } = useAuth();
  const { refresh: refreshShell } = useStudentShell();
  const uid = session!.user.id;

  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [form, setForm] = useState<Form>(EMPTY_FORM);
  const [tracks, setTracks] = useState<Track[]>([]);
  const [skills, setSkills] = useState<Skill[]>([]);
  const [projects, setProjects] = useState<Project[]>([]);
  const [experiences, setExperiences] = useState<Experience[]>([]);
  const [resumePath, setResumePath] = useState<string | null>(null);
  const [consent, setConsent] = useState(false);

  const [errors, setErrors] = useState<Record<string, string>>({});
  const [saveMsg, setSaveMsg] = useState<Msg>(null);
  const [saving, setSaving] = useState(false);

  const set = (k: keyof Form) => (e: { target: { value: string } }) => setForm((f) => ({ ...f, [k]: e.target.value }));

  const load = useCallback(async () => {
    if (!supabase) return;
    setLoadError(false);
    setLoading(true);

    try {
      // Make sure the student's profile row exists so related records can reference it.
      const existing = await supabase.from('student_profiles').select('user_id').eq('user_id', uid).maybeSingle();
      if (existing.error) throw existing.error;
      if (!existing.data) {
        const created = await supabase.from('student_profiles').insert({ user_id: uid });
        if (created.error) throw created.error;
      }

      const [prof, sp, sk, pr, ex, co, trackRows] = await Promise.all([
        supabase.from('profiles').select('full_name').eq('id', uid).maybeSingle(),
        supabase.from('student_profiles').select('*').eq('user_id', uid).maybeSingle(),
        supabase.from('student_skills').select('id, skill').eq('student_id', uid).order('created_at'),
        supabase.from('student_projects').select('id, title, description, url').eq('student_id', uid).order('created_at'),
        supabase.from('student_experiences').select('id, organization, role_title, description').eq('student_id', uid).order('created_at'),
        supabase.from('employer_visibility_consents').select('granted').eq('student_id', uid).order('created_at', { ascending: false }).limit(1),
        getActiveCareerTracks(),
      ]);
      if ([prof, sp, sk, pr, ex, co].some((result) => result.error)) {
        throw new Error('One or more profile records could not be loaded.');
      }

      const p = sp.data;
      setForm({
        fullName: prof.data?.full_name ?? '',
        college: p?.college ?? '', degree: p?.degree ?? '', branch: p?.branch ?? '',
        graduationYear: p?.graduation_year ? String(p.graduation_year) : '',
        careerTrackId: p?.career_track_id ?? '', location: p?.location ?? '', bio: p?.bio ?? '',
        githubUrl: p?.github_url ?? '', linkedinUrl: p?.linkedin_url ?? '', portfolioUrl: p?.portfolio_url ?? '',
      });
      setResumePath(p?.resume_path ?? null);
      setTracks(trackRows);
      setSkills((sk.data ?? []) as Skill[]);
      setProjects((pr.data ?? []) as Project[]);
      setExperiences((ex.data ?? []) as Experience[]);
      setConsent(Boolean(co.data?.[0]?.granted));
    } catch {
      setLoadError(true);
    } finally {
      setLoading(false);
    }
  }, [uid]);
  useEffect(() => { void load(); }, [load]);

  const checklist = useMemo(() => profileChecklist({
    fullName: form.fullName, college: form.college, degree: form.degree, branch: form.branch,
    graduationYear: form.graduationYear ? Number(form.graduationYear) : null,
    careerTrackId: form.careerTrackId || null,
    skillCount: skills.length, projectCount: projects.length, hasResume: Boolean(resumePath),
    hasLink: Boolean(form.githubUrl.trim() || form.linkedinUrl.trim() || form.portfolioUrl.trim()),
  }), [form, skills, projects, resumePath]);
  const percent = completionPercent(checklist);

  async function saveProfile(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setSaveMsg(null);
    const year = form.graduationYear.trim() === '' ? null : Number(form.graduationYear);
    const parsed = studentProfileSchema.safeParse({
      ...form, graduationYear: year !== null && Number.isNaN(year) ? -1 : year, careerTrackId: form.careerTrackId || null,
    });
    if (!parsed.success) { setErrors(fieldErrors(parsed.error)); setSaveMsg({ tone: 'error', text: 'Fix the highlighted fields and save again.' }); return; }
    setErrors({});
    setSaving(true);
    const d = parsed.data;
    const [a, b] = await Promise.all([
      supabase.from('profiles').update({ full_name: d.fullName }).eq('id', uid),
      supabase.from('student_profiles').update({
        college: nullIfEmpty(d.college), degree: nullIfEmpty(d.degree), branch: nullIfEmpty(d.branch),
        graduation_year: d.graduationYear, career_track_id: d.careerTrackId, location: nullIfEmpty(d.location),
        bio: nullIfEmpty(d.bio), github_url: nullIfEmpty(d.githubUrl), linkedin_url: nullIfEmpty(d.linkedinUrl),
        portfolio_url: nullIfEmpty(d.portfolioUrl),
      }).eq('user_id', uid),
    ]);
    setSaving(false);
    setSaveMsg(a.error || b.error
      ? { tone: 'error', text: 'Your changes weren’t saved. Try again.' }
      : { tone: 'success', text: 'Profile saved.' });
    if (!a.error && !b.error) void refreshShell();
  }

  return (
    <div>
      <h1 className="text-3xl font-bold">Profile</h1>
      <p className="mt-2 max-w-2xl text-muted">Fill this in at your own pace. Everything saves to your account.</p>

      {loading && <p className="mt-8 text-muted" role="status">Loading your profile…</p>}
      {loadError && (
        <div className="mt-8 max-w-2xl">
          <Notice tone="error">
            We couldn’t load your profile. <button className="underline" onClick={() => { setLoading(true); void load(); }}>Try again</button>
          </Notice>
        </div>
      )}

      {!loading && !loadError && (
        <div className="mt-8 grid gap-8 lg:grid-cols-[20rem_1fr]">
          <aside className="space-y-6 self-start lg:sticky lg:top-6">
            <section className="rounded-2xl border border-line bg-white p-5" aria-labelledby="completion">
              <h2 id="completion" className="text-lg font-bold">Profile completion</h2>
              <div className="mt-3 flex items-center gap-3">
                <div className="h-2.5 flex-1 overflow-hidden rounded-full bg-mist" role="progressbar" aria-valuenow={percent} aria-valuemin={0} aria-valuemax={100} aria-label="Profile completion">
                  <div className="h-full rounded-full bg-brand transition-all" style={{ width: `${percent}%` }} />
                </div>
                <span className="text-sm font-semibold">{percent}%</span>
              </div>
              <ul className="mt-4 space-y-1.5 text-sm">
                {checklist.map((c) => (
                  <li key={c.key} className={c.done ? 'text-muted line-through' : 'text-ink'}>
                    <span className="sr-only">{c.done ? 'Done: ' : 'To do: '}</span>{c.label}
                  </li>
                ))}
              </ul>
            </section>
          </aside>

          <div className="space-y-8">
            <AvatarSection uid={uid} />
            <form onSubmit={saveProfile} className="space-y-5 rounded-2xl border border-line bg-white p-6" noValidate aria-labelledby="basics">
              <h2 id="basics" className="text-xl font-bold">Basics</h2>
              <div className="grid gap-4 sm:grid-cols-2">
                <Field label="Full name" htmlFor="fullName" error={errors.fullName}>
                  <input id="fullName" className="input" autoComplete="name" value={form.fullName} onChange={set('fullName')} />
                </Field>
                <Field label="Location" htmlFor="location" error={errors.location} hint="City or region. Optional.">
                  <input id="location" className="input" value={form.location} onChange={set('location')} />
                </Field>
                <Field label="College or institution" htmlFor="college" error={errors.college}>
                  <input id="college" className="input" value={form.college} onChange={set('college')} />
                </Field>
                <Field label="Graduation year" htmlFor="graduationYear" error={errors.graduationYear}>
                  <input id="graduationYear" inputMode="numeric" className="input" value={form.graduationYear} onChange={set('graduationYear')} />
                </Field>
                <Field label="Degree" htmlFor="degree" error={errors.degree}>
                  <input id="degree" className="input" placeholder="For example, B.Tech" value={form.degree} onChange={set('degree')} />
                </Field>
                <Field label="Branch or specialization" htmlFor="branch" error={errors.branch}>
                  <input id="branch" className="input" value={form.branch} onChange={set('branch')} />
                </Field>
              </div>

              <Field label="Career track" htmlFor="careerTrackId" error={errors.careerTrackId} hint="Your assessments follow this track. If you change it, you’ll see the new track’s assessments. Earlier results stay in your history, and only your current track counts toward human-interview eligibility.">
                <select id="careerTrackId" className="input" value={form.careerTrackId} onChange={set('careerTrackId')}>
                  <option value="">Select a track</option>
                  {tracks.map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}
                </select>
              </Field>

              <Field label="About you" htmlFor="bio" error={errors.bio} hint="Up to 1,000 characters. Optional.">
                <textarea id="bio" rows={4} className="input" value={form.bio} onChange={set('bio')} />
              </Field>

              <div className="grid gap-4 sm:grid-cols-3">
                <Field label="GitHub" htmlFor="githubUrl" error={errors.githubUrl}>
                  <input id="githubUrl" className="input" placeholder="https://" value={form.githubUrl} onChange={set('githubUrl')} />
                </Field>
                <Field label="LinkedIn" htmlFor="linkedinUrl" error={errors.linkedinUrl}>
                  <input id="linkedinUrl" className="input" placeholder="https://" value={form.linkedinUrl} onChange={set('linkedinUrl')} />
                </Field>
                <Field label="Portfolio" htmlFor="portfolioUrl" error={errors.portfolioUrl}>
                  <input id="portfolioUrl" className="input" placeholder="https://" value={form.portfolioUrl} onChange={set('portfolioUrl')} />
                </Field>
              </div>

              <div className="flex flex-wrap items-center gap-4">
                <button className="btn-primary" disabled={saving}>{saving ? 'Saving…' : 'Save profile'}</button>
                {saveMsg && <Notice tone={saveMsg.tone}>{saveMsg.text}</Notice>}
              </div>
            </form>

            <SkillsSection uid={uid} skills={skills} onChange={setSkills} />
            <ProjectsSection uid={uid} projects={projects} onChange={setProjects} />
            <ExperienceSection uid={uid} items={experiences} onChange={setExperiences} />
            <ResumeSection uid={uid} path={resumePath} onChange={setResumePath} />
            <ConsentSection uid={uid} granted={consent} onChange={setConsent} />
          </div>
        </div>
      )}
    </div>
  );
}

function Panel({ id, title, intro, children }: { id: string; title: string; intro?: string; children: ReactNode }) {
  return (
    <section aria-labelledby={id} className="rounded-2xl border border-line bg-white p-6">
      <h2 id={id} className="text-xl font-bold">{title}</h2>
      {intro && <p className="mt-1 text-sm text-muted">{intro}</p>}
      <div className="mt-5">{children}</div>
    </section>
  );
}

function SkillsSection({ uid, skills, onChange }: { uid: string; skills: Skill[]; onChange: (s: Skill[]) => void }) {
  const [value, setValue] = useState('');
  const [error, setError] = useState<string | null>(null);

  async function add(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    const parsed = skillSchema.safeParse(value);
    if (!parsed.success) return setError(parsed.error.issues[0].message);
    const { data, error: err } = await supabase.from('student_skills').insert({ student_id: uid, skill: parsed.data }).select('id, skill').single();
    if (err) return setError(err.code === '23505' ? 'You’ve already added that skill.' : 'The skill wasn’t added. Try again.');
    setError(null); setValue(''); onChange([...skills, data as Skill]);
  }
  async function remove(id: string) {
    if (!supabase) return;
    const { error: err } = await supabase.from('student_skills').delete().eq('id', id);
    if (err) return setError('The skill wasn’t removed. Try again.');
    onChange(skills.filter((s) => s.id !== id));
  }

  return (
    <Panel id="skills" title="Skills" intro="Add the skills you can show evidence for, such as Python, SQL, or Verilog.">
      {skills.length === 0 ? <p className="text-sm text-muted">No skills added yet.</p> : (
        <ul className="flex flex-wrap gap-2">
          {skills.map((s) => (
            <li key={s.id} className="inline-flex items-center gap-1 rounded-full bg-mist py-1 pl-3 pr-1 text-sm">
              {s.skill}
              <button className="rounded-full px-2 text-muted hover:text-ink" onClick={() => void remove(s.id)} aria-label={`Remove ${s.skill}`}>×</button>
            </li>
          ))}
        </ul>
      )}
      <form onSubmit={add} className="mt-4 flex max-w-md gap-2" noValidate>
        <label htmlFor="new-skill" className="sr-only">New skill</label>
        <input id="new-skill" className="input" placeholder="Add a skill" value={value} onChange={(e) => setValue(e.target.value)} />
        <button className="btn-secondary">Add</button>
      </form>
      {error && <p className="mt-2 text-xs font-medium text-danger" role="alert">{error}</p>}
    </Panel>
  );
}

function ProjectsSection({ uid, projects, onChange }: { uid: string; projects: Project[]; onChange: (p: Project[]) => void }) {
  const [f, setF] = useState({ title: '', description: '', url: '' });
  const [errors, setErrors] = useState<Record<string, string>>({});

  async function add(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    const parsed = projectSchema.safeParse(f);
    if (!parsed.success) return setErrors(fieldErrors(parsed.error));
    const { data, error } = await supabase.from('student_projects')
      .insert({ student_id: uid, title: parsed.data.title, description: nullIfEmpty(parsed.data.description), url: nullIfEmpty(parsed.data.url) })
      .select('id, title, description, url').single();
    if (error) return setErrors({ form: 'The project wasn’t added. Try again.' });
    setErrors({}); setF({ title: '', description: '', url: '' }); onChange([...projects, data as Project]);
  }
  async function remove(id: string) {
    if (!supabase) return;
    const { error } = await supabase.from('student_projects').delete().eq('id', id);
    if (error) return setErrors({ form: 'The project wasn’t removed. Try again.' });
    onChange(projects.filter((p) => p.id !== id));
  }

  return (
    <Panel id="projects" title="Projects" intro="Projects show how you apply your skills. Add a link if the work is public.">
      {projects.length === 0 ? <p className="text-sm text-muted">No projects added yet.</p> : (
        <ul className="divide-y divide-line">
          {projects.map((p) => (
            <li key={p.id} className="flex items-start justify-between gap-4 py-3">
              <div>
                <p className="font-medium">{p.title}</p>
                {p.description && <p className="text-sm text-muted">{p.description}</p>}
                {p.url && <a href={p.url} target="_blank" rel="noopener noreferrer" className="text-sm text-brand underline">{p.url}</a>}
              </div>
              <button className="btn-quiet shrink-0" onClick={() => void remove(p.id)} aria-label={`Remove project ${p.title}`}>Remove</button>
            </li>
          ))}
        </ul>
      )}
      <form onSubmit={add} className="mt-5 grid gap-4" noValidate>
        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Project title" htmlFor="p-title" error={errors.title}>
            <input id="p-title" className="input" value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} />
          </Field>
          <Field label="Link" htmlFor="p-url" error={errors.url} hint="Optional.">
            <input id="p-url" className="input" placeholder="https://" value={f.url} onChange={(e) => setF({ ...f, url: e.target.value })} />
          </Field>
        </div>
        <Field label="What you built" htmlFor="p-desc" error={errors.description} hint="Optional.">
          <textarea id="p-desc" rows={2} className="input" value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} />
        </Field>
        <div><button className="btn-secondary">Add project</button></div>
        {errors.form && <p className="text-xs font-medium text-danger" role="alert">{errors.form}</p>}
      </form>
    </Panel>
  );
}

function ExperienceSection({ uid, items, onChange }: { uid: string; items: Experience[]; onChange: (e: Experience[]) => void }) {
  const [f, setF] = useState({ organization: '', roleTitle: '', description: '' });
  const [errors, setErrors] = useState<Record<string, string>>({});

  async function add(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    const parsed = experienceSchema.safeParse(f);
    if (!parsed.success) return setErrors(fieldErrors(parsed.error));
    const { data, error } = await supabase.from('student_experiences')
      .insert({ student_id: uid, organization: parsed.data.organization, role_title: parsed.data.roleTitle, description: nullIfEmpty(parsed.data.description) })
      .select('id, organization, role_title, description').single();
    if (error) return setErrors({ form: 'The entry wasn’t added. Try again.' });
    setErrors({}); setF({ organization: '', roleTitle: '', description: '' }); onChange([...items, data as Experience]);
  }
  async function remove(id: string) {
    if (!supabase) return;
    const { error } = await supabase.from('student_experiences').delete().eq('id', id);
    if (error) return setErrors({ form: 'The entry wasn’t removed. Try again.' });
    onChange(items.filter((x) => x.id !== id));
  }

  return (
    <Panel id="experience" title="Experience and internships" intro="Optional. Add internships, part-time work, or research.">
      {items.length === 0 ? <p className="text-sm text-muted">No experience added yet.</p> : (
        <ul className="divide-y divide-line">
          {items.map((x) => (
            <li key={x.id} className="flex items-start justify-between gap-4 py-3">
              <div>
                <p className="font-medium">{x.role_title}, {x.organization}</p>
                {x.description && <p className="text-sm text-muted">{x.description}</p>}
              </div>
              <button className="btn-quiet shrink-0" onClick={() => void remove(x.id)} aria-label={`Remove ${x.role_title}`}>Remove</button>
            </li>
          ))}
        </ul>
      )}
      <form onSubmit={add} className="mt-5 grid gap-4" noValidate>
        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Organization" htmlFor="x-org" error={errors.organization}>
            <input id="x-org" className="input" value={f.organization} onChange={(e) => setF({ ...f, organization: e.target.value })} />
          </Field>
          <Field label="Your role" htmlFor="x-role" error={errors.roleTitle}>
            <input id="x-role" className="input" value={f.roleTitle} onChange={(e) => setF({ ...f, roleTitle: e.target.value })} />
          </Field>
        </div>
        <Field label="What you did" htmlFor="x-desc" error={errors.description} hint="Optional.">
          <textarea id="x-desc" rows={2} className="input" value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} />
        </Field>
        <div><button className="btn-secondary">Add experience</button></div>
        {errors.form && <p className="text-xs font-medium text-danger" role="alert">{errors.form}</p>}
      </form>
    </Panel>
  );
}

function ResumeSection({ uid, path, onChange }: { uid: string; path: string | null; onChange: (p: string | null) => void }) {
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<Msg>(null);

  async function upload(file: File | undefined) {
    if (!supabase || !file) return;
    setMsg(null);
    const problem = validateResumeFile(file);
    if (problem) return setMsg({ tone: 'error', text: problem });
    setBusy(true);
    const newPath = `${uid}/resume-${Date.now()}.pdf`;
    const up = await supabase.storage.from('resumes').upload(newPath, file, { contentType: 'application/pdf', upsert: false });
    if (up.error) { setBusy(false); return setMsg({ tone: 'error', text: 'The upload failed. Check the file and try again.' }); }
    const upd = await supabase.from('student_profiles').update({ resume_path: newPath }).eq('user_id', uid);
    if (upd.error) {
      await supabase.storage.from('resumes').remove([newPath]);
      setBusy(false);
      return setMsg({ tone: 'error', text: 'The resume uploaded but couldn’t be linked to your profile. Try again.' });
    }
    if (path) await supabase.storage.from('resumes').remove([path]);
    setBusy(false); onChange(newPath); setMsg({ tone: 'success', text: 'Resume uploaded.' });
  }

  async function view() {
    if (!supabase || !path) return;
    const { data, error } = await supabase.storage.from('resumes').createSignedUrl(path, 60);
    if (error || !data) return setMsg({ tone: 'error', text: 'Couldn’t open the resume. Try again.' });
    window.open(data.signedUrl, '_blank', 'noopener,noreferrer');
  }

  async function remove() {
    if (!supabase || !path) return;
    const upd = await supabase.from('student_profiles').update({ resume_path: null }).eq('user_id', uid);
    if (upd.error) return setMsg({ tone: 'error', text: 'The resume wasn’t removed. Try again.' });
    await supabase.storage.from('resumes').remove([path]);
    onChange(null); setMsg({ tone: 'success', text: 'Resume removed.' });
  }

  return (
    <Panel id="resume" title="Resume" intro="PDF only, up to 5 MB. Your resume is private. Companies can’t open it by default.">
      {path ? (
        <div className="flex flex-wrap items-center gap-3">
          <span className="text-sm">A resume is on file.</span>
          <button className="btn-secondary" onClick={() => void view()}>View</button>
          <button className="btn-quiet" onClick={() => void remove()}>Remove</button>
        </div>
      ) : <p className="text-sm text-muted">No resume uploaded yet.</p>}
      <div className="mt-4">
        <label htmlFor="resume-file" className="mb-1 block text-sm font-medium">{path ? 'Replace resume' : 'Upload resume'}</label>
        <input id="resume-file" type="file" accept="application/pdf,.pdf" disabled={busy} onChange={(e) => { void upload(e.target.files?.[0]); e.target.value = ''; }} className="block text-sm file:mr-3 file:rounded-lg file:border-0 file:bg-mist file:px-4 file:py-2 file:font-semibold file:text-navy" />
      </div>
      {busy && <p className="mt-3 text-sm text-muted" role="status">Uploading…</p>}
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </Panel>
  );
}

function ConsentSection({ uid, granted, onChange }: { uid: string; granted: boolean; onChange: (v: boolean) => void }) {
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<Msg>(null);

  async function update(next: boolean) {
    if (!supabase) return;
    setBusy(true); setMsg(null);
    const { error } = await supabase.from('employer_visibility_consents').insert({ student_id: uid, granted: next, statement_version: 'v1' });
    setBusy(false);
    if (error) return setMsg({ tone: 'error', text: 'Your choice wasn’t saved. Try again.' });
    onChange(next);
    setMsg({ tone: 'success', text: next ? 'Consent recorded.' : 'Consent withdrawn.' });
  }

  return (
    <Panel
      id="consent"
      title="Employer visibility"
      intro="You decide whether verified employers can find you in candidate search."
    >
      <DiscoveryStatus granted={granted} />

      <ul className="mt-5 space-y-2 text-sm text-ink">
        <li>
          <strong className="font-semibold">Consent alone is not enough.</strong> You also need a
          career track chosen and at least one real, scored assessment result. Simulated results
          never count.
        </li>
        <li>
          <strong className="font-semibold">Only verified employers can search.</strong> A company
          has to be approved by Hiriza before it can see candidate search at all.
        </li>
        <li>
          <strong className="font-semibold">Your contact details stay private.</strong> Employers who
          find you in search see your profile, skills and scores, not your email or phone number.
          Those are shared when you apply to them.
        </li>
        <li>
          <strong className="font-semibold">Resume access is recorded.</strong> Every time an
          employer opens your resume it is logged, and you can see it below.
        </li>
        <li>
          <strong className="font-semibold">You can withdraw at any time,</strong> and you disappear
          from search immediately. Each change is kept as a record.
        </li>
      </ul>

      <p className="mt-4 text-sm">
        Your current choice:{' '}
        <strong className="font-semibold">
          {granted ? 'Verified employers may find you' : 'You have not opted in'}
        </strong>
        .
      </p>

      <div className="mt-4">
        {granted ? (
          <button className="btn-secondary" disabled={busy} onClick={() => void update(false)}>
            Turn off employer visibility
          </button>
        ) : (
          <button className="btn-primary" disabled={busy} onClick={() => void update(true)}>
            Let verified employers find me
          </button>
        )}
      </div>
      {msg && (
        <div className="mt-3">
          <Notice tone={msg.tone}>{msg.text}</Notice>
        </div>
      )}
    </Panel>
  );
}

/**
 * The live state of this candidate's discoverability, read from
 * my_discovery_status(). It reports the same conditions the database uses in
 * candidate_is_discoverable(), so what this says and what employers can actually
 * see cannot disagree.
 */
function DiscoveryStatus({ granted }: { granted: boolean }) {
  const [status, setStatus] = useState<MyDiscoveryStatus | null>(null);

  useEffect(() => {
    if (!supabase) return;
    let cancelled = false;
    void supabase.rpc('my_discovery_status').then(({ data }) => {
      if (!cancelled && data) setStatus(data as MyDiscoveryStatus);
    });
    return () => {
      cancelled = true;
    };
    // Re-read after the consent choice changes.
  }, [granted]);

  if (!status) return null;

  const conditions: [string, boolean][] = [
    ['You have opted in', status.consent_granted],
    ['You have chosen a career track', status.has_track],
    ['You have a real assessment result', status.has_real_result],
  ];

  return (
    <div className="rounded-xl border border-line p-4">
      <p className="row text-sm font-semibold">
        {status.discoverable ? (
          <span className="rounded-full bg-success-100 px-2.5 py-0.5 text-xs font-semibold text-success">
            Visible to verified employers
          </span>
        ) : (
          <span className="rounded-full bg-mist px-2.5 py-0.5 text-xs font-semibold text-muted">
            Not visible in candidate search
          </span>
        )}
      </p>

      <ul className="mt-3 space-y-1.5 text-sm">
        {conditions.map(([label, done]) => (
          <li key={label} className="flex items-start gap-2">
            <span aria-hidden="true" className={done ? 'text-success' : 'text-muted'}>
              {done ? '\u2713' : '\u25cb'}
            </span>
            <span className={done ? '' : 'text-muted'}>
              {label}
              {!done && <span className="sr-only"> (not done yet)</span>}
            </span>
          </li>
        ))}
      </ul>

      {!status.has_resume && (
        <p className="mt-3 text-sm text-muted">
          You have not uploaded a resume. You can still be discovered, but you cannot apply for jobs
          without one.
        </p>
      )}

      {status.minimum_score > 0 && (
        <p className="mt-3 text-sm text-muted">
          Employers can currently only discover candidates scoring {status.minimum_score} or above.
        </p>
      )}

      <div className="mt-4 border-t border-line pt-3">
        <p className="text-sm font-semibold">Who has opened your resume</p>
        {status.resume_opened_count === 0 ? (
          <p className="mt-1 text-sm text-muted">Nobody has opened your resume yet.</p>
        ) : (
          <>
            <p className="mt-1 text-sm text-muted">
              Opened {status.resume_opened_count} time{status.resume_opened_count === 1 ? '' : 's'}.
            </p>
            <ul className="mt-2 space-y-1.5 text-sm">
              {status.recent_resume_views.map((v, i) => (
                <li key={i} className="flex flex-wrap justify-between gap-2">
                  <span>{v.org_name ?? 'An employer'}</span>
                  <span className="text-xs text-muted">
                    {v.reason === 'application' ? 'because you applied' : 'from their shortlist'} ·{' '}
                    {new Date(v.created_at).toLocaleDateString()}
                  </span>
                </li>
              ))}
            </ul>
          </>
        )}
      </div>
    </div>
  );
}

function AvatarSection({ uid }: { uid: string }) {
  const { name, avatarUrl, refresh } = useStudentShell();
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<Msg>(null);

  async function upload(file: File | undefined) {
    if (!supabase || !file) return;
    setMsg(null);
    const problem = validateAvatarFile(file);
    if (problem) return setMsg({ tone: 'error', text: problem });
    setBusy(true);
    const existing = await supabase.from('student_profiles').select('avatar_path').eq('user_id', uid).maybeSingle();
    const oldPath = (existing.data?.avatar_path as string | null | undefined) ?? null;
    const path = `${uid}/avatar-${Date.now()}.${AVATAR_TYPES[file.type]}`;
    const up = await supabase.storage.from('avatars').upload(path, file, { contentType: file.type, upsert: false });
    if (up.error) { setBusy(false); return setMsg({ tone: 'error', text: 'The upload failed. Check the image and try again.' }); }
    const upd = await supabase.from('student_profiles').update({ avatar_path: path }).eq('user_id', uid);
    if (upd.error) {
      await supabase.storage.from('avatars').remove([path]);
      setBusy(false);
      return setMsg({ tone: 'error', text: 'The picture uploaded but couldn’t be linked to your profile. Try again.' });
    }
    if (oldPath) await supabase.storage.from('avatars').remove([oldPath]);
    setBusy(false);
    setMsg({ tone: 'success', text: 'Picture updated.' });
    await refresh();
  }

  async function remove() {
    if (!supabase) return;
    const existing = await supabase.from('student_profiles').select('avatar_path').eq('user_id', uid).maybeSingle();
    const oldPath = (existing.data?.avatar_path as string | null | undefined) ?? null;
    const upd = await supabase.from('student_profiles').update({ avatar_path: null }).eq('user_id', uid);
    if (upd.error) return setMsg({ tone: 'error', text: 'The picture wasn’t removed. Try again.' });
    if (oldPath) await supabase.storage.from('avatars').remove([oldPath]);
    setMsg({ tone: 'success', text: 'Picture removed.' });
    await refresh();
  }

  return (
    <Panel id="avatar" title="Profile picture" intro="JPG, PNG, or WebP, up to 2 MB. Your picture is private and isn’t shown to companies.">
      <div className="flex flex-wrap items-center gap-5">
        <Avatar url={avatarUrl} name={name} size={80} />
        <div>
          <label htmlFor="avatar-file" className="mb-1 block text-sm font-medium">{avatarUrl ? 'Change picture' : 'Upload a picture'}</label>
          <input
            id="avatar-file" type="file" accept="image/jpeg,image/png,image/webp" disabled={busy}
            onChange={(e) => { void upload(e.target.files?.[0]); e.target.value = ''; }}
            className="block text-sm file:mr-3 file:rounded-lg file:border-0 file:bg-mist file:px-4 file:py-2 file:font-semibold file:text-navy"
          />
          {avatarUrl && <button className="btn-quiet mt-2 px-0" onClick={() => void remove()}>Remove picture</button>}
        </div>
      </div>
      {busy && <p className="mt-3 text-sm text-muted" role="status">Uploading…</p>}
      {msg && <div className="mt-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </Panel>
  );
}
