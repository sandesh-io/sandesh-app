"use client";

import { useSearchParams } from "next/navigation";
import { Suspense, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { api } from "@/lib/api";
import { renderTemplate } from "@/lib/format";
import { useInboxStream, type InboxEvent } from "@/hooks/use-inbox-stream";
import {
  Badge, Button, Card, EmptyState, ErrorRetry, IconButton, PageSkeleton, SegmentedTabs, Select,
  TextInput, useToast,
} from "@/components/ui";
import {
  CannedReply, ContactContext, Conversation, ConversationCounts, ConversationLine, ConversationNote,
  ConversationStatus, InboxVisibility, Message, MessageReaction, MessageStatus, PhoneNumber,
  PhoneNumbersResponse, Template, UserRole,
} from "@/lib/types";

type Filter = "all" | "mine" | "unassigned" | "open" | "resolved";

// Poll cadence. Realtime is additive (docs/REALTIME.md): the socket is the fast
// path and the poll is the safety net, slowed while the socket is up rather
// than deleted. A dropped socket falls straight back to the old cadence.
const LIST_POLL_MS = 5_000;
const THREAD_POLL_MS = 4_000;
const LIVE_POLL_MS = 30_000;
// One inbound message emits both message.created and conversation.updated;
// coalesce so the burst costs one refetch, not two.
const EVENT_COALESCE_MS = 150;

const statusChip: Record<ConversationStatus, { variant: "success" | "warning" | "info" | "default"; label: string }> = {
  open: { variant: "success", label: "Open" },
  pending: { variant: "info", label: "Pending" },
  snoozed: { variant: "warning", label: "Snoozed" },
  resolved: { variant: "default", label: "Resolved" },
};

interface Thread {
  conversation: {
    id: number;
    status: ConversationStatus;
    window_open: boolean;
    assigned_user: { id: number; name: string } | null;
    phone_number: ConversationLine;
  };
  contact: ContactContext;
  messages: Message[];
  notes: ConversationNote[];
}

// WhatsApp-style delivery receipts for outbound messages. Shape carries meaning
// (clock / one tick / two ticks / error) so status is legible without relying on
// color alone; read state adds the authentic blue. Label is exposed to a11y tech.
const TICK_LABEL: Record<MessageStatus, string> = {
  queued: "Sending",
  sent: "Sent",
  delivered: "Delivered",
  read: "Read",
  failed: "Failed",
};

function MessageTicks({ status }: { status: MessageStatus }) {
  const label = TICK_LABEL[status] ?? status;
  const wrap = (color: string, node: React.ReactNode) => (
    <span role="img" aria-label={label} title={label} className={`ml-1 inline-flex translate-y-px align-middle ${color}`}>
      {node}
    </span>
  );

  if (status === "failed") {
    return wrap("text-danger",
      <svg width="12" height="12" viewBox="0 0 16 16" fill="none" aria-hidden="true">
        <circle cx="8" cy="8" r="6.5" stroke="currentColor" strokeWidth="1.4" />
        <path d="M8 4.6v4.1" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" />
        <circle cx="8" cy="11.2" r="0.85" fill="currentColor" />
      </svg>);
  }
  if (status === "queued") {
    return wrap("text-ink-muted",
      <svg width="12" height="12" viewBox="0 0 16 16" fill="none" aria-hidden="true">
        <circle cx="8" cy="8" r="6.25" stroke="currentColor" strokeWidth="1.3" />
        <path d="M8 4.7V8l2.3 1.5" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" strokeLinejoin="round" />
      </svg>);
  }
  const isDouble = status === "delivered" || status === "read";
  const color = status === "read" ? "text-wa-read" : "text-ink-muted";
  return wrap(color,
    <svg width={isDouble ? 17 : 12} height="12" viewBox={isDouble ? "0 0 22 16" : "0 0 15 16"} fill="none" aria-hidden="true">
      <path d="M1 8.6 4.4 12 11 3.6" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" />
      {isDouble && <path d="M8 8.6 11.4 12 18 3.6" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" />}
    </svg>);
}

function windowLabel(lastInboundAt: string | null): { open: boolean; text: string } {
  if (!lastInboundAt) return { open: false, text: "Window closed" };
  const closesAt = new Date(lastInboundAt).getTime() + 24 * 3600 * 1000;
  const ms = closesAt - Date.now();
  if (ms <= 0) return { open: false, text: "Window closed" };
  const h = Math.floor(ms / 3600000);
  const m = Math.floor((ms % 3600000) / 60000);
  return { open: true, text: `Window open · ${h}h ${m}m left` };
}

function InboxContent() {
  const params = useSearchParams();
  const deepLink = params.get("contact");
  const toast = useToast();

  const [conversations, setConversations] = useState<Conversation[] | null>(null);
  const [counts, setCounts] = useState<ConversationCounts | null>(null);
  const [filter, setFilter] = useState<Filter>("all");
  const [query, setQuery] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<number | null>(null);
  const startingRef = useRef(false); // one start-conversation request per deep link, not one per poll
  const [thread, setThread] = useState<Thread | null>(null);

  const [templates, setTemplates] = useState<Template[]>([]);
  const [canned, setCanned] = useState<CannedReply[]>([]);
  const [me, setMe] = useState<{ id: number; name: string; role: UserRole } | null>(null);
  const [visibility, setVisibility] = useState<InboxVisibility>("shared");

  // The workspace's WhatsApp lines. One line = today's simple inbox, so every
  // line-related surface (filter, row chips, "via" hint) appears only at >1.
  const [lines, setLines] = useState<PhoneNumber[]>([]);
  const [lineFilter, setLineFilter] = useState<number | null>(null);

  const loadList = useCallback(() => {
    const qs = new URLSearchParams({ filter });
    if (query) qs.set("q", query);
    if (lineFilter != null) qs.set("phone_number_id", String(lineFilter));
    api<{ conversations: Conversation[]; counts: ConversationCounts }>(`/v1/conversations?${qs}`)
      .then((r) => {
        setConversations(r.conversations);
        setCounts(r.counts);
      })
      .catch((e) => setError(e.message));
  }, [filter, query, lineFilter]);

  // Deep links from Contacts and the dashboard carry a CONTACT id, not a conversation
  // id — the whole point is messaging someone who may have no thread yet. Open theirs
  // if it exists, otherwise start one. No deep link: open the newest (list is
  // activity-sorted, so [0] is it).
  useEffect(() => {
    if (selected != null || !conversations) return;

    if (deepLink) {
      const existing = conversations.find((c) => c.contact_id === Number(deepLink));
      if (existing) { setSelected(existing.id); return; }
      if (startingRef.current) return;
      startingRef.current = true;
      api<{ id: number }>("/v1/conversations", { method: "POST", body: JSON.stringify({ contact_id: Number(deepLink) }) })
        .then((c) => { setSelected(c.id); loadList(); })
        .catch((e) => setError(e.message))
        .finally(() => { startingRef.current = false; });
      return;
    }

    if (conversations.length > 0) setSelected(conversations[0].id);
  }, [conversations, selected, deepLink, loadList]);

  const loadThread = useCallback(() => {
    if (selected == null) return;
    api<Thread>(`/v1/conversations/${selected}`).then(setThread).catch(() => setThread(null));
  }, [selected]);

  useEffect(() => {
    api<Template[]>("/v1/message_templates").then(setTemplates).catch(() => {});
    api<CannedReply[]>("/v1/canned_replies").then(setCanned).catch(() => {});
    api<PhoneNumbersResponse>("/v1/phone_numbers").then((r) => setLines(r.phone_numbers)).catch(() => {});
    api<{ user: { id: number; name: string; role: UserRole }; workspace: { inbox_visibility: InboxVisibility } }>("/v1/auth/me")
      .then((r) => { setMe(r.user); setVisibility(r.workspace.inbox_visibility); })
      .catch(() => {});
  }, []);

  // Realtime (docs/REALTIME.md). An event carries ids only, so each one becomes
  // a refetch through the ordinary authorised endpoints — the socket never
  // becomes a second, unguarded way to read data.
  const pending = useRef<{ timer: ReturnType<typeof setTimeout> | null; thread: boolean }>({ timer: null, thread: false });

  const onInboxEvent = useCallback((event: InboxEvent) => {
    if (event.conversation_id === selected) pending.current.thread = true;
    if (pending.current.timer) return;
    pending.current.timer = setTimeout(() => {
      const wantThread = pending.current.thread;
      pending.current = { timer: null, thread: false };
      loadList();
      if (wantThread) loadThread();
    }, EVENT_COALESCE_MS);
  }, [selected, loadList, loadThread]);

  const { connected: live } = useInboxStream(onInboxEvent);

  useEffect(() => () => { if (pending.current.timer) clearTimeout(pending.current.timer); }, []);

  useEffect(() => {
    const t = setTimeout(loadList, query ? 300 : 0);
    return () => clearTimeout(t);
  }, [loadList, query]);

  useEffect(() => {
    setThread(null);
    loadThread();
    if (selected != null) api(`/v1/conversations/${selected}/read`, { method: "PATCH" }).then(loadList).catch(() => {});
  }, [loadThread]); // eslint-disable-line react-hooks/exhaustive-deps

  // The fallback polls, kept out of the effects above so that the socket coming
  // up only changes the interval — it must not re-run the thread open, which
  // blanks the pane and re-marks it read.
  useEffect(() => {
    const iv = setInterval(loadList, live ? LIVE_POLL_MS : LIST_POLL_MS);
    return () => clearInterval(iv);
  }, [loadList, live]);

  useEffect(() => {
    const iv = setInterval(loadThread, live ? LIVE_POLL_MS : THREAD_POLL_MS);
    return () => clearInterval(iv);
  }, [loadThread, live]);

  async function convoAction(path: string, body?: object) {
    if (selected == null) return;
    await api(`/v1/conversations/${selected}/${path}`, { method: "PATCH", body: body ? JSON.stringify(body) : undefined });
    loadThread();
    loadList();
  }

  if (error && !conversations) return <ErrorRetry message={error} onRetry={loadList} />;
  if (!conversations || !counts) return <PageSkeleton />;

  // On a private inbox a member only ever sees their own threads, so "Mine" is
  // the same list as "All" and "Unassigned" can never return anything. Owners
  // keep the full set — they still see the whole workspace.
  const ownView = visibility === "private" && me?.role !== "owner";
  const multiLine = lines.length > 1;
  const filterTabs = ownView
    ? [
        { value: "all" as Filter, label: "Yours", count: counts.all },
        { value: "open" as Filter, label: "Open", count: counts.open },
        { value: "resolved" as Filter, label: "Resolved", count: counts.resolved },
      ]
    : [
        { value: "all" as Filter, label: "All", count: counts.all },
        { value: "mine" as Filter, label: "Mine", count: counts.mine },
        { value: "unassigned" as Filter, label: "Unassigned", count: counts.unassigned },
        { value: "resolved" as Filter, label: "Resolved", count: counts.resolved },
      ];

  return (
    <div className="animate-fade-in">
      <div className="mb-5">
        <div className="flex items-baseline gap-3">
          <h1 className="text-[2.1rem] leading-tight text-ink">Inbox</h1>
          {/* Socket state, not account state — "Live" is taken, it means a real
              Meta account. Silent when the socket is down: polling covers it,
              and an alarm for a fallback working as designed is noise. */}
          {live && (
            <span className="flex items-center gap-1.5 font-mono text-[0.7rem] uppercase tracking-wider text-ink-secondary">
              <span className="h-1.5 w-1.5 rounded-full bg-accent" aria-hidden />
              Realtime
            </span>
          )}
        </div>
        <p className="mt-1 text-sm text-ink-secondary">
          {ownView
            ? "The WhatsApp conversations assigned to you — resolve and reply with AI help."
            : "Your team’s shared WhatsApp conversations — assign, resolve, and reply with AI help."}
        </p>
      </div>

      {/* Two columns at every breakpoint: contact list (fixed) + chat (fills the rest,
          spanning what used to be the chat AND the context rail). Contact details + notes
          now live behind the ⋯ menu in the chat header as an overspanning panel.
          Rails use minmax(0,…) so the grid can never overflow horizontally. */}
      <div className="grid gap-4 lg:grid-cols-[minmax(0,295px)_minmax(0,1fr)] xl:grid-cols-[minmax(0,320px)_minmax(420px,1fr)]">
        {/* ── LEFT: list + filters — uniform gap-2 rhythm: search → 2×2 filter chips →
               hairline → scrollable list (flex-1). No fixed heights, no horizontal scroll. */}
        <Card className="flex max-h-[76vh] flex-col gap-2 p-3">
          <TextInput value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search name or number…" aria-label="Search conversations" />
          {/* Line filter — only exists once the workspace runs more than one WhatsApp
              number. Drives the phone_number_id param, so list AND counts follow it. */}
          {multiLine && (
            <div role="group" aria-label="Filter by line" className="flex flex-wrap gap-1">
              {[{ id: null as number | null, label: "All lines" }, ...lines.map((l) => ({ id: l.id as number | null, label: l.label }))].map((o) => {
                const active = lineFilter === o.id;
                return (
                  <button
                    key={o.id ?? "all"}
                    aria-pressed={active}
                    onClick={() => setLineFilter(o.id)}
                    className={`springy readout inline-flex min-h-10 max-w-full items-center rounded-full border px-3 ${
                      active
                        ? "border-accent bg-accent-soft text-accent-strong"
                        : "border-line text-ink-secondary hover:border-line-strong hover:text-ink"
                    }`}
                  >
                    <span className="truncate">{o.label}</span>
                  </button>
                );
              })}
            </div>
          )}
          {/* SegmentedTabs-style contained group, sidebar-safe: full-width flex that wraps
              pills onto a second line inside the container (never overflows the Card), and a
              wrap-friendly radius — the shared component's rounded-full container breaks
              visually once it wraps to two rows. Pill + active styling mirror SegmentedTabs. */}
          <div role="group" aria-label="Filter conversations" className="flex flex-wrap items-center justify-center gap-1 rounded-[2.25rem] border border-line bg-subtle p-1">
            {filterTabs.map((o) => {
              const active = o.value === filter;
              return (
                <button
                  key={o.value}
                  aria-pressed={active}
                  onClick={() => setFilter(o.value)}
                  className={`springy inline-flex min-h-10 items-center gap-1.5 rounded-full px-3 text-sm font-semibold ${
                    active ? "bg-card text-accent-strong shadow-candy" : "text-ink-secondary hover:text-ink"
                  }`}
                >
                  {o.label}
                  <span className={`tabular readout rounded-full px-1.5 py-0.5 ${active ? "bg-accent-soft text-accent-strong" : "bg-hovered text-ink-muted"}`}>{o.count}</span>
                </button>
              );
            })}
          </div>
          <div className="border-t border-line" aria-hidden />
          <ul aria-label="Conversations" className="-mx-1 min-h-0 flex-1 space-y-1 overflow-y-auto px-1">
            {conversations.length === 0 && <li className="py-10 text-center text-sm text-ink-muted">No conversations here.</li>}
            {conversations.map((c) => {
              const active = selected === c.id;
              return (
                <li key={c.id}>
                  <button
                    onClick={() => setSelected(c.id)}
                    aria-current={active ? "true" : undefined}
                    className={`springy w-full rounded-2xl px-3 py-2.5 text-left ${active ? "bg-accent-soft" : "hover:bg-subtle"}`}
                  >
                    <div className="flex items-center gap-2.5">
                      <span aria-hidden className="flex size-8 shrink-0 items-center justify-center rounded-full bg-accent/15 text-sm font-semibold leading-none text-accent-strong">{c.name.charAt(0).toUpperCase()}</span>
                      <div className="min-w-0 flex-1">
                        <div className="flex items-center justify-between gap-2">
                          <p className={`truncate text-sm ${c.unread_count > 0 ? "font-bold text-ink" : "font-medium text-ink"}`}>{c.name}</p>
                          {c.last_message_at && <span className="tabular shrink-0 font-mono text-[10px] leading-none text-ink-muted">{new Date(c.last_message_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}</span>}
                        </div>
                        <div className="mt-0.5 flex items-center gap-1.5">
                          <p className="min-w-0 flex-1 truncate text-xs text-ink-muted">{c.last_direction === "outbound" ? "You: " : ""}{c.last_message}</p>
                          {c.unread_count > 0 && <span className="tabular inline-flex h-4 min-w-4 shrink-0 items-center justify-center rounded-full bg-accent px-1 text-[10px] font-bold leading-none text-white">{c.unread_count}</span>}
                        </div>
                        <div className="mt-1.5 flex items-center gap-2">
                          <Badge variant={statusChip[c.status].variant}>{statusChip[c.status].label}</Badge>
                          {multiLine && c.phone_number && (
                            <span className="readout max-w-24 shrink-0 truncate rounded-full border border-line px-1.5 py-0.5 leading-none text-ink-muted">
                              {c.phone_number.label}
                            </span>
                          )}
                          <span className="readout min-w-0 truncate leading-none text-ink-muted">{c.assigned_user ? c.assigned_user.name.split(" ")[0] : "unassigned"}</span>
                        </div>
                      </div>
                    </div>
                  </button>
                </li>
              );
            })}
          </ul>
        </Card>

        {/* ── CENTER: chat ── */}
        {conversations.length === 0 && selected == null ? (
          <Card className="flex items-center justify-center">
            <EmptyState title="No conversations yet" description="When a customer replies to a campaign — or you message someone from Contacts — the thread opens here." />
          </Card>
        ) : !thread ? (
          <Card className="flex items-center justify-center"><p className="text-sm text-ink-muted">Opening conversation…</p></Card>
        ) : (
          <ChatPane thread={thread} templates={templates} canned={canned} me={me} ownView={ownView} showLine={multiLine} onAction={convoAction} onSent={() => { loadThread(); loadList(); }} toast={toast} />
        )}
      </div>
    </div>
  );
}

// ── Chat pane ────────────────────────────────────────────────────────────────

function ChatPane({ thread, templates, canned, me, ownView, showLine, onAction, onSent, toast }: {
  thread: Thread; templates: Template[]; canned: CannedReply[]; me: { id: number; name: string; role: UserRole } | null;
  ownView: boolean;
  showLine: boolean;
  onAction: (path: string, body?: object) => Promise<void>; onSent: () => void; toast: ReturnType<typeof useToast>;
}) {
  const { contact, conversation, messages } = thread;
  const wl = windowLabel(contact.last_inbound_at);
  const [detailsOpen, setDetailsOpen] = useState(false);
  const [detailsTab, setDetailsTab] = useState<"details" | "notes">("details");
  const [draft, setDraft] = useState("");
  const [sending, setSending] = useState(false);
  const [cannedOpen, setCannedOpen] = useState(false);
  const [suggesting, setSuggesting] = useState(false);
  const bottomRef = useRef<HTMLDivElement>(null);
  const draftRef = useRef<HTMLTextAreaElement>(null);

  // template composer (window closed)
  const approved = useMemo(() => templates.filter((t) => t.status === "approved"), [templates]);
  const [templateId, setTemplateId] = useState("");
  const [values, setValues] = useState<string[]>([]);
  const template = approved.find((t) => String(t.id) === templateId) ?? null;
  useEffect(() => { if (template) setValues(template.variables.map(() => "")); }, [templateId]); // eslint-disable-line react-hooks/exhaustive-deps
  // Slot 1 auto-fills the contact's name, so the composer hides it — but only
  // when it is a BODY slot. A link button's suffix takes the slots after the
  // body's and has no such fallback, so it always needs an input.
  const bodyVarCount = useMemo(() => {
    const nums = template ? [...template.body.matchAll(/\{\{(\d+)\}\}/g)].map((m) => Number(m[1])) : [];
    return nums.length ? Math.max(...nums) : 0;
  }, [template]);
  const hiddenSlot = bodyVarCount > 0 ? 0 : -1;

  useEffect(() => { bottomRef.current?.scrollIntoView({ block: "end" }); }, [messages.length]);

  const cannedMatches = useMemo(() => {
    if (!draft.startsWith("/")) return [];
    const q = draft.slice(1).toLowerCase();
    return canned.filter((c) => c.shortcut.includes(q) || c.title.toLowerCase().includes(q));
  }, [draft, canned]);
  useEffect(() => setCannedOpen(cannedMatches.length > 0 && draft.startsWith("/")), [cannedMatches, draft]);

  function insertCanned(c: CannedReply) {
    setDraft(c.body.replace("{{name}}", contact.name.split(" ")[0]));
    setCannedOpen(false);
    draftRef.current?.focus();
  }

  // Chat-app convention: Enter sends, Shift+Enter (or Ctrl/Cmd+Enter) breaks the
  // line. The composer is a textarea, so nothing submits the form implicitly —
  // this handler is the only way a keypress can send.
  function onDraftKeyDown(e: React.KeyboardEvent<HTMLTextAreaElement>) {
    if (e.key !== "Enter" || e.shiftKey || e.ctrlKey || e.metaKey || e.altKey) return;
    // IME composition (Nepali/Devanagari, Chinese, Japanese…): Enter is confirming
    // a candidate word, not sending. Sending here would truncate what they typed.
    if (e.nativeEvent.isComposing) return;
    e.preventDefault();
    // While the saved-reply popup is up, Enter picks the top match instead —
    // "/price" is a shortcut being typed, not a message anyone means to send.
    if (cannedOpen && cannedMatches.length > 0) {
      insertCanned(cannedMatches[0]);
      return;
    }
    sendReply();
  }

  // Grow with the text, up to ~5 lines, then scroll inside the box.
  useEffect(() => {
    const el = draftRef.current;
    if (!el) return;
    el.style.height = "auto";
    el.style.height = `${Math.min(el.scrollHeight, 132)}px`;
  }, [draft]);

  async function sendReply() {
    if (!draft.trim()) return;
    setSending(true);
    try {
      await api(`/v1/conversations/${conversation.id}/reply`, { method: "POST", body: JSON.stringify({ body: draft.trim() }) });
      setDraft("");
      onSent();
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Could not send.");
    } finally {
      setSending(false);
    }
  }

  async function sendTemplate() {
    if (!template) return;
    setSending(true);
    try {
      await api(`/v1/conversations/${conversation.id}/send_template`, { method: "POST", body: JSON.stringify({ message_template_id: template.id, variable_values: values }) });
      setTemplateId("");
      onSent();
      toast.show("success", "Template sent — waiting for the customer to re-open the window.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Could not send.");
    } finally {
      setSending(false);
    }
  }

  // Reactions refresh the thread rather than patching state in place — the poll
  // (every 4s) is the source of truth, and a half-applied local edit would flicker
  // back on the next tick.
  async function react(m: Message, emoji: string) {
    try {
      await api(`/v1/messages/${m.id}/reaction`, { method: "POST", body: JSON.stringify({ emoji }) });
      onSent();
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Could not react.");
    }
  }

  async function unreact(m: Message) {
    try {
      await api(`/v1/messages/${m.id}/reaction`, { method: "DELETE" });
      onSent();
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Could not remove the reaction.");
    }
  }

  async function suggest() {
    setSuggesting(true);
    try {
      const r = await api<{ suggestion: string | null; reason: string | null }>(`/v1/conversations/${conversation.id}/suggest`, { method: "POST" });
      if (r.suggestion) setDraft(r.suggestion);
      else toast.show("info", r.reason ?? "No suggestion available.");
    } finally {
      setSuggesting(false);
    }
  }

  const assignedToMe = conversation.assigned_user?.id === me?.id;

  return (
    <Card className="relative flex max-h-[76vh] flex-col p-0">
      {/* 1 · header — identity stacked left, only the ⋯ overflow menu top-right */}
      <div className="flex items-start justify-between gap-3 px-4 pb-2 pt-3">
        <div className="min-w-0 flex-1">
          <p className="truncate font-semibold text-ink">{contact.name}</p>
          <p className="tabular mt-0.5 font-mono text-[11px] leading-none text-ink-muted">+{contact.wa_id}</p>
        </div>
        <StatusMenu
          onSelect={(s, body) => onAction("status", { status: s, ...body })}
          onDetails={() => { setDetailsTab("details"); setDetailsOpen(true); }}
        />
      </div>

      {/* 2 · action bar — three equal cells: assign · resolve · window status.
          Equal-width grid, labels truncate instead of wrapping at narrow widths. */}
      <div className="grid grid-cols-3 items-center gap-2 border-b border-line px-4 pb-3">
        {/* On a private inbox every thread you can see is already yours, and giving
            it up would put it out of your own reach — the API refuses it. Show the
            state instead of an action that can only fail. */}
        {ownView ? (
          <span className="readout flex min-h-[44px] min-w-0 items-center justify-center rounded-full bg-subtle px-2 text-center text-ink-secondary">
            <span className="truncate">Yours</span>
          </span>
        ) : (
          <Button variant="secondary" onClick={() => onAction("assign", { user_id: assignedToMe ? null : "me" })} className="w-full min-w-0 px-2">
            <span className="truncate">{assignedToMe ? "Unassign" : "Assign to me"}</span>
          </Button>
        )}
        {conversation.status === "resolved" ? (
          <Button variant="secondary" onClick={() => onAction("status", { status: "open" })} className="w-full min-w-0 px-2">
            <span className="truncate">Reopen</span>
          </Button>
        ) : (
          <Button variant="secondary" onClick={() => onAction("status", { status: "resolved" })} className="w-full min-w-0 px-2">
            <span className="truncate">Resolve</span>
          </Button>
        )}
        <span className={`readout flex min-h-[44px] min-w-0 items-center justify-center rounded-full px-2 text-center ${wl.open ? "bg-success-soft text-success" : "bg-warning-soft text-warning"}`}>
          <span className="truncate">{wl.text}</span>
        </span>
      </div>

      {/* 3 · messages — takes remaining height, scrolls independently */}
      <div className="flex-1 space-y-2 overflow-y-auto px-4 py-3" aria-live="polite">
        {messages.length === 0 && <p className="py-10 text-center text-sm text-ink-muted">No messages yet.</p>}
        {messages.map((m) => (
          <MessageRow
            key={m.id}
            m={m}
            contactName={contact.name}
            onReact={(emoji) => react(m, emoji)}
            onUnreact={() => unreact(m)}
          />
        ))}
        <div ref={bottomRef} />
      </div>

      {/* 4 · composer — both paths always visible. Free-form is disabled client-side while
          the 24h window is closed (the API 422s outside the window — never bypassed);
          the approved-template path below stays live either way. */}
      <div className="border-t border-line px-4 py-3">
        {/* Which line the reply leaves from — only worth saying once the workspace
            runs more than one number. Guarded: an in-flight cached thread from
            before the deploy may not carry phone_number yet. */}
        {showLine && conversation.phone_number && (
          <p className="readout mb-2 px-1 text-ink-muted">via {conversation.phone_number.label}</p>
        )}
        <form onSubmit={(e) => { e.preventDefault(); sendReply(); }} className="relative">
          {cannedOpen && wl.open && (
            <div className="absolute bottom-full mb-2 w-full overflow-hidden rounded-2xl border border-line bg-card shadow-candy-lg">
              <p className="readout border-b border-line px-3 py-1.5 text-ink-muted">Saved replies</p>
              {cannedMatches.map((c) => (
                <button key={c.id} type="button" onClick={() => insertCanned(c)} className="block w-full px-3 py-2 text-left hover:bg-subtle">
                  <span className="font-mono text-xs text-accent-strong">/{c.shortcut}</span>
                  <span className="ml-2 text-sm font-medium text-ink">{c.title}</span>
                  <p className="truncate text-xs text-ink-muted">{c.body}</p>
                </button>
              ))}
            </div>
          )}
          <div className="flex items-end gap-2">
            <textarea
              ref={draftRef}
              value={draft}
              onChange={(e) => setDraft(e.target.value)}
              onKeyDown={onDraftKeyDown}
              rows={1}
              placeholder={wl.open ? "Type a reply, or / for saved replies…" : "Free-form replies paused — window closed"}
              aria-label="Reply"
              disabled={!wl.open}
              className="min-h-[44px] w-full min-w-0 flex-1 resize-none rounded-2xl border-2 border-line-strong bg-card px-4 py-[10px] text-sm leading-relaxed text-ink placeholder:text-ink-muted focus:border-accent focus:outline-none disabled:cursor-not-allowed disabled:bg-subtle disabled:opacity-60 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
            />
            <IconButton type="button" label="Suggest a reply with AI" onClick={suggest} disabled={suggesting || !wl.open} className="shrink-0 bg-accent-soft text-accent-strong hover:bg-accent hover:text-white">
              {suggesting ? <span className="inline-block size-4 animate-spin rounded-full border-2 border-current border-t-transparent" /> : "✦"}
            </IconButton>
            <Button type="submit" variant="primary" loading={sending} disabled={!draft.trim() || !wl.open} className="shrink-0">Send</Button>
          </div>
          {!wl.open && (
            <p className="readout mt-1.5 px-1 text-warning">Window closed — re-engage with an approved template below</p>
          )}
        </form>

        <form onSubmit={(e) => { e.preventDefault(); sendTemplate(); }} className="mt-3 space-y-2 border-t border-line pt-3">
          <p className="readout text-ink-muted">Send an approved template</p>
          <div className="flex items-center gap-2">
            <Select value={templateId} onChange={(e) => setTemplateId(e.target.value)} aria-label="Template" required className="min-w-0 flex-1">
              <option value="">Choose template…</option>
              {approved.map((t) => <option key={t.id} value={t.id}>{t.name} · {t.language}</option>)}
            </Select>
            <Button type="submit" variant={wl.open ? "secondary" : "primary"} loading={sending} disabled={!template} className="shrink-0">Send template</Button>
          </div>
          {template && template.variables.some((_, i) => i !== hiddenSlot) && (
            <div className="grid gap-2 sm:grid-cols-2">
              {template.variables.map((label, i) => i === hiddenSlot ? null : (
                <TextInput
                  key={i}
                  value={values[i] ?? ""}
                  onChange={(e) => setValues((v) => v.map((x, j) => (j === i ? e.target.value : x)))}
                  placeholder={i >= bodyVarCount ? `${label} — goes on the end of the button's link` : label}
                  aria-label={label}
                />
              ))}
            </div>
          )}
          {template && <p className="rounded-2xl bg-subtle px-3 py-2 text-xs leading-relaxed text-ink-secondary">{renderTemplate(template.body, values, contact.name)}</p>}
        </form>
      </div>

      {/* Contact details + notes — opened from the ⋯ menu as a floating rounded panel
          anchored to the chat's top-right. It spills past the card edge (Card has no
          overflow clip) rather than covering the chat, doesn't dim/blur anything, and a
          transparent full-screen catcher closes it on any click outside its own area. */}
      {detailsOpen && (
        <>
          <div className="fixed inset-0 z-20" onClick={() => setDetailsOpen(false)} aria-hidden />
          <div
            role="dialog"
            aria-label="Contact details"
            style={{ animation: "drawer-in 220ms cubic-bezier(0.34, 1.56, 0.64, 1) both" }}
            className="absolute right-3 top-14 z-30 flex max-h-[80vh] w-80 max-w-[calc(100%-1.5rem)] flex-col overflow-y-auto rounded-3xl border border-line bg-card p-6 shadow-candy-lg"
          >
            <div className="mb-3">
              <SegmentedTabs
                options={[{ value: "details", label: "Details" }, { value: "notes", label: "Notes" }]}
                value={detailsTab}
                onChange={setDetailsTab}
                ariaLabel="Context"
              />
            </div>
            {detailsTab === "details"
              ? <ContextPanel c={contact} />
              : <NotesPanel notes={thread.notes} conversationId={conversation.id} onAdded={onSent} />}
          </div>
        </>
      )}
    </Card>
  );
}

// ── One message: bubble + reactions ─────────────────────────────────────────

const QUICK_EMOJI = ["👍", "❤️", "😂", "😮", "😢", "🙏"];

function MessageRow({ m, contactName, onReact, onUnreact }: {
  m: Message;
  contactName: string;
  onReact: (emoji: string) => void;
  onUnreact: () => void;
}) {
  const [pickerOpen, setPickerOpen] = useState(false);
  const outbound = m.direction === "outbound";
  const side = outbound ? "justify-end" : "justify-start";
  const time = new Date(m.created_at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  const ownReaction = m.reactions.find((r) => r.actor === "agent") ?? null;

  return (
    <div className={`group flex items-center gap-1 ${side}`}>
      <div className="max-w-[75%]">
        <div className={`whitespace-pre-wrap rounded-2xl px-3.5 py-2.5 text-sm leading-relaxed ${outbound ? "rounded-br-md bg-wa-out text-ink" : "rounded-bl-md border border-line bg-card text-ink"}`}>
          {m.body}
          <span className="mt-1 block text-right font-mono text-[10px] text-ink-muted">
            {m.automated && <span className="mr-1.5 rounded-full bg-accent-soft px-1.5 py-px text-accent-strong">AUTO</span>}
            {time}
            {outbound && <MessageTicks status={m.status} />}
          </span>
        </div>

        {/* Reaction chips hang off the bubble's bottom edge, WhatsApp-style. */}
        {m.reactions.length > 0 && (
          <div className={`-mt-1.5 flex flex-wrap gap-1 ${outbound ? "justify-end" : "justify-start"}`}>
            {m.reactions.map((r) => {
              const isOwn = r.actor === "agent";
              const who = r.actor === "contact" ? contactName : r.by ?? "your team";
              return (
                <button
                  key={r.id}
                  type="button"
                  onClick={isOwn ? onUnreact : undefined}
                  disabled={!isOwn}
                  title={isOwn ? `${who} reacted ${r.emoji} — click to remove` : `${who} reacted ${r.emoji}`}
                  aria-label={isOwn ? `Remove your ${r.emoji} reaction` : `${who} reacted ${r.emoji}`}
                  className={`shadow-candy inline-flex items-center gap-1 rounded-full border bg-card px-1.5 py-0.5 text-[13px] leading-none ${
                    isOwn ? "springy border-accent-soft hover:border-accent" : "cursor-default border-line"
                  }`}
                >
                  {r.emoji}
                </button>
              );
            })}
          </div>
        )}
      </div>

      {/* Hover/focus tools sit outside the bubble. The Cloud API only accepts
          reactions to messages the customer sent, so our own outbound messages
          get no react button — it would just produce a 422. */}
      {!outbound && (
        <MessageTools
          pickerOpen={pickerOpen}
          setPickerOpen={setPickerOpen}
          ownReaction={ownReaction}
          onReact={onReact}
          onUnreact={onUnreact}
        />
      )}
    </div>
  );
}

function MessageTools({ pickerOpen, setPickerOpen, ownReaction, onReact, onUnreact }: {
  pickerOpen: boolean;
  setPickerOpen: (v: boolean) => void;
  ownReaction: MessageReaction | null;
  onReact: (emoji: string) => void;
  onUnreact: () => void;
}) {
  return (
    <div className="relative flex shrink-0 items-center opacity-0 transition-opacity focus-within:opacity-100 group-hover:opacity-100">
      <IconButton label="React to this message" onClick={() => setPickerOpen(!pickerOpen)} className="size-7">
        <svg aria-hidden viewBox="0 0 20 20" className="size-4" fill="none" stroke="currentColor" strokeWidth="1.6">
          <circle cx="10" cy="10" r="7" />
          <path d="M7.2 11.8a3.4 3.4 0 0 0 5.6 0" strokeLinecap="round" />
          <circle cx="7.6" cy="8" r="0.85" fill="currentColor" stroke="none" />
          <circle cx="12.4" cy="8" r="0.85" fill="currentColor" stroke="none" />
        </svg>
      </IconButton>

      {pickerOpen && (
        <>
          <div className="fixed inset-0 z-10" onClick={() => setPickerOpen(false)} aria-hidden />
          <div role="group" aria-label="Pick a reaction" className="shadow-candy-lg absolute bottom-full left-0 z-20 mb-1 flex items-center gap-0.5 rounded-full border border-line bg-card px-1.5 py-1">
            {QUICK_EMOJI.map((e) => (
              <button
                key={e}
                type="button"
                aria-label={`React ${e}`}
                onClick={() => { onReact(e); setPickerOpen(false); }}
                className={`springy grid size-8 place-items-center rounded-full text-base hover:bg-subtle ${ownReaction?.emoji === e ? "bg-accent-soft" : ""}`}
              >
                {e}
              </button>
            ))}
            {ownReaction && (
              <button
                type="button"
                onClick={() => { onUnreact(); setPickerOpen(false); }}
                className="readout springy ml-0.5 rounded-full px-2 py-1.5 text-ink-muted hover:bg-subtle hover:text-ink"
              >
                Remove
              </button>
            )}
          </div>
        </>
      )}
    </div>
  );
}

// Overflow menu — Details/Notes panel + status actions. Resolve/Reopen live in the
// ChatPane action bar.
function StatusMenu({ onSelect, onDetails }: { onSelect: (s: ConversationStatus, body?: object) => void; onDetails: () => void }) {
  const [open, setOpen] = useState(false);
  return (
    <div className="relative flex shrink-0 items-center">
      <IconButton label="More options" onClick={() => setOpen((o) => !o)}>
        {/* Proper, bold horizontal three-dots (kebab) — filled discs read heavier than the ⋯ glyph. */}
        <svg aria-hidden viewBox="0 0 20 20" className="size-5" fill="currentColor">
          <circle cx="4" cy="10" r="1.9" />
          <circle cx="10" cy="10" r="1.9" />
          <circle cx="16" cy="10" r="1.9" />
        </svg>
      </IconButton>
      {open && (
        <>
          <div className="fixed inset-0 z-10" onClick={() => setOpen(false)} aria-hidden />
          <div className="absolute right-0 top-full z-20 mt-1 w-44 overflow-hidden rounded-2xl border border-line bg-card shadow-candy-lg">
            <button
              onClick={() => { onDetails(); setOpen(false); }}
              className="block w-full px-3 py-2 text-left text-sm font-medium text-ink hover:bg-subtle"
            >
              Details
            </button>
            <div className="border-t border-line" aria-hidden />
            {[
              ["Mark pending", () => onSelect("pending")],
              ["Snooze 1 hour", () => onSelect("snoozed", { snooze_until: new Date(Date.now() + 3600e3).toISOString() })],
              ["Snooze to tomorrow", () => onSelect("snoozed", { snooze_until: new Date(Date.now() + 24 * 3600e3).toISOString() })],
            ].map(([label, fn]) => (
              <button key={label as string} onClick={() => { (fn as () => void)(); setOpen(false); }} className="block w-full px-3 py-2 text-left text-sm hover:bg-subtle">{label as string}</button>
            ))}
          </div>
        </>
      )}
    </div>
  );
}

// ── Context panels ───────────────────────────────────────────────────────────

function ContextPanel({ c }: { c: ContactContext }) {
  const rows: [string, string][] = [
    ["WhatsApp", `+${c.wa_id}`],
    ["Consent", c.opt_in_status.replace("_", " ")],
    ["Consent source", c.opt_in_source || "—"],
    ["Messages", String(c.message_count)],
    ["First seen", new Date(c.first_seen).toLocaleDateString()],
  ];
  return (
    <div>
      <div className="mb-4 flex items-center gap-3">
        <span aria-hidden className="flex size-11 shrink-0 items-center justify-center rounded-full bg-accent/15 text-lg font-bold leading-none text-accent-strong">{c.name.charAt(0).toUpperCase()}</span>
        <div className="min-w-0">
          <p className="truncate font-semibold text-ink">{c.name}</p>
          <p className="tabular mt-0.5 font-mono text-[11px] leading-none text-ink-muted">+{c.wa_id}</p>
        </div>
      </div>
      {c.tags.length > 0 && (
        <div className="mb-4">
          <p className="mb-1.5 text-sm text-ink-muted">Tags</p>
          <div className="flex flex-wrap items-center gap-1.5">
            {c.tags.map((t) => <Badge key={t}>{t}</Badge>)}
          </div>
        </div>
      )}
      <dl className="space-y-2.5 text-sm">
        {rows.map(([k, v]) => (
          <div key={k} className="flex items-center justify-between gap-3">
            <dt className="shrink-0 text-ink-muted">{k}</dt>
            <dd className="min-w-0 break-words text-right font-medium text-ink">{v}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

function NotesPanel({ notes, conversationId, onAdded }: { notes: ConversationNote[]; conversationId: number; onAdded: () => void }) {
  const [body, setBody] = useState("");
  const [saving, setSaving] = useState(false);
  async function add(e: React.FormEvent) {
    e.preventDefault();
    if (!body.trim()) return;
    setSaving(true);
    try {
      await api(`/v1/conversations/${conversationId}/notes`, { method: "POST", body: JSON.stringify({ body: body.trim() }) });
      setBody("");
      onAdded();
    } finally {
      setSaving(false);
    }
  }
  return (
    <div>
      <p className="mb-3 text-xs text-ink-muted">Internal notes — your team only, never sent to the customer.</p>
      <div className="mb-3 space-y-2">
        {notes.length === 0 && <p className="text-sm text-ink-muted">No notes yet.</p>}
        {notes.map((n) => (
          <div key={n.id} className="rounded-2xl bg-warning-soft/60 px-3 py-2">
            <p className="text-sm text-ink">{n.body}</p>
            <p className="mt-1 text-[11px] text-ink-muted">{n.author} · {new Date(n.created_at).toLocaleString()}</p>
          </div>
        ))}
      </div>
      <form onSubmit={add} className="space-y-2">
        <TextInput value={body} onChange={(e) => setBody(e.target.value)} placeholder="Add a note…" aria-label="New note" />
        <Button type="submit" variant="secondary" loading={saving} disabled={!body.trim()} className="w-full">Add note</Button>
      </form>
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
