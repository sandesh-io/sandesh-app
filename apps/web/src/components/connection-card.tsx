"use client";

import { ReactNode } from "react";
import { Badge } from "@/components/ui";
import { Connection, ConnectionLine, PhoneNumberPurpose } from "@/lib/types";

/**
 * Purpose labels live here, next to the line rows, so the dashboard card and the
 * Numbers list in Settings can never label the same line differently.
 */
export const PURPOSE_LABEL: Record<PhoneNumberPurpose, string> = {
  shared: "Shared",
  personal: "Personal",
  campaign: "Campaign",
};

export const PURPOSE_BADGE: Record<PhoneNumberPurpose, "default" | "info" | "accent"> = {
  shared: "default",
  personal: "info",
  campaign: "accent",
};

type Variant = "success" | "warning" | "danger" | "info" | "default" | "accent";

/** Shared with the Numbers list in Settings so a rating never gets two colours. */
export const QUALITY_BADGE: Record<string, Variant> = {
  GREEN: "success",
  YELLOW: "warning",
  RED: "danger",
};

/**
 * What the customer actually granted, in one shared block — rendered on the
 * dashboard and in Settings so the two can never tell different stories about
 * the same WhatsApp Business Account.
 *
 * Deliberately presentational and un-wrapped: Settings drops it inside an
 * existing Card, the dashboard supplies its own. Fetching stays with the caller.
 */
export function ConnectionCard({ connection }: { connection: Connection }) {
  const lines = connection.phone_numbers;

  const verificationVariant: Variant =
    connection.business_verification_status === "verified"
      ? "success"
      : connection.business_verification_action_required
        ? "warning"
        : connection.business_verification_status === "unknown"
          ? "default"
          : "danger";

  return (
    <div className="space-y-5">
      {/* A simulated account looks identical to a real one everywhere else in the
          product — this is the only place that says so, so it leads. */}
      {connection.simulated && (
        <div className="rounded-2xl bg-warning-soft px-4 py-3">
          <Badge variant="warning">● Demo connection</Badge>
          <p className="mt-2 max-w-prose text-sm leading-relaxed text-warning">
            This is a simulated WhatsApp Business Account. Sends stay simulated — nothing reaches a real phone.
          </p>
        </div>
      )}

      <div className="min-w-0">
        <p className="truncate font-[family-name:var(--font-display)] text-lg font-bold text-ink">
          {connection.meta_business_name || "Business name not reported"}
        </p>
        <p className="tabular mt-0.5 truncate font-mono text-xs text-ink-muted">
          {connection.waba_id ? `WABA ${connection.waba_id}` : "No WhatsApp Business Account ID on record"}
        </p>
      </div>

      <dl className="grid gap-x-6 gap-y-4 sm:grid-cols-2">
        <Fact label="Business verification">
          <Badge variant={verificationVariant}>{connection.business_verification_label}</Badge>
          {connection.business_verification_action_required && (
            <span className="mt-1 block text-xs font-normal leading-relaxed text-ink-secondary">
              Meta is waiting on you — finish verification in Business Manager to raise your limit.
            </span>
          )}
        </Fact>

        <Fact label="Account review">
          {connection.account_review_status ? (
            <Badge variant={connection.account_review_status === "APPROVED" ? "success" : "default"}>
              {connection.account_review_status}
            </Badge>
          ) : (
            "—"
          )}
        </Fact>

        <Fact label="Quality rating">
          <Badge variant={QUALITY_BADGE[connection.quality_rating] ?? "default"}>● {connection.quality_rating}</Badge>
          {/* Counted off the very list below, so the summary can't contradict the rows. */}
          {lines.length > 1 && (
            <span className="mt-1 block text-xs font-normal text-ink-secondary">Worst of {lines.length} lines</span>
          )}
        </Fact>

        <Fact label="Messaging limit">
          {/* Never guess a tier — an invented "1,000 a day" is a promise we can't keep. */}
          {connection.messaging_tier_label ?? <span className="font-normal text-ink-muted">Not reported yet</span>}
          {connection.max_phone_numbers !== null && (
            <span className="mt-1 block text-xs font-normal text-ink-secondary">
              This account may hold up to {connection.max_phone_numbers}{" "}
              {connection.max_phone_numbers === 1 ? "number" : "numbers"}.
            </span>
          )}
        </Fact>
      </dl>

      <div>
        <h3 className="readout mb-1 text-ink-muted">Numbers</h3>
        {lines.length === 0 ? (
          <p className="rounded-2xl border border-dashed border-line-strong bg-subtle/60 px-4 py-3 text-sm text-ink-secondary">
            No numbers on this account yet. Add one in your WhatsApp Business Account, then sync it under Settings →
            Numbers.
          </p>
        ) : (
          <ul className="divide-y divide-line">
            {lines.map((line) => (
              <LineRow key={line.id} line={line} />
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

function Fact({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="min-w-0">
      <dt className="readout text-ink-muted">{label}</dt>
      <dd className="mt-1 text-sm font-medium text-ink">{children}</dd>
    </div>
  );
}

function LineRow({ line }: { line: ConnectionLine }) {
  const retired = line.deactivated_at !== null;
  const unverified = !!line.code_verification_status && line.code_verification_status !== "VERIFIED";
  // The line's own names, below the number it sends from — dropping any that just
  // repeat the number, since a workspace label often IS the number.
  const names = [line.label, line.display_name].filter(
    (n, i, all): n is string => !!n && n !== line.display_phone_number && all.indexOf(n) === i,
  );

  return (
    <li className="py-3 first:pt-2">
      <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1.5">
        <span className="tabular font-mono text-sm font-semibold text-ink">
          {line.display_phone_number || line.label}
        </span>
        {line.default_line && <Badge>Default</Badge>}
        <Badge variant={PURPOSE_BADGE[line.purpose]}>{PURPOSE_LABEL[line.purpose]}</Badge>

        {/* A retired line's last rating describes a line that no longer sends —
            leaving a GREEN pill on it would read as healthy. */}
        {!retired && line.quality_rating && (
          <Badge variant={QUALITY_BADGE[line.quality_rating] ?? "default"}>● {line.quality_rating}</Badge>
        )}

        {retired && <Badge variant="default">Retired</Badge>}
        {/* Synced from Meta but not attached to the WhatsApp Business Platform:
            the number is visible, named, even rated, and still sends nothing. */}
        {!retired && !line.registered && <Badge variant="warning">Can&apos;t send yet</Badge>}
        {!retired && unverified && <Badge variant="warning">Number not verified yet</Badge>}
        {line.meta_status && line.meta_status !== "CONNECTED" && <Badge variant="default">{line.meta_status}</Badge>}
      </div>

      {line.display_phone_number && names.length > 0 && (
        <p className="mt-1 truncate text-xs text-ink-muted">{names.join(" · ")}</p>
      )}

      {retired ? (
        <p className="mt-1 max-w-prose text-xs leading-relaxed text-ink-secondary">
          Retired — it no longer sends or receives. Its conversations and history stay exactly where they are.
        </p>
      ) : (
        !line.registered && (
          <p className="mt-1 max-w-prose text-xs leading-relaxed text-warning">
            This number is on your account but isn&apos;t registered on the WhatsApp Business Platform yet, so nothing
            will send from it.
          </p>
        )
      )}
      {!retired && line.registered && unverified && (
        <p className="mt-1 max-w-prose text-xs leading-relaxed text-ink-secondary">
          Meta hasn&apos;t confirmed ownership of this number yet.
        </p>
      )}
    </li>
  );
}
