"use client";

import { useCallback, useEffect, useState } from "react";
import { AdminAuditLogRow, AdminAuditLogsIndex, AdminUser, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, Modal, PageHeader, PageSkeleton } from "@/components/ui";

const fmtDateTime = (s: string) =>
  new Date(s).toLocaleString(undefined, {
    day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit",
  });

type Change = [unknown, unknown];

function changes(l: AdminAuditLogRow): Record<string, Change> {
  const c = l.metadata?.changes;
  return c && typeof c === "object" ? (c as Record<string, Change>) : {};
}

// Turn "workspace.update" + metadata into what the operator actually did.
function describeLog(l: AdminAuditLogRow): string {
  const meta = l.metadata ?? {};
  const c = changes(l);
  switch (l.action) {
    case "workspace.update": {
      const parts: string[] = [];
      if (c.force_mock) parts.push(c.force_mock[1] ? "Forced mock mode" : "Lifted the mock override");
      if (c.name) parts.push(`Renamed “${c.name[0]}” to “${c.name[1]}”`);
      return parts.length ? parts.join(" · ") : "Updated workspace";
    }
    case "workspace.suspend": return "Suspended workspace";
    case "workspace.unsuspend": return "Unsuspended workspace";
    case "workspace.destroy": return `Deleted workspace “${meta.name ?? l.target_id}”`;
    case "template.block": return `Blocked template “${meta.name ?? l.target_id}”`;
    case "template.unblock": return `Unblocked template “${meta.name ?? l.target_id}”`;
    case "user.update":
      return c.role ? `Changed role from ${c.role[0]} to ${c.role[1]}` : "Updated user";
    case "user.disable": return `Disabled ${meta.email ?? `user #${l.target_id}`}`;
    case "user.enable": return `Enabled ${meta.email ?? `user #${l.target_id}`}`;
    default: return l.action;
  }
}

export default function AdminSettingsPage() {
  const [me, setMe] = useState<AdminUser | null>(null);
  const [logs, setLogs] = useState<AdminAuditLogsIndex | null>(null);
  const [page, setPage] = useState(1);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<AdminAuditLogRow | null>(null);

  const load = useCallback(() => {
    setError(null);
    Promise.all([
      adminApi<{ admin: AdminUser }>("/admin/auth/me"),
      adminApi<AdminAuditLogsIndex>(`/admin/audit_logs?page=${page}`),
    ])
      .then(([meRes, logsRes]) => {
        setMe(meRes.admin);
        setLogs(logsRes);
      })
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load settings."));
  }, [page]);

  useEffect(load, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!me || !logs) return <PageSkeleton />;

  const pages = Math.max(1, Math.ceil(logs.total / logs.per_page));

  return (
    <div className="animate-fade-in">
      <PageHeader title="Settings" subtitle="Your operator account and the audit trail behind every admin action." />

      <Card>
        <h2 className="mb-4 text-lg text-ink">Operator account</h2>
        <dl className="grid gap-4 sm:grid-cols-3">
          <div>
            <dt className="readout text-ink-muted">Name</dt>
            <dd className="mt-1 font-semibold text-ink">{me.name}</dd>
          </div>
          <div>
            <dt className="readout text-ink-muted">Email</dt>
            <dd className="mt-1 text-ink">{me.email}</dd>
          </div>
          <div>
            <dt className="readout text-ink-muted">Role</dt>
            <dd className="mt-1">
              <Badge variant={me.role === "super_admin" ? "accent" : "info"}>{me.role}</Badge>
            </dd>
          </div>
        </dl>
        <p className="mt-4 text-sm text-ink-muted">
          Operator accounts are minted from the console (`rake admin:create`) — there's no self-serve signup by design.
        </p>
      </Card>

      <Card className="mt-8">
        <div className="mb-4 flex items-center justify-between">
          <div>
            <h2 className="text-lg text-ink">Audit trail</h2>
            <p className="text-sm text-ink-secondary">
              Append-only record of every mutating operator action. Click a row for the full detail.
            </p>
          </div>
        </div>

        {logs.audit_logs.length === 0 ? (
          <EmptyState title="No admin actions yet" description="Suspensions, blocks and other operator actions will appear here." />
        ) : (
          <>
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="border-b border-line text-left">
                    <th className="readout py-2 pr-4 font-medium text-ink-muted">Action</th>
                    <th className="readout py-2 pr-4 font-medium text-ink-muted">Admin</th>
                    <th className="readout py-2 pr-4 font-medium text-ink-muted">Target</th>
                    <th className="readout py-2 font-medium text-ink-muted">When</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-line">
                  {logs.audit_logs.map((l) => (
                    <tr
                      key={l.id}
                      onClick={() => setSelected(l)}
                      title={describeLog(l)}
                      className="cursor-pointer transition-colors hover:bg-subtle"
                    >
                      <td className="py-2.5 pr-4">
                        <p className="text-sm text-ink">{describeLog(l)}</p>
                        <p className="mt-0.5 font-mono text-[11px] text-ink-muted">{l.action}</p>
                      </td>
                      <td className="py-2.5 pr-4 text-ink-secondary">{l.admin.name}</td>
                      <td className="py-2.5 pr-4 text-ink-secondary">
                        {l.target_type ? `${l.target_type} #${l.target_id}` : "—"}
                      </td>
                      <td className="tabular whitespace-nowrap py-2.5 text-ink-muted">{fmtDateTime(l.created_at)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>

            {pages > 1 && (
              <div className="mt-4 flex items-center justify-between">
                <Button variant="secondary" disabled={page <= 1} onClick={() => setPage((p) => p - 1)}>
                  ← Newer
                </Button>
                <span className="tabular text-sm text-ink-muted">
                  Page {logs.page} of {pages}
                </span>
                <Button variant="secondary" disabled={page >= pages} onClick={() => setPage((p) => p + 1)}>
                  Older →
                </Button>
              </div>
            )}
          </>
        )}
      </Card>

      {/* Full audit record — closes on backdrop click, close button or Escape. */}
      <Modal
        open={selected !== null}
        onClose={() => setSelected(null)}
        title={selected ? describeLog(selected) : ""}
        description={selected ? `Audit entry #${selected.id}` : undefined}
      >
        {selected && (
          <dl className="grid gap-x-8 gap-y-3 text-sm sm:grid-cols-2">
            <div>
              <dt className="readout text-ink-muted">Action</dt>
              <dd className="mt-0.5 font-mono text-xs text-ink">{selected.action}</dd>
            </div>
            <div>
              <dt className="readout text-ink-muted">Target</dt>
              <dd className="mt-0.5 text-ink">
                {selected.target_type ? `${selected.target_type} #${selected.target_id}` : "—"}
              </dd>
            </div>
            <div>
              <dt className="readout text-ink-muted">Operator</dt>
              <dd className="mt-0.5 text-ink">
                {selected.admin.name}
                <span className="block text-xs text-ink-muted">{selected.admin.email}</span>
              </dd>
            </div>
            <div>
              <dt className="readout text-ink-muted">When · IP</dt>
              <dd className="tabular mt-0.5 text-ink">
                {fmtDateTime(selected.created_at)}
                {selected.ip && <span className="block text-xs text-ink-muted">{selected.ip}</span>}
              </dd>
            </div>
            {Object.keys(selected.metadata ?? {}).length > 0 && (
              <div className="sm:col-span-2">
                <dt className="readout text-ink-muted">Details</dt>
                <dd className="mt-1.5">
                  <pre className="overflow-x-auto rounded-xl border border-line bg-subtle p-3 font-mono text-[11px] leading-relaxed text-ink">
                    {JSON.stringify(selected.metadata, null, 2)}
                  </pre>
                </dd>
              </div>
            )}
          </dl>
        )}
      </Modal>
    </div>
  );
}
