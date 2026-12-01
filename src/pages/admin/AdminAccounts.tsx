import { useState } from 'react';
import { AccountsPanel, CreateAccountPanel } from './AccountsAdmin';

export default function AdminAccounts() {
  const [version, setVersion] = useState(0);
  return (
    <div>
      <h1 className="text-3xl font-bold">Accounts</h1>
      <p className="mt-2 max-w-2xl text-muted">Create and manage interviewer, company, and startup accounts. Students sign up themselves, and their profiles aren’t shown here.</p>
      <div className="mt-8 space-y-8">
        <CreateAccountPanel onCreated={() => setVersion((v) => v + 1)} />
        <AccountsPanel refreshKey={version} />
      </div>
    </div>
  );
}
