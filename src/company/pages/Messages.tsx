import { useEffect, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { useAuth } from '../../auth/AuthProvider';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import { supabase } from '../../lib/supabase';
import {
  Avatar,
  Chip,
  EmptyState,
  ErrorState,
  Flash,
  IconChat,
  Loading,
  PageHeader,
  formatDateTime,
  relativeTime,
} from '../components/kit';
import { messageSchema } from '../../lib/companyValidation';
import type { ConversationRow, MessageRow } from '../../types/domain';

/**
 * Messaging with candidates.
 *
 * A conversation can only be opened with someone the organization has grounds to
 * contact: they applied to one of its vacancies, or they are discoverable by
 * consent. company_open_conversation() enforces that, so there is no way to use
 * this as a cold outreach channel into the candidate pool.
 */
export default function Messages() {
  const { org, can } = useCompany();
  const { session } = useAuth();
  const [params, setParams] = useSearchParams();
  const selectedId = params.get('c');

  const conversations = useRpcQuery<ConversationRow[]>(
    'list_conversations',
    { p_org: org?.org_id },
    { skip: !org || !can('message.send') },
  );

  const list = conversations.data ?? [];
  const current = list.find((c) => c.conversation_id === selectedId) ?? list[0] ?? null;

  if (!can('message.send')) {
    return <ErrorState message="Your role does not include messaging candidates." />;
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="Messages"
        subtitle="Conversations with candidates. They see these in their own Hiriza inbox."
      />

      {conversations.loading && list.length === 0 ? (
        <Loading label="Loading conversations" rows={3} />
      ) : conversations.error ? (
        <ErrorState message={conversations.error} onRetry={conversations.reload} />
      ) : list.length === 0 ? (
        <EmptyState
          icon={<IconChat />}
          title="No conversations yet"
          text="Open a conversation from an application, or from a candidate profile in candidate search."
          action={
            can('applicant.view') ? (
              <Link className="btn-primary btn-sm" to="/company/applicants">
                Open applicants
              </Link>
            ) : undefined
          }
        />
      ) : (
        <div className="grid gap-5 lg:grid-cols-[minmax(0,19rem)_minmax(0,1fr)]">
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
                        <span className="row min-w-0">
                          <Avatar name={c.candidate_name} size={32} />
                          <span className="min-w-0">
                            <strong className="block truncate text-sm">
                              {c.candidate_name ?? 'Candidate'}
                            </strong>
                            {c.job_title && (
                              <span className="muted-sm block truncate">{c.job_title}</span>
                            )}
                          </span>
                        </span>
                        {c.unread_count > 0 && <Chip tone="violet">{c.unread_count}</Chip>}
                      </span>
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
              onSent={() => conversations.reload()}
            />
          ) : (
            <EmptyState title="Choose a conversation" text="Pick one from the list to read it." />
          )}
        </div>
      )}
    </div>
  );
}

function Thread({
  conversation,
  myId,
  onSent,
}: {
  conversation: ConversationRow;
  myId: string;
  onSent: () => void;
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
    // Reading a thread marks the other side's messages as read.
    void run('mark_conversation_read', { p_conversation: conversation.conversation_id }).then(onSent);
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
    onSent();
  }

  return (
    <section className="card flex flex-col" aria-label={`Conversation with ${conversation.candidate_name ?? 'candidate'}`}>
      <header className="card-head">
        <div className="min-w-0">
          <h2 className="card-title truncate">{conversation.candidate_name ?? 'Candidate'}</h2>
          <p className="muted-sm truncate">
            {conversation.job_title ?? conversation.subject ?? 'Direct conversation'}
          </p>
        </div>
        {conversation.application_id && (
          <Link className="btn-secondary btn-sm" to={`/company/applicants/${conversation.application_id}`}>
            Application
          </Link>
        )}
      </header>

      <div className="max-h-[26rem] min-h-[14rem] overflow-y-auto p-4">
        {messages === null ? (
          <Loading label="Loading messages" rows={2} />
        ) : error ? (
          <ErrorState message={error} onRetry={() => void load()} />
        ) : messages.length === 0 ? (
          <p className="muted-sm">No messages yet. Say hello.</p>
        ) : (
          <ul className="stack-sm">
            {messages.map((m) => {
              const mine = m.sender_id === myId;
              const fromCompany = m.sender_side === 'company';
              return (
                <li key={m.id} className={fromCompany ? 'flex justify-end' : 'flex justify-start'}>
                  <div
                    className="max-w-[80%] rounded-xl px-3 py-2"
                    style={{
                      background: fromCompany ? 'var(--color-brand-50)' : 'var(--surface-1)',
                      border: '1px solid var(--border-soft)',
                    }}
                  >
                    <p className="whitespace-pre-wrap text-sm">{m.body}</p>
                    <p className="muted-sm mt-1" style={{ fontSize: '.66rem' }}>
                      {fromCompany ? (mine ? 'You' : 'Your team') : conversation.candidate_name ?? 'Candidate'} ·{' '}
                      {formatDateTime(m.created_at)}
                      {fromCompany && m.read_at && ' · read'}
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
          <label htmlFor="msg-body" className="sr-only">
            Your message
          </label>
          <textarea
            id="msg-body"
            className="input flex-1"
            rows={2}
            value={body}
            onChange={(e) => setBody(e.target.value)}
            placeholder="Write a message…"
            onKeyDown={(e) => {
              // Enter sends, Shift+Enter makes a new line.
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
        <p className="muted-sm mt-2">Enter sends. Shift and Enter together make a new line.</p>
      </div>
    </section>
  );
}
