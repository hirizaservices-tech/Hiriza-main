import { useEffect, useState } from 'react';
import { useCompany } from '../CompanyProvider';
import { signedUrl, usePreviewRpc, useRpcAction, useRpcQuery } from '../useRpc';
import { supabase } from '../../lib/supabase';
import { getCachedValue, invalidateCachedValue } from '../../lib/cache';
import {
  Card,
  Chip,
  Flash,
  Form,
  FormGrid,
  FormRow,
  IconCheck,
  IconShield,
  Loading,
  PageHeader,
  Tabs,
  VerificationChip,
  formatDate,
  initialsOf,
} from '../components/kit';
import { fieldErrors } from '../../lib/validation';
import {
  companyVerificationProfileSchema,
  organizationProfileSchema,
  validateDocumentFile,
  validateLogoFile,
} from '../../lib/companyValidation';
import {
  BUSINESS_ID_TYPE_LABEL,
  COMPANY_SIZES,
  type BusinessIdType,
  type CompanyOnboarding,
  type CompanySize,
  type Organization,
  type OrganizationDocument,
  type OrganizationLocation,
} from '../../types/domain';

type Tab = 'profile' | 'locations' | 'verification';

function profileFormFromOrganization(o: Organization) {
  return {
    name: o.name ?? '',
    legalName: o.legal_name ?? '',
    tagline: o.tagline ?? '',
    description: o.description ?? '',
    industry: o.industry ?? '',
    companySize: (o.company_size ?? '') as '' | CompanySize,
    foundedYear: o.founded_year?.toString() ?? '',
    websiteUrl: o.website_url ?? '',
    linkedinUrl: o.linkedin_url ?? '',
    careersUrl: o.careers_url ?? '',
    contactEmail: o.contact_email ?? '',
    contactPhone: o.contact_phone ?? '',
    businessIdType: (o.business_id_type ?? '') as '' | BusinessIdType,
    regLine1: o.registered_address_line1 ?? '',
    regLine2: o.registered_address_line2 ?? '',
    regCity: o.registered_city ?? '',
    regState: o.registered_state ?? '',
    regPostal: o.registered_postal_code ?? '',
    regCountry: o.registered_country ?? '',
  };
}

/**
 * The company profile: what candidates see next to your job adverts, plus the
 * verification state.
 *
 * Only owners and company admins can change any of this; company_update_organization()
 * refuses anyone else and also refuses to write a field that is not on its own
 * allow-list, so a crafted request cannot reach verification_status.
 */
export default function CompanyProfile() {
  const { org, can, refresh } = useCompany();
  const preview = usePreviewRpc();
  const { run, busy } = useRpcAction();
  const [tab, setTab] = useState<Tab>('profile');
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [logoUrl, setLogoUrl] = useState<string | null>(null);
  const [uploading, setUploading] = useState(false);
  const [row, setRow] = useState<Organization | null>(null);
  const [loading, setLoading] = useState(true);
  const [form, setForm] = useState({
    name: '',
    legalName: '',
    tagline: '',
    description: '',
    industry: '',
    companySize: '' as '' | CompanySize,
    foundedYear: '',
    websiteUrl: '',
    linkedinUrl: '',
    careersUrl: '',
    contactEmail: '',
    contactPhone: '',
    businessIdType: '' as '' | BusinessIdType,
    regLine1: '',
    regLine2: '',
    regCity: '',
    regState: '',
    regPostal: '',
    regCountry: '',
  });

  const onboarding = useRpcQuery<CompanyOnboarding>('my_company_onboarding', {});

  // Read through company_get_profile(): since 0022 the table API exposes only the
  // public columns of an organization, even to its own members.
  useEffect(() => {
    if (preview && org) {
      const o = preview.query('company_get_profile', { p_org: org.org_id }) as Organization | null;
      setRow(o);
      if (o) setForm(profileFormFromOrganization(o));
      setLoading(false);
      return;
    }
    if (!supabase || !org) return;
    let cancelled = false;
    setLoading(true);
    void supabase
      .rpc('company_get_profile', { p_org: org.org_id })
      .then(({ data }) => {
        if (cancelled) return;
        const o = data as Organization | null;
        setRow(o);
        if (o) setForm(profileFormFromOrganization(o));
        setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [org, preview, preview?.revision]);

  useEffect(() => {
    let cancelled = false;
    if (!row?.logo_path) {
      setLogoUrl(null);
      return;
    }
    void signedUrl('org-logos', row.logo_path, 3600).then((u) => {
      if (!cancelled) setLogoUrl(u);
    });
    return () => {
      cancelled = true;
    };
  }, [row?.logo_path]);

  function set<K extends keyof typeof form>(key: K, value: (typeof form)[K]) {
    setForm((f) => ({ ...f, [key]: value }));
  }

  async function reloadProfile() {
    if (preview && org) {
      const data = preview.query('company_get_profile', { p_org: org.org_id }) as Organization | null;
      if (data) setRow(data);
    } else if (supabase && org) {
      const { data, error } = await supabase.rpc('company_get_profile', { p_org: org.org_id });
      if (!error && data) setRow(data as Organization);
    }
    await refresh();
  }

  async function save() {
    setFlash(null);
    const parsed = organizationProfileSchema.safeParse({
      name: form.name,
      legalName: form.legalName,
      tagline: form.tagline,
      description: form.description,
      industry: form.industry,
      companySize: form.companySize === '' ? null : form.companySize,
      foundedYear: form.foundedYear === '' ? null : Number(form.foundedYear),
      websiteUrl: form.websiteUrl,
      linkedinUrl: form.linkedinUrl,
      careersUrl: form.careersUrl,
      contactEmail: form.contactEmail,
      contactPhone: form.contactPhone,
    });
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      setFlash({ tone: 'error', text: 'Check the highlighted fields.' });
      return;
    }
    setErrors({});
    const v = parsed.data;
    const previousRow = row;
    setRow((current) => current ? {
      ...current,
      name: v.name,
      legal_name: v.legalName || null,
      tagline: v.tagline || null,
      description: v.description || null,
      industry: v.industry || null,
      company_size: v.companySize ?? null,
      founded_year: v.foundedYear ?? null,
      website_url: v.websiteUrl || null,
      linkedin_url: v.linkedinUrl || null,
      careers_url: v.careersUrl || null,
      contact_email: v.contactEmail || null,
      contact_phone: v.contactPhone || null,
      business_id_type: form.businessIdType || null,
      registered_address_line1: form.regLine1 || null,
      registered_address_line2: form.regLine2 || null,
      registered_city: form.regCity || null,
      registered_state: form.regState || null,
      registered_postal_code: form.regPostal || null,
      registered_country: form.regCountry || null,
    } : current);

    const res = await run(
      'company_update_organization',
      {
        p_org: org?.org_id,
        p_patch: {
          name: v.name,
          legal_name: v.legalName || null,
          tagline: v.tagline || null,
          description: v.description || null,
          industry: v.industry || null,
          company_size: v.companySize ?? null,
          founded_year: v.foundedYear != null ? String(v.foundedYear) : null,
          website_url: v.websiteUrl || null,
          linkedin_url: v.linkedinUrl || null,
          careers_url: v.careersUrl || null,
          contact_email: v.contactEmail || null,
          contact_phone: v.contactPhone || null,
          business_id_type: form.businessIdType || '',
          registered_address_line1: form.regLine1,
          registered_address_line2: form.regLine2,
          registered_city: form.regCity,
          registered_state: form.regState,
          registered_postal_code: form.regPostal,
          registered_country: form.regCountry,
        },
      },
      'We could not save your profile.',
    );
    if (!res.ok) {
      setRow(previousRow);
      if (previousRow) setForm(profileFormFromOrganization(previousRow));
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: 'Company profile saved.' });
    await reloadProfile();
  }

  async function uploadLogo(file: File) {
    const problem = validateLogoFile(file);
    if (problem) {
      setFlash({ tone: 'error', text: problem });
      return;
    }
    if (!supabase || !org) return;
    setUploading(true);
    const ext = file.name.split('.').pop()?.toLowerCase() ?? 'png';
    const path = `${org.org_id}/logo-${Date.now()}.${ext}`;
    const up = await supabase.storage.from('org-logos').upload(path, file, { upsert: true });
    if (up.error) {
      setUploading(false);
      setFlash({ tone: 'error', text: 'The upload failed. Try a different image.' });
      return;
    }
    const res = await run(
      'company_update_organization',
      { p_org: org.org_id, p_patch: { logo_path: path } },
      'The image uploaded but we could not save it.',
    );
    setUploading(false);
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setRow((r) => (r ? { ...r, logo_path: path } : r));
    setFlash({ tone: 'success', text: 'Logo updated.' });
    await refresh();
  }

  if (loading) return <Loading label="Loading your company profile" rows={4} />;
  if (!row) return <Flash tone="error">We could not load your organization.</Flash>;

  const readOnly = !can('org.profile');

  return (
    <div className="stack-lg">
      <PageHeader
        title="Company profile"
        subtitle="What candidates see beside your job adverts, and where your business verification stands."
        actions={<VerificationChip status={row.verification_status} />}
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {readOnly && (
        <div className="banner banner-info">
          <span className="banner-grow">
            You can read this but not change it. Editing the company profile is for owners and
            company admins.
          </span>
        </div>
      )}

      <Tabs
        label="Profile sections"
        active={tab}
        onChange={setTab}
        tabs={[
          { key: 'profile', label: 'Profile' },
          { key: 'locations', label: 'Locations' },
          { key: 'verification', label: 'Verification' },
        ]}
      />

      {tab === 'profile' && (
        <>
          <MyDetails orgId={row.id} onFlash={setFlash} />
          <Card title="Logo">
            <div className="row">
              <span className="org-logo" style={{ width: '4.5rem', height: '4.5rem', fontSize: '1.4rem' }}>
                {logoUrl ? <img src={logoUrl} alt={`${row.name} logo`} width={72} height={72} loading="lazy" decoding="async" /> : initialsOf(row.name, 'H')}
              </span>
              <div>
                <label className={`btn-secondary btn-sm ${readOnly ? 'opacity-55' : 'cursor-pointer'}`}>
                  <input
                    type="file"
                    className="sr-only"
                    accept="image/png,image/jpeg,image/webp,image/svg+xml"
                    disabled={readOnly || uploading}
                    onChange={(e) => {
                      const f = e.target.files?.[0];
                      e.target.value = '';
                      if (f) void uploadLogo(f);
                    }}
                  />
                  {uploading ? 'Uploading…' : 'Upload a logo'}
                </label>
                <p className="muted-sm mt-2">PNG, JPG, WebP or SVG, up to 2 MB. A square image works best.</p>
              </div>
            </div>
          </Card>

          <Form onSubmit={() => void save()} className="stack">
            <Card title="About your organization">
              <fieldset disabled={readOnly} className="stack">
                <FormGrid>
                  <FormRow label="Name" htmlFor="o-name" required error={errors.name}>
                    <input id="o-name" className="input" value={form.name} onChange={(e) => set('name', e.target.value)} />
                  </FormRow>
                  <FormRow
                    label="Registered legal name"
                    htmlFor="o-legal"
                    error={errors.legalName}
                    hint="If it differs from the trading name."
                  >
                    <input
                      id="o-legal"
                      className="input"
                      value={form.legalName}
                      onChange={(e) => set('legalName', e.target.value)}
                    />
                  </FormRow>
                </FormGrid>
                <FormRow
                  label="Tagline"
                  htmlFor="o-tag"
                  error={errors.tagline}
                  hint="One line, shown under your name on job adverts."
                >
                  <input
                    id="o-tag"
                    className="input"
                    value={form.tagline}
                    onChange={(e) => set('tagline', e.target.value)}
                  />
                </FormRow>
                <FormRow
                  label="About"
                  htmlFor="o-desc"
                  error={errors.description}
                  hint="What you do and what it is like to work there."
                >
                  <textarea
                    id="o-desc"
                    className="input"
                    rows={6}
                    value={form.description}
                    onChange={(e) => set('description', e.target.value)}
                  />
                </FormRow>
                <FormGrid>
                  <FormRow label="Industry" htmlFor="o-ind" error={errors.industry} required hint="Required before company verification.">
                    <input
                      id="o-ind"
                      className="input"
                      value={form.industry}
                      onChange={(e) => set('industry', e.target.value)}
                    />
                  </FormRow>
                  <FormRow label="Company size" htmlFor="o-size" required hint="Required before company verification.">
                    <select
                      id="o-size"
                      className="input"
                      value={form.companySize}
                      onChange={(e) => set('companySize', e.target.value as '' | CompanySize)}
                    >
                      <option value="">Choose company size…</option>
                      {COMPANY_SIZES.map((s) => (
                        <option key={s} value={s}>
                          {s} people
                        </option>
                      ))}
                    </select>
                  </FormRow>
                  <FormRow label="Founded" htmlFor="o-founded" error={errors.foundedYear} required hint="Required before company verification.">
                    <input
                      id="o-founded"
                      type="number"
                      min={1800}
                      max={new Date().getFullYear()}
                      className="input"
                      value={form.foundedYear}
                      onChange={(e) => set('foundedYear', e.target.value)}
                    />
                  </FormRow>
                </FormGrid>
              </fieldset>
            </Card>

            <Card title="Links and contact">
              <fieldset disabled={readOnly}>
                <FormGrid>
                  <FormRow label="Website" htmlFor="o-web" error={errors.websiteUrl} required hint="Required before company verification.">
                    <input
                      id="o-web"
                      className="input"
                      placeholder="https://"
                      value={form.websiteUrl}
                      onChange={(e) => set('websiteUrl', e.target.value)}
                    />
                  </FormRow>
                  <FormRow label="LinkedIn" htmlFor="o-li" error={errors.linkedinUrl} required hint="Required before company verification.">
                    <input
                      id="o-li"
                      className="input"
                      placeholder="https://"
                      value={form.linkedinUrl}
                      onChange={(e) => set('linkedinUrl', e.target.value)}
                    />
                  </FormRow>
                  <FormRow label="Careers page" htmlFor="o-careers" error={errors.careersUrl}>
                    <input
                      id="o-careers"
                      className="input"
                      placeholder="https://"
                      value={form.careersUrl}
                      onChange={(e) => set('careersUrl', e.target.value)}
                    />
                  </FormRow>
                  <FormRow label="Hiring contact email" htmlFor="o-email" error={errors.contactEmail}>
                    <input
                      id="o-email"
                      type="email"
                      className="input"
                      value={form.contactEmail}
                      onChange={(e) => set('contactEmail', e.target.value)}
                    />
                  </FormRow>
                  <FormRow label="Hiring contact phone" htmlFor="o-phone" error={errors.contactPhone}>
                    <input
                      id="o-phone"
                      className="input"
                      value={form.contactPhone}
                      onChange={(e) => set('contactPhone', e.target.value)}
                    />
                  </FormRow>
                </FormGrid>
              </fieldset>
            </Card>

            <Card title="Registered office and business identifier">
              <p className="muted-sm">
                Used for verification. Seen by your team and the Hiriza review team, never by
                candidates.
              </p>
              <fieldset disabled={readOnly} className="stack mt-4">
                <FormGrid>
                  <FormRow label="Business identifier type" htmlFor="o-idtype" required hint="Choose CIN, LLPIN, GSTIN, Udyam or Other for a Shop Act registration.">
                    <select
                      id="o-idtype"
                      className="input"
                      value={form.businessIdType}
                      onChange={(e) => set('businessIdType', e.target.value as '' | BusinessIdType)}
                    >
                      <option value="">Choose…</option>
                      {(['cin', 'llpin', 'gstin', 'udyam', 'other'] as BusinessIdType[]).map((t) => (
                        <option key={t} value={t}>
                          {BUSINESS_ID_TYPE_LABEL[t]}
                        </option>
                      ))}
                    </select>
                  </FormRow>
                  <FormRow label="Registered address line 1" htmlFor="o-reg1" required hint="Required before company verification.">
                    <input id="o-reg1" className="input" value={form.regLine1} onChange={(e) => set('regLine1', e.target.value)} />
                  </FormRow>
                  <FormRow label="Address line 2" htmlFor="o-reg2">
                    <input id="o-reg2" className="input" value={form.regLine2} onChange={(e) => set('regLine2', e.target.value)} />
                  </FormRow>
                  <FormRow label="Registered city" htmlFor="o-regcity" required>
                    <input id="o-regcity" className="input" value={form.regCity} onChange={(e) => set('regCity', e.target.value)} />
                  </FormRow>
                  <FormRow label="Registered state" htmlFor="o-regstate" required>
                    <input id="o-regstate" className="input" value={form.regState} onChange={(e) => set('regState', e.target.value)} />
                  </FormRow>
                  <FormRow label="Registered postal code" htmlFor="o-regpostal" required>
                    <input id="o-regpostal" className="input" value={form.regPostal} onChange={(e) => set('regPostal', e.target.value)} />
                  </FormRow>
                  <FormRow label="Country" htmlFor="o-regcountry">
                    <input id="o-regcountry" className="input" value={form.regCountry} onChange={(e) => set('regCountry', e.target.value)} />
                  </FormRow>
                </FormGrid>
              </fieldset>
            </Card>

            {!readOnly && (
              <div className="row justify-end">
                <button className="btn-primary" disabled={busy}>
                  {busy ? 'Saving…' : 'Save profile'}
                </button>
              </div>
            )}
          </Form>
        </>
      )}

      {tab === 'locations' && <Locations orgId={row.id} readOnly={readOnly} onFlash={setFlash} />}

      {tab === 'verification' && (
        <Verification
          row={row}
          onboarding={onboarding.data}
          readOnly={readOnly}
          onChanged={async () => {
            onboarding.reload();
            await reloadProfile();
          }}
          onFlash={setFlash}
        />
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Locations
// ---------------------------------------------------------------------------

function Locations({
  orgId,
  readOnly,
  onFlash,
}: {
  orgId: string;
  readOnly: boolean;
  onFlash: (f: { tone: 'success' | 'error'; text: string }) => void;
}) {
  const preview = usePreviewRpc();
  const [rows, setRows] = useState<OrganizationLocation[] | null>(null);
  const [city, setCity] = useState('');
  const [region, setRegion] = useState('');
  const [country, setCountry] = useState('');
  const [isHq, setIsHq] = useState(false);
  const [busy, setBusy] = useState(false);

  const load = async () => {
    if (preview) {
      const data = (preview.readTable?.('organization_locations', { orgId }) as OrganizationLocation[] | undefined) ?? [];
      setRows(data);
      return;
    }
    const client = supabase;
    if (!client) return;
    try {
      const data = await getCachedValue(`company:locations:${orgId}`, 60_000, async () => {
        const result = await client
          .from('organization_locations')
          .select('*')
          .eq('org_id', orgId)
          .order('is_headquarters', { ascending: false });
        if (result.error) throw result.error;
        return (result.data as OrganizationLocation[] | null) ?? [];
      });
      setRows(data);
    } catch {
      setRows([]);
      onFlash({ tone: 'error', text: 'We could not load company locations.' });
    }
  };

  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [orgId]);

  async function add() {
    if (!supabase) return;
    if (city.trim() === '' || country.trim() === '') {
      onFlash({ tone: 'error', text: 'A location needs at least a city and a country.' });
      return;
    }
    const previousRows = rows ?? [];
    const optimisticId = `optimistic-${Date.now()}`;
    const values = {
      org_id: orgId,
      city: city.trim(),
      region: region.trim() || null,
      country: country.trim(),
      is_headquarters: isHq,
      label: isHq ? 'Headquarters' : null,
    };
    const optimisticRow: OrganizationLocation = { id: optimisticId, ...values };
    setRows([...previousRows, optimisticRow].sort((a, b) => Number(b.is_headquarters) - Number(a.is_headquarters)));
    setBusy(true);
    try {
      const { data: saved, error } = await supabase
        .from('organization_locations')
        .insert(values)
        .select('*')
        .single();
      if (error || !saved) {
        setRows(previousRows);
        onFlash({ tone: 'error', text: 'We could not add that location. Your changes were rolled back.' });
        return;
      }
      setRows((current) => (current ?? []).map((item) =>
        item.id === optimisticId ? saved as OrganizationLocation : item,
      ));
      setCity('');
      setRegion('');
      setCountry('');
      setIsHq(false);
      onFlash({ tone: 'success', text: 'Location added.' });
      invalidateCachedValue(`company:locations:${orgId}`);
      void load();
    } catch {
      setRows(previousRows);
      onFlash({ tone: 'error', text: 'We could not add that location. Your changes were rolled back.' });
    } finally {
      setBusy(false);
    }
  }

  async function remove(id: string) {
    if (!supabase) return;
    const previousRows = rows ?? [];
    setRows(previousRows.filter((item) => item.id !== id));
    setBusy(true);
    try {
      const { error } = await supabase.from('organization_locations').delete().eq('id', id);
      if (error) {
        setRows(previousRows);
        onFlash({ tone: 'error', text: 'We could not remove that location. Your changes were rolled back.' });
        return;
      }
      invalidateCachedValue(`company:locations:${orgId}`);
      void load();
    } catch {
      setRows(previousRows);
      onFlash({ tone: 'error', text: 'We could not remove that location. Your changes were rolled back.' });
    } finally {
      setBusy(false);
    }
  }

  return (
    <Card title="Where you are">
      <p className="muted-sm">Shown to candidates on your company profile and job adverts.</p>

      {rows === null ? (
        <div className="mt-4">
          <Loading label="Loading locations" rows={1} />
        </div>
      ) : rows.length === 0 ? (
        <p className="muted-sm mt-4">No locations added yet.</p>
      ) : (
        <ul className="stack-sm mt-4">
          {rows.map((l) => (
            <li key={l.id} className="row justify-between rounded-xl border border-line p-3">
              <span>
                <strong className="text-sm">{[l.city, l.region, l.country].filter(Boolean).join(', ')}</strong>
                {l.is_headquarters && (
                  <span className="ml-2">
                    <Chip tone="violet">Headquarters</Chip>
                  </span>
                )}
              </span>
              {!readOnly && (
                <button className="btn-quiet btn-sm" disabled={busy} onClick={() => void remove(l.id)}>
                  Remove
                </button>
              )}
            </li>
          ))}
        </ul>
      )}

      {!readOnly && (
        <Form onSubmit={() => void add()} className="mt-6">
          <FormGrid>
            <FormRow label="City" htmlFor="l-city" required>
              <input id="l-city" className="input" value={city} onChange={(e) => setCity(e.target.value)} />
            </FormRow>
            <FormRow label="State or region" htmlFor="l-region">
              <input id="l-region" className="input" value={region} onChange={(e) => setRegion(e.target.value)} />
            </FormRow>
            <FormRow label="Country" htmlFor="l-country" required>
              <input
                id="l-country"
                className="input"
                value={country}
                onChange={(e) => setCountry(e.target.value)}
              />
            </FormRow>
          </FormGrid>
          <label className="row cursor-pointer text-sm">
            <input type="checkbox" checked={isHq} onChange={(e) => setIsHq(e.target.checked)} />
            This is our head office
          </label>
          <div className="row justify-end">
            <button className="btn-secondary btn-sm" disabled={busy}>
              {busy ? 'Adding…' : 'Add location'}
            </button>
          </div>
        </Form>
      )}
    </Card>
  );
}

// ---------------------------------------------------------------------------
// Verification
// ---------------------------------------------------------------------------

function Verification({
  row,
  onboarding,
  readOnly,
  onChanged,
  onFlash,
}: {
  row: Organization;
  onboarding: CompanyOnboarding | null;
  readOnly: boolean;
  onChanged: () => void | Promise<void>;
  onFlash: (f: { tone: 'success' | 'error'; text: string }) => void;
}) {
  const preview = usePreviewRpc();
  const { run, busy } = useRpcAction();
  const [docs, setDocs] = useState<OrganizationDocument[] | null>(null);
  const [uploading, setUploading] = useState(false);
  const [reg, setReg] = useState(row.registration_number ?? '');
  const [tax, setTax] = useState(row.tax_id ?? '');

  const load = async () => {
    if (preview) {
      const data = (preview.readTable?.('organization_documents', { orgId: row.id }) as OrganizationDocument[] | undefined) ?? [];
      setDocs(data);
      return;
    }
    const client = supabase;
    if (!client) return;
    try {
      const data = await getCachedValue(`company:documents:${row.id}`, 60_000, async () => {
        const result = await client
          .from('organization_documents')
          .select('id, org_id, kind, file_path, original_name, created_at')
          .eq('org_id', row.id)
          .order('created_at', { ascending: false });
        if (result.error) throw result.error;
        return (result.data as OrganizationDocument[] | null) ?? [];
      });
      setDocs(data);
    } catch {
      setDocs([]);
      onFlash({ tone: 'error', text: 'We could not load company documents.' });
    }
  };

  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [row.id]);

  async function saveDetails() {
    const res = await run(
      'company_update_organization',
      { p_org: row.id, p_patch: { registration_number: reg || null, tax_id: tax || null } },
      'We could not save those details.',
    );
    if (!res.ok) {
      setReg(row.registration_number ?? '');
      setTax(row.tax_id ?? '');
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    onFlash({ tone: 'success', text: 'Business details saved.' });
    await onChanged();
  }

  async function upload(file: File, kind: string) {
    const problem = validateDocumentFile(file);
    if (problem) {
      onFlash({ tone: 'error', text: problem });
      return;
    }
    if (!supabase) return;
    setUploading(true);
    let saved = false;
    const safe = file.name.replace(/[^a-zA-Z0-9._-]/g, '_').slice(-80);
    const path = `${row.id}/${Date.now()}-${safe}`;
    try {
      const up = await supabase.storage.from('org-documents').upload(path, file);
      if (up.error) {
        onFlash({ tone: 'error', text: 'The upload failed. Try again.' });
        return;
      }
      const res = await run(
        'company_add_document',
        { p_org: row.id, p_kind: kind, p_path: path, p_original_name: file.name },
        'The file uploaded but we could not record it.',
      );
      if (!res.ok) {
        let cleanupFailed = false;
        try {
          const cleanup = await supabase.storage.from('org-documents').remove([path]);
          cleanupFailed = Boolean(cleanup.error);
        } catch {
          cleanupFailed = true;
        }
        onFlash({
          tone: 'error',
          text: cleanupFailed
            ? 'The document could not be recorded or removed automatically. Contact Hiriza support before retrying.'
            : res.message,
        });
        return;
      }
      saved = true;
      invalidateCachedValue(`company:documents:${row.id}`);
    } catch {
      onFlash({ tone: 'error', text: 'The document upload could not be completed. Check your connection and try again.' });
    } finally {
      setUploading(false);
    }
    if (saved) {
      onFlash({ tone: 'success', text: 'Document uploaded.' });
      void load();
      await onChanged();
    }
  }

  const verificationReadiness = companyVerificationProfileSchema.safeParse({
    industry: row.industry ?? '',
    companySize: row.company_size,
    foundedYear: row.founded_year,
    websiteUrl: row.website_url ?? '',
    linkedinUrl: row.linkedin_url ?? '',
    businessIdType: row.business_id_type,
    registrationNumber: row.registration_number ?? '',
    registeredAddressLine1: row.registered_address_line1 ?? '',
    registeredCity: row.registered_city ?? '',
    registeredState: row.registered_state ?? '',
    registeredPostalCode: row.registered_postal_code ?? '',
  });
  const verificationFieldLabels: Record<string, string> = {
    industry: 'Industry',
    companySize: 'Company size',
    foundedYear: 'Year founded',
    websiteUrl: 'Company website',
    linkedinUrl: 'Company LinkedIn page',
    businessIdType: 'Business identifier type',
    registrationNumber: 'Business registration number',
    registeredAddressLine1: 'Registered office address line 1',
    registeredCity: 'Registered office city',
    registeredState: 'Registered office state',
    registeredPostalCode: 'Registered office postal code',
  };
  const missingVerificationFields = verificationReadiness.success
    ? []
    : [...new Set(verificationReadiness.error.issues.map((issue) => verificationFieldLabels[String(issue.path[0])] ?? String(issue.path[0])))];

  async function submit() {
    if (!verificationReadiness.success) {
      onFlash({
        tone: 'error',
        text: `Complete the required company profile fields before requesting verification: ${missingVerificationFields.join(', ')}.`,
      });
      return;
    }
    const res = await run('company_submit_verification', { p_org: row.id }, 'We could not submit your request.');
    if (!res.ok) {
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    onFlash({ tone: 'success', text: 'Submitted. Our team will review it and you will be notified.' });
    await onChanged();
  }

  const ready = verificationReadiness.success;
  const hasSupportingDocuments = (docs?.length ?? 0) > 0;

  return (
    <div className="stack">
      <Card title="Verification status">
        <div className="row">
          <VerificationChip status={row.verification_status} />
          {row.verified_at && <span className="muted-sm">Verified {formatDate(row.verified_at)}</span>}
          {row.verification_submitted_at && row.verification_status === 'pending' && (
            <span className="muted-sm">Submitted {formatDate(row.verification_submitted_at)}</span>
          )}
        </div>

        {row.verification_status === 'verified' && (
          <p className="row mt-3 text-sm">
            <span className="text-success" aria-hidden="true">
              <IconCheck />
            </span>
            Your business is verified. You can publish vacancies and search candidates.
          </p>
        )}

        {row.verification_status === 'pending' && (
          <div className="mt-3">
            <p className="muted-sm">
              Your request is with the Hiriza review team. You do not need to do anything, and you
              will get a notification when it is decided.
            </p>
            {!readOnly && (
              <button
                className="btn-quiet btn-sm mt-2"
                disabled={busy}
                onClick={() =>
                  void run('company_withdraw_verification', { p_org: row.id }, 'We could not withdraw the request.').then(
                    async (r) => {
                      onFlash(r.ok ? { tone: 'success', text: 'Request withdrawn. You can edit and resubmit.' } : { tone: 'error', text: r.message });
                      if (r.ok) await onChanged();
                    },
                  )
                }
              >
                Withdraw the request to make changes
              </button>
            )}
          </div>
        )}

        {row.verification_status === 'rejected' && (
          <div className="mt-3">
            <Flash tone="error">
              <strong className="block">Not approved</strong>
              {row.verification_note || 'Review your details and submit again.'}
            </Flash>
          </div>
        )}

        {row.verification_status === 'unverified' && (
          <p className="muted-sm mt-3">
            Until your business is verified you can draft vacancies and build your team, but not
            publish a vacancy or search candidates. We verify every employer so candidates are not
            exposed to fraudulent adverts.
          </p>
        )}
      </Card>

      {!readOnly && <VerificationHistory orgId={row.id} />}

      {!readOnly && row.verification_status !== 'verified' && (
        <>
          <Card title="Business details">
            <p className="muted-sm">Seen only by the Hiriza review team. Never shown to candidates.</p>
            <Form onSubmit={() => void saveDetails()} className="mt-4">
              <FormGrid>
                <FormRow label="Business registration number" htmlFor="v2-reg" required>
                  <input id="v2-reg" className="input" value={reg} onChange={(e) => setReg(e.target.value)} />
                </FormRow>
                <FormRow label="Tax identifier" htmlFor="v2-tax" hint="Optional">
                  <input id="v2-tax" className="input" value={tax} onChange={(e) => setTax(e.target.value)} />
                </FormRow>
              </FormGrid>
              <div className="row justify-end">
                <button className="btn-secondary btn-sm" disabled={busy}>
                  {busy ? 'Saving…' : 'Save details'}
                </button>
              </div>
            </Form>
            {!ready && (
              <div className="mt-4">
                <Flash tone="error">
                  <strong className="block">Complete these required fields before requesting verification:</strong>
                  <ul className="mt-2 list-disc pl-5">
                    {missingVerificationFields.map((field) => <li key={field}>{field}</li>)}
                  </ul>
                  <p className="mt-2">Save the company profile first, then save the business registration number above. Supporting document uploads are optional for the MVP.</p>
                </Flash>
              </div>
            )}
          </Card>

          <Card title="Business documents">
            <p className="muted-sm">
              PDF, JPG or PNG, up to 10 MB each. Stored privately, readable only by the Hiriza
              review team and your own owners and admins.
            </p>

            {docs === null ? (
              <div className="mt-4">
                <Loading label="Loading documents" rows={1} />
              </div>
            ) : docs.length > 0 ? (
              <ul className="stack-sm mt-4">
                {docs.map((d) => (
                  <li key={d.id} className="row justify-between rounded-xl border border-line p-3">
                    <span className="min-w-0">
                      <strong className="block truncate text-sm">{d.original_name ?? d.kind}</strong>
                      <span className="muted-sm block">
                        {d.kind.replace(/_/g, ' ')} · {formatDate(d.created_at)}
                      </span>
                    </span>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="muted-sm mt-4">Nothing uploaded yet.</p>
            )}

            <div className="mt-4 grid gap-2 sm:grid-cols-3">
              {(
                [
                  ['registration_certificate', 'Registration certificate'],
                  ['tax_document', 'Tax document'],
                  ['domain_proof', 'Proof of domain'],
                ] as const
              ).map(([kind, label]) => (
                <label key={kind} className="btn-secondary btn-sm cursor-pointer justify-center">
                  <input
                    type="file"
                    className="sr-only"
                    accept="application/pdf,image/jpeg,image/png"
                    disabled={uploading}
                    onChange={(e) => {
                      const f = e.target.files?.[0];
                      e.target.value = '';
                      if (f) void upload(f, kind);
                    }}
                  />
                  {uploading ? 'Uploading…' : label}
                </label>
              ))}
            </div>
          </Card>

          {row.verification_status !== 'pending' && (
            <Card>
              <div className="row justify-between">
                <p className="row text-sm">
                  <IconShield />
                  {ready
                    ? 'Everything we need is here. Submit when you are ready.'
                    : 'Add your company website and business registration number. Supporting documents are optional for the MVP.'}
                </p>
                <button className="btn-primary btn-sm" disabled={busy || !ready} onClick={() => void submit()}>
                  {busy ? 'Submitting…' : 'Submit for review'}
                </button>
              </div>
              {hasSupportingDocuments && (
                <p className="muted-sm mt-2">{docs?.length} supporting document(s) attached.</p>
              )}
              {onboarding && onboarding.state === 'awaiting_review' && (
                <p className="muted-sm mt-2">Already submitted.</p>
              )}
            </Card>
          )}
        </>
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// The signed-in member's own details. Any member can edit these, whatever their role.
// ---------------------------------------------------------------------------
export function MyDetails({
  orgId,
  onFlash,
}: {
  orgId: string;
  onFlash: (f: { tone: 'success' | 'error'; text: string }) => void;
}) {
  const { run, busy } = useRpcAction();
  const profile = useRpcQuery<{ me: { full_name: string | null; designation: string | null; phone: string | null; email: string | null } }>(
    'company_get_profile',
    { p_org: orgId },
  );
  const [name, setName] = useState('');
  const [designation, setDesignation] = useState('');
  const [phone, setPhone] = useState('');

  useEffect(() => {
    const me = profile.data?.me;
    if (!me) return;
    setName(me.full_name ?? '');
    setDesignation(me.designation ?? '');
    setPhone(me.phone ?? '');
  }, [profile.data]);

  async function save() {
    const previous = profile.data;
    if (previous) {
      profile.setData({
        ...previous,
        me: { ...previous.me, full_name: name, designation, phone },
      });
    }
    const res = await run(
      'org_update_my_details',
      { p_org: orgId, p_full_name: name, p_designation: designation, p_phone: phone },
      'We could not save your details.',
    );
    if (!res.ok) {
      if (previous) {
        profile.setData(previous);
        setName(previous.me.full_name ?? '');
        setDesignation(previous.me.designation ?? '');
        setPhone(previous.me.phone ?? '');
      }
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    onFlash({ tone: 'success', text: 'Your details are saved.' });
    profile.reload();
  }

  return (
    <Card title="Your details">
      <p className="muted-sm">
        Shown to your team, and to candidates you message. Signed in as {profile.data?.me?.email ?? '…'}.
      </p>
      <Form onSubmit={() => void save()} className="stack mt-4">
        <FormGrid>
          <FormRow label="Full name" htmlFor="me-name">
            <input id="me-name" className="input" value={name} onChange={(e) => setName(e.target.value)} />
          </FormRow>
          <FormRow label="Job title" htmlFor="me-title">
            <input id="me-title" className="input" value={designation} onChange={(e) => setDesignation(e.target.value)} />
          </FormRow>
          <FormRow label="Work phone" htmlFor="me-phone" hint="Include the country code.">
            <input id="me-phone" className="input" value={phone} onChange={(e) => setPhone(e.target.value)} />
          </FormRow>
        </FormGrid>
        <div className="row justify-end">
          <button className="btn-secondary btn-sm" disabled={busy}>
            {busy ? 'Saving…' : 'Save my details'}
          </button>
        </div>
      </Form>
    </Card>
  );
}

function VerificationHistory({ orgId }: { orgId: string }) {
  const history = useRpcQuery<
    { attempt: number; submitted_at: string; decision: string; decided_at: string | null; decision_note: string | null }[]
  >('company_verification_history', { p_org: orgId });
  const rows = history.data ?? [];
  if (rows.length === 0) return null;
  return (
    <Card title="Verification history">
      <ul className="timeline">
        {rows.map((h) => (
          <li key={h.attempt} className="timeline-item">
            <p className="text-sm">
              <strong>Attempt {h.attempt}</strong> submitted {formatDate(h.submitted_at)} ·{' '}
              <Chip tone={h.decision === 'verified' ? 'good' : h.decision === 'rejected' ? 'warn' : 'neutral'}>
                {h.decision}
              </Chip>
            </p>
            {h.decision_note && <p className="muted-sm mt-1">{h.decision_note}</p>}
          </li>
        ))}
      </ul>
    </Card>
  );
}
