"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { AdminNotification, AdminNotificationsIndex, adminApi } from "@/lib/admin-api";
import { Badge, Button, Card, EmptyState, ErrorRetry, PageHeader, PageSkeleton } from "@/components/ui";
import { fmtDate } from "../workspaces/page";

const KIND_META: Record<AdminNotification["kind"], { label: string; variant: "warning" | "success" | "info" }> = {
  template_pending: { label: "Template review", variant: "warning" },
  workspace_created: { label: "New workspace", variant: "success" },
  user_joined: { label: "New user", variant: "info" },
};

function href(n: AdminNotification): string {
  if (n.kind === "template_pending" && n.template) return `/admin/templates/${n.template.id}`;
  if (n.kind === "user_joined" && n.user) return `/admin/users/${n.user.id}`;
  return n.workspace ? `/admin/workspaces/${n.workspace.id}` : "/admin";
}

function describe(n: AdminNotification): string {
  switch (n.kind) {
    case "template_pending":
      return `“${n.template?.name}” from ${n.workspace?.name} is awaiting review on the WhatsApp Business Platform.`;
    case "workspace_created":
      return `${n.workspace?.name} signed up.`;
    case "user_joined":
      return `${n.user?.name} (${n.user?.email}) joined ${n.workspace?.name}.`;
  }
}

export default function AdminNotificationsPage() {
  const [data, setData] = useState<AdminNotificationsIndex | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    adminApi<AdminNotificationsIndex>("/admin/notifications")
      .then(setData)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load notifications."));
  }, []);

  useEffect(load, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Notifications"
        subtitle="What needs an operator's attention — template reviews and fresh tenant activity."
      />

      {data.notifications.length === 0 ? (
        <EmptyState
          title="All quiet"
          description="No templates awaiting review and no new signups in the last two weeks."
          action={<Button onClick={load}>Refresh</Button>}
        />
      ) : (
        <Card>
          <ul className="divide-y divide-line">
            {data.notifications.map((n, i) => {
              const meta = KIND_META[n.kind];
              return (
                <li key={`${n.kind}-${n.at}-${i}`}>
                  <Link
                    href={href(n)}
                    className="springy flex flex-wrap items-center gap-x-4 gap-y-1 rounded-2xl px-3 py-3 hover:bg-subtle"
                  >
                    <Badge variant={meta.variant}>{meta.label}</Badge>
                    <span className="min-w-0 flex-1 text-sm text-ink">{describe(n)}</span>
                    <span className="tabular whitespace-nowrap text-sm text-ink-muted">{fmtDate(n.at)}</span>
                  </Link>
                </li>
              );
            })}
          </ul>
        </Card>
      )}
    </div>
  );
}
