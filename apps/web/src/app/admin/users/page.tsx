"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useState } from "react";
import { AdminUsersIndex, AdminWorkspacesIndex, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, Field, PageHeader, PageSkeleton, Select, TextInput } from "@/components/ui";

export const fmtDate = (s: string) =>
  new Date(s).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });

export function RoleBadge({ role }: { role: string }) {
  return <Badge variant={role === "owner" ? "info" : "default"}>{role}</Badge>;
}

export function UserStatusBadge({ disabled }: { disabled: boolean }) {
  return disabled ? <Badge variant="danger">Disabled</Badge> : <Badge variant="success">Active</Badge>;
}

export default function AdminUsersPage() {
  const router = useRouter();
  const [page, setPage] = useState(1);
  const [q, setQ] = useState("");
  const [workspaceId, setWorkspaceId] = useState("");
  const [workspaces, setWorkspaces] = useState<{ id: number; name: string }[]>([]);
  const [data, setData] = useState<AdminUsersIndex | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Workspace options for the filter — first page is plenty for an operator console.
  // Non-blocking: if it fails, the select just shows "All workspaces".
  useEffect(() => {
    adminApi<AdminWorkspacesIndex>("/admin/workspaces?page=1")
      .then((res) => setWorkspaces(res.workspaces.map((w) => ({ id: w.id, name: w.name }))))
      .catch(() => {});
  }, []);

  const load = useCallback(() => {
    setError(null);
    setData(null);
    const params = new URLSearchParams({ page: String(page) });
    if (q.trim()) params.set("q", q.trim());
    if (workspaceId) params.set("workspace_id", workspaceId);
    adminApi<AdminUsersIndex>(`/admin/users?${params}`)
      .then(setData)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load users."));
  }, [page, q, workspaceId]);

  useEffect(() => {
    const t = setTimeout(load, q ? 300 : 0); // debounce search
    return () => clearTimeout(t);
  }, [load, q]);

  const filtered = Boolean(q.trim() || workspaceId);

  if (error) return <ErrorRetry message={error} onRetry={load} />;

  const totalPages = data ? Math.max(1, Math.ceil(data.total / data.per_page)) : 1;

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Users"
        subtitle={data ? `Every account across every tenant — ${data.total.toLocaleString()} total.` : "Every account across every tenant."}
      />

      <div className="mb-5 grid gap-3 sm:grid-cols-[minmax(0,2fr)_minmax(0,1fr)]">
        <Field label="Search">
          <TextInput
            type="search"
            value={q}
            onChange={(e) => { setQ(e.target.value); setPage(1); }}
            placeholder="Name or email"
            autoComplete="off"
          />
        </Field>
        <Field label="Workspace">
          <Select value={workspaceId} onChange={(e) => { setWorkspaceId(e.target.value); setPage(1); }}>
            <option value="">All workspaces</option>
            {workspaces.map((w) => (
              <option key={w.id} value={w.id}>{w.name}</option>
            ))}
          </Select>
        </Field>
      </div>

      {!data ? (
        <PageSkeleton />
      ) : data.users.length === 0 ? (
        <EmptyState
          title={filtered ? "No users match" : "No users yet"}
          description={
            filtered
              ? "Try a different search or clear the workspace filter."
              : "Accounts appear here as soon as someone signs up to a workspace."
          }
          action={
            filtered ? (
              <Button onClick={() => { setQ(""); setWorkspaceId(""); setPage(1); }}>Clear filters</Button>
            ) : (
              <Button onClick={load}>Refresh</Button>
            )
          }
        />
      ) : (
        <Card className="overflow-x-auto p-0">
          <table className="w-full min-w-[760px] text-left text-sm">
            <thead>
              <tr className="border-b border-line">
                <th scope="col" className="readout px-5 py-3 text-ink-muted">Name</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Email</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Role</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Workspace</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Status</th>
                <th scope="col" className="readout px-5 py-3 text-ink-muted">Created</th>
              </tr>
            </thead>
            <tbody>
              {data.users.map((u) => (
                <tr
                  key={u.id}
                  onClick={() => router.push(`/admin/users/${u.id}`)}
                  className="cursor-pointer border-b border-line transition-colors last:border-0 hover:bg-subtle"
                >
                  <td className="px-5 py-3">
                    <Link
                      href={`/admin/users/${u.id}`}
                      onClick={(e) => e.stopPropagation()}
                      className="font-semibold text-ink hover:text-accent-strong"
                    >
                      {u.name}
                    </Link>
                  </td>
                  <td className="px-3 py-3 text-ink-secondary">{u.email}</td>
                  <td className="px-3 py-3"><RoleBadge role={u.role} /></td>
                  <td className="px-3 py-3">
                    <Link
                      href={`/admin/workspaces/${u.workspace.id}`}
                      onClick={(e) => e.stopPropagation()}
                      className="text-ink-secondary hover:text-accent-strong hover:underline"
                    >
                      {u.workspace.name}
                    </Link>
                  </td>
                  <td className="px-3 py-3"><UserStatusBadge disabled={u.disabled} /></td>
                  <td className="tabular whitespace-nowrap px-5 py-3 text-ink-secondary">{fmtDate(u.created_at)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}

      {data && data.total > data.per_page && (
        <nav aria-label="Pagination" className="mt-5 flex items-center justify-between gap-4">
          <Button variant="ghost" onClick={() => setPage((p) => Math.max(1, p - 1))} disabled={page <= 1}>
            ← Previous
          </Button>
          <span className="tabular text-sm text-ink-secondary">
            Page {data.page} of {totalPages}
          </span>
          <Button variant="ghost" onClick={() => setPage((p) => Math.min(totalPages, p + 1))} disabled={page >= totalPages}>
            Next →
          </Button>
        </nav>
      )}
    </div>
  );
}
