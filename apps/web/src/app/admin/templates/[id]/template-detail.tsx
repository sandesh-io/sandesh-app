"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { AdminTemplateDetail, adminApi } from "@/lib/admin-api";
import { useRouteSegment } from "@/lib/route-segment";
import { PhonePreview } from "@/components/phone-preview";
import {
  Badge,
  Button,
  Card,
  ConfirmDialog,
  ErrorRetry,
  Field,
  Modal,
  PageSkeleton,
  TextArea,
  useToast,
} from "@/components/ui";
import { TemplateQualityBadge, TemplateStatusBadge, fmtDate } from "../page";

const fmtDateTime = (s: string) =>
  new Date(s).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });

const HEADER_TYPES = ["none", "text", "image", "video", "document"] as const;
type HeaderType = (typeof HEADER_TYPES)[number];

function asHeaderType(v: string | null): HeaderType {
  return (HEADER_TYPES as readonly string[]).includes(v ?? "") ? (v as HeaderType) : "none";
}

// Fill {{n}} placeholders from sample values; leave the marker visible when no sample exists.
function fillSamples(text: string, samples: string[]): string {
  return text.replace(/\{\{(\d+)\}\}/g, (_, n) => samples[Number(n) - 1] || `{{${n}}}`);
}

function DetailRow({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-center justify-between gap-4 border-b border-line py-3 last:border-0">
      <dt className="text-sm text-ink-secondary">{label}</dt>
      <dd className="text-right text-sm font-medium text-ink">{children}</dd>
    </div>
  );
}

export function TemplateDetail() {
  const id = useRouteSegment();
  // Nothing to load until the browser tells us which template this is. The
  // inner component is a separate hook scope, so this early return is safe.
  if (id === null) return <PageSkeleton />;
  return <TemplateDetailInner id={id} />;
}

function TemplateDetailInner({ id }: { id: string }) {
  const toast = useToast();

  const [detail, setDetail] = useState<AdminTemplateDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<"block" | "unblock" | null>(null);

  const [blockOpen, setBlockOpen] = useState(false);
  const [blockReason, setBlockReason] = useState("");
  const [unblockOpen, setUnblockOpen] = useState(false);

  const load = useCallback(() => {
    setError(null);
    adminApi<AdminTemplateDetail>(`/admin/templates/${id}`)
      .then(setDetail)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load this template."));
  }, [id]);

  useEffect(load, [load]);

  async function block() {
    if (!detail || !blockReason.trim()) return;
    setBusy("block");
    try {
      const next = await adminApi<AdminTemplateDetail>(`/admin/templates/${id}/block`, {
        method: "POST",
        body: JSON.stringify({ reason: blockReason.trim() }),
      });
      setDetail(next);
      setBlockOpen(false);
      toast.show("success", `"${next.name}" blocked — tenants can't send it.`);
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't block this template.");
    } finally {
      setBusy(null);
    }
  }

  async function unblock() {
    if (!detail) return;
    setBusy("unblock");
    try {
      const next = await adminApi<AdminTemplateDetail>(`/admin/templates/${id}/unblock`, { method: "POST" });
      setDetail(next);
      setUnblockOpen(false);
      toast.show("success", `"${next.name}" unblocked.`);
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't unblock this template.");
    } finally {
      setBusy(null);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!detail) return <PageSkeleton />;

  const headerType = asHeaderType(detail.header_type);

  return (
    <div className="animate-fade-in">
      <Link href="/admin/templates" className="mb-4 inline-block text-sm font-semibold text-accent-strong hover:underline">
        ← All templates
      </Link>

      {/* Header */}
      <div className="mb-6">
        <div className="flex flex-wrap items-center gap-3">
          <h1 className="font-mono text-[1.7rem] leading-tight text-ink">{detail.name}</h1>
          <TemplateStatusBadge status={detail.status} />
          <TemplateQualityBadge rating={detail.quality_rating} />
          {detail.blocked && <Badge variant="danger">Blocked</Badge>}
        </div>
        <p className="mt-1 text-sm text-ink-secondary">
          Template <span className="font-mono text-[13px]">#{detail.id}</span> · {detail.language} ·{" "}
          {detail.category.toLowerCase()} · created {fmtDate(detail.created_at)}
        </p>
      </div>

      {/* Blocked banner */}
      {detail.blocked && (
        <div role="status" className="mb-6 flex flex-wrap items-center justify-between gap-3 rounded-3xl border border-danger/25 bg-danger-soft px-5 py-4">
          <div>
            <p className="text-sm font-semibold text-danger">
              Blocked by an operator{detail.blocked_at ? ` on ${fmtDateTime(detail.blocked_at)}` : ""} — tenants can&apos;t send this template.
            </p>
            {detail.blocked_reason && <p className="mt-1 text-sm text-danger/90">Reason: {detail.blocked_reason}</p>}
          </div>
          <Button variant="secondary" onClick={() => setUnblockOpen(true)} loading={busy === "unblock"}>
            Unblock
          </Button>
        </div>
      )}

      <div className="grid items-start gap-6 lg:grid-cols-2">
        {/* Preview — exactly what the customer sees */}
        <Card>
          <h2 className="mb-1 text-lg text-ink">Preview</h2>
          <p className="mb-4 text-sm text-ink-secondary">
            Rendered as the customer sees it{detail.sample_values.length > 0 ? ", with the tenant's sample values filled in" : ""}.
          </p>
          <PhonePreview
            businessName={detail.workspace.name}
            body={fillSamples(detail.body, detail.sample_values)}
            category={detail.category}
            headerType={headerType}
            headerText={
              headerType === "text" && detail.header_text
                ? fillSamples(detail.header_text, detail.sample_values)
                : detail.header_text
            }
            footerText={detail.footer_text}
            buttons={detail.buttons}
          />
        </Card>

        <div className="grid gap-6">
          {/* Meta's verdict — read-only, we never edit it */}
          <Card>
            <h2 className="mb-1 text-lg text-ink">Verdict from the WhatsApp Business Platform</h2>
            <p className="mb-3 text-sm text-ink-secondary">Read-only — approval status and quality come from Meta&apos;s review, never from us.</p>
            <dl>
              <DetailRow label="Status"><TemplateStatusBadge status={detail.status} /></DetailRow>
              <DetailRow label="Quality"><TemplateQualityBadge rating={detail.quality_rating} /></DetailRow>
              {detail.rejected_reason && (
                <div className="border-b border-line py-3 last:border-0">
                  <dt className="text-sm text-ink-secondary">{detail.status === "paused" ? "Paused reason" : "Rejected reason"}</dt>
                  <dd className="mt-1 text-sm font-medium text-danger">{detail.rejected_reason}</dd>
                </div>
              )}
            </dl>
          </Card>

          {/* Details */}
          <Card>
            <h2 className="mb-3 text-lg text-ink">Details</h2>
            <dl>
              <DetailRow label="Workspace">
                <Link href={`/admin/workspaces/${detail.workspace.id}`} className="text-accent-strong hover:underline">
                  {detail.workspace.name}
                </Link>
              </DetailRow>
              <DetailRow label="Language"><span className="font-mono text-[13px]">{detail.language}</span></DetailRow>
              <DetailRow label="Category">{detail.category.toLowerCase()}</DetailRow>
              <DetailRow label="Variables">
                {detail.variables.length > 0 ? (
                  <span className="font-mono text-[13px]">
                    {detail.variables.map((_, i) => `{{${i + 1}}}`).join(" ")}
                  </span>
                ) : (
                  <span className="text-ink-muted">None</span>
                )}
              </DetailRow>
              <DetailRow label="Created">{fmtDate(detail.created_at)}</DetailRow>
            </dl>
          </Card>

          {/* Operator controls */}
          <Card>
            <h2 className="mb-1 text-lg text-ink">Operator controls</h2>
            <p className="mb-4 text-sm text-ink-secondary">
              Blocking stops tenants sending this template platform-wide. It never changes Meta&apos;s approval.
            </p>
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div>
                <p className="text-sm font-semibold text-ink">{detail.blocked ? "Unblock template" : "Block template"}</p>
                <p className="text-sm text-ink-secondary">
                  {detail.blocked ? "Let tenants send this template again." : "Requires a reason — it's shown to the tenant."}
                </p>
              </div>
              {detail.blocked ? (
                <Button variant="secondary" onClick={() => setUnblockOpen(true)} loading={busy === "unblock"}>
                  Unblock
                </Button>
              ) : (
                <Button variant="danger" onClick={() => { setBlockReason(""); setBlockOpen(true); }}>
                  Block…
                </Button>
              )}
            </div>
          </Card>
        </div>
      </div>

      {/* Block — requires a reason */}
      <Modal
        open={blockOpen}
        onClose={() => setBlockOpen(false)}
        title="Block this template"
        description="Tenants won't be able to send it until an operator unblocks it. The reason is recorded and shown to the tenant."
        size="sm"
      >
        <Field label="Reason">
          <TextArea
            value={blockReason}
            onChange={(e) => setBlockReason(e.target.value)}
            placeholder="e.g. Misleading offer copy reported by a recipient"
            autoFocus
          />
        </Field>
        <div className="mt-6 flex justify-end gap-2">
          <Button variant="ghost" onClick={() => setBlockOpen(false)} disabled={busy === "block"}>
            Cancel
          </Button>
          <Button variant="danger" onClick={block} disabled={!blockReason.trim()} loading={busy === "block"}>
            Block template
          </Button>
        </div>
      </Modal>

      {/* Unblock confirm */}
      <ConfirmDialog
        open={unblockOpen}
        onClose={() => setUnblockOpen(false)}
        onConfirm={unblock}
        title="Unblock this template?"
        message={
          <>
            Tenants in <strong className="text-ink">{detail.workspace.name}</strong> will be able to send{" "}
            <strong className="text-ink">{detail.name}</strong> again{detail.status === "approved" ? "" : " once Meta approves it"}.
          </>
        }
        confirmLabel="Unblock"
        variant="primary"
        loading={busy === "unblock"}
      />
    </div>
  );
}
