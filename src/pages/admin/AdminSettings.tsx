import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { ChangePasswordPanel } from '../../components/ChangePasswordPanel';
import { Field, Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { oaPlan, planProblem } from '../../lib/oaPlan';
import { BackgroundJobsPanel } from './BackgroundJobsPanel';

const SETTINGS = [
  { key: 'oa_duration_minutes', group: 'Online assessment', label: 'Time limit (minutes)', hint: 'Whole minutes, 5 to 120. Enforced by the server.', min: 5, max: 120, whole: true },
  { key: 'oa_question_count', group: 'Online assessment', label: 'Questions per attempt', hint: 'Whole number, 5 to 50.', min: 5, max: 50, whole: true },
  { key: 'oa_mix_easy_pct', group: 'Online assessment', label: 'Easy questions (%)', hint: 'Whole number, 0 to 100.', min: 0, max: 100, whole: true },
  { key: 'oa_mix_medium_pct', group: 'Online assessment', label: 'Medium questions (%)', hint: 'Hard questions fill the rest, so easy plus medium can’t pass 100.', min: 0, max: 100, whole: true },
  { key: 'oa_negative_mark', group: 'Online assessment', label: 'Negative marking', hint: 'Fraction of a question’s marks lost for a wrong answer, 0 to 1. Use 0 for no negative marking; 0.25 makes blind guessing on 4 options worth nothing.', min: 0, max: 1, whole: false },
  { key: 'oa_pass_mark', group: 'Online assessment', label: 'Pass mark (%)', hint: '0 to 100, as a percentage of the maximum weighted marks. A student must reach it before the AI interview unlocks.', min: 0, max: 100, whole: false },
  { key: 'ai_interview_minutes', group: 'AI interview', label: 'Time limit (minutes)', hint: 'Whole minutes, 10 to 90. Enforced by the server. An interview that runs out of time is closed and scored on the answers given so far.', min: 10, max: 90, whole: true },
  { key: 'ai_interview_camera_required', group: 'AI interview', label: 'Require the camera (1 = required, 0 = optional)', hint: 'When 1, a student must agree to camera use to start an interview. The server records the consent; it cannot confirm the camera is actually on. Camera checks happen only in the student’s browser, and no video is stored.', min: 0, max: 1, whole: true },
  { key: 'assessment_cooldown_days', group: 'Retakes and eligibility', label: 'Days between attempts', hint: 'Whole days, 0 to 60. How long a student waits before retaking the same assessment.', min: 0, max: 60, whole: true },
  { key: 'ai_eligibility_threshold', group: 'Retakes and eligibility', label: 'AI interview score for human-interview eligibility', hint: '0 to 100. Applied by the database to real (not simulated) AI interview scores in the student’s current track.', min: 0, max: 100, whole: false },
] as const;

export default function AdminSettings() {
  const [values, setValues] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [saving, setSaving] = useState(false);
  const [loadError, setLoadError] = useState(false);

  const load = useCallback(async () => {
    if (!supabase) return;
    const { data, error } = await supabase.from('platform_settings').select('key, value').in('key', SETTINGS.map((s) => s.key));
    if (error) { setLoadError(true); return; }
    const next: Record<string, string> = {};
    for (const row of data ?? []) next[row.key] = String(row.value);
    setValues(next);
  }, []);
  useEffect(() => { void load(); }, [load]);

  const n = (k: string) => Number((values[k] ?? '').trim());
  const plan = oaPlan(n('oa_question_count'), n('oa_mix_easy_pct'), n('oa_mix_medium_pct'));
  const preview = [n('oa_question_count'), n('oa_mix_easy_pct'), n('oa_mix_medium_pct'), n('oa_duration_minutes')].some((x) => Number.isNaN(x))
    ? 'Enter numbers to see the test layout.'
    : planProblem(plan) ?? `Each attempt: ${plan.easy} easy, ${plan.medium} medium, ${plan.hard} hard (${n('oa_question_count')} questions in ${n('oa_duration_minutes')} minutes).`;

  async function save(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null);
    // Validate everything first so a bad value never leaves the form half-saved.
    const parsed: { key: string; value: number }[] = [];
    for (const s of SETTINGS) {
      const raw = (values[s.key] ?? '').trim();
      const n = raw === '' ? Number.NaN : Number(raw);
      if (Number.isNaN(n) || n < s.min || n > s.max || (s.whole && !Number.isInteger(n))) {
        setMessage({ tone: 'error', text: `${s.label}: enter ${s.whole ? 'a whole number' : 'a number'} from ${s.min} to ${s.max}.` });
        return;
      }
      parsed.push({ key: s.key, value: n });
    }
    const num = (k: string) => parsed.find((p) => p.key === k)!.value;
    const mixProblem = planProblem(oaPlan(num('oa_question_count'), num('oa_mix_easy_pct'), num('oa_mix_medium_pct')));
    if (mixProblem) { setMessage({ tone: 'error', text: mixProblem }); return; }
    setSaving(true);
    for (const p of parsed) {
      const { error } = await supabase.rpc('admin_set_setting', { p_key: p.key, p_value: p.value });
      if (error) { setSaving(false); setMessage({ tone: 'error', text: 'The settings weren’t saved. Check the values and your permissions.' }); return; }
    }
    setSaving(false);
    setMessage({ tone: 'success', text: 'Settings saved.' });
    void load();
  }

  return (
    <div>
      <h1 className="text-3xl font-bold">Settings</h1>
      {loadError && <div className="mt-6 max-w-2xl"><Notice tone="error">Couldn’t load the settings.</Notice></div>}
      <section aria-labelledby="settings" className="mt-6 max-w-2xl rounded-2xl border border-line bg-white p-6">
        <h2 id="settings" className="text-xl font-bold">Assessment rules</h2>
        <p className="mt-2 text-sm text-muted">These rules are applied by the database, not the browser. Each change is recorded in the audit log.</p>
        <form onSubmit={save} className="mt-5 space-y-6" noValidate>
          {['Online assessment', 'AI interview', 'Retakes and eligibility'].map((group) => (
            <fieldset key={group} className="space-y-4">
              <legend className="mb-1 font-sans text-base font-semibold text-ink">{group}</legend>
              {SETTINGS.filter((s) => s.group === group).map((s) => (
                <Field key={s.key} label={s.label} htmlFor={`set-${s.key}`} hint={s.hint}>
                  <input id={`set-${s.key}`} inputMode="decimal" className="input max-w-[8rem]" value={values[s.key] ?? ''} onChange={(e) => setValues((v) => ({ ...v, [s.key]: e.target.value }))} />
                </Field>
              ))}
              {group === 'Online assessment' && <p className="rounded-lg bg-mist px-3 py-2 text-sm text-ink">{preview}</p>}
            </fieldset>
          ))}
          <button className="btn-primary" disabled={saving}>{saving ? 'Saving…' : 'Save settings'}</button>
        </form>
        {message && <div className="mt-4"><Notice tone={message.tone}>{message.text}</Notice></div>}
      </section>
      <BackgroundJobsPanel />
      <div className="mt-8 max-w-xl"><ChangePasswordPanel /></div>
    </div>
  );
}
