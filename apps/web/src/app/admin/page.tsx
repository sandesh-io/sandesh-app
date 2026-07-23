"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { AdminWorkspacesIndex, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton, StatCard, StatStrip } from "@/components/ui";
import { ModeBadge, fmtDate } from "./workspaces/page";

export default function AdminDashboardPage() {
  const [data, setData] = useState<AdminWorkspacesIndex | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    adminApi<AdminWorkspacesIndex>("/admin/workspaces?page=1")
      .then(setData)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load the platform overview."));
  }, []);

  useEffect(load, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) return <PageSkeleton />;

  const s = data.stats;
  const mock = s.workspaces - s.live;
  const recent = [...data.workspaces]
    .sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())
    .slice(0, 6);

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
            <StatCard label="Workspaces" value={s.workspaces.toLocaleString()} />
            <StatCard label="Live" value={s.live.toLocaleString()} hint={`${mock.toLocaleString()} mock`} />
            <StatCard label="Suspended" value={s.suspended.toLocaleString()} />
            <StatCard label="Contacts" value={s.contacts.toLocaleString()} hint="across all tenants" />
            <StatCard label="Campaigns" value={s.campaigns.toLocaleString()} hint="across all tenants" />
          </StatStrip>

          <Card className="mt-8">
            <div className="mb-4 flex items-center justify-between">
              <h2 className="text-lg text-ink">Recent workspaces</h2>
              <Link href="/admin/workspaces" className="text-sm font-semibold text-accent-strong hover:underline">
                View all →
              </Link>
            </div>
            <ul className="divide-y divide-line">
              {recent.map((w) => (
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
