"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useState } from "react";
import { AdminWorkspaceDetail, adminApi } from "@/lib/admin-api";
import { useRouteSegment } from "@/lib/route-segment";
import {
  Badge,
  Button,
  Card,
  ConfirmDialog,
  ErrorRetry,
  Field,
  Modal,
  PageSkeleton,
  StatCard,
  StatStrip,
  TextInput,
  useToast,
} from "@/components/ui";
import { ModeBadge, QualityBadge, fmtDate } from "../page";

const fmtDateTime = (s: string) =>
  new Date(s).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });

function ConnectionRow({ label, value, mono = true }: { label: string; value: string | null; mono?: boolean }) {
  return (
    <div className="flex items-center justify-between gap-4 border-b border-line py-3 last:border-0">
      <dt className="text-sm text-ink-secondary">{label}</dt>
      <dd className={`text-right text-sm ${value ? (mono ? "font-mono text-[13px] text-ink" : "font-medium text-ink") : "text-ink-muted"}`}>
        {value ?? "Not connected"}
      </dd>
    </div>
  );
}

export function WorkspaceDetail() {
  const id = useRouteSegment();
  // Nothing to load until the browser tells us which workspace this is. The
  // inner component is a separate hook scope, so this early return is safe.
  if (id === null) return <PageSkeleton />;
  return <WorkspaceDetailInner id={id} />;
}

function WorkspaceDetailInner({ id }: { id: string }) {
  const router = useRouter();
  const toast = useToast();

  const [detail, setDetail] = useState<AdminWorkspaceDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<"mock" | "suspend" | "delete" | null>(null);

  const [suspendOpen, setSuspendOpen] = useState(false);
  const [deleteOpen, setDeleteOpen] = useState(false);
  const [deleteConfirm, setDeleteConfirm] = useState("");

  const load = useCallback(() => {
    setError(null);
    adminApi<AdminWorkspaceDetail>(`/admin/workspaces/${id}`)
      .then(setDetail)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load this workspace."));
  }, [id]);

  useEffect(load, [load]);

  async function toggleForceMock() {
    if (!detail) return;
    setBusy("mock");
    try {
      const next = await adminApi<AdminWorkspaceDetail>(`/admin/workspaces/${id}`, {
        method: "PATCH",
        body: JSON.stringify({ force_mock: !detail.force_mock }),
      });
      setDetail(next);
      toast.show("success", next.force_mock ? "Force mock enabled — sends stay simulated." : "Force mock lifted.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't update force mock.");
    } finally {
      setBusy(null);
    }
  }

  async function toggleSuspended() {
    if (!detail) return;
    setBusy("suspend");
    try {
      const verb = detail.suspended ? "unsuspend" : "suspend";
      const next = await adminApi<AdminWorkspaceDetail>(`/admin/workspaces/${id}/${verb}`, { method: "POST" });
      setDetail(next);
      setSuspendOpen(false);
      toast.show("success", next.suspended ? "Workspace suspended." : "Workspace reinstated.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't update suspension.");
    } finally {
      setBusy(null);
    }
  }

  async function destroy() {
    if (!detail || deleteConfirm !== detail.name) return;
    setBusy("delete");
    try {
      await adminApi<void>(`/admin/workspaces/${id}`, { method: "DELETE" });
      toast.show("success", `Workspace "${detail.name}" deleted.`);
      router.push("/admin/workspaces");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't delete this workspace.");
      setBusy(null);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!detail) return <PageSkeleton />;

  const v = detail.volume;
  const c = detail.connection;

  return (
    <div className="animate-fade-in">
      <Link href="/admin/workspaces" className="mb-4 inline-block text-sm font-semibold text-accent-strong hover:underline">
        ← All workspaces
      </Link>

      {/* Header */}
      <div className="mb-6 flex flex-wrap items-end justify-between gap-4">
        <div>
          <div className="flex flex-wrap items-center gap-3">
            <h1 className="text-[2.1rem] leading-tight text-ink">{detail.name}</h1>
            <ModeBadge live={detail.live} />
            <QualityBadge rating={detail.quality_rating} />
            {detail.suspended && <Badge variant="danger">Suspended</Badge>}
          </div>
          <p className="mt-1 text-sm text-ink-secondary">
            Workspace <span className="font-mono text-[13px]">#{detail.id}</span> · created {fmtDate(detail.created_at)}
          </p>
        </div>
      </div>

      {/* Suspended banner */}
      {detail.suspended && (
        <div role="status" className="mb-6 flex flex-wrap items-center justify-between gap-3 rounded-3xl border border-danger/25 bg-danger-soft px-5 py-4">
          <p className="text-sm font-semibold text-danger">
            Suspended{detail.suspended_at ? ` since ${fmtDateTime(detail.suspended_at)}` : ""} — tenant sign-ins and sends are blocked.
          </p>
          <Button variant="secondary" onClick={() => setSuspendOpen(true)} loading={busy === "suspend"}>
            Unsuspend
          </Button>
        </div>
      )}

      {/* Volume */}
      <StatStrip>
        <StatCard label="Contacts" value={v.contacts.toLocaleString()} />
        <StatCard label="Campaigns" value={v.campaigns.toLocaleString()} />
        <StatCard label="Messages" value={v.messages.toLocaleString()} />
      </StatStrip>

      <div className="mt-8 grid items-start gap-6 lg:grid-cols-2">
        {/* Connection */}
        <Card>
          <h2 className="mb-3 text-lg text-ink">WhatsApp connection</h2>
          <dl>
            <ConnectionRow label="Phone number ID" value={c.phone_number_id} />
            <ConnectionRow label="WABA ID" value={c.waba_id} />
            <ConnectionRow label="Business phone" value={c.business_phone_number} />
            <ConnectionRow label="Token verified" value={c.token_verified_at ? fmtDateTime(c.token_verified_at) : null} mono={false} />
          </dl>
        </Card>

        {/* Users */}
        <Card>
          <h2 className="mb-3 text-lg text-ink">Users</h2>
          {detail.users.length === 0 ? (
            <p className="rounded-2xl bg-subtle px-4 py-3 text-sm text-ink-secondary">No users in this workspace.</p>
          ) : (
            <ul className="divide-y divide-line">
              {detail.users.map((u) => (
                <li key={u.id} className="flex items-center justify-between gap-4 py-3">
                  <div className="min-w-0">
                    <p className="truncate text-sm font-semibold text-ink">{u.name}</p>
                    <p className="truncate text-xs text-ink-muted">{u.email}</p>
                  </div>
                  <Badge variant={u.role === "owner" ? "info" : "default"}>{u.role}</Badge>
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>

      {/* Operator controls */}
      <Card className="mt-6">
        <h2 className="mb-1 text-lg text-ink">Operator controls</h2>
        <p className="mb-4 text-sm text-ink-secondary">Cross-tenant actions — every change here affects a paying customer.</p>

        <div className="divide-y divide-line">
          <div className="flex flex-wrap items-center justify-between gap-3 py-4">
            <div>
              <p className="text-sm font-semibold text-ink">Force mock</p>
              <p className="text-sm text-ink-secondary">
                {detail.force_mock
                  ? "On — sends are simulated even though credentials may resolve."
                  : "Off — the workspace goes live whenever its credentials resolve."}
              </p>
            </div>
            <Button variant="secondary" onClick={toggleForceMock} loading={busy === "mock"}>
              {detail.force_mock ? "Disable force mock" : "Enable force mock"}
            </Button>
          </div>

          <div className="flex flex-wrap items-center justify-between gap-3 py-4">
            <div>
              <p className="text-sm font-semibold text-ink">{detail.suspended ? "Unsuspend workspace" : "Suspend workspace"}</p>
              <p className="text-sm text-ink-secondary">
                {detail.suspended
                  ? "Restore tenant sign-ins and sending."
                  : "Block tenant sign-ins and sending until reinstated."}
              </p>
            </div>
            <Button variant={detail.suspended ? "secondary" : "danger"} onClick={() => setSuspendOpen(true)} loading={busy === "suspend"}>
              {detail.suspended ? "Unsuspend" : "Suspend"}
            </Button>
          </div>

          <div className="flex flex-wrap items-center justify-between gap-3 py-4">
            <div>
              <p className="text-sm font-semibold text-ink">Delete workspace</p>
              <p className="text-sm text-ink-secondary">Permanently removes the workspace, its users, contacts and history.</p>
            </div>
            <Button variant="danger" onClick={() => { setDeleteConfirm(""); setDeleteOpen(true); }}>
              Delete…
            </Button>
          </div>
        </div>
      </Card>

      {/* Suspend / unsuspend confirm */}
      <ConfirmDialog
        open={suspendOpen}
        onClose={() => setSuspendOpen(false)}
        onConfirm={toggleSuspended}
        title={detail.suspended ? "Unsuspend this workspace?" : "Suspend this workspace?"}
        message={
          detail.suspended ? (
            <>Tenant users of <strong className="text-ink">{detail.name}</strong> will be able to sign in and send again.</>
          ) : (
            <>Tenant users of <strong className="text-ink">{detail.name}</strong> will be locked out and sending will stop until you unsuspend.</>
          )
        }
        confirmLabel={detail.suspended ? "Unsuspend" : "Suspend"}
        variant={detail.suspended ? "primary" : "danger"}
        loading={busy === "suspend"}
      />

      {/* Typed-confirm delete */}
      <Modal
        open={deleteOpen}
        onClose={() => setDeleteOpen(false)}
        title="Delete workspace"
        description="This permanently removes the workspace and everything inside it. There is no undo."
        size="sm"
      >
        <Field label={`Type "${detail.name}" to confirm`}>
          <TextInput
            value={deleteConfirm}
            onChange={(e) => setDeleteConfirm(e.target.value)}
            autoComplete="off"
            spellCheck={false}
          />
        </Field>
        <div className="mt-6 flex justify-end gap-2">
          <Button variant="ghost" onClick={() => setDeleteOpen(false)} disabled={busy === "delete"}>
            Cancel
          </Button>
          <Button
            variant="danger"
            onClick={destroy}
            disabled={deleteConfirm !== detail.name}
            loading={busy === "delete"}
          >
            Delete workspace
          </Button>
        </div>
      </Modal>
    </div>
  );
}
