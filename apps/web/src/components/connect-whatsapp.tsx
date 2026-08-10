"use client";

import { useState } from "react";
import { api } from "@/lib/api";
import { Badge, Button } from "@/components/ui";
import { Connection } from "@/lib/types";
import { embeddedSignupConfigured, launchEmbeddedSignup } from "@/lib/meta-signup";

/**
 * The one place a workspace connects to the WhatsApp Business Platform.
 * Shared by the onboarding gate and Settings so "Connect" and "Reconnect" can
 * never drift apart.
 *
 * Two paths, never both: Embedded Signup when the server has a Meta app, a
 * simulated connection when it doesn't (docs/TECH_PROVIDER.md — the real flow
 * needs Business Verification and App Review, and App Review needs a recording
 * of the finished product).
 */
export function ConnectWhatsappButton({
  connection,
  onConnected,
  label,
  variant = "primary",
}: {
  connection: Connection;
  onConnected: (c: Connection) => void;
  label?: string;
  variant?: "primary" | "secondary";
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);

  const real = connection.embedded_signup_available && embeddedSignupConfigured();
  // Half-configured: the API has a Meta app but the web app has no Facebook
  // Login for Business config id. Neither path can run, and falling through to
  // the simulated one would only 422 with an unrelated message.
  const halfConfigured = connection.embedded_signup_available && !embeddedSignupConfigured();
  const reconnect = connection.connection_state === "connection_lost" || connection.connection_state === "disconnected";
  const text = label ?? (reconnect ? "Reconnect WhatsApp" : "Connect WhatsApp");

  if (halfConfigured) {
    return (
      <p role="alert" className="max-w-prose rounded-2xl bg-warning-soft px-3 py-2 text-sm text-warning">
        This server has a Meta app but the web app is missing <code className="font-mono text-xs">NEXT_PUBLIC_META_APP_ID</code> and{" "}
        <code className="font-mono text-xs">NEXT_PUBLIC_META_CONFIG_ID</code>. Set both in <code className="font-mono text-xs">apps/web/.env</code>{" "}
        and restart the web app — see docs/TECH_PROVIDER.md.
      </p>
    );
  }

  async function connect() {
    setBusy(true);
    setError(null);
    setNote(null);
    try {
      if (real) {
        const result = await launchEmbeddedSignup();
        if (result.status === "cancelled") {
          setNote("Sign-up cancelled — nothing was changed.");
          return;
        }
        if (result.status === "error") {
          setError(result.message);
          return;
        }
        onConnected(
          await api<Connection>("/v1/connection/embedded_signup", {
            method: "POST",
            body: JSON.stringify({
              code: result.code,
              waba_id: result.wabaId,
              phone_number_id: result.phoneNumberId,
            }),
          }),
        );
      } else {
        onConnected(await api<Connection>("/v1/connection/simulate", { method: "POST" }));
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : "Couldn't complete the connection.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center gap-3">
        <Button variant={variant} onClick={connect} loading={busy}>
          {real ? text : "Start a demo connection"}
        </Button>
        {!real && <Badge variant="warning">No Meta app on this server</Badge>}
      </div>

      {!real && (
        <p className="max-w-prose text-xs leading-relaxed text-ink-muted">
          A demo connection fills in a simulated WhatsApp Business Account so you can use every screen. Sends stay
          simulated — nothing reaches a real phone.
        </p>
      )}

      {error && (
        <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
          {error}
        </p>
      )}
      {note && (
        <p role="status" className="rounded-2xl bg-subtle px-3 py-2 text-sm text-ink-secondary">
          {note}
        </p>
      )}
    </div>
  );
}
