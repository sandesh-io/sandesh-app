"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useState } from "react";
import { AdminWorkspacesIndex, QualityRating, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton } from "@/components/ui";

export const fmtDate = (s: string) =>
  new Date(s).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });

// Live gets the accent treatment — pink is reserved for primary action + live signals.
export function ModeBadge({ live }: { live: boolean }) {
  return live ? <Badge variant="accent">● Live</Badge> : <Badge variant="default">Mock</Badge>;
}

export function QualityBadge({ rating }: { rating: QualityRating }) {
  if (rating === "GREEN") return <Badge variant="success">Green</Badge>;
  if (rating === "YELLOW") return <Badge variant="warning">Yellow</Badge>;
  if (rating === "RED") return <Badge variant="danger">Red</Badge>;
  return <span className="text-sm text-ink-muted">—</span>;
}

export default function AdminWorkspacesPage() {
  const router = useRouter();
  const [page, setPage] = useState(1);
  const [data, setData] = useState<AdminWorkspacesIndex | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    setData(null);
    adminApi<AdminWorkspacesIndex>(`/admin/workspaces?page=${page}`)
      .then(setData)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load workspaces."));
  }, [page]);

  useEffect(load, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) return <PageSkeleton />;

  const totalPages = Math.max(1, Math.ceil(data.total / data.per_page));

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Workspaces"
        subtitle={`Every tenant on the platform — ${data.total.toLocaleString()} total, ${data.stats.live} live, ${data.stats.suspended} suspended.`}
      />

      {data.workspaces.length === 0 ? (
        <EmptyState
          title="No workspaces yet"
          description="Tenant workspaces appear here as soon as someone signs up."
          action={<Button onClick={load}>Refresh</Button>}
        />
      ) : (
        <Card className="overflow-x-auto p-0">
          <table className="w-full min-w-[760px] text-left text-sm">
            <thead>
              <tr className="border-b border-line">
                <th scope="col" className="readout px-5 py-3 text-ink-muted">Workspace</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Mode</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Quality</th>
                <th scope="col" className="readout px-3 py-3 text-right text-ink-muted">Users</th>
                <th scope="col" className="readout px-3 py-3 text-right text-ink-muted">Contacts</th>
                <th scope="col" className="readout px-3 py-3 text-right text-ink-muted">Campaigns</th>
                <th scope="col" className="readout px-3 py-3 text-ink-muted">Status</th>
                <th scope="col" className="readout px-5 py-3 text-ink-muted">Created</th>
              </tr>
            </thead>
            <tbody>
              {data.workspaces.map((w) => (
                <tr
                  key={w.id}
                  onClick={() => router.push(`/admin/workspaces/${w.id}`)}
                  className="cursor-pointer border-b border-line transition-colors last:border-0 hover:bg-subtle"
                >
                  <td className="px-5 py-3">
                    <Link
                      href={`/admin/workspaces/${w.id}`}
                      onClick={(e) => e.stopPropagation()}
                      className="font-semibold text-ink hover:text-accent-strong"
                    >
                      {w.name}
                    </Link>
                  </td>
                  <td className="px-3 py-3"><ModeBadge live={w.live} /></td>
                  <td className="px-3 py-3"><QualityBadge rating={w.quality_rating} /></td>
                  <td className="tabular px-3 py-3 text-right text-ink">{w.users.toLocaleString()}</td>
                  <td className="tabular px-3 py-3 text-right text-ink">{w.contacts.toLocaleString()}</td>
                  <td className="tabular px-3 py-3 text-right text-ink">{w.campaigns.toLocaleString()}</td>
                  <td className="px-3 py-3">
                    {w.suspended ? <Badge variant="danger">Suspended</Badge> : <Badge variant="success">Active</Badge>}
                  </td>
                  <td className="tabular whitespace-nowrap px-5 py-3 text-ink-secondary">{fmtDate(w.created_at)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}

      {data.total > data.per_page && (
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
