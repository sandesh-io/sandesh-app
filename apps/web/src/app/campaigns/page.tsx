"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { api } from "@/lib/api";
import { formatUsd } from "@/components/phone-preview";
import { Badge, Button, Card, ConfirmDialog, EmptyState, ErrorRetry, PageHeader, PageSkeleton, StatCard, StatStrip } from "@/components/ui";
import { Campaign, CampaignStatus } from "@/lib/types";

export const statusBadge: Record<CampaignStatus, { variant: "success" | "info" | "danger" | "default" | "warning" | "accent"; label: string }> = {
  completed: { variant: "success", label: "Completed" },
  sending: { variant: "accent", label: "● Sending" },
  scheduled: { variant: "info", label: "Scheduled" },
  paused: { variant: "warning", label: "Paused" },
  draft: { variant: "default", label: "Draft" },
  failed: { variant: "danger", label: "Failed" },
  canceled: { variant: "default", label: "Canceled" },
};

export default function CampaignsPage() {
  const [campaigns, setCampaigns] = useState<Campaign[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<number | null>(null);
  const [deleting, setDeleting] = useState<Campaign | null>(null);
  const [deleteBusy, setDeleteBusy] = useState(false);

  const load = useCallback(() => {
    setError(null);
    api<Campaign[]>("/v1/campaigns").then(setCampaigns).catch((e) => setError(e.message));
  }, []);

  useEffect(() => {
    load();
    const t = setInterval(load, 5000);
    return () => clearInterval(t);
  }, [load]);

  async function confirmDelete() {
    if (!deleting) return;
    setDeleteBusy(true);
    try {
      await api(`/v1/campaigns/${deleting.id}`, { method: "DELETE" });
      setDeleting(null);
      load();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not delete the draft.");
    } finally {
      setDeleteBusy(false);
    }
  }

  async function action(id: number, verb: "pause" | "resume" | "cancel" | "duplicate") {
    setBusy(id);
    try {
      const res = await api<Campaign>(`/v1/campaigns/${id}/${verb}`, { method: "POST" });
      if (verb === "duplicate") window.location.href = `/campaigns/new?draft=${res.id}`;
      else load();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Action failed.");
    } finally {
      setBusy(null);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!campaigns) return <PageSkeleton />;

  const totals = campaigns.reduce(
    (a, c) => ({
      sent: a.sent + c.counts.sent,
      read: a.read + c.counts.read,
      replied: a.replied + c.counts.replied,
      cost: a.cost + c.estimated_cost_cents,
    }),
    { sent: 0, read: 0, replied: 0, cost: 0 },
  );

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Campaigns"
        subtitle="Template broadcasts to opted-in audiences — scheduled, costed, and pausable."
        action={<Link href="/campaigns/new"><Button variant="primary">New campaign</Button></Link>}
      />

      {campaigns.length === 0 ? (
        <EmptyState
          title="No campaigns yet"
          description="A campaign sends one approved template to every opted-in contact in an audience — priced and checked before it goes out."
          action={<Link href="/campaigns/new"><Button variant="primary">Create your first campaign</Button></Link>}
        />
      ) : (
        <>
          <StatStrip>
            <StatCard label="Messages sent" value={String(totals.sent)} />
            <StatCard label="Read" value={String(totals.read)} hint={totals.sent ? `${Math.round((totals.read / totals.sent) * 100)}% read rate` : undefined} />
            <StatCard label="Replies" value={String(totals.replied)} />
            <StatCard label="Total spend" value={formatUsd(totals.cost)} hint="estimated" />
          </StatStrip>

          <div className="mt-6 space-y-3">
            {campaigns.map((c) => (
              <Card key={c.id} className="flex flex-wrap items-center justify-between gap-4">
                <div className="min-w-0">
                  <div className="flex items-center gap-2.5">
                    <Link href={`/campaigns/${c.id}`} className="font-[family-name:var(--font-display)] text-lg font-bold text-ink hover:text-accent-strong">
                      {c.name}
                    </Link>
                    <Badge variant={statusBadge[c.status].variant}>{statusBadge[c.status].label}</Badge>
                  </div>
                  <p className="tabular mt-1 font-mono text-[11px] text-ink-muted">
                    {c.status === "draft"
                      ? "Not sent yet — open it to finish and launch"
                      : c.status === "scheduled" && c.scheduled_at
                        ? `Scheduled for ${new Date(c.scheduled_at).toLocaleString()}`
                        : `${c.counts.sent} sent · ${c.counts.delivered} delivered · ${c.counts.read} read · ${c.counts.replied} replied`}
                    {c.status !== "draft" && c.estimated_cost_cents > 0 && ` · ${formatUsd(c.estimated_cost_cents)}`}
                  </p>
                </div>

                <div className="flex items-center gap-1">
                  {c.status === "sending" && (
                    <Button variant="ghost" onClick={() => action(c.id, "pause")} loading={busy === c.id}>Pause</Button>
                  )}
                  {c.status === "paused" && (
                    <Button variant="ghost" onClick={() => action(c.id, "resume")} loading={busy === c.id}>Resume</Button>
                  )}
                  {(c.status === "sending" || c.status === "paused" || c.status === "scheduled") && (
                    <Button variant="ghost" onClick={() => action(c.id, "cancel")} loading={busy === c.id}>Cancel</Button>
                  )}
                  <Button variant="ghost" onClick={() => action(c.id, "duplicate")} loading={busy === c.id}>Duplicate</Button>
                  {c.status === "draft" ? (
                    <>
                      <Button variant="ghost" className="text-danger" onClick={() => setDeleting(c)}>Delete</Button>
                      {/* Launching happens in the builder, where the audience count and
                          pre-flight checks are on screen — never blind from a list row. */}
                      <Link href={`/campaigns/new?draft=${c.id}`}><Button variant="primary">Edit &amp; launch</Button></Link>
                    </>
                  ) : (
                    <Link href={`/campaigns/${c.id}`}><Button>View</Button></Link>
                  )}
                </div>
              </Card>
            ))}
          </div>
        </>
      )}

      <ConfirmDialog
        open={deleting !== null}
        onClose={() => setDeleting(null)}
        onConfirm={confirmDelete}
        loading={deleteBusy}
        title={`Delete “${deleting?.name ?? ""}”?`}
        confirmLabel="Delete draft"
        message="This draft has never sent a message, so nothing is lost from your delivery history. It can't be undone."
      />
    </div>
  );
}
