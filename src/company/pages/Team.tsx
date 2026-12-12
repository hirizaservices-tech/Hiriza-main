import { useState } from 'react';
import { useAuth } from '../../auth/AuthProvider';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import {
  Avatar,
  Card,
  Chip,
  ConfirmDialog,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  Form,
  FormGrid,
  FormRow,
  IconCheck,
  IconPlus,
  IconUsers,
  Loading,
  PageHeader,
  formatDate,
  relativeTime,
} from '../components/kit';
import { canManageRole, capabilitiesOf } from '../../lib/permissions';
import { inviteSchema } from '../../lib/companyValidation';
import { fieldErrors } from '../../lib/validation';
import {
  INVITABLE_ORG_ROLES,
  ORG_ROLE_DESCRIPTION,
  ORG_ROLE_LABEL,
  type OrgMember,
  type OrgRole,
} from '../../types/domain';

/** org_list_invitations() (migration 0019). The link is returned for open invitations only. */
interface Invitation {
  invitation_id: string;
  email: string;
  role: OrgRole;
  job_title: string | null;
  state: 'open' | 'expired' | 'accepted' | 'revoked';
  token: string | null;
  expires_at: string;
  created_at: string;
  last_sent_at: string;
  send_count: number;
  can_resend: boolean;
  invited_by_name: string | null;
}

/**
 * Team management: who is in the organization and what each of them can do.
 *
 * Every write here goes through a function that re-checks the org.members
 * capability, refuses to let anyone change their own role, and refuses to leave
 * an organization without an owner. The interface mirrors those rules so nobody
 * runs into them by surprise.
 */
export default function Team() {
  const { session } = useAuth();
  const { org, can, role: myRole } = useCompany();
  const { run, busy } = useRpcAction();
  const [inviting, setInviting] = useState(false);
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [changing, setChanging] = useState<OrgMember | null>(null);
  const [removing, setRemoving] = useState<OrgMember | null>(null);
  const [transferring, setTransferring] = useState<OrgMember | null>(null);
  const [newRole, setNewRole] = useState<OrgRole>('recruiter');

  const members = useRpcQuery<OrgMember[]>('org_list_members', { p_org: org?.org_id }, { skip: !org });

  const invitationQuery = useRpcQuery<Invitation[]>(
    'org_list_invitations',
    { p_org: org?.org_id, p_include_closed: false },
    { skip: !org || !can('org.members') },
  );
  const invitations = invitationQuery.loading && !invitationQuery.data ? null : (invitationQuery.data ?? []);
  const loadInvitations = invitationQuery.reload;
  const manageable = (r: OrgRole) => canManageRole(myRole, r);
  const assignableRoles = INVITABLE_ORG_ROLES.filter((r) => manageable(r));

  async function changeRole() {
    if (!changing) return;
    const res = await run(
      'org_set_member_role',
      { p_org: org?.org_id, p_user: changing.user_id, p_role: newRole },
      'We could not change that role.',
    );
    setChanging(null);
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({
      tone: 'success',
      text: `${changing.full_name || changing.email} is now ${ORG_ROLE_LABEL[newRole].toLowerCase()}.`,
    });
    members.reload();
  }

  async function setStatus(member: OrgMember, status: 'active' | 'suspended' | 'removed') {
    const res = await run(
      'org_set_member_status',
      { p_org: org?.org_id, p_user: member.user_id, p_status: status },
      'We could not update that member.',
    );
    setRemoving(null);
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({
      tone: 'success',
      text:
        status === 'removed'
          ? `${member.full_name || member.email} has been removed from the team.`
          : status === 'suspended'
            ? `${member.full_name || member.email} is suspended and cannot sign in to this workspace.`
            : `${member.full_name || member.email} is active again.`,
    });
    members.reload();
  }

  async function transfer() {
    if (!transferring) return;
    const res = await run(
      'org_transfer_ownership',
      { p_org: org?.org_id, p_to_user: transferring.user_id },
      'We could not transfer ownership.',
    );
    setTransferring(null);
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({
      tone: 'success',
      text: `${transferring.full_name || transferring.email} is now the owner. You are a company admin.`,
    });
    members.reload();
  }

  async function resend(inv: Invitation) {
    const res = await run('org_resend_invitation', { p_invitation: inv.invitation_id }, 'We could not resend that invitation.');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: `A fresh invitation is on its way to ${inv.email}. The earlier link no longer works.` });
    void loadInvitations();
  }

  async function revoke(invitationId: string) {
    const res = await run(
      'org_revoke_invitation',
      { p_invitation: invitationId },
      'We could not withdraw that invitation.',
    );
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: 'Invitation withdrawn.' });
    void loadInvitations();
  }

  if (!can('org.members')) {
    return (
      <ErrorState message="Team management is for owners and company admins. Ask one of them to change who is on the team." />
    );
  }

  const rows = members.data ?? [];
  const activeMembers = rows.filter((m) => m.status === 'active');

  return (
    <div className="stack-lg">
      <PageHeader
        title="Team"
        subtitle="Who can act for your organization, and what each role is allowed to do."
        actions={
          <button className="btn-primary btn-sm" onClick={() => setInviting(true)}>
            <IconPlus /> Invite someone
          </button>
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {members.loading && rows.length === 0 ? (
        <Loading label="Loading your team" rows={3} />
      ) : members.error ? (
        <ErrorState message={members.error} onRetry={members.reload} />
      ) : (
        <Card title={`Members (${activeMembers.length})`}>
          <div className="table-wrap" style={{ border: 'none' }}>
            <table className="dtable">
              <caption className="sr-only">Team members and their roles</caption>
              <thead>
                <tr>
                  <th scope="col">Person</th>
                  <th scope="col">Role</th>
                  <th scope="col">Status</th>
                  <th scope="col">Joined</th>
                  <th scope="col">
                    <span className="sr-only">Actions</span>
                  </th>
                </tr>
              </thead>
              <tbody>
                {rows.map((m) => {
                  const isMe = m.user_id === session?.user.id;
                  return (
                    <tr key={m.member_id}>
                      <td>
                        <span className="row min-w-0">
                          <Avatar name={m.full_name ?? m.email} size={32} />
                          <span className="min-w-0">
                            <span className="block truncate font-semibold">
                              {m.full_name || '—'}
                              {isMe && <span className="muted-sm"> (you)</span>}
                            </span>
                            <span className="muted-sm block truncate">{m.email}</span>
                            {m.job_title && <span className="muted-sm block truncate">{m.job_title}</span>}
                          </span>
                        </span>
                      </td>
                      <td>
                        <Chip tone={m.role === 'owner' ? 'violet' : 'info'}>{ORG_ROLE_LABEL[m.role]}</Chip>
                      </td>
                      <td>
                        {m.status === 'active' ? (
                          <Chip tone="good" dot>
                            Active
                          </Chip>
                        ) : (
                          <Chip tone="warn">{m.status}</Chip>
                        )}
                      </td>
                      <td>
                        <span title={formatDate(m.created_at)}>{relativeTime(m.created_at)}</span>
                      </td>
                      <td>
                        {isMe ? (
                          <span className="muted-sm">You cannot change your own membership</span>
                        ) : !manageable(m.role) && m.role !== 'owner' ? (
                          <span className="muted-sm">Managed by the owner</span>
                        ) : (
                          <div className="row justify-end">
                            {m.role !== 'owner' && (
                              <button
                                className="btn-secondary btn-sm"
                                onClick={() => {
                                  setChanging(m);
                                  setNewRole(m.role === 'owner' ? 'recruiter' : m.role);
                                }}
                              >
                                Change role
                              </button>
                            )}
                            {can('org.transfer') && m.role !== 'owner' && m.status === 'active' && (
                              <button className="btn-quiet btn-sm" onClick={() => setTransferring(m)}>
                                Make owner
                              </button>
                            )}
                            {m.role !== 'owner' && m.status === 'active' && (
                              <button
                                className="btn-quiet btn-sm"
                                disabled={busy}
                                onClick={() => void setStatus(m, 'suspended')}
                              >
                                Suspend
                              </button>
                            )}
                            {m.role !== 'owner' && m.status === 'suspended' && (
                              <button
                                className="btn-secondary btn-sm"
                                disabled={busy}
                                onClick={() => void setStatus(m, 'active')}
                              >
                                Reactivate
                              </button>
                            )}
                            {m.role !== 'owner' && (
                              <button className="btn-quiet btn-sm" onClick={() => setRemoving(m)}>
                                Remove
                              </button>
                            )}
                          </div>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </Card>
      )}

      {/* Pending invitations */}
      <Card title={`Pending invitations (${invitations?.length ?? 0})`}>
        {invitations === null ? (
          <Loading label="Loading invitations" rows={1} />
        ) : invitations.length === 0 ? (
          <EmptyState
            icon={<IconUsers />}
            title="No invitations waiting"
            text="Invite a colleague and they will appear here until they accept."
          />
        ) : (
          <ul className="stack-sm">
            {invitations.map((inv) => (
              <li key={inv.invitation_id} className="row justify-between rounded-xl border border-line p-3">
                <span className="min-w-0">
                  <strong className="block truncate text-sm">{inv.email}</strong>
                  <span className="muted-sm block">
                    {ORG_ROLE_LABEL[inv.role]}
                    {inv.job_title ? ` · ${inv.job_title}` : ''} ·{' '}
                    {inv.state === 'expired' ? 'expired' : 'expires'} {formatDate(inv.expires_at)}
                    {inv.send_count > 1 ? ` · sent ${inv.send_count} times` : ''}
                  </span>
                  {inv.state === 'expired' && <Chip tone="warn">Expired</Chip>}
                </span>
                <div className="row">
                  {manageable(inv.role) && (inv.state === 'expired' || inv.send_count < 6) && (
                    <button
                      className="btn-secondary btn-sm"
                      disabled={busy || !inv.can_resend}
                      title={inv.can_resend ? undefined : 'You can resend 10 minutes after the last send, up to 5 times.'}
                      onClick={() => void resend(inv)}
                    >
                      Resend
                    </button>
                  )}
                  {inv.token && (
                  <button
                    className="btn-secondary btn-sm"
                    onClick={() => {
                      const link = `${window.location.origin}/company/join?token=${inv.token}`;
                      void navigator.clipboard
                        ?.writeText(link)
                        .then(() => setFlash({ tone: 'success', text: 'Invitation link copied.' }))
                        .catch(() =>
                          setFlash({ tone: 'error', text: `Copy this link manually: ${link}` }),
                        );
                    }}
                  >
                    Copy link
                  </button>
                  )}
                  {manageable(inv.role) && (
                  <button className="btn-quiet btn-sm" disabled={busy} onClick={() => void revoke(inv.invitation_id)}>
                    Withdraw
                  </button>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </Card>

      {/* Role reference */}
      <Card title="What each role can do">
        <p className="muted-sm">
          These limits are enforced by the database, not just by what the interface shows. Someone
          with a narrower role cannot reach the wider data even by calling the API directly.
        </p>
        <ul className="stack mt-4">
          {(Object.keys(ORG_ROLE_LABEL) as OrgRole[]).map((r) => (
            <li key={r} className="rounded-xl border border-line p-4">
              <div className="row justify-between">
                <strong className="text-sm">{ORG_ROLE_LABEL[r]}</strong>
                {myRole === r && <Chip tone="violet">Your role</Chip>}
              </div>
              <p className="muted-sm mt-1">{ORG_ROLE_DESCRIPTION[r]}</p>
              <div className="row mt-2">
                {capabilitiesOf(r).map((c) => (
                  <Chip key={c} tone="neutral">
                    {c}
                  </Chip>
                ))}
              </div>
            </li>
          ))}
        </ul>
      </Card>

      <InviteDialog
        open={inviting}
        onClose={() => setInviting(false)}
        onInvited={(email) => {
          setInviting(false);
          setFlash({
            tone: 'success',
            text: `Invitation sent to ${email}. You can also copy the link from the list below.`,
          });
          void loadInvitations();
        }}
      />

      {/* Change role */}
      <Dialog
        open={changing !== null}
        title={`Change role for ${changing?.full_name || changing?.email || ''}`}
        onClose={() => setChanging(null)}
        footer={
          <>
            <button className="btn-secondary btn-sm" onClick={() => setChanging(null)} disabled={busy}>
              Cancel
            </button>
            <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void changeRole()}>
              {busy ? 'Saving…' : 'Change role'}
            </button>
          </>
        }
      >
        <Form onSubmit={() => void changeRole()}>
          <FormRow label="New role" htmlFor="role-select" required>
            <select
              id="role-select"
              className="input"
              value={newRole}
              onChange={(e) => setNewRole(e.target.value as OrgRole)}
            >
              {assignableRoles.map((r) => (
                <option key={r} value={r}>
                  {ORG_ROLE_LABEL[r]}
                </option>
              ))}
            </select>
          </FormRow>
          <div className="rounded-xl border border-line bg-mist p-3">
            <p className="text-sm font-semibold">{ORG_ROLE_LABEL[newRole]}</p>
            <p className="muted-sm mt-1">{ORG_ROLE_DESCRIPTION[newRole]}</p>
            <ul className="stack-sm mt-2 text-sm">
              {capabilitiesOf(newRole).map((c) => (
                <li key={c} className="row items-start gap-1.5">
                  <span className="text-success" aria-hidden="true">
                    <IconCheck />
                  </span>
                  <span className="muted-sm">{c}</span>
                </li>
              ))}
            </ul>
          </div>
          <p className="muted-sm">
            Ownership cannot be handed over here. Use "Make owner", which swaps the two roles in one
            step so the organization is never left without an owner.
          </p>
        </Form>
      </Dialog>

      <ConfirmDialog
        open={removing !== null}
        title="Remove from the team?"
        body={
          <>
            <p>
              <strong>{removing?.full_name || removing?.email}</strong> will lose access to this
              organization's vacancies, applicants and messages immediately.
            </p>
            <p className="text-muted">
              Nothing they did is deleted. Their notes, evaluations and the history of what they
              changed all stay, so your records remain complete.
            </p>
          </>
        }
        confirmLabel="Remove"
        danger
        busy={busy}
        onConfirm={() => removing && void setStatus(removing, 'removed')}
        onClose={() => setRemoving(null)}
      />

      <ConfirmDialog
        open={transferring !== null}
        title="Transfer ownership?"
        body={
          <>
            <p>
              <strong>{transferring?.full_name || transferring?.email}</strong> becomes the owner of{' '}
              {org?.name}, and you become a company admin.
            </p>
            <p className="text-muted">
              Only the owner can delete the organization or transfer ownership again. You will not
              be able to undo this yourself.
            </p>
          </>
        }
        confirmLabel="Transfer ownership"
        danger
        busy={busy}
        requireText="transfer"
        onConfirm={() => void transfer()}
        onClose={() => setTransferring(null)}
      />
    </div>
  );
}

function InviteDialog({
  open,
  onClose,
  onInvited,
}: {
  open: boolean;
  onClose: () => void;
  onInvited: (email: string) => void;
}) {
  const { org, role: myRole } = useCompany();
  const { run, busy } = useRpcAction();
  const assignableRoles = INVITABLE_ORG_ROLES.filter((r) => canManageRole(myRole, r));
  const [email, setEmail] = useState('');
  const [role, setRole] = useState<OrgRole>('recruiter');
  const [jobTitle, setJobTitle] = useState('');
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<string | null>(null);

  async function submit() {
    setMessage(null);
    const parsed = inviteSchema.safeParse({ email, role, jobTitle });
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      return;
    }
    setErrors({});
    const res = await run(
      'org_invite_member',
      {
        p_org: org?.org_id,
        p_email: parsed.data.email,
        p_role: parsed.data.role,
        p_job_title: jobTitle || null,
      },
      'We could not create that invitation.',
    );
    if (!res.ok) {
      setMessage(res.message);
      return;
    }
    setEmail('');
    setJobTitle('');
    onInvited(parsed.data.email);
  }

  return (
    <Dialog
      open={open}
      title="Invite someone to your team"
      description="They sign up with a company account using this email address, then accept the invitation."
      onClose={onClose}
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void submit()}>
            {busy ? 'Creating…' : 'Create invitation'}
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
        <FormGrid>
          <FormRow
            label="Email address"
            htmlFor="inv-email"
            required
            error={errors.email}
            hint="The invitation only works for this exact address."
          >
            <input
              id="inv-email"
              type="email"
              className="input"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
            />
          </FormRow>
          <FormRow label="Role" htmlFor="inv-role" required error={errors.role}>
            <select
              id="inv-role"
              className="input"
              value={role}
              onChange={(e) => setRole(e.target.value as OrgRole)}
            >
              {assignableRoles.map((r) => (
                <option key={r} value={r}>
                  {ORG_ROLE_LABEL[r]}
                </option>
              ))}
            </select>
          </FormRow>
        </FormGrid>
        <FormRow label="Job title" htmlFor="inv-title" error={errors.jobTitle} hint="Optional.">
          <input
            id="inv-title"
            className="input"
            value={jobTitle}
            onChange={(e) => setJobTitle(e.target.value)}
            placeholder="Talent Partner"
          />
        </FormRow>
        <div className="rounded-xl border border-line bg-mist p-3">
          <p className="text-sm font-semibold">{ORG_ROLE_LABEL[role]}</p>
          <p className="muted-sm mt-1">{ORG_ROLE_DESCRIPTION[role]}</p>
        </div>
        <p className="muted-sm">
          An invitation is single use, expires in 14 days, and is tied to the email address above. A
          leaked link cannot be redeemed by anyone else.
        </p>
      </Form>
    </Dialog>
  );
}
