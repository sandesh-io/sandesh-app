"use client";

import { useCallback, useEffect, useState } from "react";
import { AdminAuditLogsIndex, AdminUser, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton } from "@/components/ui";
import { fmtDate } from "../workspaces/page";

export default function AdminSettingsPage() {
  const [me, setMe] = useState<AdminUser | null>(null);
  const [logs, setLogs] = useState<AdminAuditLogsIndex | null>(null);
  const [page, setPage] = useState(1);
  const [error, setError] = useState<string | null>(null);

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
            <p className="text-sm text-ink-secondary">Append-only record of every mutating operator action.</p>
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
                    <tr key={l.id}>
                      <td className="py-2.5 pr-4 font-mono text-xs text-ink">{l.action}</td>
                      <td className="py-2.5 pr-4 text-ink-secondary">{l.admin.name}</td>
                      <td className="py-2.5 pr-4 text-ink-secondary">
                        {l.target_type ? `${l.target_type} #${l.target_id}` : "—"}
                      </td>
                      <td className="tabular whitespace-nowrap py-2.5 text-ink-muted">{fmtDate(l.created_at)}</td>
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
    </div>
  );
}
