import { useEffect, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { useAuth } from '../../auth/AuthProvider';
import { supabase } from '../../lib/supabase';
import { useRpcAction, useRpcQuery } from '../../company/useRpc';
import {
  Chip,
  EmptyState,
  ErrorState,
  Flash,
  IconChat,
  Loading,
  PageHeader,
  formatDateTime,
  relativeTime,
} from '../../company/components/kit';
import { messageSchema } from '../../lib/companyValidation';
import type { ConversationRow, MessageRow } from '../../types/domain';

/**
 * The candidate's side of the same conversations. list_conversations() with no
 * organization returns the threads where this account is the candidate, so one
 * function serves both sides and they cannot show different histories.
 */
export default function Messages() {
  const { session } = useAuth();
  const [params, setParams] = useSearchParams();
  const selected = params.get('c');

  const conversations = useRpcQuery<ConversationRow[]>('list_conversations', { p_org: null });
  const list = conversations.data ?? [];
  const current = list.find((c) => c.conversation_id === selected) ?? list[0] ?? null;

  return (
    <div className="stack-lg">
      <PageHeader
        title="Messages"
        subtitle="Conversations with employers who have your application, or who found you through candidate search."
      />

      {conversations.loading && list.length === 0 ? (
        <Loading label="Loading your messages" rows={3} />
      ) : conversations.error ? (
        <ErrorState message={conversations.error} onRetry={conversations.reload} />
      ) : list.length === 0 ? (
        <EmptyState
          icon={<IconChat />}
          title="No messages yet"
          text="Employers can only message you if you have applied to them, or if you have chosen to be discoverable. Their messages arrive here."
          action={
            <Link className="btn-primary btn-sm" to="/student/jobs">
              Browse jobs
            </Link>
          }
        />
      ) : (
        <div className="grid gap-5 lg:grid-cols-[minmax(0,18rem)_minmax(0,1fr)]">
          <nav aria-label="Conversations">
            <ul className="stack-sm">
              {list.map((c) => {
                const active = c.conversation_id === current?.conversation_id;
                return (
                  <li key={c.conversation_id}>
                    <button
                      className="listing w-full text-left"
                      data-selected={active}
                      aria-current={active ? 'true' : undefined}
                      onClick={() => setParams({ c: c.conversation_id }, { replace: true })}
                    >
                      <span className="row justify-between">
                        <strong className="truncate text-sm">{c.org_name}</strong>
                        {c.unread_count > 0 && <Chip tone="violet">{c.unread_count}</Chip>}
                      </span>
                      {c.job_title && <span className="muted-sm block truncate">{c.job_title}</span>}
                      {c.last_message && (
                        <span className="muted-sm mt-1.5 block truncate-2">{c.last_message}</span>
                      )}
                      <span className="muted-sm mt-1 block" style={{ fontSize: '.68rem' }}>
                        {relativeTime(c.last_message_at)}
                      </span>
                    </button>
                  </li>
                );
              })}
            </ul>
          </nav>

          {current ? (
            <Thread
              conversation={current}
              myId={session?.user.id ?? ''}
              onChanged={() => conversations.reload()}
            />
          ) : (
            <EmptyState title="Choose a conversation" text="Pick one from the list." />
          )}
        </div>
      )}
    </div>
  );
}

function Thread({
  conversation,
  myId,
  onChanged,
}: {
  conversation: ConversationRow;
  myId: string;
  onChanged: () => void;
}) {
  const { run, busy } = useRpcAction();
  const [messages, setMessages] = useState<MessageRow[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [body, setBody] = useState('');
  const [flash, setFlash] = useState<string | null>(null);
  const endRef = useRef<HTMLDivElement>(null);

  const load = async () => {
    if (!supabase) return;
    const { data, error: err } = await supabase
      .from('messages')
      .select('*')
      .eq('conversation_id', conversation.conversation_id)
      .order('created_at', { ascending: true });
    if (err) {
      setError('We could not load this conversation.');
      return;
    }
    setError(null);
    setMessages((data as MessageRow[] | null) ?? []);
  };

  useEffect(() => {
    setMessages(null);
    void load();
    void run('mark_conversation_read', { p_conversation: conversation.conversation_id }).then(onChanged);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [conversation.conversation_id]);

  useEffect(() => {
    endRef.current?.scrollIntoView({ block: 'nearest' });
  }, [messages]);

  async function send() {
    const parsed = messageSchema.safeParse(body);
    if (!parsed.success) {
      setFlash(parsed.error.issues[0].message);
      return;
    }
    const res = await run(
      'send_message',
      { p_conversation: conversation.conversation_id, p_body: parsed.data },
      'We could not send that message.',
    );
    if (!res.ok) {
      setFlash(res.message);
      return;
    }
    setBody('');
    setFlash(null);
    await load();
    onChanged();
  }

  return (
    <section className="card flex flex-col" aria-label={`Conversation with ${conversation.org_name}`}>
      <header className="card-head">
        <div className="min-w-0">
          <h2 className="card-title truncate">{conversation.org_name}</h2>
          <p className="muted-sm truncate">{conversation.job_title ?? conversation.subject ?? 'Direct conversation'}</p>
        </div>
        {conversation.job_title && conversation.application_id && (
          <Link className="btn-secondary btn-sm" to="/student/applications">
            My applications
          </Link>
        )}
      </header>

      <div className="max-h-[26rem] min-h-[14rem] overflow-y-auto p-4">
        {messages === null ? (
          <Loading label="Loading messages" rows={2} />
        ) : error ? (
          <ErrorState message={error} onRetry={() => void load()} />
        ) : messages.length === 0 ? (
          <p className="muted-sm">No messages yet.</p>
        ) : (
          <ul className="stack-sm">
            {messages.map((m) => {
              const mine = m.sender_id === myId;
              return (
                <li key={m.id} className={mine ? 'flex justify-end' : 'flex justify-start'}>
                  <div
                    className="max-w-[80%] rounded-xl px-3 py-2"
                    style={{
                      background: mine ? 'var(--color-brand-50)' : 'var(--surface-1)',
                      border: '1px solid var(--border-soft)',
                    }}
                  >
                    <p className="whitespace-pre-wrap text-sm">{m.body}</p>
                    <p className="muted-sm mt-1" style={{ fontSize: '.66rem' }}>
                      {mine ? 'You' : conversation.org_name} · {formatDateTime(m.created_at)}
                    </p>
                  </div>
                </li>
              );
            })}
          </ul>
        )}
        <div ref={endRef} />
      </div>

      <div className="border-t border-line p-4">
        {flash && (
          <div className="mb-3">
            <Flash tone="error" onDismiss={() => setFlash(null)}>
              {flash}
            </Flash>
          </div>
        )}
        <form
          className="row items-end"
          noValidate
          onSubmit={(e) => {
            e.preventDefault();
            void send();
          }}
        >
          <label htmlFor="cand-msg" className="sr-only">
            Your message
          </label>
          <textarea
            id="cand-msg"
            className="input flex-1"
            rows={2}
            value={body}
            onChange={(e) => setBody(e.target.value)}
            placeholder="Write a reply…"
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.shiftKey) {
                e.preventDefault();
                void send();
              }
            }}
          />
          <button className="btn-primary btn-sm" disabled={busy || body.trim().length === 0}>
            {busy ? 'Sending…' : 'Send'}
          </button>
        </form>
      </div>
    </section>
  );
}
