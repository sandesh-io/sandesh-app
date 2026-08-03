"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { api, storeSession } from "@/lib/api";
import { Button, Card, Field, TextInput } from "@/components/ui";

interface AuthResponse {
  token: string;
  user: { name: string; email: string };
}

export default function SignupPage() {
  const router = useRouter();
  const [name, setName] = useState("");
  const [businessName, setBusinessName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setSubmitting(true);
    try {
      const res = await api<AuthResponse>("/v1/auth/signup", {
        method: "POST",
        body: JSON.stringify({ name, business_name: businessName, email, password }),
      });
      storeSession(res.token, res.user);
      // Straight to the gate: a brand-new workspace has no WhatsApp connection,
      // so the dashboard would only bounce them here anyway.
      router.replace("/onboarding");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Signup failed.");
      setSubmitting(false);
    }
  }

  return (
    <div className="animate-fade-in mx-auto mt-16 w-full max-w-sm">
      <div className="mb-8 flex items-center gap-2.5">
        <span aria-hidden className="flex size-9 items-center justify-center rounded-sm bg-accent text-xl font-semibold text-white">स</span>
        <span className="text-2xl font-semibold tracking-tight text-ink">Sandesh</span>
      </div>

      <Card>
        <h1 className="mb-1 text-xl text-ink">Create your workspace</h1>
        <p className="mb-6 text-sm text-ink-muted">One workspace per business — your contacts, templates and campaigns live here.</p>

        <form onSubmit={submit} className="space-y-4" noValidate>
          <Field label="Your name">
            <TextInput value={name} onChange={(e) => setName(e.target.value)} autoComplete="name" required autoFocus />
          </Field>
          <Field label="Business name">
            <TextInput value={businessName} onChange={(e) => setBusinessName(e.target.value)} placeholder="e.g. Sydney Sari House" required />
          </Field>
          <Field label="Email">
            <TextInput type="email" value={email} onChange={(e) => setEmail(e.target.value)} autoComplete="email" required />
          </Field>
          <Field label="Password" hint="At least 8 characters.">
            <TextInput type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="new-password" required minLength={8} />
          </Field>
          {error && <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm text-danger">{error}</p>}
          <Button type="submit" variant="primary" className="w-full" loading={submitting} disabled={!name || !email || password.length < 8}>
            Create workspace
          </Button>
        </form>
      </Card>

      <p className="mt-4 text-center text-sm text-ink-muted">
        Already have an account? <Link href="/login" className="text-accent-strong hover:underline">Sign in</Link>
      </p>
    </div>
  );
}
