"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { AdminDashboard, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton, StatCard, StatStrip } from "@/components/ui";
import { AdminOnboardingChart } from "@/components/admin-onboarding-chart";
import { ModeBadge, fmtDate } from "./workspaces/page";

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
