"use client";

import { useSearchParams } from "next/navigation";
import { Suspense, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { api } from "@/lib/api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton, Select, TextInput } from "@/components/ui";
import { renderTemplate } from "@/lib/format";
import { Contact, Conversation, Message, Template } from "@/lib/types";

interface Thread {
  contact: Contact;
  messages: Message[];
}

function InboxContent() {
  const searchParams = useSearchParams();
  const deepLinked = searchParams.get("contact");

  const [conversations, setConversations] = useState<Conversation[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<number | null>(deepLinked ? Number(deepLinked) : null);
  const [thread, setThread] = useState<Thread | null>(null);
  const [draft, setDraft] = useState("");
  const [sending, setSending] = useState(false);
  const [sendError, setSendError] = useState<string | null>(null);

  // template composer (window closed)
  const [templates, setTemplates] = useState<Template[]>([]);
  const [templateId, setTemplateId] = useState("");
  const [values, setValues] = useState<string[]>([]);
  const bottomRef = useRef<HTMLDivElement>(null);

  const approved = useMemo(() => templates.filter((t) => t.status === "approved"), [templates]);
  const template = approved.find((t) => String(t.id) === templateId) ?? null;

  const loadList = useCallback(() => {
    setError(null);
    api<Conversation[]>("/v1/conversations")
      .then((list) => {
        setConversations(list);
        setSelected((cur) => cur ?? list[0]?.contact_id ?? null);
      })
      .catch((e) => setError(e.message));
  }, []);

  const loadThread = useCallback(() => {
    if (selected == null) return;
    api<Thread>(`/v1/conversations/${selected}`)
      .then(setThread)
      .catch(() => setThread(null));
  }, [selected]);

  useEffect(() => {
    loadList();
    api<Template[]>("/v1/message_templates").then(setTemplates).catch(() => {});
    const t = setInterval(loadList, 5000);
    return () => clearInterval(t);
  }, [loadList]);

  useEffect(() => {
    setThread(null);
    setSendError(null);
    loadThread();
    const t = setInterval(loadThread, 4000);
    return () => clearInterval(t);
  }, [loadThread]);

  useEffect(() => {
    if (template) setValues(template.variables.map(() => ""));
  }, [templateId]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    bottomRef.current?.scrollIntoView({ block: "end" });
  }, [thread?.messages.length]);

  async function sendFreeform(e: React.FormEvent) {
    e.preventDefault();
    if (selected == null || !draft.trim()) return;
    setSending(true);
    setSendError(null);
    try {
      await api<Message>(`/v1/conversations/${selected}/reply`, {
        method: "POST",
        body: JSON.stringify({ body: draft.trim() }),
      });
      setDraft("");
      loadThread();
    } catch (err) {
      setSendError(err instanceof Error ? err.message : "Could not send.");
    } finally {
      setSending(false);
    }
  }

  async function sendTemplate(e: React.FormEvent) {
    e.preventDefault();
    if (selected == null || !template) return;
    setSending(true);
    setSendError(null);
    try {
      await api<Message>(`/v1/conversations/${selected}/send_template`, {
        method: "POST",
        body: JSON.stringify({ message_template_id: template.id, variable_values: values }),
      });
      setTemplateId("");
      loadThread();
    } catch (err) {
      setSendError(err instanceof Error ? err.message : "Could not send.");
    } finally {
      setSending(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={loadList} />;
  if (!conversations) return <PageSkeleton />;

  const selectedConversationMissing = selected != null && !conversations.some((c) => c.contact_id === selected);

  return (
    <div className="animate-fade-in">
      <PageHeader title="Inbox" subtitle="Free-form while a contact's 24-hour window is open; approved templates any time." />

      {conversations.length === 0 && !selectedConversationMissing ? (
        <EmptyState
          title="No conversations yet"
          description="When contacts reply to your campaigns — or you message one from Contacts — threads appear here."
        />
      ) : (
        <div className="grid gap-6 lg:grid-cols-3">
          <Card className="max-h-[70vh] overflow-y-auto p-2 lg:col-span-1">
            <ul aria-label="Conversations">
              {conversations.map((c) => (
                <li key={c.contact_id}>
                  <button
                    onClick={() => setSelected(c.contact_id)}
                    aria-current={selected === c.contact_id ? "true" : undefined}
                    className={`springy min-h-[44px] w-full rounded-2xl px-3 py-3 text-left ${
                      selected === c.contact_id ? "bg-accent-soft" : "hover:bg-subtle"
                    }`}
                  >
                    <div className="flex items-center justify-between gap-2">
                      <p className="font-medium text-ink">{c.name}</p>
                      {c.last_message_at && (
                        <span className="shrink-0 font-mono text-[10px] text-ink-muted">
                          {new Date(c.last_message_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}
                        </span>
                      )}
                    </div>
                    <p className="mt-0.5 truncate text-xs text-ink-muted">{c.last_message}</p>
                  </button>
                </li>
              ))}
            </ul>
          </Card>

          <Card className="flex max-h-[70vh] flex-col lg:col-span-2">
            {!thread ? (
              <p className="py-16 text-center text-sm text-ink-muted">Loading conversation…</p>
            ) : (
              <>
                <div className="mb-3 flex items-center justify-between border-b border-line pb-3">
                  <div>
                    <p className="font-medium text-ink">{thread.contact.name}</p>
                    <p className="tabular font-mono text-[11px] text-ink-muted">+{thread.contact.wa_id}</p>
                  </div>
                  {thread.contact.window_open ? (
                    <Badge variant="success">24h window open</Badge>
                  ) : (
                    <Badge variant="warning">Window closed — template only</Badge>
                  )}
                </div>

                <div className="flex-1 space-y-2 overflow-y-auto py-2" aria-live="polite">
                  {thread.messages.length === 0 && (
                    <p className="py-8 text-center text-sm text-ink-muted">No messages yet — open the conversation with a template below.</p>
                  )}
                  {thread.messages.map((m) => (
                    <div key={m.id} className={`flex ${m.direction === "outbound" ? "justify-end" : "justify-start"}`}>
                      <div
                        className={`max-w-[75%] px-3.5 py-2.5 text-sm leading-relaxed ${
                          m.direction === "outbound"
                            ? "rounded-2xl rounded-br-md bg-wa-out text-ink"
                            : "rounded-2xl rounded-bl-md border border-line bg-card text-ink"
                        }`}
                      >
                        {m.body}
                        <span className="mt-1 block text-right font-mono text-[10px] text-ink-muted">
                          {m.automated && <span className="mr-1.5 rounded-full bg-accent-soft px-1.5 py-px text-accent-strong">AUTO</span>}
                          {new Date(m.created_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}
                          {m.direction === "outbound" && (m.status === "read" || m.status === "delivered" ? " ✓✓" : m.status === "failed" ? " ✗" : " ✓")}
                        </span>
                      </div>
                    </div>
                  ))}
                  <div ref={bottomRef} />
                </div>

                <div className="mt-3 border-t border-line pt-3">
                  {sendError && <p role="alert" className="mb-2 rounded-2xl bg-danger-soft px-3 py-2 text-xs text-danger">{sendError}</p>}

                  {thread.contact.window_open ? (
                    <form onSubmit={sendFreeform} className="flex gap-2">
                      <TextInput
                        value={draft}
                        onChange={(e) => setDraft(e.target.value)}
                        placeholder="Type a reply…"
                        aria-label="Reply"
                      />
                      <Button type="submit" variant="primary" loading={sending} disabled={!draft.trim()}>
                        Send
                      </Button>
                    </form>
                  ) : (
                    <form onSubmit={sendTemplate} className="space-y-3">
                      <p className="readout text-ink-muted">Window closed — open the conversation with an approved template</p>
                      <div className="flex flex-wrap gap-2">
                        <Select value={templateId} onChange={(e) => setTemplateId(e.target.value)} aria-label="Template" required>
                          <option value="">Choose template…</option>
                          {approved.map((t) => (
                            <option key={t.id} value={t.id}>{t.name} · {t.language}</option>
                          ))}
                        </Select>
                      </div>
                      {template && template.variables.length > 0 && (
                        <div className="grid gap-2 sm:grid-cols-2">
                          {template.variables.map((label, i) => (
                            <TextInput
                              key={i}
                              value={values[i] ?? ""}
                              onChange={(e) => setValues((v) => v.map((x, j) => (j === i ? e.target.value : x)))}
                              placeholder={i === 0 ? `${label} (blank = contact name)` : label}
                              aria-label={`Variable ${i + 1}: ${label}`}
                            />
                          ))}
                        </div>
                      )}
                      {template && (
                        <p className="rounded-2xl bg-subtle px-3 py-2 text-xs leading-relaxed text-ink-secondary">
                          {renderTemplate(template.body, values, thread.contact.name)}
                        </p>
                      )}
                      <Button type="submit" variant="primary" loading={sending} disabled={!template}>
                        Send template
                      </Button>
                    </form>
                  )}
                </div>
              </>
            )}
          </Card>
        </div>
      )}
    </div>
  );
}

export default function InboxPage() {
  return (
    <Suspense fallback={<PageSkeleton />}>
      <InboxContent />
    </Suspense>
  );
}
