"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { api } from "@/lib/api";
import { ActivityChart } from "@/components/activity-chart";
import { formatUsd } from "@/components/phone-preview";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageSkeleton, Skeleton, StatCard, StatStrip } from "@/components/ui";
import { ConnectWhatsappButton } from "@/components/connect-whatsapp";
import { ConnectionCard } from "@/components/connection-card";
import { Connection, Summary } from "@/lib/types";
import { statusBadge } from "./campaigns/page";

export default function DashboardPage() {
  const [data, setData] = useState<Summary | null>(null);
  const [connection, setConnection] = useState<Connection | null>(null);
  const [connectionError, setConnectionError] = useState<string | null>(null);
  const [name, setName] = useState<string>("");
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    api<Summary>("/v1/summary").then(setData).catch((e) => setError(e.message));
  }, []);

  // Separate from the 5s summary poll: connection state changes on webhooks and
  // failed sends, not on message counts — polling it would only add noise.
  const loadConnection = useCallback(() => {
    setConnectionError(null);
    api<Connection>("/v1/connection")
      .then(setConnection)
      .catch((e) => setConnectionError(e instanceof Error ? e.message : "Couldn't load your WhatsApp connection."));
  }, []);

  useEffect(() => {
    load();
    loadConnection();
    api<{ user: { name: string } }>("/v1/auth/me").then((r) => setName(r.user.name.split(" ")[0])).catch(() => {});
    const t = setInterval(load, 5000);
    return () => clearInterval(t);
  }, [load, loadConnection]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) return <PageSkeleton />;

  const readRate = data.sent > 0 ? Math.round((data.read / data.sent) * 100) : 0;
  const replyRate = data.sent > 0 ? Math.round((data.replies / data.sent) * 100) : 0;
  const deliveredRate = data.sent > 0 ? Math.round((data.delivered / data.sent) * 100) : 0;
  const hour = new Date().getHours();
  const greeting = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening";

  return (
    <div className="animate-fade-in">
      {/* Hero */}
      <div className="mb-8 flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="text-[2.1rem] leading-tight text-ink">{greeting}{name ? `, ${name}` : ""} 👋</h1>
          <p className="mt-1 text-sm text-ink-secondary">Here&apos;s how your WhatsApp marketing is doing today.</p>
        </div>
        <div className="flex items-center gap-2">
          <Badge variant={data.mode === "live" ? "success" : "warning"}>● {data.mode === "live" ? "Live" : "Mock mode"}</Badge>
          <Link href="/campaigns/new"><Button variant="primary">New campaign</Button></Link>
        </div>
      </div>

      {/* A broken connection makes every other number on this page a lie —
          nothing will send until it's fixed, so it goes first. */}
      {connection?.connection_state === "connection_lost" && (
        <Card className="mb-6 border-danger-soft">
          <div className="flex flex-wrap items-start justify-between gap-4">
            <div className="min-w-0 flex-1">
              <h2 className="font-[family-name:var(--font-display)] text-lg font-bold text-danger">WhatsApp connection lost</h2>
              <p className="mt-1 max-w-prose text-sm leading-relaxed text-ink-secondary">
                {connection.connection_error ?? "Meta is no longer accepting this connection."} Messages won&apos;t send
                until you reconnect. Your contacts, conversations and templates are untouched.
              </p>
            </div>
            <ConnectWhatsappButton connection={connection} onConnected={setConnection} />
          </div>
        </Card>
      )}

      {/* Disconnecting is something the customer chose — same consequence, but
          styling it as a failure would blame them for their own decision. */}
      {connection?.connection_state === "disconnected" && (
        <Card className="mb-6 border-line-strong">
          <div className="flex flex-wrap items-start justify-between gap-4">
            <div className="min-w-0 flex-1">
              <h2 className="font-[family-name:var(--font-display)] text-lg font-bold text-ink">WhatsApp is disconnected</h2>
              <p className="mt-1 max-w-prose text-sm leading-relaxed text-ink-secondary">
                You disconnected WhatsApp, so nothing sends or arrives until you reconnect. Your contacts,
                conversations and templates are untouched — reconnecting picks up where you left off.
              </p>
            </div>
            <ConnectWhatsappButton connection={connection} onConnected={setConnection} />
          </div>
        </Card>
      )}

      {/* KPI bubbles */}
      <StatStrip>
        <StatCard label="Messages sent" value={String(data.sent)} hint={`${deliveredRate}% delivered · ${data.failed} failed`} />
        <StatCard label="Read rate" value={`${readRate}%`} hint={`${data.read} of ${data.sent} read`} />
        <StatCard label="Reply rate" value={`${replyRate}%`} hint={`${data.replies} replies · ${data.auto_replies} auto`} />
        <StatCard label="Total spend" value={formatUsd(data.spend_cents)} hint="estimated, this workspace" />
      </StatStrip>

      <div className="mt-8 grid gap-6 lg:grid-cols-3">
        {/* Left column */}
        <div className="space-y-6 lg:col-span-2">
          {/* Activity trend */}
          <Card>
            <div className="mb-5 flex items-baseline justify-between">
              <h2 className="text-lg text-ink">Messages sent</h2>
              <span className="readout text-ink-muted">last 7 days</span>
            </div>
            <ActivityChart data={data.daily_activity} />
          </Card>

          {/* Inbox snapshot */}
          <Card>
            <div className="mb-4 flex items-center justify-between">
              <h2 className="text-lg text-ink">Inbox</h2>
              <Link href="/inbox" className="text-sm font-semibold text-accent-strong hover:underline">Open inbox →</Link>
            </div>
            <div className="mb-4 grid grid-cols-3 gap-3">
              {[
                { label: "Open", value: data.inbox.open },
                { label: "Unassigned", value: data.inbox.unassigned },
                { label: "Resolved today", value: data.inbox.resolved_today },
              ].map((s) => (
                <div key={s.label} className="rounded-2xl bg-subtle px-4 py-3 text-center">
                  <p className="tabular font-[family-name:var(--font-display)] text-2xl font-bold text-ink">{s.value}</p>
                  <p className="readout mt-0.5 text-ink-muted">{s.label}</p>
                </div>
              ))}
            </div>
            {data.needs_attention.length === 0 ? (
              <p className="rounded-2xl bg-success-soft px-4 py-3 text-sm text-success">
                {data.needs_attention_kind === "yours"
                  ? "✓ Nothing waiting on you — your inbox is clear."
                  : "✓ Every conversation has an owner — nice and tidy."}
              </p>
            ) : (
              <>
                <p className="readout mb-2 text-ink-muted">{data.needs_attention_kind === "yours" ? "Waiting on you" : "Needs an owner"}</p>
                <ul className="space-y-1">
                  {data.needs_attention.map((c) => (
                    <li key={c.id}>
                      <Link href={`/inbox?contact=${c.contact_id}`} className="springy flex items-center gap-2.5 rounded-2xl px-3 py-2 hover:bg-subtle">
                        <span aria-hidden className="flex size-8 shrink-0 items-center justify-center rounded-full bg-accent/15 text-sm font-semibold text-accent-strong">{c.name.charAt(0).toUpperCase()}</span>
                        <div className="min-w-0 flex-1">
                          <p className="truncate text-sm font-medium text-ink">{c.name}</p>
                          <p className="truncate text-xs text-ink-muted">{c.snippet}</p>
                        </div>
                        {c.unread > 0 && <span className="tabular shrink-0 rounded-full bg-accent px-1.5 text-[10px] font-bold text-white">{c.unread}</span>}
                      </Link>
                    </li>
                  ))}
                </ul>
              </>
            )}
          </Card>
        </div>

        {/* Right column */}
        <div className="space-y-6">
          <Card>
            <div className="mb-4 flex items-center justify-between gap-3">
              <h2 className="text-lg text-ink">WhatsApp connection</h2>
              <Link href="/settings" className="text-sm font-semibold text-accent-strong hover:underline">Manage</Link>
            </div>
            {connectionError ? (
              <ErrorRetry message={connectionError} onRetry={loadConnection} />
            ) : !connection ? (
              <div className="space-y-3" role="status" aria-label="Loading your WhatsApp connection">
                <Skeleton className="h-5 w-44" />
                <Skeleton className="h-3.5 w-28" />
                <Skeleton className="h-24" />
              </div>
            ) : connection.connection_state === "not_connected" ? (
              <div className="space-y-4">
                <p className="max-w-prose text-sm leading-relaxed text-ink-secondary">
                  Connect your WhatsApp Business Account to send campaigns and reply to customers from here.
                </p>
                <ConnectWhatsappButton connection={connection} onConnected={setConnection} />
              </div>
            ) : (
              <ConnectionCard connection={connection} />
            )}
          </Card>

          <Card>
            <h2 className="mb-4 text-lg text-ink">Account health</h2>
            <dl className="space-y-3.5 text-sm">
              <div className="flex items-center justify-between">
                <dt className="text-ink-secondary">Quality rating</dt>
                <dd><Badge variant={data.quality_rating === "GREEN" ? "success" : data.quality_rating === "YELLOW" ? "warning" : data.quality_rating === "RED" ? "danger" : "default"}>● {data.quality_rating}</Badge></dd>
              </div>
              <div className="flex items-center justify-between"><dt className="text-ink-secondary">Opted-in contacts</dt><dd className="tabular font-mono text-xs font-medium">{data.opted_in} / {data.contacts}</dd></div>
              <div className="flex items-center justify-between"><dt className="text-ink-secondary">Approved templates</dt><dd className="tabular font-mono text-xs font-medium">{data.approved_templates}</dd></div>
              <div className="flex items-center justify-between"><dt className="text-ink-secondary">Open 24h windows</dt><dd className="tabular font-mono text-xs font-medium">{data.open_windows}</dd></div>
            </dl>
            <p className="mt-5 border-t border-line pt-4 text-xs leading-relaxed text-ink-muted">
              Quality stays green when you message people who opted in and want to hear from you. Blocks and spam reports lower it — and your daily limit.
            </p>
          </Card>

          <Card>
            <div className="mb-4 flex items-center justify-between">
              <h2 className="text-lg text-ink">Recent campaigns</h2>
              <Link href="/campaigns" className="text-sm text-accent-strong hover:underline">All</Link>
            </div>
            {data.recent_campaigns.length === 0 ? (
              <EmptyState title="No campaigns yet" description="Send your first broadcast to an opted-in audience." action={<Link href="/campaigns/new"><Button variant="primary">Create campaign</Button></Link>} />
            ) : (
              <ul className="divide-y divide-line">
                {data.recent_campaigns.map((c) => (
                  <li key={c.id}>
                    <Link href={`/campaigns/${c.id}`} className="-mx-2 flex min-h-[44px] items-center justify-between gap-3 rounded-2xl px-2 py-2.5 hover:bg-subtle">
                      <div className="min-w-0">
                        <p className="truncate text-sm font-medium text-ink">{c.name}</p>
                        <p className="tabular mt-0.5 font-mono text-[11px] text-ink-muted">{c.counts.sent} sent · {c.counts.read} read</p>
                      </div>
                      <Badge variant={statusBadge[c.status].variant}>{statusBadge[c.status].label}</Badge>
                    </Link>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        </div>
      </div>
    </div>
  );
}
