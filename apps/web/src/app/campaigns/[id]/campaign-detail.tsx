"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { api } from "@/lib/api";
import { useRouteSegment } from "@/lib/route-segment";
import { formatUsd } from "@/components/phone-preview";
import { useRouter } from "next/navigation";
import { Badge, Button, Card, ConfirmDialog, ErrorRetry, PageHeader, PageSkeleton } from "@/components/ui";
import { Campaign, Message, MessageStatus, Template } from "@/lib/types";
import { statusBadge } from "../page";

interface Detail {
  campaign: Campaign;
  template: Template | null;
  messages: (Message & { contact: { id: number; name: string; wa_id: string } | null })[];
}

const msgBadge: Record<MessageStatus, { variant: "success" | "info" | "danger" | "default"; label: string }> = {
  read: { variant: "success", label: "Read" },
  delivered: { variant: "info", label: "Delivered" },
  sent: { variant: "default", label: "Sent" },
  queued: { variant: "default", label: "Queued" },
  failed: { variant: "danger", label: "Failed" },
};

// Funnel steps — the sellable "Sent → Delivered → Read → Replied" story.
const FUNNEL: { key: keyof Detail["campaign"]["counts"]; label: string }[] = [
  { key: "sent", label: "Sent" },
  { key: "delivered", label: "Delivered" },
  { key: "read", label: "Read" },
  { key: "replied", label: "Replied" },
];

export function CampaignDetail() {
  const id = useRouteSegment();
  // Nothing to load until the browser tells us which campaign this is. The
  // inner component is a separate hook scope, so this early return is safe.
  if (id === null) return <PageSkeleton />;
  return <CampaignDetailInner id={id} />;
}

function CampaignDetailInner({ id }: { id: string }) {
  const router = useRouter();
  const [data, setData] = useState<Detail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [confirmingDelete, setConfirmingDelete] = useState(false);

  const load = useCallback(() => {
    setError(null);
    api<Detail>(`/v1/campaigns/${id}`).then(setData).catch((e) => setError(e.message));
  }, [id]);

  useEffect(() => {
    load();
    // A draft changes only when someone edits it — no counters to chase.
    if (data?.campaign.status === "draft") return;
    const t = setInterval(load, 3000);
    return () => clearInterval(t);
  }, [load, data?.campaign.status]);

  async function deleteDraft() {
    setBusy(true);
    try {
      await api(`/v1/campaigns/${id}`, { method: "DELETE" });
      router.push("/campaigns");
    } catch (e) {
      setError(e instanceof Error ? e.message : "Could not delete the draft.");
      setBusy(false);
    }
  }

  async function action(verb: "pause" | "resume" | "cancel") {
    setBusy(true);
    try {
      await api<Campaign>(`/v1/campaigns/${id}/${verb}`, { method: "POST" });
      load();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Action failed.");
    } finally {
      setBusy(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) return <PageSkeleton />;

  const { campaign, template, messages } = data;

  // A draft has never sent anything, so a delivery funnel of zeroes and an
  // empty recipient table say nothing. Show what it is and how to finish it.
  if (campaign.status === "draft") {
    return (
      <div className="animate-fade-in">
        <p className="mb-2 text-sm">
          <Link href="/campaigns" className="text-accent-strong hover:underline">← Campaigns</Link>
        </p>
        <PageHeader
          title={campaign.name}
          subtitle="Saved draft — nothing has been sent, and no cost has been incurred."
          action={
            <div className="flex items-center gap-2">
              <Badge variant={statusBadge.draft.variant}>{statusBadge.draft.label}</Badge>
              <Button variant="ghost" className="text-danger" onClick={() => setConfirmingDelete(true)}>Delete</Button>
              <Link href={`/campaigns/new?draft=${campaign.id}`}><Button variant="primary">Edit &amp; launch</Button></Link>
            </div>
          }
        />

        <Card>
          <dl className="divide-y divide-line text-sm">
            {[
              ["Template", template ? `${template.name} · ${template.category.toLowerCase()}` : "—"],
              ["Template status", template ? template.status : "—"],
              ["Include tags", campaign.audience_tags.length ? campaign.audience_tags.join(", ") : "all opted-in"],
              ["Exclude tags", campaign.exclude_tags.length ? campaign.exclude_tags.join(", ") : "none"],
              ["Scheduled for", campaign.scheduled_at ? new Date(campaign.scheduled_at).toLocaleString() : "not scheduled"],
            ].map(([k, v]) => (
              <div key={k} className="flex items-center justify-between gap-4 py-2.5">
                <dt className="text-ink-secondary">{k}</dt>
                <dd className="text-right font-medium text-ink">{v}</dd>
              </div>
            ))}
          </dl>
          {template && template.status !== "approved" && (
            <p className="mt-4 rounded-2xl bg-warning-soft px-4 py-3 text-sm text-ink-secondary">
              This draft points at a template that isn&apos;t approved ({template.status}). The audience and copy are
              saved — the campaign can launch once WhatsApp approves it.
            </p>
          )}
        </Card>

        {error && <p role="alert" className="mt-4 rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{error}</p>}

        <ConfirmDialog
          open={confirmingDelete}
          onClose={() => setConfirmingDelete(false)}
          onConfirm={deleteDraft}
          loading={busy}
          title={`Delete “${campaign.name}”?`}
          confirmLabel="Delete draft"
          message="This draft has never sent a message, so nothing is lost from your delivery history. It can't be undone."
        />
      </div>
    );
  }

  const c = campaign.counts;
  const denom = Math.max(c.sent, 1);
  const failed = messages.filter((m) => m.status === "failed");

  return (
    <div className="animate-fade-in">
      <p className="mb-2 text-sm">
        <Link href="/campaigns" className="text-accent-strong hover:underline">← Campaigns</Link>
      </p>
      <PageHeader
        title={campaign.name}
        subtitle={`Template “${template?.name ?? "?"}” · ${campaign.audience_tags.length ? campaign.audience_tags.join(", ") : "all opted-in"}${campaign.estimated_cost_cents ? ` · ${formatUsd(campaign.estimated_cost_cents)}` : ""}`}
        action={
          <div className="flex items-center gap-2">
            <Badge variant={statusBadge[campaign.status].variant}>{statusBadge[campaign.status].label}</Badge>
            {campaign.status === "sending" && <Button variant="secondary" onClick={() => action("pause")} loading={busy}>Pause</Button>}
            {campaign.status === "paused" && <Button variant="primary" onClick={() => action("resume")} loading={busy}>Resume</Button>}
            {(campaign.status === "sending" || campaign.status === "paused" || campaign.status === "scheduled") && (
              <Button variant="ghost" onClick={() => action("cancel")} loading={busy}>Cancel</Button>
            )}
          </div>
        }
      />

      {/* Funnel — audience → sent → delivered → read → replied, each with % of sent */}
      <Card>
        <div className="mb-4 flex items-baseline justify-between">
          <h2 className="text-lg text-ink">Delivery funnel</h2>
          <span className="tabular font-mono text-xs text-ink-muted">Audience {c.total}{c.failed ? ` · ${c.failed} failed` : ""}</span>
        </div>
        <div className="space-y-3">
          {FUNNEL.map(({ key, label }) => {
            const val = c[key];
            const pct = Math.round((val / denom) * 100);
            return (
              <div key={key}>
                <div className="mb-1 flex items-baseline justify-between text-sm">
                  <span className="font-medium text-ink">{label}</span>
                  <span className="tabular font-mono text-xs text-ink-muted">{val} · {pct}%</span>
                </div>
                <div className="h-3 overflow-hidden rounded-full bg-subtle">
                  <div className="h-full rounded-full bg-accent transition-[width] duration-500" style={{ width: `${Math.min(pct, 100)}%` }} />
                </div>
              </div>
            );
          })}
        </div>
      </Card>

      {/* Per-recipient status table */}
      <Card className="mt-6 overflow-x-auto p-0">
        <table className="w-full min-w-[560px] text-sm">
          <thead>
            <tr className="readout border-b border-line text-left text-ink-muted">
              <th className="px-6 py-3">Recipient</th>
              <th className="px-6 py-3">Message</th>
              <th className="px-6 py-3">Status</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-line">
            {messages.length === 0 && (
              <tr><td colSpan={3} className="px-6 py-8 text-center text-sm text-ink-muted">No messages sent yet.</td></tr>
            )}
            {messages.map((m) => (
              <tr key={m.id} className="transition-colors duration-150 hover:bg-subtle">
                <td className="px-6 py-3">
                  <p className="font-medium text-ink">{m.contact?.name ?? "Unknown"}</p>
                  <p className="tabular font-mono text-[11px] text-ink-muted">+{m.contact?.wa_id}</p>
                </td>
                <td className="max-w-md px-6 py-3 text-ink-secondary">
                  <p className="truncate" title={m.body}>{m.body}</p>
                  {m.error_message && <p className="mt-0.5 text-xs text-danger">{m.error_message}</p>}
                </td>
                <td className="px-6 py-3"><Badge variant={msgBadge[m.status].variant}>{msgBadge[m.status].label}</Badge></td>
              </tr>
            ))}
          </tbody>
        </table>
      </Card>

      {failed.length > 0 && (
        <p className="mt-3 text-xs text-ink-muted">
          {failed.length} failed message{failed.length === 1 ? "" : "s"} — failed sends aren&apos;t charged. Common cause: recipient not on WhatsApp, or the 24-hour window closed.
        </p>
      )}
    </div>
  );
}
