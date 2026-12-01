import { Notice, StatusTag } from '../../components/ui';

export default function AdminHuman() {
  return (
    <div>
      <div className="flex flex-wrap items-center gap-3">
        <h1 className="text-3xl font-bold">Human interviews</h1>
        <StatusTag kind="building" />
      </div>
      <p className="mt-2 max-w-2xl text-muted">Interview requests, assignments, evaluations, and disputes will appear here, under anonymous candidate codes.</p>
      <div className="mt-6 max-w-2xl"><Notice tone="warn">The human interview workflow isn’t built yet, so there is nothing to show. No human interviews have taken place.</Notice></div>
    </div>
  );
}
