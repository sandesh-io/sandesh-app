"use client";

import { useCallback, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import Link from "next/link";
import { api, storeSession } from "@/lib/api";
import { useRouteSegment } from "@/lib/route-segment";
import { Badge, Button, Card, Field, Spinner, TextInput } from "@/components/ui";
import { InvitePreview } from "@/lib/types";

interface AcceptResponse {
  token: string;
  user: { name: string; email: string };
}

// Page chrome, shared by the real form and the pass where the token is still
// being read off the URL. An invitee arrives here with no session and no prior
// exposure to the product, so this must never flash an unbranded spinner.
function JoinShell({ children }: { children: React.ReactNode }) {
  return (
    <div className="animate-fade-in mx-auto mt-16 w-full max-w-sm">
      <div className="mb-8 flex items-center gap-2.5">
        <span aria-hidden className="relative flex size-9 items-center justify-center rounded-2xl bg-accent text-lg font-bold text-white shadow-candy">
          स
          <span className="absolute -bottom-1 left-1.5 size-2.5 rotate-45 rounded-[3px] bg-accent" />
        </span>
        <span className="font-[family-name:var(--font-display)] text-2xl font-bold tracking-tight text-ink">Sandesh</span>
      </div>

      <Card>{children}</Card>

      <p className="mt-4 text-center text-sm text-ink-muted">
        Wrong account?{" "}
        <Link href="/login" className="font-semibold text-accent-strong hover:underline">
          Sign in instead
        </Link>
      </p>
    </div>
  );
}

function OpeningInvite() {
  return (
    <div className="flex items-center justify-center gap-2 py-8 text-ink-muted" role="status" aria-label="Loading invite">
      <Spinner /> Opening your invite…
    </div>
  );
}

export function JoinForm() {
  const token = useRouteSegment();
  // The token comes from the URL, not the route params — the static export only
  // ever prerenders /join/_. The inner component is a separate hook scope, so
  // this early return is safe.
  if (token === null) {
    return (
      <JoinShell>
        <OpeningInvite />
      </JoinShell>
    );
  }
  return <JoinFormInner token={token} />;
}

function JoinFormInner({ token }: { token: string }) {
  const router = useRouter();

  const [preview, setPreview] = useState<InvitePreview | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);

  const [name, setName] = useState("");
  const [password, setPassword] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    setLoadError(null);
    api<InvitePreview>(`/v1/invite/${token}`)
      .then(setPreview)
      .catch((e) => setLoadError(e instanceof Error ? e.message : "Couldn't open this invite."));
  }, [token]);
  useEffect(load, [load]);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    if (!name.trim()) return setError("Please enter your name.");
    if (password.length < 8) return setError("Password must be at least 8 characters.");
    setSubmitting(true);
    try {
      const res = await api<AcceptResponse>(`/v1/invite/${token}/accept`, {
        method: "POST",
        body: JSON.stringify({ name: name.trim(), password }),
      });
      storeSession(res.token, res.user);
      router.replace("/");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Couldn't accept the invite.");
      setSubmitting(false);
    }
  }

  return (
    <JoinShell>
      {loadError ? (
          <div className="text-center">
            <h1 className="text-xl text-ink">This invite couldn&apos;t open</h1>
            <p className="mt-1 text-sm text-ink-muted">{loadError}</p>
            <Button variant="secondary" className="mt-5" onClick={load}>
              Try again
            </Button>
          </div>
        ) : !preview ? (
          <OpeningInvite />
        ) : !preview.valid ? (
          <div className="text-center">
            <h1 className="text-xl text-ink">Invite unavailable</h1>
            <p className="mt-1 text-sm text-ink-secondary">{preview.reason}</p>
            <p className="mt-5 text-sm text-ink-muted">
              Already have an account?{" "}
              <Link href="/login" className="font-semibold text-accent-strong hover:underline">
                Sign in
              </Link>
            </p>
          </div>
        ) : (
          <>
            <h1 className="mb-1 text-xl text-ink">Join {preview.workspace_name}</h1>
            <p className="mb-5 text-sm text-ink-secondary">
              {preview.invited_by ? `${preview.invited_by} invited you` : "You've been invited"} to join as{" "}
              <Badge variant={preview.role === "owner" ? "accent" : "default"}>{preview.role}</Badge>. Set a password to get started.
            </p>

            <div className="mb-5 flex items-center gap-2 rounded-2xl bg-subtle px-4 py-2.5 text-sm">
              <span className="text-ink-muted">Signing in as</span>
              <span className="truncate font-semibold text-ink">{preview.email}</span>
            </div>

            <form onSubmit={submit} className="space-y-4" noValidate>
              <Field label="Your name">
                <TextInput value={name} onChange={(e) => setName(e.target.value)} autoComplete="name" required autoFocus />
              </Field>
              <Field label="Password" hint="At least 8 characters.">
                <TextInput type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="new-password" required minLength={8} />
              </Field>
              {error && (
                <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
                  {error}
                </p>
              )}
              <Button type="submit" variant="primary" className="w-full" loading={submitting} disabled={!name.trim() || password.length < 8}>
                Join workspace
              </Button>
            </form>
        </>
      )}
    </JoinShell>
  );
}
