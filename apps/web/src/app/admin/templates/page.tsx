"use client";

import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { Suspense, useCallback, useEffect, useState } from "react";
import { AdminTemplateStatus, AdminTemplatesIndex, AdminWorkspacesIndex, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, Field, PageHeader, PageSkeleton, Select, TextInput } from "@/components/ui";

export const fmtDate = (s: string) =>
  new Date(s).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });

const statusBadge: Record<AdminTemplateStatus, { variant: "success" | "warning" | "danger" | "info" | "default"; label: string }> = {
  approved: { variant: "success", label: "Approved" },
  rejected: { variant: "danger", label: "Rejected" },
  pending: { variant: "info", label: "In review" },
  paused: { variant: "warning", label: "Paused" },
  draft: { variant: "default", label: "Draft" },
};

export function TemplateStatusBadge({ status }: { status: AdminTemplateStatus }) {
  const s = statusBadge[status] ?? { variant: "default" as const, label: status };
  return <Badge variant={s.variant}>{s.label}</Badge>;
}

export function TemplateQualityBadge({ rating }: { rating: string | null }) {
  if (rating === "GREEN") return <Badge variant="success">Green</Badge>;
  if (rating === "YELLOW") return <Badge variant="warning">Yellow</Badge>;
  if (rating === "RED") return <Badge variant="danger">Red</Badge>;
  return <span className="text-sm text-ink-muted">—</span>;
}

// useSearchParams needs a Suspense boundary at the page level in Next 16.
export default function AdminTemplatesPage() {
  return (
    <Suspense fallback={<PageSkeleton />}>
      <AdminTemplatesPageInner />
    </Suspense>
  );
}

function AdminTemplatesPageInner() {
  const router = useRouter();
  const searchParams = useSearchParams();
  const [page, setPage] = useState(1);
  const [q, setQ] = useState("");
  // Deep-linkable status filter — the dashboard links to ?status=pending.
  const [status, setStatus] = useState(searchParams.get("status") ?? "");
  const [category, setCategory] = useState("");
  const [workspaceId, setWorkspaceId] = useState("");
  const [workspaces, setWorkspaces] = useState<{ id: number; name: string }[]>([]);
  const [data, setData] = useState<AdminTemplatesIndex | null>(null);
  const [error, setError] = useState<string | null>(null);

  // Workspace options for the filter — non-blocking; failure just leaves "All workspaces".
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
    if (status) params.set("status", status);
    if (category) params.set("category", category);
    if (workspaceId) params.set("workspace_id", workspaceId);
    adminApi<AdminTemplatesIndex>(`/admin/templates?${params}`)
      .then(setData)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load templates."));
  }, [page, q, status, category, workspaceId]);

  useEffect(() => {
    const t = setTimeout(load, q ? 300 : 0); // debounce search
    return () => clearTimeout(t);
  }, [load, q]);

  const filtered = Boolean(q.trim() || status || category || workspaceId);

  function clearFilters() {
    setQ("");
    setStatus("");
    setCategory("");
    setWorkspaceId("");
    setPage(1);
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;

  const totalPages = data ? Math.max(1, Math.ceil(data.total / data.per_page)) : 1;

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Templates"
        subtitle={
          data
            ? `Every template across every tenant — ${data.total.toLocaleString()} total. Approval verdicts come from the WhatsApp Business Platform.`
            : "Every template across every tenant."
        }
      />

      <div className="mb-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Field label="Search">
          <TextInput
            type="search"
            value={q}
            onChange={(e) => { setQ(e.target.value); setPage(1); }}
            placeholder="Template name"
            autoComplete="off"
          />
        </Field>
        <Field label="Status">
          <Select value={status} onChange={(e) => { setStatus(e.target.value); setPage(1); }}>
            <option value="">All statuses</option>
            {Object.entries(statusBadge).map(([k, v]) => (
              <option key={k} value={k}>{v.label}</option>
            ))}
          </Select>
        </Field>
        <Field label="Category">
          <Select value={category} onChange={(e) => { setCategory(e.target.value); setPage(1); }}>
            <option value="">All categories</option>
            <option value="MARKETING">Marketing</option>
            <option value="UTILITY">Utility</option>
            <option value="AUTHENTICATION">Authentication</option>
          </Select>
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
      ) : data.templates.length === 0 ? (
        <EmptyState
          title={filtered ? "No templates match" : "No templates yet"}
          description={
            filtered
              ? "Try a different search or clear the filters."
              : "Templates appear here as soon as tenants start creating them."
          }
          action={filtered ? <Button onClick={clearFilters}>Clear filters</Button> : <Button onClick={load}>Refresh</Button>}
        />
      ) : (
        <Card className="overflow-x-auto p-0">
          <table className="w-full min-w-[860px] text-left text-sm">
            <thead>
              <tr className="border-b border-line">
                <th scope="col" className="readout px-5 py-3 text-ink-muted">Template</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Workspace</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Category</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Status</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Quality</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Blocked</th>
                <th scope="col" className="readout px-5 py-3 text-ink-muted">Created</th>
              </tr>
            </thead>
            <tbody>
              {data.templates.map((t) => (
                <tr
                  key={t.id}
                  onClick={() => router.push(`/admin/templates/${t.id}`)}
                  className="cursor-pointer border-b border-line transition-colors last:border-0 hover:bg-subtle"
                >
                  <td className="px-5 py-3">
                    <Link
                      href={`/admin/templates/${t.id}`}
                      onClick={(e) => e.stopPropagation()}
                      className="font-mono text-[13px] font-semibold text-ink hover:text-accent-strong"
                    >
                      {t.name}
                    </Link>
                    <p className="readout mt-0.5 text-ink-muted">{t.language}</p>
                  </td>
                  <td className="px-3 py-3">
                    <Link
                      href={`/admin/workspaces/${t.workspace.id}`}
                      onClick={(e) => e.stopPropagation()}
                      className="text-ink-secondary hover:text-accent-strong hover:underline"
                    >
                      {t.workspace.name}
                    </Link>
                  </td>
                  <td className="px-3 py-3 text-ink-secondary">{t.category.toLowerCase()}</td>
                  <td className="px-3 py-3"><TemplateStatusBadge status={t.status} /></td>
                  <td className="px-3 py-3"><TemplateQualityBadge rating={t.quality_rating} /></td>
                  <td className="px-3 py-3">
                    {t.blocked ? <Badge variant="danger">Blocked</Badge> : <span className="text-sm text-ink-muted">—</span>}
                  </td>
                  <td className="tabular whitespace-nowrap px-5 py-3 text-ink-secondary">{fmtDate(t.created_at)}</td>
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
