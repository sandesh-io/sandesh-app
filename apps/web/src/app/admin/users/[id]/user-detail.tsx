"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { AdminUserDetail, adminApi } from "@/lib/admin-api";
import { useRouteSegment } from "@/lib/route-segment";
import {
  Button,
  Card,
  ConfirmDialog,
  ErrorRetry,
  Field,
  PageSkeleton,
  Select,
  useToast,
} from "@/components/ui";
import { RoleBadge, UserStatusBadge, fmtDate } from "../page";

const fmtDateTime = (s: string) =>
  new Date(s).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });

function ProfileRow({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-center justify-between gap-4 border-b border-line py-3 last:border-0">
      <dt className="text-sm text-ink-secondary">{label}</dt>
      <dd className="text-right text-sm font-medium text-ink">{children}</dd>
    </div>
  );
}

export function UserDetail() {
  const id = useRouteSegment();
  // Nothing to load until the browser tells us which user this is. The inner
  // component is a separate hook scope, so this early return is safe.
  if (id === null) return <PageSkeleton />;
  return <UserDetailInner id={id} />;
}

function UserDetailInner({ id }: { id: string }) {
  const toast = useToast();

  const [detail, setDetail] = useState<AdminUserDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<"role" | "disable" | null>(null);

  const [pendingRole, setPendingRole] = useState<string | null>(null);
  const [disableOpen, setDisableOpen] = useState(false);

  const load = useCallback(() => {
    setError(null);
    adminApi<AdminUserDetail>(`/admin/users/${id}`)
      .then(setDetail)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load this user."));
  }, [id]);

  useEffect(load, [load]);

  async function changeRole() {
    if (!detail || !pendingRole) return;
    setBusy("role");
    try {
      const next = await adminApi<AdminUserDetail>(`/admin/users/${id}`, {
        method: "PATCH",
        body: JSON.stringify({ role: pendingRole }),
      });
      setDetail(next);
      toast.show("success", `${next.name} is now ${next.role === "owner" ? "an owner" : "a member"}.`);
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't change this user's role.");
    } finally {
      setPendingRole(null);
      setBusy(null);
    }
  }

  async function toggleDisabled() {
    if (!detail) return;
    setBusy("disable");
    try {
      const verb = detail.disabled ? "enable" : "disable";
      const next = await adminApi<AdminUserDetail>(`/admin/users/${id}/${verb}`, { method: "POST" });
      setDetail(next);
      setDisableOpen(false);
      toast.show("success", next.disabled ? `${next.name}'s account disabled.` : `${next.name}'s account re-enabled.`);
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't update this account.");
    } finally {
      setBusy(null);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!detail) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <Link href="/admin/users" className="mb-4 inline-block text-sm font-semibold text-accent-strong hover:underline">
        ← All users
      </Link>

      {/* Header */}
      <div className="mb-6">
        <div className="flex flex-wrap items-center gap-3">
          <h1 className="text-[2.1rem] leading-tight text-ink">{detail.name}</h1>
          <RoleBadge role={detail.role} />
          <UserStatusBadge disabled={detail.disabled} />
        </div>
        <p className="mt-1 text-sm text-ink-secondary">
          User <span className="font-mono text-[13px]">#{detail.id}</span> · created {fmtDate(detail.created_at)}
        </p>
      </div>

      {/* Disabled banner */}
      {detail.disabled && (
        <div role="status" className="mb-6 flex flex-wrap items-center justify-between gap-3 rounded-3xl border border-danger/25 bg-danger-soft px-5 py-4">
          <p className="text-sm font-semibold text-danger">
            Disabled{detail.disabled_at ? ` since ${fmtDateTime(detail.disabled_at)}` : ""} — this account can&apos;t sign in.
          </p>
          <Button variant="secondary" onClick={() => setDisableOpen(true)} loading={busy === "disable"}>
            Enable
          </Button>
        </div>
      )}

      <div className="grid items-start gap-6 lg:grid-cols-2">
        {/* Profile */}
        <Card>
          <h2 className="mb-3 text-lg text-ink">Profile</h2>
          <dl>
            <ProfileRow label="Email">
              <span className="font-mono text-[13px]">{detail.email}</span>
            </ProfileRow>
            <ProfileRow label="Workspace">
              <Link href={`/admin/workspaces/${detail.workspace.id}`} className="text-accent-strong hover:underline">
                {detail.workspace.name}
              </Link>
            </ProfileRow>
            <ProfileRow label="Role">{detail.role}</ProfileRow>
            <ProfileRow label="Created">{fmtDate(detail.created_at)}</ProfileRow>
            <ProfileRow label="Status">
              {detail.disabled
                ? `Disabled${detail.disabled_at ? ` since ${fmtDateTime(detail.disabled_at)}` : ""}`
                : "Active"}
            </ProfileRow>
          </dl>
        </Card>

        {/* Operator controls */}
        <Card>
          <h2 className="mb-1 text-lg text-ink">Operator controls</h2>
          <p className="mb-4 text-sm text-ink-secondary">Cross-tenant actions — every change here affects a real account.</p>

          <div className="divide-y divide-line">
            <div className="py-4">
              <Field label="Role" hint="Every workspace must keep at least one enabled owner.">
                <Select
                  value={detail.role}
                  onChange={(e) => { if (e.target.value !== detail.role) setPendingRole(e.target.value); }}
                  disabled={busy === "role"}
                >
                  <option value="owner">Owner</option>
                  <option value="member">Member</option>
                </Select>
              </Field>
            </div>

            <div className="flex flex-wrap items-center justify-between gap-3 py-4">
              <div>
                <p className="text-sm font-semibold text-ink">{detail.disabled ? "Enable account" : "Disable account"}</p>
                <p className="text-sm text-ink-secondary">
                  {detail.disabled
                    ? "Restore sign-in for this account."
                    : "Block sign-in until re-enabled. Their workspace keeps running."}
                </p>
              </div>
              <Button
                variant={detail.disabled ? "secondary" : "danger"}
                onClick={() => setDisableOpen(true)}
                loading={busy === "disable"}
              >
                {detail.disabled ? "Enable" : "Disable"}
              </Button>
            </div>
          </div>
        </Card>
      </div>

      {/* Role change confirm */}
      <ConfirmDialog
        open={pendingRole !== null}
        onClose={() => setPendingRole(null)}
        onConfirm={changeRole}
        title={pendingRole === "owner" ? "Promote to owner?" : "Demote to member?"}
        message={
          pendingRole === "owner" ? (
            <>
              <strong className="text-ink">{detail.name}</strong> will get full owner access to{" "}
              <strong className="text-ink">{detail.workspace.name}</strong> — settings, billing and the live connection.
            </>
          ) : (
            <>
              <strong className="text-ink">{detail.name}</strong> will lose owner access to{" "}
              <strong className="text-ink">{detail.workspace.name}</strong>. Blocked if they are the last enabled owner.
            </>
          )
        }
        confirmLabel={pendingRole === "owner" ? "Promote" : "Demote"}
        variant="primary"
        loading={busy === "role"}
      />

      {/* Disable / enable confirm */}
      <ConfirmDialog
        open={disableOpen}
        onClose={() => setDisableOpen(false)}
        onConfirm={toggleDisabled}
        title={detail.disabled ? "Enable this account?" : "Disable this account?"}
        message={
          detail.disabled ? (
            <><strong className="text-ink">{detail.name}</strong> will be able to sign in again.</>
          ) : (
            <><strong className="text-ink">{detail.name}</strong> will be locked out until you re-enable the account. Blocked if they are the last enabled owner of <strong className="text-ink">{detail.workspace.name}</strong>.</>
          )
        }
        confirmLabel={detail.disabled ? "Enable" : "Disable"}
        variant={detail.disabled ? "primary" : "danger"}
        loading={busy === "disable"}
      />
    </div>
  );
}
