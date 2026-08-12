"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { AdminDashboard, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton, StatCard, StatStrip } from "@/components/ui";
import { AdminOnboardingChart } from "@/components/admin-onboarding-chart";
import { ModeBadge, fmtDate } from "./workspaces/page";

// Meta's rolling onboarding cap. Read it as a budget, not a statistic: at zero
// remaining, every customer who starts Embedded Signup is refused before the
// flow opens, and the only fix is asking Meta to raise the limit.
function CapacityBar({ capacity }: { capacity: AdminDashboard["onboarding_capacity"] }) {
  const { used, limit, remaining, window_days, at_cap, frees_at } = capacity;
  const pct = limit > 0 ? Math.min(100, Math.round((used / limit) * 100)) : 0;
  const low = !at_cap && remaining <= 2;

  return (
    <div className="mb-6 border-b border-line pb-6">
      <div className="mb-2 flex flex-wrap items-center gap-x-3 gap-y-1">
        <span className="readout text-ink-secondary">Meta connection slots · rolling {window_days} days</span>
        {at_cap ? (
          <Badge variant="danger">At cap</Badge>
        ) : low ? (
          <Badge variant="warning">{remaining} left</Badge>
        ) : (
          <Badge variant="default">{remaining} left</Badge>
        )}
        <span className="tabular ml-auto text-sm text-ink-secondary">
          {used} / {limit} used
        </span>
      </div>
      <div className="h-1.5 w-full overflow-hidden rounded-full bg-subtle">
        <div
          className={`h-full ${at_cap ? "bg-danger" : low ? "bg-warning" : "bg-accent"}`}
          style={{ width: `${pct}%` }}
        />
      </div>
      <p className="mt-2 text-sm text-ink-muted">
        {at_cap
          ? frees_at
            ? `New connections are refused until ${fmtDate(frees_at)}, when the oldest slot leaves the window.`
            : "New connections are refused until a slot leaves the window."
          : frees_at
            ? `Oldest slot reopens ${fmtDate(frees_at)}. Reconnections never consume a slot.`
            : "No connections in the current window."}
      </p>
    </div>
  );
}

// The first operational question in production is "which tenant is broken".
// Absence of this card is the answer when nothing is.
function UnhealthyAccounts({ reports }: { reports: AdminDashboard["unhealthy_wabas"] }) {
  if (reports.length === 0) return null;

  return (
    <Card className="mt-8">
      <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 className="text-lg text-ink">Accounts needing attention</h2>
          <p className="text-sm text-ink-secondary">
            Sends, webhook lag and connection state over the last {reports[0].window_hours} hours.
          </p>
        </div>
        <Badge variant="danger">{reports.length}</Badge>
      </div>
      <ul className="divide-y divide-line">
        {reports.map((r) => (
          <li key={r.waba_id} className="py-3 first:pt-0 last:pb-0">
            <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
              <Link
                href={`/admin/workspaces/${r.workspace.id}`}
                className="font-semibold text-ink hover:text-accent-strong hover:underline"
              >
                {r.workspace.name}
              </Link>
              <span className="readout text-ink-muted">WABA {r.meta_waba_id}</span>
              <span className="tabular ml-auto text-sm text-ink-secondary">
                {r.sends.total} sent · {r.sends.failed} failed
                {r.webhooks.lag_p95 !== null && ` · ${r.webhooks.lag_p95}s p95 lag`}
              </span>
            </div>
            <ul className="mt-1.5 space-y-1">
              {r.warnings.map((w) => (
                <li key={w} className="flex gap-2 text-sm text-danger">
                  <span aria-hidden className="mt-1.5 size-1 shrink-0 rounded-full bg-danger" />
                  {w}
                </li>
              ))}
            </ul>
          </li>
        ))}
      </ul>
    </Card>
  );
}

export default function AdminDashboardPage() {
  const [data, setData] = useState<AdminDashboard | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    adminApi<AdminDashboard>("/admin/dashboard")
      .then(setData)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load the platform overview."));
  }, []);

  useEffect(load, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) return <PageSkeleton />;

  const s = data.stats;
  const mock = s.workspaces - s.live;
  const onboarded30d = data.onboarding.reduce((a, p) => a + p.workspaces, 0);

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Platform overview"
        subtitle="Cross-tenant health at a glance — every workspace on the WhatsApp Business Platform."
      />

      {s.workspaces === 0 ? (
        <EmptyState
          title="No workspaces yet"
          description="Tenant workspaces appear here as soon as someone signs up."
          action={<Button onClick={load}>Refresh</Button>}
        />
      ) : (
        <>
          <StatStrip>
            <StatCard label="Workspaces" value={s.workspaces.toLocaleString()} hint={`${onboarded30d.toLocaleString()} in last 30 days`} />
            <StatCard label="Live" value={s.live.toLocaleString()} hint={`${mock.toLocaleString()} mock`} />
            <StatCard label="Suspended" value={s.suspended.toLocaleString()} />
            <StatCard label="Users" value={s.users.toLocaleString()} hint="across all tenants" />
            <StatCard label="Contacts" value={s.contacts.toLocaleString()} hint="across all tenants" />
            <StatCard label="Campaigns" value={s.campaigns.toLocaleString()} hint={`${s.messages.toLocaleString()} messages`} />
          </StatStrip>

          <UnhealthyAccounts reports={data.unhealthy_wabas} />

          <Card className="mt-8">
            <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
              <div>
                <h2 className="text-lg text-ink">Onboarding — last 30 days</h2>
                <p className="text-sm text-ink-secondary">Workspaces and users created per day.</p>
              </div>
              {s.pending_templates > 0 && (
                <Link href="/admin/templates?status=pending" className="text-sm font-semibold text-accent-strong hover:underline">
                  {s.pending_templates.toLocaleString()} template{s.pending_templates === 1 ? "" : "s"} awaiting review →
                </Link>
              )}
            </div>
            <CapacityBar capacity={data.onboarding_capacity} />
            <AdminOnboardingChart data={data.onboarding} />
          </Card>

          <Card className="mt-8">
            <div className="mb-4 flex items-center justify-between">
              <h2 className="text-lg text-ink">Recent workspaces</h2>
              <Link href="/admin/workspaces" className="text-sm font-semibold text-accent-strong hover:underline">
                View all →
              </Link>
            </div>
            <ul className="divide-y divide-line">
              {data.recent_workspaces.map((w) => (
                <li key={w.id}>
                  <Link
                    href={`/admin/workspaces/${w.id}`}
                    className="springy flex flex-wrap items-center gap-x-4 gap-y-1 rounded-2xl px-3 py-3 hover:bg-subtle"
                  >
                    <span className="min-w-0 flex-1 truncate font-semibold text-ink">{w.name}</span>
                    <ModeBadge live={w.live} />
                    {w.suspended && <Badge variant="danger">Suspended</Badge>}
                    <span className="tabular text-sm text-ink-secondary">
                      {w.contacts.toLocaleString()} contacts · {w.campaigns.toLocaleString()} campaigns
                    </span>
                    <span className="tabular whitespace-nowrap text-sm text-ink-muted">{fmtDate(w.created_at)}</span>
                  </Link>
                </li>
              ))}
            </ul>
          </Card>
        </>
      )}
    </div>
  );
}
