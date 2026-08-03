"use client";

import { useCallback, useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { api } from "@/lib/api";
import { Badge, Button, Card, ErrorRetry, PageSkeleton, useToast } from "@/components/ui";
import { ConnectWhatsappButton } from "@/components/connect-whatsapp";
import { Connection } from "@/lib/types";

/**
 * The gate between signing up and using Sandesh. A workspace with no WhatsApp
 * connection has no numbers, no templates and nobody to message — every screen
 * behind this would be empty and every action would fail.
 *
 * Skippable on purpose: "explore in demo mode" is a real answer, and pinning
 * force_mock records that choice so nobody is asked twice.
 */
export default function OnboardingPage() {
  const router = useRouter();
  const toast = useToast();
  const [connection, setConnection] = useState<Connection | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [skipping, setSkipping] = useState(false);

  const load = useCallback(() => {
    setError(null);
    api<Connection>("/v1/connection")
      .then((c) => {
        // Already connected (a second tab, a teammate, a browser back button):
        // never make someone sit through a gate they've passed.
        if (!c.needs_onboarding) router.replace("/");
        else setConnection(c);
      })
      .catch((e) => setError(e instanceof Error ? e.message : "Couldn't load your connection."));
  }, [router]);

  useEffect(load, [load]);

  async function exploreInDemoMode() {
    setSkipping(true);
    try {
      await api("/v1/settings", { method: "PATCH", body: JSON.stringify({ force_mock: true }) });
      router.replace("/");
    } catch (e) {
      toast.show("error", e instanceof Error ? e.message : "Couldn't switch to demo mode.");
      setSkipping(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!connection) return <PageSkeleton />;

  return (
    <div className="mx-auto w-full max-w-2xl space-y-6 py-10">
      <div>
        <p className="readout text-accent-strong">Step 1 of 1</p>
        <h1 className="mt-2 font-[family-name:var(--font-display)] text-3xl font-bold tracking-tight text-ink">
          Connect your WhatsApp Business Account
        </h1>
        <p className="mt-2 max-w-prose text-sm leading-relaxed text-ink-secondary">
          Sandesh sends on the official WhatsApp Business Platform. You stay the owner of your WhatsApp Business
          Account and Meta bills you directly — Sandesh only gets permission to send, receive and manage templates on
          your behalf.
        </p>
      </div>

      <Card>
        <ol className="mb-6 space-y-4">
          {STEPS.map((step, i) => (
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

        {connection.connection_error && (
          <p role="alert" className="mb-4 rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
            {connection.connection_error}
          </p>
        )}

        <ConnectWhatsappButton
          connection={connection}
          onConnected={() => {
            toast.show("success", "WhatsApp connected.");
            router.replace("/");
          }}
        />
      </Card>

      <Card>
        <div className="flex flex-wrap items-start justify-between gap-4">
          <div className="min-w-0 flex-1">
            <h2 className="font-[family-name:var(--font-display)] text-lg font-bold text-ink">Not ready yet?</h2>
            <p className="mt-1 max-w-prose text-sm leading-relaxed text-ink-secondary">
              Explore Sandesh in demo mode. Every send, delivery receipt and reply is simulated through the same code
              paths as live sending, so nothing reaches a real phone. You can connect from Settings whenever you like.
            </p>
          </div>
          <Badge variant="default">No Meta account needed</Badge>
        </div>
        <div className="mt-4">
          <Button onClick={exploreInDemoMode} loading={skipping}>
            Explore in demo mode
          </Button>
        </div>
      </Card>
    </div>
  );
}

const STEPS = [
  "Sign in to Facebook and pick the Business Portfolio your business already uses, or create one.",
  "Select an existing WhatsApp Business Account or create a new one — it belongs to you, not to Sandesh.",
  "Add and verify the phone number you'll message from. It can't already be on a personal WhatsApp account.",
  "Grant Sandesh permission to send messages, manage templates and read your numbers.",
  "Add a payment method in WhatsApp Manager — Meta charges you directly for conversations.",
];
