"use client";

import { useEffect, useRef, useState } from "react";
import { ApiError, api } from "@/lib/api";
import { Badge, Button, Field, Modal, TextInput } from "@/components/ui";
import { PhoneNumber, PhoneNumberVerification, VerificationCodeMethod } from "@/lib/types";

/**
 * Meta's ownership check for a line, end to end.
 *
 * Two API calls, kept as two visible steps because the server keeps them as two:
 *
 *   request_code → Meta texts or calls the number
 *   verify_code  → the customer types the code back, and the SERVER chains
 *                  registration onto it
 *
 * That second chaining is the whole point of the flow. "Verified" on its own
 * describes a line Meta agrees you own and still refuses to send from, so the
 * success screen never stops at verified — it says registered too.
 *
 * Every response, including every 422, carries the full line. The flow redraws
 * from that payload rather than from what it believed a moment ago: a failed
 * verify may have marked the number verified and failed only at registration,
 * and a failed request may still have sent a code.
 */

const METHOD_LABEL: Record<VerificationCodeMethod, string> = {
  SMS: "text message",
  VOICE: "voice call",
};

/** The mock accepts exactly one code — see Whatsapp::NumberVerification::MOCK_CODE. */
const SIMULATED_CODE = "123456";

function sentAgo(iso: string): string {
  const mins = Math.round((Date.now() - new Date(iso).getTime()) / 60000);
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins} min ago`;
  if (mins < 1440) return `${Math.round(mins / 60)}h ago`;
  return new Date(iso).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" });
}

/** What the code is actually going to, in the customer's own terms. */
function numberLabel(line: PhoneNumber): string {
  if (line.display_phone_number) return line.display_phone_number;
  if (line.meta_phone_number_id) return `ID ${line.meta_phone_number_id}`;
  return "No number on record";
}

/**
 * Reopening mid-flow must not throw away a code that is already in flight: if
 * Meta was asked and the line still isn't verified, the customer is holding a
 * code, so start where they are. A verified-but-unregistered line goes back to
 * the start on purpose — registration only re-runs behind a fresh verify.
 */
function initialStep(line: PhoneNumber): "choose" | "code" {
  const verified = line.code_verification_status === "VERIFIED";
  return line.verification_requested_at && !verified ? "code" : "choose";
}

export function VerifyNumberModal({
  open,
  line,
  simulatedConnection,
  onClose,
  onLineChanged,
}: {
  open: boolean;
  line: PhoneNumber;
  /** Known before the first request; every response confirms or corrects it. */
  simulatedConnection: boolean;
  onClose: () => void;
  /** The row's badges are stale after any step that moved state — refetch. */
  onLineChanged: () => void;
}) {
  const [step, setStep] = useState<"choose" | "code" | "done">(() => initialStep(line));
  const [current, setCurrent] = useState<PhoneNumber>(line);
  const [simulated, setSimulated] = useState(simulatedConnection);

  const [method, setMethod] = useState<VerificationCodeMethod>(line.verification_code_method ?? "SMS");
  const [code, setCode] = useState("");

  const [sending, setSending] = useState<VerificationCodeMethod | null>(null);
  const [verifying, setVerifying] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const codeRef = useRef<HTMLInputElement>(null);

  // The dialog focuses its first control once, on open. Moving to the code step
  // happens later, so the input is focused here or the customer lands nowhere.
  useEffect(() => {
    if (step === "code") codeRef.current?.focus();
  }, [step]);

  /** Redraw from the server's copy of the line, success or failure. */
  function absorb(payload: PhoneNumberVerification) {
    setCurrent(payload);
    setSimulated(payload.simulated);
    onLineChanged();
  }

  /** A 422 here still carries the line — see V1::PhoneNumbersController#render_verification. */
  function absorbFailure(e: unknown) {
    setError(e instanceof Error ? e.message : "Couldn't reach the WhatsApp Business Platform.");
    const body = e instanceof ApiError ? (e.body as Partial<PhoneNumberVerification> | null) : null;
    if (body && typeof body.id === "number") absorb(body as PhoneNumberVerification);
  }

  async function requestCode(next: VerificationCodeMethod) {
    setSending(next);
    setError(null);
    setNotice(null);
    try {
      const payload = await api<PhoneNumberVerification>(`/v1/phone_numbers/${line.id}/request_code`, {
        method: "POST",
        body: JSON.stringify({ code_method: next }),
      });
      absorb(payload);
      setMethod(next);
      setCode("");
      setStep("code");
      setNotice(`Code sent by ${METHOD_LABEL[next]} to ${numberLabel(payload)}.`);
    } catch (e) {
      absorbFailure(e);
    } finally {
      setSending(null);
    }
  }

  async function verify(e: React.FormEvent) {
    e.preventDefault();
    if (!code.trim()) return;
    setVerifying(true);
    setError(null);
    setNotice(null);
    try {
      const payload = await api<PhoneNumberVerification>(`/v1/phone_numbers/${line.id}/verify_code`, {
        method: "POST",
        body: JSON.stringify({ code: code.trim() }),
      });
      absorb(payload);
      setStep("done");
    } catch (err) {
      absorbFailure(err);
    } finally {
      setVerifying(false);
    }
  }

  const busy = sending !== null || verifying;
  const title =
    step === "done" ? `${current.label} can send now` : step === "code" ? "Enter the verification code" : `Verify ${current.label}`;

  return (
    <Modal
      open={open}
      onClose={onClose}
      title={title}
      description={
        step === "choose"
          ? "Meta sends a code to this number to confirm your business controls it. Entering that code also registers the line, which is what lets it send."
          : undefined
      }
    >
      {/* The demo path must never present as a real connection. */}
      {simulated && step !== "done" && (
        <p className="mb-4 rounded-2xl bg-warning-soft px-4 py-3 text-sm leading-relaxed text-warning">
          This is a simulated WhatsApp Business Account, so no text or call reaches a real phone. The verification code
          is <span className="tabular font-mono font-semibold">{SIMULATED_CODE}</span>.
        </p>
      )}

      {step === "choose" && (
        <ChooseStep
          line={current}
          method={method}
          onMethod={setMethod}
          onSend={() => requestCode(method)}
          sending={sending !== null}
          error={error}
          onCancel={onClose}
        />
      )}

      {step === "code" && (
        <form onSubmit={verify} className="space-y-4">
          <SentSummary line={current} />

          <Field label="Verification code" hint="Usually six digits.">
            <TextInput
              ref={codeRef}
              value={code}
              onChange={(e) => setCode(e.target.value.replace(/\D/g, "").slice(0, 8))}
              inputMode="numeric"
              autoComplete="one-time-code"
              spellCheck={false}
              className="tabular max-w-[12rem] font-mono text-lg tracking-[0.3em]"
            />
          </Field>

          <p className="text-xs leading-relaxed text-ink-muted">
            Verifying also registers this line on the WhatsApp Business Platform, so it can start sending.
          </p>

          <div className="rounded-2xl bg-subtle px-4 py-3">
            <p className="text-sm font-semibold text-ink">Didn&apos;t get the code?</p>
            <p className="mt-0.5 text-xs leading-relaxed text-ink-secondary">
              Send it again — or switch to a {method === "SMS" ? "voice call, if this number can't receive texts" : "text message"}.
            </p>
            <div className="mt-3 flex flex-wrap gap-2">
              <Button
                type="button"
                variant="secondary"
                onClick={() => requestCode(method)}
                loading={sending === method}
                disabled={verifying || sending !== null}
              >
                {method === "SMS" ? "Send another text message" : "Call this number again"}
              </Button>
              <Button
                type="button"
                variant="ghost"
                onClick={() => requestCode(method === "SMS" ? "VOICE" : "SMS")}
                loading={sending !== null && sending !== method}
                disabled={verifying || sending !== null}
              >
                {method === "SMS" ? "Send it by voice call instead" : "Send it by text message instead"}
              </Button>
            </div>
          </div>

          {notice && (
            <p role="status" className="rounded-2xl bg-success-soft px-3 py-2 text-sm font-medium text-success">
              {notice}
            </p>
          )}
          {/* Meta's own words, unedited — it knows why it refused and we don't. */}
          {error && (
            <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
              {error}
            </p>
          )}

          <div className="flex justify-end gap-2 pt-2">
            <Button type="button" variant="ghost" onClick={onClose} disabled={busy}>
              Cancel
            </Button>
            <Button type="submit" variant="primary" loading={verifying} disabled={!code.trim() || sending !== null}>
              Verify number
            </Button>
          </div>
        </form>
      )}

      {step === "done" && (
        <div className="space-y-4">
          <div className="flex flex-wrap gap-2">
            <Badge variant="success">Verified</Badge>
            <Badge variant="success">Registered</Badge>
          </div>
          <p className="text-sm leading-relaxed text-ink-secondary">
            Meta has confirmed your business controls{" "}
            <span className="tabular font-mono text-ink">{numberLabel(current)}</span>, and the line is registered on
            the WhatsApp Business Platform. It can send and receive messages now.
          </p>
          {simulated && (
            <p className="text-xs leading-relaxed text-ink-muted">
              This is a simulated WhatsApp Business Account — sends from this line stay simulated until you connect a
              real one.
            </p>
          )}
          <div className="flex justify-end pt-2">
            <Button variant="primary" onClick={onClose}>
              Done
            </Button>
          </div>
        </div>
      )}
    </Modal>
  );
}

/* ─── step 1 — how the code arrives ─────────────────────────────────────── */

function ChooseStep({
  line,
  method,
  onMethod,
  onSend,
  sending,
  error,
  onCancel,
}: {
  line: PhoneNumber;
  method: VerificationCodeMethod;
  onMethod: (m: VerificationCodeMethod) => void;
  onSend: () => void;
  sending: boolean;
  /** Meta's own words, unedited — it knows why it refused and we don't. */
  error: string | null;
  onCancel: () => void;
}) {
  const verified = line.code_verification_status === "VERIFIED";

  return (
    <div className="space-y-4">
      {/* Show the number itself — this is the one moment to catch a wrong line. */}
      <div className="rounded-2xl bg-subtle px-4 py-3">
        <p className="readout text-ink-muted">Code goes to</p>
        <p className="tabular mt-1 font-mono text-base font-semibold text-ink">{numberLabel(line)}</p>
        <p className="mt-0.5 text-xs text-ink-secondary">
          {line.label}
          {line.display_phone_number && line.meta_phone_number_id ? ` · ID ${line.meta_phone_number_id}` : ""}
        </p>
      </div>

      {/* Verified-but-unregistered is a real state the API can leave behind, and
          there is no separate register step — a fresh code re-runs both. */}
      {verified && !line.registered && (
        <p className="rounded-2xl bg-warning-soft px-4 py-3 text-sm leading-relaxed text-warning">
          Meta has already confirmed you control this number, but it isn&apos;t registered yet, so it still can&apos;t
          send. Send a fresh code and enter it to finish.
        </p>
      )}

      <fieldset>
        <legend className="mb-1.5 text-sm font-semibold text-ink">How should Meta send the code?</legend>
        <div className="space-y-2">
          {(["SMS", "VOICE"] as VerificationCodeMethod[]).map((m) => {
            const on = m === method;
            return (
              <label
                key={m}
                className={`springy flex min-h-[44px] cursor-pointer items-center gap-3 rounded-2xl border-2 px-4 py-2.5 ${
                  on ? "border-accent bg-accent-soft/50" : "border-line hover:border-line-strong"
                }`}
              >
                <input
                  type="radio"
                  name="code_method"
                  value={m}
                  checked={on}
                  onChange={() => onMethod(m)}
                  className="size-[18px] shrink-0 accent-[var(--pink)]"
                />
                <span className="min-w-0">
                  <span className="block text-sm font-semibold text-ink">
                    {m === "SMS" ? "Text message" : "Voice call"}
                  </span>
                  <span className="block text-xs leading-relaxed text-ink-secondary">
                    {m === "SMS"
                      ? "Meta texts the code to this number."
                      : "Meta calls and reads the code out — use this if the number can't receive texts."}
                  </span>
                </span>
              </label>
            );
          })}
        </div>
      </fieldset>

      {error && (
        <p role="alert" className="rounded-2xl bg-danger-soft px-3 py-2 text-sm font-medium text-danger">
          {error}
        </p>
      )}

      <div className="flex justify-end gap-2 pt-2">
        <Button type="button" variant="ghost" onClick={onCancel} disabled={sending}>
          Cancel
        </Button>
        <Button type="button" variant="primary" onClick={onSend} loading={sending}>
          Send code
        </Button>
      </div>
    </div>
  );
}

/* ─── step 2 — what was sent, and when ──────────────────────────────────── */

function SentSummary({ line }: { line: PhoneNumber }) {
  const method = line.verification_code_method;
  return (
    <div className="rounded-2xl bg-subtle px-4 py-3">
      <p className="text-sm leading-relaxed text-ink-secondary">
        {method ? `Sent by ${METHOD_LABEL[method]} to ` : "Requested for "}
        <span className="tabular font-mono font-semibold text-ink">{numberLabel(line)}</span>
        {line.verification_requested_at ? ` · ${sentAgo(line.verification_requested_at)}` : ""}
      </p>
    </div>
  );
}
