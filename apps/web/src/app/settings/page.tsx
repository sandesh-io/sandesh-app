"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { api, clearSession } from "@/lib/api";
import {
  Badge,
  Button,
  Card,
  ConfirmDialog,
  EmptyState,
  ErrorRetry,
  Field,
  Modal,
  PageHeader,
  PageSkeleton,
  Select,
  Skeleton,
  TextArea,
  TextInput,
  useToast,
} from "@/components/ui";
import { ConnectWhatsappButton } from "@/components/connect-whatsapp";
import { ConnectionCard, PURPOSE_BADGE, PURPOSE_LABEL, QUALITY_BADGE } from "@/components/connection-card";
import { VerifyNumberModal } from "@/components/verify-number";
import { LineProfileModal, lineCanHaveProfile } from "@/components/line-profile";
import {
  Account,
  AutoReplyRule,
  ConnectionResult,
  ConnectionState,
  InboxVisibility,
  PendingInvite,
  PhoneNumber,
  PhoneNumberPurpose,
  PhoneNumbersResponse,
  Settings,
  TeamMember,
  WorkspaceInfo,
} from "@/lib/types";

/* ─── section registry ──────────────────────────────────────────────────── */

type SectionId = "account" | "workspace" | "whatsapp" | "numbers" | "automation" | "team" | "danger";

const SECTIONS: { id: SectionId; label: string; blurb: string; danger?: boolean }[] = [
  { id: "account", label: "Account", blurb: "Your name, sign-in email and password." },
  { id: "workspace", label: "Workspace", blurb: "The business identity behind this account." },
  { id: "whatsapp", label: "WhatsApp", blurb: "Your connection to the WhatsApp Business Platform." },
  { id: "numbers", label: "Numbers", blurb: "The WhatsApp lines this workspace sends and receives on." },
  { id: "automation", label: "Automation", blurb: "Auto-reply to incoming customer messages." },
  { id: "team", label: "Team", blurb: "People who can sign into this workspace." },
  { id: "danger", label: "Danger zone", blurb: "Irreversible actions for this workspace.", danger: true },
];

interface MeResponse {
  user: Account;
  workspace: { id: number; name: string; mode: "mock" | "live" };
}

function formatDate(iso: string): string {
  return new Date(iso).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
}

function formatSince(iso: string): string {
  const mins = Math.round((Date.now() - new Date(iso).getTime()) / 60000);
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins}m ago`;
  if (mins < 1440) return `${Math.round(mins / 60)}h ago`;
  return formatDate(iso);
}

/* ─── page shell ────────────────────────────────────────────────────────── */

export default function SettingsPage() {
  const [active, setActive] = useState<SectionId>("account");

  const [settings, setSettings] = useState<Settings | null>(null);
  const [account, setAccount] = useState<Account | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    Promise.all([api<Settings>("/v1/settings"), api<MeResponse>("/v1/auth/me")])
      .then(([s, me]) => {
        setSettings(s);
        setAccount(me.user);
      })
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load settings."));
  }, []);

  useEffect(load, [load]);

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!settings || !account) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <PageHeader title="Settings" subtitle="Manage your account, workspace and the WhatsApp connection that powers Sandesh." />

      <div className="grid gap-6 lg:grid-cols-[220px_minmax(0,1fr)]">
        {/* Sub-nav — vertical on desktop, horizontal scroll on mobile */}
        <nav aria-label="Settings sections" className="lg:sticky lg:top-3 lg:self-start">
          <ul className="-mx-1 flex gap-1 overflow-x-auto pb-1 lg:mx-0 lg:flex-col lg:overflow-visible lg:pb-0">
            {SECTIONS.map((s) => {
              const on = s.id === active;
              const activeCls = s.danger ? "bg-danger font-semibold text-white shadow-candy" : "bg-accent font-semibold text-white shadow-candy";
              const idleCls = s.danger
                ? "font-medium text-danger/80 hover:bg-danger-soft hover:text-danger"
                : "font-medium text-ink-secondary hover:bg-subtle hover:text-ink";
              return (
                <li key={s.id} className={`shrink-0 ${s.danger ? "lg:mt-2 lg:border-t lg:border-line lg:pt-2" : ""}`}>
                  <button
                    onClick={() => setActive(s.id)}
                    aria-current={on ? "true" : undefined}
                    className={`springy flex min-h-[44px] w-full items-center gap-3 whitespace-nowrap rounded-full px-4 py-2.5 text-left text-sm ${on ? activeCls : idleCls}`}
                  >
                    <span
                      aria-hidden
                      className={`size-1.5 shrink-0 rounded-full ${on ? "bg-white" : s.danger ? "bg-danger/40" : "bg-line-strong"}`}
                    />
                    {s.label}
                  </button>
                </li>
              );
            })}
          </ul>
        </nav>

        {/* Active section */}
        <div className="min-w-0">
          {active === "account" && <AccountSection account={account} onUpdated={setAccount} />}
          {active === "workspace" && <WorkspaceSection role={account.role} />}
          {active === "whatsapp" && <WhatsappSection settings={settings} onSaved={setSettings} />}
          {/* `mode` is derived from whether credentials resolve and demo mode is
              off — the same test that decides whether a line's WhatsApp profile
              actually reaches Meta. */}
          {active === "numbers" && (
            <NumbersSection role={account.role} simulated={settings.simulated} live={settings.mode === "live"} />
          )}
          {active === "automation" && <AutomationSection settings={settings} onSaved={setSettings} />}
          {active === "team" && <TeamSection role={account.role} />}
          {active === "danger" && <DangerSection role={account.role} />}
        </div>
      </div>
    </div>
  );
}

/* ─── section header ────────────────────────────────────────────────────── */

function SectionHeading({ title, description }: { title: string; description: string }) {
  return (
    <div className="mb-5">
      <h2 className="font-[family-name:var(--font-display)] text-xl font-bold text-ink">{title}</h2>
      <p className="mt-1 max-w-prose text-sm leading-relaxed text-ink-secondary">{description}</p>
    </div>
  );
}

function KeyValue({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-center justify-between gap-4 border-b border-line py-3 last:border-0">
      <dt className="text-sm text-ink-secondary">{label}</dt>
      <dd className="text-right text-sm font-medium text-ink">{children}</dd>
    </div>
  );
}

/* ─── Account ───────────────────────────────────────────────────────────── */

function AccountSection({ account, onUpdated }: { account: Account; onUpdated: (a: Account) => void }) {
  const toast = useToast();
  const [name, setName] = useState(account.name);
  const [email, setEmail] = useState(account.email);
  const [savingProfile, setSavingProfile] = useState(false);

  const [current, setCurrent] = useState("");
  const [next, setNext] = useState("");
  const [confirm, setConfirm] = useState("");
  const [savingPw, setSavingPw] = useState(false);
  const [pwError, setPwError] = useState<string | null>(null);

  const profileDirty = name.trim() !== account.name || email.trim() !== account.email;

  async function saveProfile() {
    if (!name.trim()) {
      toast.show("error", "Name can't be empty.");
      return;
    }
    setSavingProfile(true);
    try {
      const updated = await api<Account>("/v1/account", {
        method: "PATCH",
        body: JSON.stringify({ name: name.trim(), email: email.trim() }),
      });
      onUpdated(updated);
      toast.show("success", "Profile updated.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't save.");
    } finally {
      setSavingProfile(false);
    }
  }

  async function changePassword(e: React.FormEvent) {
    e.preventDefault();
    setPwError(null);
    if (next.length < 8) return setPwError("New password must be at least 8 characters.");
    if (next !== confirm) return setPwError("New password and confirmation don't match.");
    setSavingPw(true);
    try {
      await api<Account>("/v1/account", {
        method: "PATCH",
        body: JSON.stringify({ current_password: current, password: next }),
      });
      setCurrent("");
      setNext("");
      setConfirm("");
      toast.show("success", "Password changed.");
    } catch (err) {
      setPwError(err instanceof Error ? err.message : "Couldn't change password.");
    } finally {
      setSavingPw(false);
    }
  }

  return (
    <div className="space-y-6">
      <Card>
        <SectionHeading title="Your profile" description="How you appear inside Sandesh, and the email you sign in with." />
        <div className="flex items-center gap-4 rounded-2xl bg-subtle px-4 py-3">
          <Avatar name={account.name} />
          <div className="min-w-0">
            <p className="truncate font-semibold text-ink">{account.name}</p>
            <p className="truncate text-sm text-ink-muted">{account.email}</p>
          </div>
          <span className="ml-auto">
            <Badge variant={account.role === "owner" ? "accent" : "default"}>{account.role}</Badge>
          </span>
        </div>

        <div className="mt-5 grid gap-4 sm:grid-cols-2">
          <Field label="Full name">
            <TextInput value={name} onChange={(e) => setName(e.target.value)} autoComplete="name" />
          </Field>
          <Field label="Email" hint="You'll sign in with this address.">
            <TextInput type="email" value={email} onChange={(e) => setEmail(e.target.value)} autoComplete="email" />
          </Field>
        </div>
        <div className="mt-5 flex items-center gap-3 border-t border-line pt-4">
          <Button variant="primary" onClick={saveProfile} loading={savingProfile} disabled={!profileDirty}>
            Save changes
          </Button>
          {!profileDirty && <span className="text-xs text-ink-muted">No changes to save.</span>}
        </div>
      </Card>

      <Card>
        <SectionHeading title="Password" description="Use at least 8 characters. You'll need your current password to set a new one." />
        <form onSubmit={changePassword} className="grid gap-4 sm:grid-cols-2">
          <div className="sm:col-span-2 sm:max-w-sm">
            <Field label="Current password">
              <TextInput type="password" value={current} onChange={(e) => setCurrent(e.target.value)} autoComplete="current-password" />
            </Field>
          </div>
          <Field label="New password">
            <TextInput type="password" value={next} onChange={(e) => setNext(e.target.value)} autoComplete="new-password" />
          </Field>
          <Field label="Confirm new password">
            <TextInput type="password" value={confirm} onChange={(e) => setConfirm(e.target.value)} autoComplete="new-password" />
          </Field>
          {pwError && (
            <p role="alert" className="sm:col-span-2 rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
              {pwError}
            </p>
          )}
          <div className="sm:col-span-2 border-t border-line pt-4">
            <Button type="submit" variant="primary" loading={savingPw} disabled={!current || !next || !confirm}>
              Update password
            </Button>
          </div>
        </form>
      </Card>
    </div>
  );
}

/* ─── Workspace ─────────────────────────────────────────────────────────── */

function WorkspaceSection({ role }: { role: Account["role"] }) {
  const toast = useToast();
  const [ws, setWs] = useState<WorkspaceInfo | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [name, setName] = useState("");
  const [saving, setSaving] = useState(false);
  const [confirmPrivate, setConfirmPrivate] = useState(false);
  const [switchingVisibility, setSwitchingVisibility] = useState(false);
  const isOwner = role === "owner";

  const load = useCallback(() => {
    setError(null);
    api<WorkspaceInfo>("/v1/workspace")
      .then((w) => {
        setWs(w);
        setName(w.name);
      })
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load workspace."));
  }, []);
  useEffect(load, [load]);

  async function save() {
    if (!name.trim()) return toast.show("error", "Workspace name can't be empty.");
    setSaving(true);
    try {
      const updated = await api<WorkspaceInfo>("/v1/workspace", {
        method: "PATCH",
        body: JSON.stringify({ name: name.trim() }),
      });
      setWs(updated);
      toast.show("success", "Workspace saved.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't save.");
    } finally {
      setSaving(false);
    }
  }

  // Flipping to private hides every teammate's thread from every member at once
  // and hands the unowned ones out — worth a confirm. Flipping back only widens
  // what people can see, so it applies straight away.
  async function setVisibility(next: InboxVisibility) {
    setSwitchingVisibility(true);
    try {
      const updated = await api<WorkspaceInfo>("/v1/workspace", {
        method: "PATCH",
        body: JSON.stringify({ inbox_visibility: next }),
      });
      setWs(updated);
      toast.show("success", next === "private" ? "Members now see only their own conversations." : "The inbox is shared with the whole team again.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't change inbox visibility.");
    } finally {
      setSwitchingVisibility(false);
      setConfirmPrivate(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!ws) {
    return (
      <Card>
        <Skeleton className="h-6 w-40" />
        <Skeleton className="mt-4 h-11 w-full" />
        <Skeleton className="mt-4 h-24 w-full" />
      </Card>
    );
  }

  const dirty = name.trim() !== ws.name;
  const isPrivate = ws.inbox_visibility === "private";

  return (
    <div className="space-y-6">
      <Card>
        <SectionHeading title="Workspace" description="This is the business customers see as the sender. It appears on receipts and your WhatsApp profile." />

        <Field label="Business name" hint={isOwner ? "Shown to your team and on billing." : "Only the workspace owner can change this."}>
          <TextInput value={name} onChange={(e) => setName(e.target.value)} disabled={!isOwner} />
        </Field>

        <dl className="mt-6">
          <KeyValue label="Mode">
            {ws.mode === "live" ? <Badge variant="success">● Live · Meta Cloud API</Badge> : <Badge variant="warning">● Mock · no Meta account</Badge>}
          </KeyValue>
          <KeyValue label="Members">
            {ws.member_count} {ws.member_count === 1 ? "person" : "people"}
          </KeyValue>
          <KeyValue label="Created">{formatDate(ws.created_at)}</KeyValue>
          <KeyValue label="Workspace ID">
            <span className="tabular font-mono text-xs">#{ws.id}</span>
          </KeyValue>
        </dl>

        {isOwner && (
          <div className="mt-5 flex items-center gap-3 border-t border-line pt-4">
            <Button variant="primary" onClick={save} loading={saving} disabled={!dirty}>
              Save workspace
            </Button>
            {!dirty && <span className="text-xs text-ink-muted">No changes to save.</span>}
          </div>
        )}
      </Card>

      <Card>
        <SectionHeading
          title="Inbox visibility"
          description="Who on your team can see a customer conversation. Your workspace has one WhatsApp number either way, so the customer always sees a single chat with your business — this only decides who inside Sandesh can open it."
        />

        <div className="flex items-start justify-between gap-4">
          <div className="min-w-0">
            <p className="font-semibold text-ink">{isPrivate ? "Private — each member sees only their own" : "Shared — the whole team sees every conversation"}</p>
            <p className="mt-1 text-sm leading-relaxed text-ink-secondary">
              {isPrivate
                ? "New conversations are handed to whoever is carrying the fewest, and stay with them until they hand one over. You, as the owner, still see everything."
                : "Anyone can pick up any conversation, see who else is on it, and triage what nobody has claimed yet."}
            </p>
          </div>
          {isOwner && (
            <Switch
              checked={isPrivate}
              onChange={(next) => (next ? setConfirmPrivate(true) : setVisibility("shared"))}
              label="Private inbox"
            />
          )}
        </div>

        {isPrivate && (
          <p className="mt-4 rounded-2xl bg-warning-soft px-4 py-3 text-xs leading-relaxed text-warning">
            Shared triage is off: members can&apos;t see unclaimed conversations, can&apos;t tell when a teammate is already replying, and can&apos;t cover for someone who is away. Only you see the full inbox.
          </p>
        )}

        {!isOwner && <p className="mt-4 text-xs text-ink-muted">Only the workspace owner can change this.</p>}
      </Card>

      <ConfirmDialog
        open={confirmPrivate}
        onClose={() => setConfirmPrivate(false)}
        onConfirm={() => setVisibility("private")}
        title="Give each member their own inbox?"
        variant="primary"
        confirmLabel="Switch to private"
        loading={switchingVisibility}
        message={
          <>
            <p>Every member will immediately lose sight of conversations that aren&apos;t assigned to them, and any conversation nobody owns will be handed to a member now.</p>
            <p className="mt-3">This turns off the shared-inbox habits your team may rely on — unclaimed-work triage, seeing who else is replying, and covering for someone who is away. You keep the full view. You can switch back at any time.</p>
          </>
        }
      />
    </div>
  );
}

/* ─── WhatsApp connection ───────────────────────────────────────────────── */

const SOURCE_LABEL: Record<Settings["connection_source"], string> = {
  workspace: "This workspace",
  environment: "Server environment",
  none: "Not connected",
};

const STATE_LABEL: Record<ConnectionState, string> = {
  not_connected: "Not connected",
  connecting: "Connecting…",
  connected: "Connected",
  connection_lost: "Connection lost",
  disconnected: "Disconnected",
};

const STATE_BADGE: Record<ConnectionState, "success" | "warning" | "danger" | "default"> = {
  not_connected: "default",
  connecting: "warning",
  connected: "success",
  connection_lost: "danger",
  disconnected: "danger",
};

function WhatsappSection({ settings, onSaved }: { settings: Settings; onSaved: (s: Settings) => void }) {
  const toast = useToast();

  const [phoneNumberId, setPhoneNumberId] = useState(settings.phone_number_id);
  const [wabaId, setWabaId] = useState(settings.waba_id);
  const [token, setToken] = useState("");
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState<string | null>(null);

  const [togglingDemo, setTogglingDemo] = useState(false);
  const [testing, setTesting] = useState(false);
  const [result, setResult] = useState<ConnectionResult | null>(null);

  const fromEnv = settings.connection_source === "environment";
  const dirty = phoneNumberId.trim() !== settings.phone_number_id || wabaId.trim() !== settings.waba_id || token.length > 0;

  function syncLocal(s: Settings) {
    onSaved(s);
    setPhoneNumberId(s.phone_number_id);
    setWabaId(s.waba_id);
    setToken("");
  }

  async function saveConnection() {
    setSaveError(null);
    setSaving(true);
    try {
      const body: Record<string, string> = {};
      if (phoneNumberId.trim() !== settings.phone_number_id) body.phone_number_id = phoneNumberId.trim();
      if (wabaId.trim() !== settings.waba_id) body.waba_id = wabaId.trim();
      if (token) body.access_token = token;
      const updated = await api<Settings>("/v1/settings", { method: "PATCH", body: JSON.stringify(body) });
      syncLocal(updated);
      toast.show("success", "Connection settings saved.");
    } catch (e) {
      setSaveError(e instanceof Error ? e.message : "Couldn't save the connection.");
    } finally {
      setSaving(false);
    }
  }

  async function removeToken() {
    setSaveError(null);
    setSaving(true);
    try {
      const updated = await api<Settings>("/v1/settings", { method: "PATCH", body: JSON.stringify({ access_token: "" }) });
      syncLocal(updated);
      toast.show("success", "Stored token removed.");
    } catch (e) {
      setSaveError(e instanceof Error ? e.message : "Couldn't remove the token.");
    } finally {
      setSaving(false);
    }
  }

  async function toggleDemo(next: boolean) {
    if (togglingDemo) return;
    setTogglingDemo(true);
    try {
      const updated = await api<Settings>("/v1/settings", { method: "PATCH", body: JSON.stringify({ force_mock: next }) });
      onSaved(updated);
      toast.show("success", next ? "Demo mode on — sends are simulated." : "Demo mode off.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't change demo mode.");
    } finally {
      setTogglingDemo(false);
    }
  }

  async function testConnection() {
    setTesting(true);
    setResult(null);
    try {
      const r = await api<ConnectionResult>("/v1/connection/verify", { method: "POST" });
      setResult(r);
      if (r.ok) {
        // A successful verify persists business_phone_number, token_verified_at and
        // quality_rating server-side — refetch so the panel reflects it.
        const fresh = await api<Settings>("/v1/settings");
        syncLocal(fresh);
      }
    } catch (e) {
      setResult({ ok: false, detail: e instanceof Error ? e.message : "Test failed." });
    } finally {
      setTesting(false);
    }
  }

  return (
    <div className="space-y-6">
      <Card>
        <div className="mb-5 flex items-start justify-between gap-4">
          <SectionHeading title="Connection" description="Your link to the WhatsApp Business Platform. Your business stays the owner of the WhatsApp Business Account, and Meta bills you directly." />
          <div className="flex shrink-0 flex-wrap items-center justify-end gap-2">
            <Badge variant={STATE_BADGE[settings.connection_state]}>{STATE_LABEL[settings.connection_state]}</Badge>
            {settings.mode === "live" ? <Badge variant="accent">● Live</Badge> : <Badge variant="default">● Demo mode</Badge>}
          </div>
        </div>

        {settings.connection_state === "connection_lost" && (
          <p role="alert" className="mb-4 rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
            {settings.connection_error ?? "Meta is no longer accepting this connection."} Reconnect to keep sending —
            your contacts, conversations and templates are untouched.
          </p>
        )}

        {settings.connection_state === "connected" ? (
          <>
            <ConnectionCard connection={settings} />
            <div className="mt-5 border-t border-line pt-4">
              <ConnectWhatsappButton
                connection={settings}
                variant="secondary"
                label="Reconnect WhatsApp"
                onConnected={(c) => syncLocal({ ...settings, ...c })}
              />
            </div>
          </>
        ) : (
          <ConnectWhatsappButton connection={settings} onConnected={(c) => syncLocal({ ...settings, ...c })} />
        )}

        <dl className="mt-6 border-t border-line pt-2">
          <KeyValue label="Business number">
            {settings.business_phone_number ? (
              <>
                <span className="tabular">{settings.business_phone_number}</span>
                {settings.token_verified_at && (
                  <span className="block text-xs font-normal text-ink-muted">Verified {formatDate(settings.token_verified_at)}</span>
                )}
              </>
            ) : (
              "—"
            )}
          </KeyValue>
          <KeyValue label="Credentials source">{SOURCE_LABEL[settings.connection_source]}</KeyValue>
        </dl>

        <div className="mt-5 border-t border-line pt-4">
          <Button onClick={testConnection} loading={testing}>
            Test connection
          </Button>
          {result && (
            <div
              className={`mt-3 rounded-2xl px-4 py-3 text-sm ${result.ok ? "bg-success-soft text-success" : "bg-danger-soft text-danger"}`}
              role={result.ok ? "status" : "alert"}
            >
              {result.ok ? (
                <>
                  {result.name && result.phone ? `Connected — ${result.name} (${result.phone})` : "Connected"}
                  {result.quality_rating ? `, quality ${result.quality_rating}` : ""}
                </>
              ) : (
                <>
                  {result.detail ?? "Connection test failed."}
                  {result.token_expired && (
                    <span className="mt-1 block text-xs">Reconnect above, or paste a fresh token under Advanced.</span>
                  )}
                </>
              )}
            </div>
          )}
        </div>
      </Card>

      {/* Manual credentials. Still the ONLY path that works before Meta grants
          Advanced Access (docs/TECH_PROVIDER.md), and the one docs/GO_LIVE.md
          documents for connecting your own number — demoted, never removed. */}
      <Card>
        <details open={settings.connection_source === "workspace" || settings.connection_source === "environment"}>
          <summary className="cursor-pointer list-none text-sm font-semibold text-ink marker:content-none">
            Advanced — paste credentials by hand
            <span className="mt-1 block text-xs font-normal leading-relaxed text-ink-secondary">
              For connecting your own Meta app or test number. The access token is write-only and never shown again.
            </span>
          </summary>

          <div className="mt-5 grid gap-4 sm:grid-cols-2">
            <Field label="Phone number ID" hint={fromEnv ? "Currently resolved from the server environment — saving a value here overrides it for this workspace." : undefined}>
              <TextInput
                value={phoneNumberId}
                onChange={(e) => setPhoneNumberId(e.target.value)}
                className="font-mono"
                autoComplete="off"
                spellCheck={false}
              />
            </Field>
            <Field label="WABA ID" hint={fromEnv ? "Currently resolved from the server environment — saving a value here overrides it for this workspace." : undefined}>
              <TextInput value={wabaId} onChange={(e) => setWabaId(e.target.value)} className="font-mono" autoComplete="off" spellCheck={false} />
            </Field>
          </div>

          <div className="mt-4">
            <Field label="Access token" hint="Never displayed once saved. Paste a new one to replace it.">
              <TextInput
                type="password"
                value={token}
                onChange={(e) => setToken(e.target.value)}
                placeholder="Paste a new access token"
                autoComplete="new-password"
                spellCheck={false}
              />
            </Field>
            <div className="mt-2 flex flex-wrap items-center gap-2">
              {settings.has_token ? <Badge variant="success">Token stored</Badge> : <Badge variant="default">No token set</Badge>}
              {fromEnv && <span className="text-xs text-ink-muted">Configured from server environment.</span>}
              {settings.has_token && settings.connection_source === "workspace" && (
                <button
                  onClick={removeToken}
                  disabled={saving}
                  className="readout min-h-[36px] rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger disabled:opacity-50"
                >
                  Remove token
                </button>
              )}
            </div>
          </div>

          {saveError && (
            <p role="alert" className="mt-4 rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
              {saveError}
            </p>
          )}

          <div className="mt-4 flex items-center gap-3">
            <Button variant="primary" onClick={saveConnection} loading={saving} disabled={!dirty}>
              Save connection
            </Button>
            {!dirty && <span className="text-xs text-ink-muted">No changes to save.</span>}
          </div>
        </details>
      </Card>

      <Card>
        <div className="flex flex-wrap items-start justify-between gap-4">
          <div className="min-w-0 flex-1">
            <SectionHeading
              title="Demo mode"
              description="Simulates every send, delivery receipt and reply locally through the same code paths as live sending — nothing reaches real phones. Switch it off once your real credentials are in place."
            />
          </div>
          <Switch checked={settings.force_mock} onChange={toggleDemo} label="Demo mode" disabled={settings.simulated} />
        </div>
        {settings.simulated ? (
          // The stored token is fabricated: leaving demo mode would point every
          // send at the real Graph API with credentials Meta has never seen.
          <p className="-mt-2 text-xs text-ink-muted">
            This is a demo connection, so demo mode is locked on. Connect a real WhatsApp Business Account above to go live.
          </p>
        ) : (
          settings.force_mock &&
          settings.connection_source !== "none" && (
            <p className="-mt-2 text-xs text-ink-muted">Credentials detected — turning demo mode off will send through the WhatsApp Business Platform.</p>
          )
        )}
      </Card>

      {settings.mode === "mock" && (
        <Card>
          <SectionHeading
            title="Go live in five steps"
            description="Demo mode simulates every send, receipt and reply through the same code paths — you go live automatically once credentials are saved, verified and demo mode is off."
          />
          <ol className="list-none space-y-4">
            {GO_LIVE_STEPS.map((step, i) => (
              <li key={i} className="flex gap-3.5">
                <span
                  aria-hidden
                  className="readout mt-0.5 flex size-6 shrink-0 items-center justify-center rounded-full bg-accent-soft text-accent-strong"
                >
                  {i + 1}
                </span>
                <p className="text-sm leading-relaxed text-ink-secondary">{step}</p>
              </li>
            ))}
          </ol>
        </Card>
      )}
    </div>
  );
}

const GO_LIVE_STEPS: React.ReactNode[] = [
  <>
    Connect from the <span className="font-medium text-ink">Connection</span> panel above and complete Meta&apos;s sign-up: pick your
    Business Portfolio, pick or create a WhatsApp Business Account, and add the number you&apos;ll message from.
  </>,
  <>
    Grant every permission Meta asks for. Sandesh needs all of them to send, receive and manage your templates — skipping one
    fails the connection.
  </>,
  <>
    Add a payment method in <span className="font-medium text-ink">WhatsApp Manager</span>. Meta bills you directly for
    conversations; Sandesh never sits in the middle of that.
  </>,
  <>Sync your approved templates from Meta on the Templates page, or submit new ones for review.</>,
  <>Send a small test campaign to opted-in contacts and watch the delivery receipts flow in.</>,
];

/* ─── Numbers (WhatsApp lines) ──────────────────────────────────────────── */

// PURPOSE_LABEL / PURPOSE_BADGE live with the line rows in connection-card.tsx,
// so this list and the connection card describe a line's purpose identically.
const PURPOSE_EXPLAINER: Record<PhoneNumberPurpose, string> = {
  shared: "A team inbox — anyone on the team can pick up conversations on this line.",
  personal: "Every conversation on this line auto-assigns to that member, like a direct line.",
  campaign: "Marketing sends leave from this line, so your conversational lines keep their quality rating. Severe or repeated violations can still affect the whole WhatsApp Business Account.",
};

/**
 * Removing a line means one of two different things, and the customer has to be
 * told which BEFORE they confirm:
 *
 *   retire — the line ever sent, ever received, or is already retired. It is
 *            deregistered and stops sending, but the row, its conversations and
 *            every message on it stay exactly where they are.
 *   delete — a typo row that was never registered and never carried a thread.
 *            Nothing is lost.
 *
 * Mirrors V1::PhoneNumbersController#retirable? off the fields the row already
 * holds (`thread_count` stands in for the server's conversations/messages
 * check), so the dialog can't promise a delete the API will turn into a retire.
 */
function retiresOnRemove(line: PhoneNumber): boolean {
  return line.registered || line.deactivated_at !== null || line.thread_count > 0;
}

function NumbersSection({ role, simulated, live }: { role: Account["role"]; simulated: boolean; live: boolean }) {
  const toast = useToast();
  const isOwner = role === "owner";

  const [data, setData] = useState<PhoneNumbersResponse | null>(null);
  const [members, setMembers] = useState<TeamMember[]>([]);
  const [error, setError] = useState<string | null>(null);

  const [modal, setModal] = useState<{ mode: "add" } | { mode: "edit"; line: PhoneNumber } | null>(null);
  const [verify, setVerify] = useState<PhoneNumber | null>(null);
  const [profile, setProfile] = useState<PhoneNumber | null>(null);
  const [remove, setRemove] = useState<PhoneNumber | null>(null);
  const [removing, setRemoving] = useState(false);

  const [syncing, setSyncing] = useState(false);
  const [syncNote, setSyncNote] = useState<{ ok: boolean; text: string; skipped: string[] } | null>(null);

  const load = useCallback(() => {
    setError(null);
    Promise.all([api<PhoneNumbersResponse>("/v1/phone_numbers"), api<TeamMember[]>("/v1/team")])
      .then(([d, m]) => {
        setData(d);
        setMembers(m);
      })
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load your numbers."));
  }, []);
  useEffect(load, [load]);

  async function confirmRemove() {
    if (!remove) return;
    const retire = retiresOnRemove(remove);
    setRemoving(true);
    try {
      await api(`/v1/phone_numbers/${remove.id}`, { method: "DELETE" });
      toast.show(
        "success",
        retire ? `${remove.label} retired. Its conversations and messages are still here.` : `${remove.label} removed.`,
      );
      setRemove(null);
      load();
    } catch (e) {
      // The API refuses to drop the default line, and reports Meta's own words
      // when deregistration fails — show whichever it said, verbatim.
      toast.show("error", e instanceof Error ? e.message : "Couldn't remove the number.");
      setRemove(null);
      // A failed deregistration still retires the line locally, so the list on
      // screen is now stale about the very row they just acted on. Refetch.
      load();
    } finally {
      setRemoving(false);
    }
  }

  async function sync() {
    setSyncing(true);
    setSyncNote(null);
    try {
      const r = await api<{ synced: number; skipped: string[] }>("/v1/phone_numbers/sync", { method: "POST" });
      setSyncNote({
        ok: true,
        text:
          r.synced === 0
            ? "Already up to date — no new numbers on your WhatsApp Business Account."
            : `Synced ${r.synced} ${r.synced === 1 ? "number" : "numbers"} from your WhatsApp Business Account.`,
        skipped: r.skipped,
      });
      load();
    } catch (e) {
      setSyncNote({ ok: false, text: e instanceof Error ? e.message : "Couldn't sync numbers.", skipped: [] });
    } finally {
      setSyncing(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!data) {
    return (
      <Card>
        <Skeleton className="h-6 w-40" />
        <div className="mt-4 space-y-2" role="status" aria-label="Loading numbers">
          {[0, 1].map((i) => (
            <Skeleton key={i} className="h-16 w-full" />
          ))}
        </div>
      </Card>
    );
  }

  const lines = data.phone_numbers;
  const single = lines.length <= 1;

  return (
    <div className="space-y-6">
      <Card>
        <div className="mb-5 flex flex-wrap items-start justify-between gap-4">
          <SectionHeading
            title="Numbers"
            description={
              single
                ? "The WhatsApp number your customers message. Add a second line to split team, personal and campaign traffic."
                : "The WhatsApp lines this workspace runs on. Each conversation lives on exactly one line; campaigns leave from the campaign line if you set one."
            }
          />
          {isOwner && (
            <div className="flex shrink-0 items-center gap-2">
              <Button variant="secondary" onClick={sync} loading={syncing}>
                Sync from Meta
              </Button>
              <Button variant="primary" onClick={() => setModal({ mode: "add" })}>
                Add number
              </Button>
            </div>
          )}
        </div>

        {syncNote && (
          <div
            role={syncNote.ok ? "status" : "alert"}
            className={`mb-4 rounded-2xl px-4 py-3 text-sm ${syncNote.ok ? "bg-success-soft text-success" : "bg-danger-soft text-danger"}`}
          >
            {syncNote.text}
            {syncNote.skipped.length > 0 && (
              <ul className="mt-1 list-disc pl-5 text-xs">
                {syncNote.skipped.map((s, i) => (
                  <li key={i}>{s}</li>
                ))}
              </ul>
            )}
          </div>
        )}

        {lines.length === 0 ? (
          <EmptyState
            title="No numbers connected"
            description="Connect the WhatsApp number your customers message — or pull the ones already registered to your WhatsApp Business Account."
            action={
              isOwner ? (
                <Button variant="primary" onClick={() => setModal({ mode: "add" })}>
                  Add number
                </Button>
              ) : undefined
            }
          />
        ) : (
          <ul className="divide-y divide-line">
            {lines.map((n) => (
              <LineRow
                key={n.id}
                line={n}
                isOwner={isOwner}
                onEdit={() => setModal({ mode: "edit", line: n })}
                onVerify={() => setVerify(n)}
                onProfile={() => setProfile(n)}
                onRemove={() => setRemove(n)}
              />
            ))}
          </ul>
        )}

        <p className="mt-5 border-t border-line pt-4 text-xs leading-relaxed text-ink-muted">
          A WhatsApp Business Account starts with 2 registered numbers and can hold up to 20 once the business is verified.
        </p>
        {!isOwner && <p className="mt-1 text-xs text-ink-muted">Only the workspace owner can add or change numbers.</p>}
      </Card>

      {!single && (
        <Card>
          <SectionHeading title="What each purpose means" description="A line's purpose decides how conversations on it are routed and what sends from it." />
          <dl className="space-y-3">
            {(Object.keys(PURPOSE_EXPLAINER) as PhoneNumberPurpose[]).map((p) => (
              <div key={p} className="flex flex-wrap items-baseline gap-x-3 gap-y-1">
                <dt className="shrink-0">
                  <Badge variant={PURPOSE_BADGE[p]}>{PURPOSE_LABEL[p]}</Badge>
                </dt>
                <dd className="min-w-0 flex-1 text-sm leading-relaxed text-ink-secondary">{PURPOSE_EXPLAINER[p]}</dd>
              </div>
            ))}
          </dl>
        </Card>
      )}

      <LineModal
        key={modal ? (modal.mode === "edit" ? `edit-${modal.line.id}` : "add") : "closed"}
        open={!!modal}
        editing={modal?.mode === "edit" ? modal.line : null}
        members={members}
        onClose={() => setModal(null)}
        onSaved={() => {
          setModal(null);
          load();
        }}
      />

      {/* Keyed per line so reopening a different row starts its own flow, and so
          a background refetch (which this modal itself triggers) never remounts
          the flow out from under a half-typed code. */}
      {verify && (
        <VerifyNumberModal
          key={`verify-${verify.id}`}
          open
          line={verify}
          simulatedConnection={simulated}
          onClose={() => setVerify(null)}
          onLineChanged={load}
        />
      )}

      {/* Keyed per line so opening a different row refetches that line's profile
          from Meta rather than reusing the one already on screen. Nothing here
          changes the row itself, so it doesn't refetch the list on close. */}
      {profile && (
        <LineProfileModal key={`profile-${profile.id}`} open line={profile} live={live} onClose={() => setProfile(null)} />
      )}

      {/* Two outcomes wear one button, so the dialog names the one that will
          actually happen — decided from the same facts the API decides on. */}
      <ConfirmDialog
        open={!!remove}
        onClose={() => setRemove(null)}
        onConfirm={confirmRemove}
        loading={removing}
        title={remove && retiresOnRemove(remove) ? "Retire number?" : "Remove number?"}
        confirmLabel={remove && retiresOnRemove(remove) ? "Retire" : "Remove"}
        message={
          remove && retiresOnRemove(remove) ? (
            <>
              <span className="font-semibold text-ink">{remove.label}</span> will stop sending and receiving messages.
              Its conversations and every message on it stay exactly where they are — nothing is deleted, and the line
              keeps showing in this list as retired. The number itself stays registered to your WhatsApp Business
              Account.
            </>
          ) : (
            <>
              <span className="font-semibold text-ink">{remove?.label}</span> will be removed from this workspace. This
              line never sent or received anything, so nothing is lost. The number stays on your WhatsApp Business
              Account — you can add it back later.
            </>
          )
        }
      />
    </div>
  );
}

function LineRow({
  line,
  isOwner,
  onEdit,
  onVerify,
  onProfile,
  onRemove,
}: {
  line: PhoneNumber;
  isOwner: boolean;
  onEdit: () => void;
  onVerify: () => void;
  onProfile: () => void;
  onRemove: () => void;
}) {
  const retired = line.deactivated_at !== null;
  // Ownership and sendability are separate facts: Meta can have confirmed who
  // owns the number while the line still isn't attached and sends nothing.
  const unverified = !!line.code_verification_status && line.code_verification_status !== "VERIFIED";
  // What the verification flow actually fixes: either half missing means the
  // line isn't finished. Same test the API's two endpoints exist for.
  const needsVerification = !retired && (!line.registered || line.code_verification_status !== "VERIFIED");
  // Same branch the dialog and the API use, so the button never promises the
  // wrong outcome.
  const removeLabel = retiresOnRemove(line) ? "Retire" : "Remove";

  return (
    <li className={`py-3.5 ${retired ? "opacity-60" : ""}`}>
      <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
        <div className="min-w-0 flex-1 basis-52">
          <p className="flex flex-wrap items-center gap-2 font-semibold text-ink">
            <span className="truncate">{line.label}</span>
            {line.default_line && <Badge>Default</Badge>}
          </p>
          <p className="tabular mt-0.5 font-mono text-xs text-ink-muted">
            {line.display_phone_number || (line.meta_phone_number_id ? `ID ${line.meta_phone_number_id}` : "No number on record")}
          </p>
        </div>

        {/* Same words and variants as the connection card's line rows, from the
            same shared maps — the two lists sit a screen apart and must never
            describe one line differently. */}
        <div className="flex min-w-0 flex-wrap items-center gap-2">
          <Badge variant={PURPOSE_BADGE[line.purpose]}>{PURPOSE_LABEL[line.purpose]}</Badge>
          {retired && <Badge variant="default">Retired</Badge>}
          {/* The one signal this list existed without: a line can be named,
              rated and assigned and still send nothing at all. */}
          {!retired && !line.registered && <Badge variant="warning">Can&apos;t send yet</Badge>}
          {!retired && unverified && <Badge variant="warning">Number not verified yet</Badge>}
          {line.meta_status && line.meta_status !== "CONNECTED" && <Badge variant="default">{line.meta_status}</Badge>}
          {/* A retired line's last rating describes a line that no longer
              sends — a GREEN pill on it would read as healthy. */}
          {!retired && line.quality_rating && (
            <Badge variant={QUALITY_BADGE[line.quality_rating] ?? "default"}>● {line.quality_rating}</Badge>
          )}
          {line.purpose === "personal" && (
            <span className="max-w-40 truncate text-sm text-ink-secondary">{line.assigned_user ? line.assigned_user.name : "Unassigned"}</span>
          )}
          <span className="tabular font-mono text-xs text-ink-muted">
            {line.thread_count} {line.thread_count === 1 ? "thread" : "threads"}
          </span>
        </div>

        {isOwner && (
          <div className="ml-auto flex shrink-0 flex-wrap items-center justify-end gap-1">
            <button
              onClick={onEdit}
              className="readout min-h-[44px] rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-ink"
              aria-label={`Edit ${line.label}`}
            >
              Edit
            </button>
            {/* Named in full: "Profile" alone would read as the signed-in user's
                profile, or as the auto-reply notes under Automation. Hidden for
                a line Meta has no ID for and for a retired line — the server has
                nothing to show for either. */}
            {lineCanHaveProfile(line) && (
              <button
                onClick={onProfile}
                className="readout min-h-[44px] rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-ink"
                aria-label={`Edit the WhatsApp profile customers see on ${line.label}`}
              >
                WhatsApp profile
              </button>
            )}
            {/* Nothing left to do to a retired line, and the default line
                mirrors the workspace connection — the API refuses both. */}
            {!line.default_line && !retired && (
              <button
                onClick={onRemove}
                className="readout min-h-[44px] rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger"
                aria-label={`${removeLabel} ${line.label}`}
              >
                {removeLabel}
              </button>
            )}
          </div>
        )}
      </div>

      {/* Explanations only when something is wrong — the row is dense enough. */}
      {retired && (
        <p className="mt-1.5 max-w-prose text-xs leading-relaxed text-ink-secondary">
          Retired — it no longer sends or receives. Its conversations and messages stay exactly where they are.
        </p>
      )}

      {/* One remedy, in one place: the fix sits with the explanation of what's
          wrong rather than as a third verb in the row's action cluster, where it
          would read as routine maintenance instead of the thing standing between
          this line and its first message. */}
      {needsVerification && (
        <div className="mt-2 flex flex-wrap items-center justify-between gap-x-4 gap-y-2 rounded-2xl bg-warning-soft px-4 py-3">
          <p className="max-w-prose flex-1 basis-64 text-xs leading-relaxed text-warning">
            {!line.registered
              ? "This number is on your account but isn't registered on the WhatsApp Business Platform yet, so nothing will send from it. Verify the number to register it and start sending."
              : "Meta hasn't confirmed ownership of this number yet. Verify it to keep this line in good standing."}
          </p>
          {isOwner && (
            <Button variant="primary" onClick={onVerify} aria-label={`Verify ${line.label}`}>
              Verify number
            </Button>
          )}
        </div>
      )}
    </li>
  );
}

function LineModal({
  open,
  editing,
  members,
  onClose,
  onSaved,
}: {
  open: boolean;
  editing: PhoneNumber | null;
  members: TeamMember[];
  onClose: () => void;
  onSaved: () => void;
}) {
  const toast = useToast();
  const [metaId, setMetaId] = useState(editing?.meta_phone_number_id ?? "");
  const [displayPhone, setDisplayPhone] = useState(editing?.display_phone_number ?? "");
  const [displayName, setDisplayName] = useState(editing?.display_name ?? "");
  const [purpose, setPurpose] = useState<PhoneNumberPurpose>(editing?.purpose ?? "shared");
  const [assigneeId, setAssigneeId] = useState(editing?.assigned_user ? String(editing.assigned_user.id) : "");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    if (!editing && !metaId.trim()) return setError("Enter the phone number ID from Meta.");
    if (purpose === "personal" && !assigneeId) return setError("A personal line needs a team member to receive its conversations.");
    setSubmitting(true);
    try {
      const body: Record<string, unknown> = {
        display_phone_number: displayPhone.trim(),
        display_name: displayName.trim(),
        purpose,
        assigned_user_id: purpose === "personal" ? Number(assigneeId) : null,
      };
      if (!editing) body.meta_phone_number_id = metaId.trim();
      await api<PhoneNumber>(editing ? `/v1/phone_numbers/${editing.id}` : "/v1/phone_numbers", {
        method: editing ? "PATCH" : "POST",
        body: JSON.stringify(body),
      });
      toast.show("success", editing ? "Line updated." : "Number added.");
      onSaved();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Couldn't save the number.");
      setSubmitting(false);
    }
  }

  return (
    <Modal
      open={open}
      onClose={onClose}
      title={editing ? `Edit ${editing.label}` : "Add a number"}
      description={
        editing
          ? "Change what this line is for and how it appears to your team."
          : "Connect a number that's already registered to your WhatsApp Business Account — Sandesh links to it, it doesn't provision new numbers."
      }
    >
      <form onSubmit={submit} className="space-y-4">
        {!editing && (
          <Field label="Phone number ID" hint="From Meta's WhatsApp Manager — the ID of a number already registered to your account. Or use Sync from Meta to pull them all.">
            <TextInput
              value={metaId}
              onChange={(e) => setMetaId(e.target.value)}
              className="font-mono"
              autoComplete="off"
              spellCheck={false}
              autoFocus
            />
          </Field>
        )}
        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Display number" hint="Optional — shown to your team, e.g. +61 480 123 456.">
            <TextInput value={displayPhone} onChange={(e) => setDisplayPhone(e.target.value)} className="font-mono" autoComplete="off" spellCheck={false} />
          </Field>
          <Field label="Display name" hint="Optional — a friendly label like “Support” or “Sales”.">
            <TextInput value={displayName} onChange={(e) => setDisplayName(e.target.value)} autoComplete="off" />
          </Field>
        </div>
        <Field label="Purpose" hint={PURPOSE_EXPLAINER[purpose]}>
          <Select value={purpose} onChange={(e) => setPurpose(e.target.value as PhoneNumberPurpose)}>
            <option value="shared">Shared — team inbox</option>
            <option value="personal">Personal — one member&apos;s line</option>
            <option value="campaign">Campaign — marketing sends</option>
          </Select>
        </Field>
        {purpose === "personal" && (
          <Field label="Assigned to" hint="Every conversation on this line lands with them.">
            <Select value={assigneeId} onChange={(e) => setAssigneeId(e.target.value)}>
              <option value="">Choose a team member…</option>
              {members.map((m) => (
                <option key={m.id} value={m.id}>
                  {m.name}
                </option>
              ))}
            </Select>
          </Field>
        )}
        {error && (
          <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
            {error}
          </p>
        )}
        <div className="flex justify-end gap-2 pt-2">
          <Button type="button" variant="ghost" onClick={onClose}>
            Cancel
          </Button>
          <Button type="submit" variant="primary" loading={submitting}>
            {editing ? "Save line" : "Add number"}
          </Button>
        </div>
      </form>
    </Modal>
  );
}

/* ─── Automation (auto-reply) ───────────────────────────────────────────── */

function AutomationSection({ settings, onSaved }: { settings: Settings; onSaved: (s: Settings) => void }) {
  const toast = useToast();
  const [enabled, setEnabled] = useState(settings.auto_reply_enabled);
  const [profile, setProfile] = useState(settings.business_profile);
  const [rules, setRules] = useState<AutoReplyRule[]>(settings.auto_reply_rules);
  const [saving, setSaving] = useState(false);

  async function save() {
    setSaving(true);
    try {
      const updated = await api<Settings>("/v1/settings", {
        method: "PATCH",
        body: JSON.stringify({ auto_reply_enabled: enabled, business_profile: profile, auto_reply_rules: rules }),
      });
      onSaved(updated);
      setRules(updated.auto_reply_rules);
      toast.show("success", "Auto-reply settings saved.");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Save failed.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <Card>
      <div className="mb-5 flex flex-wrap items-start justify-between gap-4">
        <SectionHeading
          title="Auto-reply"
          description="Answers incoming customer messages automatically — in their own language. Keyword rules reply first; the AI handles the rest from your business profile and hands anything it can't answer to you. Replies inside the 24-hour window are free."
        />
        <div className="flex shrink-0 items-center gap-3">
          {settings.ai_configured ? <Badge variant="success">AI connected</Badge> : <Badge variant="default">Rules only</Badge>}
          <Switch checked={enabled} onChange={setEnabled} label="Enable auto-reply" />
        </div>
      </div>

      <div className="grid gap-6 lg:grid-cols-2">
        <Field
          label="Business profile — what the bot knows"
          hint="Products, prices, delivery, opening hours, policies. The bot answers ONLY from this — it never invents details."
        >
          <TextArea
            value={profile}
            onChange={(e) => setProfile(e.target.value)}
            placeholder={"We sell handmade pashmina shawls.\nPrices: small $49, large $79.\nFree delivery in Sydney metro, 2-3 days.\nOpen Mon-Sat 9-6."}
            className="min-h-[180px]"
          />
        </Field>

        <div>
          <p className="mb-1.5 text-sm font-semibold text-ink">Keyword rules</p>
          <p className="mb-3 text-xs leading-relaxed text-ink-muted">Answered instantly, before the AI — perfect for prices, hours and links.</p>
          <div className="space-y-2">
            {rules.length === 0 && (
              <p className="rounded-2xl border border-dashed border-line-strong bg-subtle/60 px-3 py-3 text-xs text-ink-muted">
                No keyword rules yet. Add one for your most-asked question.
              </p>
            )}
            {rules.map((r, i) => (
              <div key={i} className="flex flex-wrap items-center gap-2">
                <TextInput
                  value={r.keywords.join(", ")}
                  onChange={(e) => setRules((rs) => rs.map((x, j) => (j === i ? { ...x, keywords: e.target.value.split(",").map((k) => k.trim()) } : x)))}
                  placeholder="price, cost"
                  aria-label={`Rule ${i + 1} keywords`}
                  className="max-w-[150px]"
                />
                <TextInput
                  value={r.reply}
                  onChange={(e) => setRules((rs) => rs.map((x, j) => (j === i ? { ...x, reply: e.target.value } : x)))}
                  placeholder="Reply text…"
                  aria-label={`Rule ${i + 1} reply`}
                  className="min-w-[140px] flex-1"
                />
                <button
                  onClick={() => setRules((rs) => rs.filter((_, j) => j !== i))}
                  className="readout min-h-[36px] rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger"
                  aria-label={`Remove rule ${i + 1}`}
                >
                  Remove
                </button>
              </div>
            ))}
            <Button variant="ghost" onClick={() => setRules((rs) => [...rs, { keywords: [], reply: "" }])}>
              + Add rule
            </Button>
          </div>
        </div>
      </div>

      <div className="mt-6 border-t border-line pt-4">
        <Button variant="primary" onClick={save} loading={saving}>
          Save auto-reply settings
        </Button>
      </div>
    </Card>
  );
}

/* ─── Team ──────────────────────────────────────────────────────────────── */

function TeamSection({ role }: { role: Account["role"] }) {
  const toast = useToast();
  const isOwner = role === "owner";
  const [members, setMembers] = useState<TeamMember[] | null>(null);
  const [invites, setInvites] = useState<PendingInvite[]>([]);
  const [error, setError] = useState<string | null>(null);

  const [inviteOpen, setInviteOpen] = useState(false);
  const [remove, setRemove] = useState<TeamMember | null>(null);
  const [removing, setRemoving] = useState(false);

  const load = useCallback(() => {
    setError(null);
    const jobs: [Promise<TeamMember[]>, Promise<PendingInvite[]>] = [
      api<TeamMember[]>("/v1/team"),
      isOwner ? api<PendingInvite[]>("/v1/invitations") : Promise.resolve([]),
    ];
    Promise.all(jobs)
      .then(([m, i]) => {
        setMembers(m);
        setInvites(i);
      })
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load your team."));
  }, [isOwner]);
  useEffect(load, [load]);

  async function changeRole(m: TeamMember, nextRole: string) {
    try {
      const updated = await api<TeamMember>(`/v1/team/${m.id}`, { method: "PATCH", body: JSON.stringify({ role: nextRole }) });
      setMembers((ms) => ms?.map((x) => (x.id === updated.id ? updated : x)) ?? null);
      toast.show("success", `${updated.name} is now ${updated.role}.`);
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't change role.");
    }
  }

  async function confirmRemove() {
    if (!remove) return;
    setRemoving(true);
    try {
      await api(`/v1/team/${remove.id}`, { method: "DELETE" });
      setMembers((ms) => ms?.filter((x) => x.id !== remove.id) ?? null);
      toast.show("success", `${remove.name} removed.`);
      setRemove(null);
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't remove member.");
    } finally {
      setRemoving(false);
    }
  }

  return (
    <div className="space-y-6">
      <Card>
        <div className="mb-5 flex flex-wrap items-start justify-between gap-4">
          <SectionHeading title="Team" description="Everyone who can sign into this workspace and act on your customers' behalf." />
          {isOwner ? (
            <Button variant="primary" onClick={() => setInviteOpen(true)}>
              Invite member
            </Button>
          ) : (
            <Button variant="secondary" disabled title="Only the workspace owner can invite people.">
              Invite member
            </Button>
          )}
        </div>

        {error ? (
          <ErrorRetry message={error} onRetry={load} />
        ) : !members ? (
          <div className="space-y-2" role="status" aria-label="Loading team">
            {[0, 1].map((i) => (
              <Skeleton key={i} className="h-16 w-full" />
            ))}
          </div>
        ) : (
          <ul className="divide-y divide-line">
            {members.map((m) => (
              <li key={m.id} className="flex flex-wrap items-center gap-3.5 py-3">
                <Avatar name={m.name} />
                <div className="min-w-0 flex-1">
                  <p className="flex items-center gap-2 font-semibold text-ink">
                    <span className="truncate">{m.name}</span>
                    {m.is_you && <span className="readout rounded-full bg-accent-soft px-1.5 py-0.5 text-accent-strong">You</span>}
                  </p>
                  <p className="truncate text-sm text-ink-muted">{m.email}</p>
                </div>
                <div className="flex shrink-0 items-center gap-2">
                  {isOwner ? (
                    <>
                      <label className="sr-only" htmlFor={`role-${m.id}`}>
                        Role for {m.name}
                      </label>
                      <div className="w-[116px]">
                        <Select id={`role-${m.id}`} value={m.role} onChange={(e) => changeRole(m, e.target.value)}>
                          <option value="member">member</option>
                          <option value="owner">owner</option>
                        </Select>
                      </div>
                      {!m.is_you && (
                        <button
                          onClick={() => setRemove(m)}
                          className="readout min-h-[36px] rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger"
                          aria-label={`Remove ${m.name}`}
                        >
                          Remove
                        </button>
                      )}
                    </>
                  ) : (
                    <Badge variant={m.role === "owner" ? "accent" : "default"}>{m.role}</Badge>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </Card>

      {isOwner && (
        <Card>
          <SectionHeading title="Pending invitations" description="We email the invite link when you create it — resend it or copy the link yourself if it doesn't land. Links expire after 7 days." />
          {invites.length === 0 ? (
            <p className="rounded-2xl border border-dashed border-line-strong bg-subtle/60 px-4 py-6 text-center text-sm text-ink-muted">
              No pending invitations. Use <span className="font-semibold text-ink">Invite member</span> to add someone.
            </p>
          ) : (
            <ul className="divide-y divide-line">
              {invites.map((inv) => (
                <InviteRow
                  key={inv.id}
                  invite={inv}
                  onRevoke={() => setInvites((xs) => xs.filter((x) => x.id !== inv.id))}
                  onResent={(updated) => setInvites((xs) => xs.map((x) => (x.id === updated.id ? updated : x)))}
                />
              ))}
            </ul>
          )}
        </Card>
      )}

      <InviteModal
        open={inviteOpen}
        onClose={() => setInviteOpen(false)}
        onCreated={(inv) => {
          setInvites((xs) => [inv, ...xs]);
          setInviteOpen(false);
        }}
      />

      <ConfirmDialog
        open={!!remove}
        onClose={() => setRemove(null)}
        onConfirm={confirmRemove}
        loading={removing}
        title="Remove member?"
        confirmLabel="Remove"
        message={
          <>
            <span className="font-semibold text-ink">{remove?.name}</span> will lose access to this workspace immediately. You can invite them
            again later.
          </>
        }
      />
    </div>
  );
}

function InviteRow({
  invite,
  onRevoke,
  onResent,
}: {
  invite: PendingInvite;
  onRevoke: () => void;
  onResent: (invite: PendingInvite) => void;
}) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  const [resending, setResending] = useState(false);

  async function resend() {
    setResending(true);
    try {
      const updated = await api<PendingInvite>(`/v1/invitations/${invite.id}/resend`, { method: "POST" });
      toast.show("success", `Invite re-sent to ${invite.email}.`);
      onResent(updated);
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't resend the invite.");
    } finally {
      setResending(false);
    }
  }

  function copyLink() {
    const url = `${window.location.origin}/join/${invite.token}`;
    navigator.clipboard.writeText(url).then(
      () => toast.show("success", "Invite link copied."),
      () => toast.show("error", "Couldn't copy — copy it manually from the address bar."),
    );
  }

  async function revoke() {
    setBusy(true);
    try {
      await api(`/v1/invitations/${invite.id}`, { method: "DELETE" });
      toast.show("success", "Invitation revoked.");
      onRevoke();
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't revoke.");
      setBusy(false);
    }
  }

  return (
    <li className="flex flex-wrap items-center gap-3 py-3">
      <span aria-hidden className="flex size-10 shrink-0 items-center justify-center rounded-full border-2 border-dashed border-line-strong text-ink-muted">
        <svg viewBox="0 0 20 20" className="size-4" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
          <path d="M3 6l7 5 7-5M3 5h14v10H3z" />
        </svg>
      </span>
      <div className="min-w-0 flex-1">
        <p className="truncate font-semibold text-ink">{invite.email}</p>
        <p className="text-xs text-ink-muted">
          <Badge variant={invite.role === "owner" ? "accent" : "default"}>{invite.role}</Badge>{" "}
          <span className="ml-1">
            {invite.last_emailed_at ? `emailed ${formatSince(invite.last_emailed_at)}` : "not emailed yet"} · expires{" "}
            {formatDate(invite.expires_at)}
          </span>
        </p>
      </div>
      <div className="flex shrink-0 items-center gap-2">
        <Button variant="secondary" onClick={resend} loading={resending} disabled={busy}>
          Resend email
        </Button>
        <Button variant="secondary" onClick={copyLink}>
          Copy link
        </Button>
        <button
          onClick={revoke}
          disabled={busy}
          className="readout min-h-[36px] rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger disabled:opacity-50"
        >
          Revoke
        </button>
      </div>
    </li>
  );
}

function InviteModal({ open, onClose, onCreated }: { open: boolean; onClose: () => void; onCreated: (inv: PendingInvite) => void }) {
  const toast = useToast();
  const [email, setEmail] = useState("");
  const [role, setRole] = useState<"member" | "owner">("member");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (open) {
      setEmail("");
      setRole("member");
      setError(null);
    }
  }, [open]);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email.trim())) return setError("Enter a valid email address.");
    setSubmitting(true);
    try {
      const inv = await api<PendingInvite>("/v1/invitations", {
        method: "POST",
        body: JSON.stringify({ email: email.trim(), role }),
      });
      // The invite is valid either way — if the mail never got queued, say so instead of lying.
      if (inv.last_emailed_at) toast.show("success", `Invite emailed to ${inv.email}.`);
      else toast.show("error", "Invite created, but the email couldn't be sent — copy the link to share it.");
      onCreated(inv);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Couldn't create invitation.");
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <Modal open={open} onClose={onClose} title="Invite a teammate" description="We'll email them a link to set their own password and join this workspace.">
      <form onSubmit={submit} className="space-y-4">
        <Field label="Email">
          <TextInput type="email" value={email} onChange={(e) => setEmail(e.target.value)} placeholder="teammate@business.com" autoFocus autoComplete="off" />
        </Field>
        <Field label="Role" hint="Owners can manage the team, billing and the WhatsApp connection. Members can't.">
          <Select value={role} onChange={(e) => setRole(e.target.value as "member" | "owner")}>
            <option value="member">Member</option>
            <option value="owner">Owner</option>
          </Select>
        </Field>
        {error && (
          <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
            {error}
          </p>
        )}
        <div className="flex justify-end gap-2 pt-2">
          <Button type="button" variant="ghost" onClick={onClose}>
            Cancel
          </Button>
          <Button type="submit" variant="primary" loading={submitting} disabled={!email.trim()}>
            Create invite
          </Button>
        </div>
      </form>
    </Modal>
  );
}

/* ─── Danger zone ───────────────────────────────────────────────────────── */

function DangerSection({ role }: { role: Account["role"] }) {
  const router = useRouter();
  const toast = useToast();
  const isOwner = role === "owner";
  const [ws, setWs] = useState<WorkspaceInfo | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [open, setOpen] = useState(false);
  const [confirmText, setConfirmText] = useState("");
  const [deleting, setDeleting] = useState(false);
  const [leaveOpen, setLeaveOpen] = useState(false);
  const [leaving, setLeaving] = useState(false);

  const load = useCallback(() => {
    setError(null);
    api<WorkspaceInfo>("/v1/workspace")
      .then(setWs)
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load workspace."));
  }, []);
  useEffect(load, [load]);

  async function del() {
    if (!ws) return;
    setDeleting(true);
    try {
      await api("/v1/workspace", { method: "DELETE", body: JSON.stringify({ confirm: confirmText }) });
      clearSession();
      router.replace("/login");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't delete workspace.");
      setDeleting(false);
    }
  }

  async function leave() {
    setLeaving(true);
    try {
      await api("/v1/team/leave", { method: "POST" });
      clearSession();
      router.replace("/login");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't leave workspace.");
      setLeaving(false);
      setLeaveOpen(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;

  return (
    <Card className="border-danger/25">
      <SectionHeading title="Danger zone" description="These actions are permanent and cannot be undone. Proceed with care." />

      <div className="space-y-3">
        {/* Leave — available to everyone */}
        <div className="flex flex-wrap items-center justify-between gap-4 rounded-2xl border border-line-strong bg-subtle/60 px-4 py-4">
          <div className="min-w-0">
            <p className="font-semibold text-ink">Leave this workspace</p>
            <p className="mt-0.5 max-w-prose text-sm text-ink-secondary">
              Removes your own access. {isOwner ? "As an owner, you'll need to make someone else an owner first." : "You'll need a new invite to return."}
            </p>
          </div>
          <Button variant="secondary" onClick={() => setLeaveOpen(true)}>
            Leave workspace
          </Button>
        </div>

        {/* Delete — owner only */}
        {isOwner && (
          <div className="flex flex-wrap items-center justify-between gap-4 rounded-2xl border border-danger/25 bg-danger-soft/50 px-4 py-4">
            <div className="min-w-0">
              <p className="font-semibold text-ink">Delete this workspace</p>
              <p className="mt-0.5 max-w-prose text-sm text-ink-secondary">
                Permanently removes {ws ? <span className="font-semibold">{ws.name}</span> : "this workspace"} and everything in it — contacts,
                templates, campaigns, conversations and every teammate&apos;s access.
              </p>
            </div>
            <Button variant="danger" onClick={() => setOpen(true)} disabled={!ws}>
              Delete workspace
            </Button>
          </div>
        )}
      </div>

      <ConfirmDialog
        open={leaveOpen}
        onClose={() => setLeaveOpen(false)}
        onConfirm={leave}
        loading={leaving}
        title="Leave workspace?"
        confirmLabel="Leave"
        message="You'll lose access to this workspace immediately and be signed out. You can rejoin only with a new invite."
      />

      <Modal open={open} onClose={() => setOpen(false)} title="Delete workspace?" description="This can't be undone. All data is removed immediately." size="sm">
        <p className="text-sm text-ink-secondary">
          Type <span className="font-semibold text-ink">{ws?.name}</span> to confirm.
        </p>
        <div className="mt-3">
          <TextInput value={confirmText} onChange={(e) => setConfirmText(e.target.value)} aria-label="Workspace name confirmation" placeholder={ws?.name} />
        </div>
        <div className="mt-6 flex justify-end gap-2">
          <Button variant="ghost" onClick={() => setOpen(false)} disabled={deleting}>
            Cancel
          </Button>
          <Button variant="danger" onClick={del} loading={deleting} disabled={confirmText !== ws?.name}>
            Delete forever
          </Button>
        </div>
      </Modal>
    </Card>
  );
}

/* ─── small building blocks ─────────────────────────────────────────────── */

function Avatar({ name }: { name: string }) {
  const initials = useMemo(
    () =>
      name
        .trim()
        .split(/\s+/)
        .slice(0, 2)
        .map((p) => p[0]?.toUpperCase() ?? "")
        .join("") || "?",
    [name],
  );
  return (
    <span
      aria-hidden
      className="flex size-10 shrink-0 items-center justify-center rounded-full bg-accent-soft font-[family-name:var(--font-display)] text-sm font-bold text-accent-strong"
    >
      {initials}
    </span>
  );
}

function Switch({
  checked,
  onChange,
  label,
  disabled = false,
}: {
  checked: boolean;
  onChange: (v: boolean) => void;
  label: string;
  disabled?: boolean;
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      onClick={() => onChange(!checked)}
      className={`springy relative inline-flex h-7 w-12 shrink-0 items-center rounded-full border-2 disabled:cursor-not-allowed disabled:opacity-50 ${
        checked ? "border-accent bg-accent" : "border-line-strong bg-subtle"
      }`}
    >
      <span className={`inline-block size-5 rounded-full bg-white shadow-candy transition-transform duration-150 ${checked ? "translate-x-5" : "translate-x-0.5"}`} />
    </button>
  );
}
