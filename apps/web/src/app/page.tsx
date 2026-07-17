"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { api } from "@/lib/api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton, StatCard, StatStrip } from "@/components/ui";
import { Summary } from "@/lib/types";
import { statusBadge } from "./campaigns/page";

export default function DashboardPage() {
  const [data, setData] = useState<Summary | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    api<Summary>("/v1/summary")
      .then(setData)
      .catch((e) => setError(e.message));
  }, []);

  useEffect(() => {
    load();
    const t = setInterval(load, 5000); // statuses move in near-real-time (mock simulator / webhooks)
    return () => clearInterval(t);
  }, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) return <PageSkeleton />;

  const readRate = data.sent > 0 ? Math.round((data.read / data.sent) * 100) : 0;
  const replyRate = data.sent > 0 ? Math.round((data.replies / data.sent) * 100) : 0;

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Overview"
        subtitle="Your WhatsApp marketing, on the official rails."
        action={
          <Link href="/campaigns/new">
            <Button variant="primary">New campaign</Button>
          </Link>
        }
      />

      <StatStrip>
        <StatCard label="Messages sent" value={String(data.sent)} hint={`${data.failed} failed`} />
        <StatCard label="Read rate" value={`${readRate}%`} hint={`${data.read} of ${data.sent} read`} />
        <StatCard label="Replies" value={String(data.replies)} hint={`${replyRate}% reply rate`} />
        <StatCard label="Opted in" value={String(data.opted_in)} hint={`${data.contacts} total · ${data.open_windows} windows open`} />
      </StatStrip>

      <div className="mt-8 grid gap-6 lg:grid-cols-3">
        <Card className="lg:col-span-2">
          <div className="mb-4 flex items-baseline justify-between">
            <h2 className="text-lg text-ink">Recent campaigns</h2>
            <Link href="/campaigns" className="text-sm text-accent-strong hover:underline">View all</Link>
          </div>
          {data.recent_campaigns.length === 0 ? (
            <EmptyState
              title="No campaigns yet"
              description="Send your first broadcast with an approved template to an opted-in audience."
              action={<Link href="/campaigns/new"><Button variant="primary">Create campaign</Button></Link>}
            />
          ) : (
            <ul className="divide-y divide-line">
              {data.recent_campaigns.map((c) => (
                <li key={c.id}>
                  <Link href={`/campaigns/${c.id}`} className="-mx-2 flex min-h-[44px] items-center justify-between gap-4 rounded-2xl px-3 py-3 transition-colors duration-150 hover:bg-subtle">
                    <div>
                      <p className="text-sm font-medium text-ink">{c.name}</p>
                      <p className="tabular mt-0.5 font-mono text-[11px] text-ink-muted">
                        {c.counts.sent} sent · {c.counts.read} read · {c.counts.replied} replied
                      </p>
                    </div>
                    <Badge variant={statusBadge[c.status].variant}>{statusBadge[c.status].label}</Badge>
                  </Link>
                </li>
              ))}
            </ul>
          )}
        </Card>

        <Card>
          <h2 className="mb-4 text-lg text-ink">Account health</h2>
          <dl className="space-y-4 text-sm">
            <div className="flex items-center justify-between">
              <dt className="text-ink-secondary">Quality rating</dt>
              <dd>
                <Badge variant={data.quality_rating === "GREEN" ? "success" : data.quality_rating === "YELLOW" ? "warning" : "danger"}>
                  ● {data.quality_rating}
                </Badge>
              </dd>
            </div>
            <div className="flex items-center justify-between">
              <dt className="text-ink-secondary">Approved templates</dt>
              <dd className="tabular font-mono text-xs font-medium">{data.approved_templates}</dd>
            </div>
            <div className="flex items-center justify-between">
              <dt className="text-ink-secondary">Open 24h windows</dt>
              <dd className="tabular font-mono text-xs font-medium">{data.open_windows}</dd>
            </div>
          </dl>
          <p className="mt-6 border-t border-line pt-4 text-xs leading-relaxed text-ink-muted">
            Quality stays green when you message people who opted in and want to hear from you.
            Blocks and spam reports lower it — and lower your daily sending limit.
          </p>
        </Card>
      </div>
    </div>
  );
}
