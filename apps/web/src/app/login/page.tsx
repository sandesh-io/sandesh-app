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

export default function LoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setSubmitting(true);
    try {
      const res = await api<AuthResponse>("/v1/auth/login", {
        method: "POST",
        body: JSON.stringify({ email, password }),
      });
      storeSession(res.token, res.user);
      router.replace("/");
    } catch (err) {
      setError(err instanceof Error ? err.message : "Sign-in failed.");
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
        <h1 className="mb-1 text-xl text-ink">Sign in</h1>
        <p className="mb-6 text-sm text-ink-muted">WhatsApp marketing, on the official rails.</p>

        <form onSubmit={submit} className="space-y-4" noValidate>
          <Field label="Email">
            <TextInput type="email" value={email} onChange={(e) => setEmail(e.target.value)} autoComplete="email" required autoFocus />
          </Field>
          <Field label="Password">
            <TextInput type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="current-password" required />
          </Field>
          {error && <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm text-danger">{error}</p>}
          <Button type="submit" variant="primary" className="w-full" loading={submitting} disabled={!email || !password}>
            Sign in
          </Button>
        </form>
      </Card>

      <p className="mt-4 text-center text-sm text-ink-muted">
        New here? <Link href="/signup" className="text-accent-strong hover:underline">Create a workspace</Link>
      </p>
    </div>
  );
}
