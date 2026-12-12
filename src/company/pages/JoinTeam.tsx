import { useEffect, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { useAuth } from '../../auth/AuthProvider';
import { Logo } from '../../components/Logo';
import { useRpcAction } from '../useRpc';
import { Card, Flash, Loading } from '../components/kit';

/**
 * Lands here from an invitation link. The token in the URL is only half of what
 * is needed: org_accept_invitation() also checks that the signed-in account's
 * email matches the address the invitation was sent to, so a forwarded or leaked
 * link cannot be redeemed by somebody else.
 */
export default function JoinTeam() {
  const [params] = useSearchParams();
  const token = params.get('token') ?? '';
  const navigate = useNavigate();
  const { loading, session, role, refresh } = useAuth();
  const { run, busy } = useRpcAction();
  const [message, setMessage] = useState<string | null>(null);
  const [done, setDone] = useState(false);

  useEffect(() => {
    if (loading || !session || !token || done || busy) return;
    if (role !== 'company') {
      setMessage(
        'This invitation is for a work account. Sign out and sign in with the work account the invitation was sent to.',
      );
      setDone(true);
      return;
    }
    void (async () => {
      const res = await run('org_accept_invitation', { p_token: token }, 'We could not accept that invitation.');
      setDone(true);
      if (!res.ok) {
        setMessage(res.message);
        return;
      }
      await refresh();
      navigate('/company', { replace: true });
    })();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [loading, session, token, role, done, busy]);

  return (
    <div className="min-h-screen bg-mist">
      <header className="border-b border-line bg-paper">
        <div className="mx-auto flex h-16 max-w-2xl items-center px-5">
          <Link to="/" aria-label="Hiriza home">
            <Logo />
          </Link>
        </div>
      </header>
      <main className="mx-auto max-w-2xl px-5 py-14">
        <Card title="Join a team on Hiriza">
          {!token ? (
            <Flash tone="error">
              That invitation link is incomplete. Ask whoever invited you to send it again.
            </Flash>
          ) : loading ? (
            <Loading label="Checking your account" rows={2} />
          ) : !session ? (
            <div className="stack-sm">
              <p className="text-sm">
                Sign in with the work account this invitation was sent to, then open the link again.
              </p>
              <div className="row">
                <Link className="btn-primary btn-sm" to={`/login?next=${encodeURIComponent(`/company/join?token=${token}`)}`}>
                  Log in
                </Link>
                <Link className="btn-secondary btn-sm" to="/get-started?kind=work">
                  Create a work account
                </Link>
              </div>
            </div>
          ) : message ? (
            <div className="stack-sm">
              <Flash tone="error">{message}</Flash>
              <Link className="btn-secondary btn-sm" to="/company">
                Go to your workspace
              </Link>
            </div>
          ) : (
            <Loading label="Accepting your invitation" rows={2} />
          )}
        </Card>
      </main>
    </div>
  );
}
